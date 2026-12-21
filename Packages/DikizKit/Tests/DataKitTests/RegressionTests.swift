import AppKit
import Core
import RenderKit
import SQLite3
import XCTest
@testable import DataKit

/// Files built to break a parser. Each one goes through `DataPreview.makeView` and the thumbnail hook on
/// a concurrency-pool thread, because the extensions do not run on the main thread's large stack.
final class HostileInputTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    /// Preview text of `data`, after the thumbnail hook saw it as well.
    @MainActor
    @discardableResult
    func show(_ name: String, _ data: Data, file: StaticString = #filePath, line: UInt = #line) async throws -> String {
        let url = try tempFile(name, data)
        let started = Date()
        _ = await Task.detached { try? DataThumbnails.drawing(for: thumbnailInput(url)).flatMap { ThumbnailCanvas.png(of: $0) } }.value
        let view = try await DataPreview.makeView(for: previewInput(url))
        XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 700, height: 500)), name, file: file, line: line)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, name, file: file, line: line)
        return visibleText(view)
    }

    @MainActor
    func testDeeplyNestedJSON() async throws {
        for depth in [100, 510, 5_000, 100_000] {
            let open = String(repeating: "{\"a\":", count: depth), close = String(repeating: "}", count: depth)
            let nested = open + "1" + close
            for (name, text) in [("n.har", "{\"log\":{\"entries\":[],\"x\":\(nested)}}"), ("n.arb", "{\"k\":\(nested)}"),
                                 ("n.tfstate", "{\"version\":4,\"resources\":[],\"x\":\(nested)}"), ("n.xcstrings", "{\"strings\":{\"k\":\(nested)}}")] {
                let text = try await show(name, Data(text.utf8))
                if depth > SafeJSON.maxDepth { XCTAssertTrue(text.contains("nested deeper"), "\(name) \(depth): \(text.prefix(200))") }
            }
            try await show("open.har", Data(open.utf8))
        }
        XCTAssertEqual(SafeJSON.depth(of: Data(#"{"a":"}{[\"{","b":[[1]]}"#.utf8)), 3)
        // Wide encodings are measured too.
        let deep = String(repeating: "[", count: 600) + String(repeating: "]", count: 600)
        for encoding in [String.Encoding.utf16, .utf16LittleEndian, .utf16BigEndian, .utf32] {
            XCTAssertThrowsError(try SafeJSON.object(with: try XCTUnwrap(deep.data(using: encoding))))
            XCTAssertEqual(try SafeJSON.dictionary(with: try XCTUnwrap("{\"k\":\"değer\"}".data(using: encoding)))?["k"] as? String, "değer")
        }
    }

    @MainActor
    func testSizesAtTheEdgeOfInt64() async throws {
        let max = "9223372036854775807"
        let single = try await show("v2.torrent", Data("d4:infod6:lengthi\(max)e4:name1:a12:piece lengthi16384eee".utf8))
        XCTAssertTrue(single.contains("562,949,953,421,312 ×"), single)
        try await show("two.torrent", Data("d4:infod5:filesld6:lengthi\(max)e4:pathl1:aeed6:lengthi\(max)e4:pathl1:beee4:name1:a12:piece lengthi16384eee".utf8))
        try await show("piece.torrent", Data("d4:infod6:lengthi\(max)e4:name1:a12:piece lengthi\(max)eee".utf8))
        try await show("date.torrent", Data("d13:creation datei\(max)e4:infod6:lengthi5e4:name1:a12:piece lengthi1eee".utf8))
        func har(_ sizes: [String], time: String = "1") -> Data {
            let entries = sizes.map { #"{"startedDateTime":"2026-12-19T05:00:10.000Z","time":\#(time),"request":{"method":"GET","url":"https://e.com/"},"response":{"status":\#($0),"content":{"size":\#($0)}}}"# }
            return Data(#"{"log":{"version":"1.2","entries":[\#(entries.joined(separator: ","))]}}"#.utf8)
        }
        try await show("max.har", har([max, max]))
        try await show("exp.har", har(["1e30", "5"], time: "1e300"))
        try await show("neg.har", har(["-1e30", "-\(max)"], time: "\"nan\""))
        XCTAssertEqual(try HARReader.parse(har([max, max])).totalBytes, .max)
        let v2 = try TorrentParser.load(fixture("v2only.torrent"))
        XCTAssertEqual(v2.pieceCount, 3, "49,000 bytes in pieces of 16,384")
        XCTAssertEqual(v2.versionLabel, "v2")
        XCTAssertEqual(v2.infoHashV2, "79c70530b3063b3f2e501e196312045ddbc69be89bd82d5033827b50a906d059")
    }

    /// Binary plist: a dictionary whose value is `levels` arrays, each holding the next one ten times.
    static func sharedReferences(levels: Int) -> Data {
        var objects: [[UInt8]] = [[0xD1, 1, 2], [0x51, UInt8(ascii: "k")]]
        for l in 0..<levels { objects.append([0xAA] + [UInt8](repeating: UInt8(l + 3), count: 10)) }
        objects.append([0x51, UInt8(ascii: "a")])
        var out = Data("bplist00".utf8)
        var offsets: [Int] = []
        for o in objects { offsets.append(out.count); out.append(contentsOf: o) }
        let table = out.count
        for o in offsets { out.append(contentsOf: [UInt8(o >> 8), UInt8(o & 255)]) }
        func be64(_ n: Int) -> [UInt8] { (0..<8).map { UInt8((n >> (56 - 8 * $0)) & 255) } }
        out.append(contentsOf: [0, 0, 0, 0, 0, 0, 2, 1] + be64(objects.count) + be64(0) + be64(table))
        return out
    }

    @MainActor
    func testSharedReferencePlistsStaySmall() async throws {
        let bomb = Self.sharedReferences(levels: 30)
        XCTAssertLessThan(bomb.count, 600)
        for name in ["b.strings", "b.stringsdict"] {
            let text = try await show(name, bomb)
            XCTAssertTrue(text.contains("Array (10 items)"), text)
        }
        // makeView only: listing 50,000 outline rows is the test helper's cost, not the preview's.
        for name in ["b.plist", "b.mobileconfig"] {
            let started = Date()
            _ = try await DataPreview.makeView(for: previewInput(try tempFile(name, bomb)))
            XCTAssertLessThan(Date().timeIntervalSince(started), 3, name)
        }
        let doc = try PlistTreeBuilder.parse(bomb)
        XCTAssertTrue(doc.truncated)
        XCTAssertNil(doc.xmlSource, "converting it to XML would expand every reference")
        // The same below the depth limit, where the node budget does not notice it.
        XCTAssertNil(try PlistTreeBuilder.parse(try Self.chained(Self.sharedReferences(levels: 20), depth: 70)).xmlSource)
    }

    /// Wraps the decoded plist in `depth` single-item arrays (keeps the shared references).
    static func chained(_ plist: Data, depth: Int) throws -> Data {
        // Rebuild by hand: PropertyListSerialization would expand the references when writing.
        var objects: [[UInt8]] = []
        for d in 0..<depth { objects.append([0xA1, UInt8(d + 1)]) }
        let base = depth
        for l in 0..<20 { objects.append([0xAA] + [UInt8](repeating: UInt8(base + l + 1), count: 10)) }
        objects.append([0x51, UInt8(ascii: "a")])
        var out = Data("bplist00".utf8)
        var offsets: [Int] = []
        for o in objects { offsets.append(out.count); out.append(contentsOf: o) }
        let table = out.count
        for o in offsets { out.append(contentsOf: [UInt8(o >> 8), UInt8(o & 255)]) }
        func be64(_ n: Int) -> [UInt8] { (0..<8).map { UInt8((n >> (56 - 8 * $0)) & 255) } }
        out.append(contentsOf: [0, 0, 0, 0, 0, 0, 2, 1] + be64(objects.count) + be64(0) + be64(table))
        return out
    }

    @MainActor
    func testVPNFilesWithoutAnySummary() async throws {
        for text in ["client\nverb 3\n", "# only a comment\n", "\n", "nobind"] {
            let shown = try await show("m.ovpn", Data(text.utf8))
            XCTAssertTrue(shown.contains("OpenVPN configuration"), shown)
        }
        // The view itself, as the top of a page: no rows, no height, no exception.
        let empty = KeyValueView(rows: [])
        let page = TopAndBody(top: empty, body: textPane("text"))
        XCTAssertNotNil(Offscreen.png(of: page, size: CGSize(width: 300, height: 200)))
        XCTAssertEqual(empty.frame.height, 0)
    }

    @MainActor
    func testOneMegabyteLine() async throws {
        // A catalog cut in the middle: one line that falls back to text.
        let line = "{\"strings\":{" + String(repeating: "\"key\":{\"comment\":\"çok uzun\"},", count: 40_000)
        let text = try await show("cut.xcstrings", Data(line.utf8))
        XCTAssertTrue(text.contains("Shown as text"))
        XCTAssertTrue(text.contains("Only the first"), "the cut must be visible")
        XCTAssertLessThanOrEqual(text.split(separator: "\n").map(\.count).max() ?? 0, Limits.longLineFold + 10)
        let folded = foldLongLines(line, limit: 1000)
        XCTAssertEqual(folded.replacingOccurrences(of: "\n↪ ", with: ""), line, "folding keeps every character")
        XCTAssertEqual(foldLongLines("a\nb"), "a\nb")
    }
}

/// Secrets in places the first version missed.
final class MaskingGapTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func testProfileValues() throws {
        let p = try ConfigProfileReader.load(fixture("leaky.mobileconfig"))
        let text = p.describe()
        XCTAssertFalse(text.contains("FAKE"), text)
        XCTAssertNil(p.tree.xmlSource, "the XML source would show what the tree hides")
        XCTAssertEqual(p.payloads.first { $0.type == "com.apple.mdm" }?.detail, "https://mdm.example.org/checkin?token=\(Masking.mask)")
        let config = try XCTUnwrap(p.tree.root.find(["PayloadContent", "0", "VendorConfig", "WgQuickConfig"])).value
        XCTAssertTrue(config.contains("Address = 10.0.0.2/32") && config.contains("PublicKey = PUBLICx"), config)
        XCTAssertEqual(p.tree.root.find(["PayloadContent", "2", "PayloadContent", "Keysize"])?.value, "2048")
        // Identifiers with a UUID are not tokens.
        let id = "com.apple.wifi.managed.3F2504E0-4F89-11D3-9A0C-0305E82C3301"
        XCTAssertEqual(ProfileMasking.string(id), id)
    }

    func testEverySignatureForm() throws {
        for name in ["signed-ber-sha1", "signed-ber-sha256", "signed-der-sha1"] {
            let p = try ConfigProfileReader.load(fixture("\(name).mobileconfig"))
            XCTAssertTrue(p.signed, name)
            XCTAssertEqual(p.signers, ["Dikiz Regression Signer"], name)
            XCTAssertEqual(p.displayName, "Signed regression profile", name)
            XCTAssertEqual(p.signatureStatus, "signature valid (certificate trust not checked)", name)
        }
    }

    func testURLsInHeadersAndParameters() throws {
        let m = Masking.mask
        for (raw, shown) in [
            ("/login?token=abc&lang=tr", "/login?token=\(m)&lang=tr"),
            ("/cb?access_token=abc#x", "/cb?access_token=\(m)#x"),
            ("https://x.test/cb?code=abc123&state=1", "https://x.test/cb?code=\(m)&state=1"),
            ("https://x.test/sso?SAMLResponse=" + String(repeating: "A1b2", count: 2000), "https://x.test/sso?SAMLResponse=\(m)"),
            ("https://x.test/#/cb?code=abc", "https://x.test/#/cb?code=\(m)"),
            ("https://x.test/go?next=https%3A%2F%2Fy.test%2F%3Ftoken%3Dabc", "https://x.test/go?next=https://y.test/?token=\(m)"),
            ("https://x.test/app;jsessionid=ABC?x=1", "https://x.test/app;jsessionid=\(m)?x=1"),
            ("https://x.test/password/reset/Ab12Cd34Ef56", "https://x.test/password/reset/\(m)"),
            ("https://api.telegram.org/bot123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsawQ/getMe", "https://api.telegram.org/\(m)/getMe"),
            ("https://hooks.slack.com/services/T000/B000/abc", "https://hooks.slack.com/services/\(m)"),
            ("https://discord.com/api/v10/webhooks/1/abc", "https://discord.com/api/v10/webhooks/\(m)"),
            ("https://www.make.com/en/pricing", "https://www.make.com/en/pricing"),
            ("postgres://admin:pa/ss@db:5432/x", "postgres://\(m)@db:5432/x"),
            ("https://cdn.test/npm/pkg@1.2.3/index.js", "https://cdn.test/npm/pkg@1.2.3/index.js"),
            ("http://x.test:8080/@ada", "http://x.test:8080/@ada"),
            ("/static/main.js?v=3", "/static/main.js?v=3"),
        ] { XCTAssertEqual(Masking.maskURL(raw), shown) }
        XCTAssertEqual(Masking.maskText("</login?token=abc>; rel=\"next\", <https://u:p@x.test/>"), "</login?token=\(m)>; rel=\"next\", <https://\(m)@x.test/>")

        let headers = HARReader.headers([["name": "Location", "value": "/cb?access_token=FAKE1"], ["name": "Link", "value": "</a?token=FAKE2>; rel=next"],
                                         ["name": "X-Big", "value": String(repeating: "Zx9Qp2Lm8Rt4Vw6Yb1Nc3Kd5Fg7Hj0SaUeIoWy", count: 300)],
                                         ["name": "Accept", "value": "text/html;q=0.9"]])
        XCTAssertFalse("\(headers)".contains("FAKE"), "\(headers)")
        XCTAssertTrue(headers[2].1.hasPrefix(m))
        XCTAssertEqual(headers[3].1, "text/html;q=0.9")
        XCTAssertEqual(HARReader.query(["queryString": [["name": "code", "value": "FAKE"], ["name": "lang", "value": "tr"]]]).map(\.1), ["\(m) (4)", "tr"])
    }

    func testConnectionStringsAndPairs() {
        let m = Masking.mask
        for (raw, shown) in [
            ("Server=x;User Id=sa;Password=a b,c;Encrypt=true", "Server=x;User Id=sa;Password=\(m);Encrypt=true"),
            ("host=db user=ada password=hunter2 dbname=x", "host=db user=ada password=\(m) dbname=x"),
            ("redis://:hunter2@h:6379", "redis://\(m)@h:6379"),
            ("admin:hunter2@tcp(db:3306)/x", "\(m)@tcp(db:3306)/x"),
            ("password: correct horse battery", "password: \(m)"),
            ("{\"user\":\"ada\",\"password\":\"hunter2\",\"port\":1}", "{\"user\":\"ada\",\"password\":\"\(m)\",\"port\":1}"),
            ("curl -H \"Authorization: Bearer abc\" https://x.test", "curl -H \"Authorization: \(m)\" https://x.test"),
            ("DefaultEndpointsProtocol=https;AccountName=a;AccountKey=Zm9v==;X=1", "DefaultEndpointsProtocol=https;AccountName=a;AccountKey=\(m);X=1"),
            ("color=red size: 4", "color=red size: 4"),
            ("arn:aws:iam::123456789012:role/Service-Role-For-Everything-2026", "arn:aws:iam::123456789012:role/Service-Role-For-Everything-2026"),
            ("db.c9akciq32xyz.eu-west-1.rds.amazonaws.com", "db.c9akciq32xyz.eu-west-1.rds.amazonaws.com"),
        ] { XCTAssertEqual(Masking.maskString(raw), shown) }
    }

    func testTerraformStrings() throws {
        let json = #"""
        {"version":4,"terraform_version":"1.9","serial":1,"outputs":{
          "db":{"value":"postgres://admin:FAKE1@db:5432/x","type":"string"},
          "cfg":{"value":{"host":"h","login":"postgres://a:FAKE2@h/x"},"type":["object",{}]},
          "conn":{"value":"Server=x;User Id=sa;Password=FAKE3;","type":"string"},
          "hook":{"value":"https://hooks.slack.com/services/T0/B0/FAKE4","type":"string"}},
         "resources":[{"type":"random_string","name":"s","instances":[{"attributes":{"id":"FAKE5"}}]},
                      {"type":"null_resource","name":"n","instances":[{"attributes":{"id":[[1,2],[3]]}}]}]}
        """#
        let s = try TFStateReader.parse(Data(json.utf8))
        XCTAssertFalse(s.describe().contains("FAKE"), s.describe())
        XCTAssertTrue(s.describe().contains("postgres://\(Masking.mask)@db:5432/x"))
        XCTAssertEqual(s.resources[1].id, "Array (2 items)")
    }

    func testVPNLines() throws {
        let v = VPNConfigParser.parse("""
        client
        http-proxy-user-pass FAKE1
        askpass FAKE2
        auth-user-pass FAKE3
        askpass pass.txt
        tls-auth ta.key 1
        auth SHA256
        key-direction 1
        # username ada password FAKE4
        # the password is FAKE5
        ; http-proxy-option AGENT x token=FAKE6
        http-proxy-option CUSTOM-HEADER "Authorization" "Basic FAKE7"
        verb 3
        """)
        XCTAssertFalse(v.describe().contains("FAKE"), v.describe())
        for kept in ["askpass pass.txt", "tls-auth ta.key 1", "auth SHA256", "key-direction 1", "# username ada password \(Masking.mask)"] {
            XCTAssertTrue(v.maskedText.contains(kept), kept)
        }
        let wg = VPNConfigParser.parse("[Interface]\nPrivateKey = FAKE1\n# PostUp = curl -H \"Authorization: Bearer FAKE2\" https://x\nPostUp = wg set %i private-key <(pass FAKE3)\nPostDown = iptables -D FORWARD -i %i -j ACCEPT\n")
        XCTAssertFalse(wg.maskedText.contains("FAKE"), wg.maskedText)
        XCTAssertTrue(wg.maskedText.contains("PostDown = iptables -D FORWARD -i %i -j ACCEPT"))
    }

    func testSecretColumnNames() throws {
        for name in ["login_totp", "otpSecret", "secret", "sifre", "ŞİFRE", "Şifre", "PAROLA", "Passwort", "Recovery Codes", "CVV"] {
            XCTAssertTrue(Masking.isSecretColumn(name), name)
        }
        for name in ["secretary", "footprint", "token", "session", "pin", "compass", "passenger"] { XCTAssertFalse(Masking.isSecretColumn(name), name) }
        // Years in the header, and no header at all: the password column is masked either way.
        let years = try DelimitedParser.parse(data: Data("user,password,2024,2025\nada,FAKE1,1,2\nbob,FAKE2,3,4\n".utf8))
        XCTAssertTrue(years.hasHeader)
        XCTAssertFalse("\(years.rows)".contains("FAKE"))
        let none = try DelimitedParser.parse(data: Data("7,password,9\n1,FAKE1,2\n2,FAKE2,3\n".utf8))
        XCTAssertFalse(none.hasHeader)
        XCTAssertFalse("\(none.rows)".contains("FAKE"))
        XCTAssertEqual(none.rows[0], ["7", "password", "9"])
    }

    @MainActor
    func testKeyMarkersDeepInTables() async throws {
        let padding = (0..<3000).map { "\($0),ordinary text\n" }.joined()
        let csv = "id,note\n" + padding + "x,-----BEGIN PRIVATE KEY-----\nFAKEbody1,\nFAKEbody2,\n-----END PRIVATE KEY-----,\ny,visible again\n"
        let shown = visibleText(try await DataPreview.makeView(for: previewInput(try tempFile("k.csv", Data(csv.utf8)))))
        XCTAssertFalse(shown.contains("FAKE") || shown.contains("PRIVATE KEY"))
        XCTAssertTrue(shown.contains("visible again"))
        let strings = (0..<1500).map { "\"k\($0)\" = \"value\";\n" }.joined() + "\"cert\" = \"-----BEGIN RSA PRIVATE KEY-----FAKE\";\n"
        let loc = visibleText(try await DataPreview.makeView(for: previewInput(try tempFile("k.strings", Data(strings.utf8)))))
        XCTAssertFalse(loc.contains("FAKE"))
    }

    func testSQLiteCookieAndSettingTables() {
        let cookies = RowMasking(table: "moz_cookies", columns: ["id", "name", "value", "host"])
        let row: [SQLiteValue] = [.integer(1), .text("sid"), .text("FAKE"), .text("example.com")]
        XCTAssertEqual((0..<4).map { cookies.display(row, $0) }, ["1", "sid", "\(Masking.mask) (4)", "example.com"])
        let settings = RowMasking(table: "settings", columns: ["key", "value"])
        XCTAssertEqual(settings.display([.text("smtp_password"), .text("FAKE")], 1), "\(Masking.mask) (4)")
        XCTAssertEqual(settings.display([.text("smtp_host"), .text("mail.example.com")], 1), "mail.example.com")
        XCTAssertEqual(settings.display([.text("db_url"), .text("postgres://a:FAKE@h/x")], 1), "postgres://\(Masking.mask)@h/x")
        XCTAssertEqual(settings.display([.text("smtp_password"), .null], 1), "NULL")
    }
}

/// Files that were read, but wrongly.
final class FormatDetailTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func csv(_ text: String, _ ext: String = "csv") throws -> DelimitedTable {
        try DelimitedParser.parse(data: Data(text.utf8), extensionHint: ext)
    }

    func testHeaderDetection() throws {
        for (text, header) in [
            ("Country,2019,2020,2021\nTR,1,2,3\nDE,4,5,6\n", true),
            ("sku,2026-01-01,2026-01-02\nA,1,2\nB,3,4\n", true),
            ("name,2,score\nAda,1,5\nBob,2,6\n", true),
            ("year,sales\n2019,100\n2020,200\n", true),
            ("2019,100\n2020,200\n2021,300\n", false),
            ("Ada,2019\nBob,2020\nCem,2018\n", false),
            ("Ada,N/A,5\nBob,3,6\nCem,4,7\n", false),
            ("1,2,3\n4,5,6\n", false),
            ("a,b\nc,d\n", true),
        ] { XCTAssertEqual(try csv(text).hasHeader, header, text) }
        XCTAssertEqual(try csv("Country,2019,2020\nTR,1,2\n").header, ["Country", "2019", "2020"])
    }

    func testDelimiterOfCommentedTSV() throws {
        let t = try csv("# notes; with semicolons; in them\n# second; line\nid\twhen\twhy\na\t2026-12-31\tx; y; z\nb\t2026-12-31\tp; q; r\nlast line\n", "tsv")
        XCTAssertEqual(t.delimiterName, "tab")
        XCTAssertEqual(t.header, ["id", "when", "why"])
        XCTAssertEqual(t.comments.count, 2)
        XCTAssertEqual(t.exactRowCount, 3)
        // A first line with "#" that has every column is the header.
        XCTAssertEqual(try csv("#CHROM\tPOS\tID\nchr1\t5\ta\n", "tsv").header, ["#CHROM", "POS", "ID"])
        // A .tsv that is really comma-separated still opens.
        XCTAssertEqual(try csv("a,b,c\n1,2,3\n4,5,6\n", "tsv").delimiterName, "comma")
        let secret = try csv("# password: FAKE\na,b\n1,2\n3,4\n")
        XCTAssertFalse("\(secret.comments)".contains("FAKE"))
    }

    func testExcelSeparatorLine() throws {
        for text in ["sep=;\na;b,c\n1;2\n", "\"sep=;\"\r\na;b,c\r\n1;2\r\n"] {
            let t = try csv(text)
            XCTAssertEqual(t.header, ["a", "b,c"])
            XCTAssertEqual(t.rows, [["1", "2"]])
        }
        XCTAssertEqual(try csv("sep=^\na^b\n1^2\n").header, ["a", "b"])
    }

    func testStrayQuotesInTSV() throws {
        let t = try csv("name\tnote\nbob\t\"quoted start only\ncarol\tok\ndave\t\"fine\"\n", "tsv")
        XCTAssertEqual(t.rows, [["bob", "\"quoted start only"], ["carol", "ok"], ["dave", "fine"]])
        XCTAssertEqual(try csv("a\tb\n1\t\"line one\nline \"\"two\"\"\"\n", "tsv").rows, [["1", "line one\nline \"two\""]], "real multi-line cells stay whole")
    }

    func testNumberKinds() throws {
        for (s, kind) in [("192.168.1.10", ColumnKind.text), ("1.2.3", .text), ("1.234.567", .decimal), ("1,234.5", .decimal), ("1.234,56", .decimal),
                          ("12,34,567", .decimal), ("1,234,567.89", .decimal), ("-3.5", .decimal), ("8.8.8.8", .text), ("19.12.2026", .date), ("42", .integer)] {
            XCTAssertEqual(DelimitedParser.classify(s, delimiter: UInt8(ascii: ";")), kind, s)
        }
    }

    func testRowEstimateOfUTF16() throws {
        var text = "a,b,c\n"
        for i in 0..<20_000 { text += "\(10_000 + i),value \(10_000 + i),x\n" } // rows of one length, so only the scaling is tested
        let url = try tempFile("u16.csv", try XCTUnwrap(text.data(using: .utf16)))
        let t = try DelimitedParser.load(url, maxRows: 100, maxBytes: 64 * 1024)
        XCTAssertEqual(Double(t.estimatedRowCount), 20_000, accuracy: 200)
    }

    @MainActor
    func testStringsWithCRLFComments() async throws {
        let t = try LocalisationParser.load(fixture("crlf.strings"))
        XCTAssertEqual(t.rows.map(\.key), ["a", "b"])
        XCTAssertEqual(t.rows[0].comment, "First comment")
        XCTAssertEqual(t.rows[1].values["value"], "😀")
        // Nothing to translate is not "100%".
        let empty = try tempFile("empty_tr.strings", Data("// nothing here\r\n".utf8))
        XCTAssertEqual(try LocalisationParser.load(empty).completion("tr"), 0)
        let shown = visibleText(try await DataPreview.makeView(for: previewInput(empty)))
        XCTAssertFalse(shown.contains("%"), shown)
    }

    func testXLIFFSuggestionsFilesAndTranslate() throws {
        let t = try LocalisationParser.load(fixture("suggestions.xliff"))
        XCTAssertEqual(t.rows.map(\.key), ["App/en.lproj/InfoPlist.strings · CFBundleName", "App/en.lproj/InfoPlist.strings · brand",
                                           "App/en.lproj/InfoPlist.strings · twice", "App/en.lproj/InfoPlist.strings · twice",
                                           "Widget/en.lproj/InfoPlist.strings · CFBundleName"])
        XCTAssertEqual(t.rows[0].source, "Hello")
        XCTAssertEqual(t.rows[0].values["de"], "Hallo")
        XCTAssertFalse(t.rows[1].translatable)
        XCTAssertEqual(t.rows[3].values["de"], "Zwei")
        XCTAssertEqual(t.rows[4].states["de"], .untranslated)
        XCTAssertEqual(t.completion("de"), 0.75, accuracy: 0.001)
        // One source file in two languages: one row, two columns.
        let two = #"<xliff version="1.2"><file original="a" target-language="de"><body><trans-unit id="x"><source>S</source><target>D</target></trans-unit></body></file><file original="a" target-language="tr"><body><trans-unit id="x"><source>S</source><target>T</target></trans-unit></body></file></xliff>"#
        let merged = try LocalisationParser.parse(Data(two.utf8), format: .xliff)
        XCTAssertEqual(merged.rows.map(\.key), ["x"])
        XCTAssertEqual(merged.rows[0].values, ["de": "D", "tr": "T"])
    }

    func testLanguageFromFileName() {
        for (path, language) in [("/x/app_pt_BR.arb", "pt_BR"), ("/x/my_app.strings", nil), ("/x/app_tr.arb", "tr"), ("/x/tr.po", "tr"), ("/x/app.strings", nil),
                                 ("/x/messages.zh-Hans.xlf", "zh-Hans"), ("/x/intl_zh_Hant_TW.arb", "zh_Hant_TW"), ("/x/es_419.po", "es_419"),
                                 ("/x/app_fil.arb", "fil"), ("/x/error_log.strings", nil), ("/x/pt-BR.lproj/Localizable.strings", "pt-BR")] as [(String, String?)] {
            XCTAssertEqual(LocalisationParser.languageFromPath(URL(fileURLWithPath: path)), language, path)
        }
    }

    @MainActor
    func testSQLiteSidebarShowsRowCounts() async throws {
        for width in [500.0, 800, 1200] {
            let view = try await DataPreview.makeView(for: previewInput(fixture("sample.sqlite")))
            _ = Offscreen.png(of: view, size: CGSize(width: width, height: 600))
            func sidebar(_ v: NSView) -> GridTableView? { (v as? GridTableView).flatMap { $0.fitsFirstColumn ? $0 : nil } ?? v.subviews.lazy.compactMap(sidebar).first }
            let grid = try XCTUnwrap(sidebar(view))
            XCTAssertLessThanOrEqual(grid.tableView.rect(ofColumn: 1).maxX, grid.contentSize.width + 1, "width \(width)")
        }
    }

    func testPartialHAR() throws {
        let data = PerformanceTests.har(requests: 300, bodyBytes: 0)
        let h = try HARReader.parse(data, deadline: .distantPast)
        XCTAssertTrue(h.partial)
        XCTAssertLessThan(h.entries.count, 300)
        XCTAssertEqual(h.totalEntries, 300)
        let full = try HARReader.parse(data)
        let summary = try HARReader.summary(try tempFile("s.har", data))
        XCTAssertEqual(summary.requests, 300)
        XCTAssertEqual(summary.totalBytes, full.totalBytes)
        XCTAssertEqual(summary.span, full.span, accuracy: 0.5)
        XCTAssertEqual(summary.hosts.count, 9)
    }
}
