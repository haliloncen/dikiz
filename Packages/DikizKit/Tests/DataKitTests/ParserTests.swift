import Core
import RenderKit
import XCTest
@testable import DataKit

/// Golden files live next to this file (the bundle copy is read-only).
func goldenURL(_ name: String, file: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

func assertGoldenText(_ text: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
    if let problem = Golden.checkText(text, golden: goldenURL(name)) { XCTFail("\(name): \(problem)", file: file, line: line) }
}

extension XCTestCase {
    /// Writes `data` to a fresh temporary folder that is removed when the test ends.
    func tempFile(_ name: String, _ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("datakit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }
}

final class DelimitedTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func testCommaQuotedFieldsTypesAndHeader() throws {
        let t = try DelimitedParser.load(fixture("people.csv"))
        XCTAssertEqual(t.delimiter, UInt8(ascii: ","))
        XCTAssertTrue(t.hasHeader)
        XCTAssertEqual(t.header, ["id", "name", "city", "joined", "score", "active", "note"])
        XCTAssertEqual(t.rows.count, 4)
        XCTAssertEqual(t.exactRowCount, 4)
        XCTAssertEqual(t.rows[1][1], "Grace \"Amazing\" Hopper")
        XCTAssertEqual(t.rows[1][6], "Line one\nline two")
        XCTAssertEqual(t.rows[0][6], "Analyst, poet")
        XCTAssertEqual(t.rows[2][6], "")
        XCTAssertEqual(t.columnKinds, [.integer, .text, .text, .date, .decimal, .bool, .text])
        XCTAssertFalse(t.truncated)
        XCTAssertEqual(t.raggedRows, 0)
    }

    func testTurkishSemicolonCP1254() throws {
        let t = try DelimitedParser.load(fixture("turkish-semicolon.csv"))
        XCTAssertEqual(t.delimiter, UInt8(ascii: ";"))
        XCTAssertEqual(t.encodingName, "Windows-1254")
        XCTAssertEqual(t.header, ["Ürün", "Fiyat", "Adet", "Tarih"])
        XCTAssertEqual(t.rows[2][0], "Iğdır kayısısı")
        XCTAssertEqual(t.columnKinds, [.text, .decimal, .integer, .date])
    }

    func testTabPipeNoHeaderRaggedBOM() throws {
        let tsv = try DelimitedParser.load(fixture("sample.tsv"))
        XCTAssertEqual(tsv.delimiter, UInt8(ascii: "\t"))
        XCTAssertEqual(tsv.columnKinds[2], .integer)
        let psv = try DelimitedParser.load(fixture("pipes.psv"))
        XCTAssertEqual(psv.delimiter, UInt8(ascii: "|"))
        XCTAssertEqual(psv.rows.count, 2)
        let tab = try DelimitedParser.load(fixture("noheader.tab"))
        XCTAssertFalse(tab.hasHeader)
        XCTAssertEqual(tab.header, ["A", "B", "C"])
        XCTAssertEqual(tab.rows.count, 3)
        XCTAssertEqual(tab.columnKinds, [.integer, .decimal, .date])
        let ragged = try DelimitedParser.load(fixture("ragged.csv"))
        XCTAssertEqual(ragged.columnCount, 4)
        XCTAssertEqual(ragged.raggedRows, 2)
        let bom = try DelimitedParser.load(fixture("bom-utf8.csv"))
        XCTAssertEqual(bom.header, ["k", "v"])
        XCTAssertEqual(bom.encodingName, "UTF-8 (BOM)")
    }

    func testPrefixReadEstimatesAndCapsRows() throws {
        var csv = "a,b,c\n"
        for i in 0..<20_000 { csv += "\(i),value \(i),\(Double(i) / 3)\n" }
        let url = try tempFile("big.csv", Data(csv.utf8))
        let t = try DelimitedParser.load(url, maxRows: 1000, maxBytes: 64 * 1024)
        XCTAssertEqual(t.rows.count, 1000)
        XCTAssertNil(t.exactRowCount)
        XCTAssertTrue(t.truncated)
        XCTAssertEqual(Double(t.estimatedRowCount), 20_000, accuracy: 2_000)
        let full = try DelimitedParser.load(url, maxRows: 1000)
        XCTAssertEqual(full.exactRowCount, 20_000)
    }

    func testSecretColumnsAreMasked() throws {
        let t = try DelimitedParser.parse(data: Data("name,url,username,password\nSite,https://x.test,ada,FAKEhunter2\nOther,https://y.test,ada,\n".utf8))
        XCTAssertEqual(t.maskedColumns, [3])
        XCTAssertEqual(t.rows[0], ["Site", "https://x.test", "ada", Masking.mask])
        XCTAssertEqual(t.rows[1][3], "")
        // Ordinary dataset columns are left alone.
        let d = try DelimitedParser.parse(data: Data("token,tag,session\nrun,VERB,1\n".utf8))
        XCTAssertEqual(d.maskedColumns, [])
        XCTAssertEqual(d.rows[0], ["run", "VERB", "1"])
    }

    func testEmptyBinaryAndOddInput() throws {
        XCTAssertThrowsError(try DelimitedParser.parse(data: Data()))
        XCTAssertThrowsError(try DelimitedParser.parse(data: Data([0, 1, 2, 0, 0, 5, 0, 0])))
        let one = try DelimitedParser.parse(data: Data("\"unterminated, quote\nnext".utf8))
        XCTAssertEqual(one.columnCount, 1)
        let blank = try DelimitedParser.parse(data: Data("\n\n\n".utf8))
        XCTAssertEqual(blank.rows.count, 0)
    }

    func testGolden() throws {
        var out = ""
        for name in ["people.csv", "turkish-semicolon.csv", "sample.tsv", "pipes.psv", "noheader.tab", "ragged.csv", "bom-utf8.csv"] {
            let t = try DelimitedParser.load(fixture(name))
            out += "## \(name) delim=\(t.delimiterName) enc=\(t.encodingName) header=\(t.hasHeader) cols=\(t.columnCount) rows=\(t.exactRowCount ?? -1) ragged=\(t.raggedRows)\n"
            out += t.header.joined(separator: " | ") + "\n"
            out += t.columnKinds.map(\.rawValue).joined(separator: " | ") + "\n"
            for r in t.rows { out += r.map { DataFormat.cell($0) }.joined(separator: " | ") + "\n" }
        }
        assertGoldenText(out, "delimited.txt")
    }
}

final class PlistTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    /// Owner rule 2026-12-19 (masking has no exceptions): a LaunchAgent's password is hidden in the
    /// tree and in the XML source tab, as in configuration profiles. Synthetic FAKE values.
    func testSecretKeysAreMaskedInEveryPlist() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>Label</key>
        \t<string>com.example.agent</string>
        \t<key>EnvironmentVariables</key>
        \t<dict>
        \t\t<key>DB_PASSWORD</key>
        \t\t<string>FAKEplistPASS0001</string>
        \t\t<key>API_TOKEN</key>
        \t\t<string>FAKEplistTOKEN0002</string>
        \t\t<key>PATH</key>
        \t\t<string>/usr/bin</string>
        \t</dict>
        </dict>
        </plist>
        """
        let doc = try PlistTreeBuilder.parse(Data(xml.utf8))
        var dump = ""
        doc.root.dump(into: &dump)
        let source = try XCTUnwrap(doc.xmlSource)
        for secret in ["FAKEplistPASS0001", "FAKEplistTOKEN0002"] {
            XCTAssertFalse(dump.contains(secret), dump)
            XCTAssertFalse(source.contains(secret), source)
        }
        XCTAssertEqual(doc.root.find(["EnvironmentVariables", "DB_PASSWORD"])?.masked, true)
        XCTAssertEqual(doc.root.find(["EnvironmentVariables", "PATH"])?.value, "/usr/bin")
        XCTAssertTrue(source.contains("<string>com.example.agent</string>") && source.contains("<string>/usr/bin</string>"), source)
    }

    func testXMLBinaryOpenStepAndKeyed() throws {
        let xml = try PlistTreeBuilder.load(fixture("Info.plist"))
        XCTAssertEqual(xml.format, .xml)
        XCTAssertEqual(xml.root.children.count, 11)
        XCTAssertEqual(xml.root.find(["Nested", "Level2", "Level3", "2", "deep"])?.value, "NO")
        XCTAssertEqual(xml.root.find(["Ratio"])?.kind, .number)
        XCTAssertEqual(xml.root.find(["Enabled"])?.kind, .boolean)
        XCTAssertNotNil(xml.xmlSource)
        let bin = try PlistTreeBuilder.load(fixture("binary.plist"))
        XCTAssertEqual(bin.format, .binary)
        XCTAssertTrue(bin.xmlSource?.contains("<key>CFBundleIdentifier</key>") == true)
        var a = "", b = ""
        xml.root.dump(into: &a)
        bin.root.dump(into: &b)
        XCTAssertEqual(a, b)
        let open = try PlistTreeBuilder.load(fixture("openstep.plist"))
        XCTAssertEqual(open.format, .openStep)
        XCTAssertEqual(open.root.find(["tags", "1"])?.value, "quick look")
        let keyed = try PlistTreeBuilder.load(fixture("keyed.plist"))
        XCTAssertTrue(keyed.isKeyedArchive)
        XCTAssertEqual(keyed.root.find(["$top", "root"])?.value, "UID 1")
        XCTAssertEqual(keyed.root.find(["$objects", "3"])?.value, "Ada")
    }

    func testMalformed() {
        XCTAssertThrowsError(try PlistTreeBuilder.load(fixture("broken.plist")))
        XCTAssertThrowsError(try PlistTreeBuilder.parse(Data("bplist00garbage".utf8)))
        XCTAssertThrowsError(try PlistTreeBuilder.parse(Data()))
    }

    func testNodeCapAndDepth() throws {
        var deep: Any = "leaf"
        for _ in 0..<200 { deep = ["k": deep] }
        let data = try PropertyListSerialization.data(fromPropertyList: deep, format: .binary, options: 0)
        let doc = try PlistTreeBuilder.parse(data)
        var depth = 0
        var node: PlistNode? = doc.root
        while let n = node, let c = n.children.first { depth += 1; node = c }
        XCTAssertLessThanOrEqual(depth, PlistTreeBuilder.maxDepth)
        let wide = (0..<60_000).map { $0 }
        let wideDoc = try PlistTreeBuilder.parse(try PropertyListSerialization.data(fromPropertyList: wide, format: .binary, options: 0))
        XCTAssertTrue(wideDoc.truncated)
    }

    func testGolden() throws {
        var out = ""
        for name in ["Info.plist", "binary.plist", "keyed.plist", "openstep.plist", "App.entitlements"] {
            let d = try PlistTreeBuilder.load(fixture(name))
            out += "## \(name) format=\(d.format.rawValue) keyed=\(d.isKeyedArchive) nodes=\(d.nodeCount)\n"
            d.root.dump(into: &out)
        }
        assertGoldenText(out, "plist.txt")
    }
}

final class LocalisationTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func testStringsFiles() throws {
        let en = try LocalisationParser.load(fixture("en.lproj/Localizable.strings"))
        XCTAssertEqual(en.languages, ["en"])
        XCTAssertEqual(en.rows.map(\.key), ["window.title", "greeting", "escapes", "unquoted_key", "empty"])
        XCTAssertEqual(en.rows[0].comment, "Title of the main window")
        XCTAssertEqual(en.rows[2].values["en"], "Tab\tQuote\" Newline\n Unicode ç")
        XCTAssertEqual(en.rows[4].states["en"], .untranslated)
        let tr = try LocalisationParser.load(fixture("tr.lproj/Localizable.strings"))
        XCTAssertEqual(tr.languages, ["tr"])
        XCTAssertEqual(tr.rows[1].values["tr"], "Merhaba, %@!")
        XCTAssertThrowsError(try LocalisationParser.parse(Data("\"a\" = \"b\"\n\"c\" = ".utf8), format: .strings))
    }

    func testStringCatalog() throws {
        let t = try LocalisationParser.load(fixture("Localizable.xcstrings"))
        XCTAssertEqual(t.sourceLanguage, "en")
        XCTAssertEqual(t.languages, ["de", "tr"])
        XCTAssertEqual(t.keyCount, 5)
        XCTAssertEqual(t.completion("tr"), 0.75, accuracy: 0.001)
        XCTAssertEqual(t.completion("de"), 0, accuracy: 0.001)
        let welcome = try XCTUnwrap(t.rows.first { $0.key == "Welcome" })
        XCTAssertEqual(welcome.states["de"], .needsReview)
        XCTAssertEqual(welcome.comment, "Greeting on the first screen")
        XCTAssertFalse(try XCTUnwrap(t.rows.first { $0.key == "Dikiz" }).translatable)
        XCTAssertEqual(try XCTUnwrap(t.rows.first { $0.key == "Old key" }).states["tr"], .stale)
    }

    /// Every text of an entry may go on over many lines.
    func testPOTextsOverManyLines() throws {
        let lines = 20_000
        let more = String(repeating: "\"0123456789\"\n", count: lines)
        let text = "msgctxt \"c\"\n\"d\"\nmsgid \"a\"\n\"b\"\nmsgid_plural \"p\"\n\"q\"\nmsgstr[0] \"\"\n\(more)msgstr[1] \"x\"\n\"y\"\n\nmsgid \"k\"\nmsgstr \"\"\n\(more)"
        let table = try LocalisationParser.parse(Data(text.utf8), format: .po)
        XCTAssertEqual(table.rows.map(\.key), ["cd · ab", "k"])
        XCTAssertEqual(table.rows[0].source, "ab / pq")
        let first = try XCTUnwrap(table.rows[0].values.values.first), second = try XCTUnwrap(table.rows[1].values.values.first)
        XCTAssertEqual(first.count, lines * 10 + "[0] ".count + " · [1] xy".count)
        XCTAssertTrue(first.hasPrefix("[0] 0123456789") && first.hasSuffix("6789 · [1] xy"))
        XCTAssertEqual(second, String(repeating: "0123456789", count: lines))
    }

    func testPOXLIFFARBStringsdict() throws {
        let po = try LocalisationParser.load(fixture("tr.po"))
        XCTAssertEqual(po.languages, ["tr"])
        XCTAssertEqual(po.rows.count, 5)
        XCTAssertEqual(po.rows[0].values["tr"], "Dosya aç")
        XCTAssertEqual(po.rows[0].comment, "Window title")
        XCTAssertEqual(po.rows[1].states["tr"], .needsReview)
        XCTAssertEqual(po.rows[2].key, "menu · Quit")
        XCTAssertEqual(po.rows[2].states["tr"], .untranslated)
        XCTAssertEqual(po.rows[4].values["tr"], "çok satırlı")
        XCTAssertFalse(po.rows.contains { $0.key == "Obsolete" })

        let xliff = try LocalisationParser.load(fixture("Localizable.xliff"))
        XCTAssertEqual(xliff.sourceLanguage, "en")
        XCTAssertEqual(xliff.languages, ["tr"])
        XCTAssertEqual(xliff.rows.count, 4)
        XCTAssertEqual(xliff.rows.first?.states["tr"], .translated)
        XCTAssertEqual(xliff.rows[1].states["tr"], .needsReview)
        XCTAssertEqual(xliff.rows[2].states["tr"], .untranslated)
        let v2 = try LocalisationParser.load(fixture("v2.xlf"))
        XCTAssertEqual(v2.languages, ["de"])
        XCTAssertEqual(v2.rows.map(\.key), ["title", "body"])
        XCTAssertEqual(v2.rows[0].values["de"], "Titel")

        let arb = try LocalisationParser.load(fixture("app_tr.arb"))
        XCTAssertEqual(arb.languages, ["tr"])
        XCTAssertEqual(arb.rows.map(\.key), ["appTitle", "empty", "itemCount"])
        XCTAssertEqual(arb.rows[0].comment, "Application title")

        let dict = try LocalisationParser.load(fixture("Localizable.stringsdict"))
        XCTAssertEqual(dict.rows.map(\.key), ["files.count", "files.count · files · one", "files.count · files · other"])
    }

    func testXLIFFDoesNotResolveEntities() throws {
        // Internal entity bombs and external entities must not expand into the output.
        let t = try? LocalisationParser.load(fixture("billion-laughs.xliff"))
        let shown = t?.describe() ?? ""
        XCTAssertFalse(shown.contains("localhost"))
        XCTAssertLessThan(shown.count, 10_000)
    }

    func testGolden() throws {
        var out = ""
        for name in ["en.lproj/Localizable.strings", "tr.lproj/Localizable.strings", "Localizable.stringsdict", "Localizable.xcstrings",
                     "tr.po", "Localizable.xliff", "v2.xlf", "app_tr.arb"] {
            out += "## \(name)\n" + (try LocalisationParser.load(fixture(name))).describe()
        }
        assertGoldenText(out, "localisation.txt")
    }
}

final class SQLiteTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func testSchemaCountsRowsAndMasking() throws {
        let reader = try SQLiteReader(url: fixture("sample.sqlite"))
        XCTAssertEqual(reader.header.pageSize, 4096)
        XCTAssertEqual(reader.header.userVersion, 7)
        XCTAssertFalse(reader.header.isWAL)
        let s = try SQLiteSummary.read(reader)
        XCTAssertEqual(s.tables.map(\.object.name), ["orders", "users", "weird \"name\"", "sqlite_sequence"])
        XCTAssertEqual(s.tables[0].rowCount, 4)
        XCTAssertEqual(s.views.map(\.name), ["big_orders"])
        XCTAssertEqual(s.indexes.map(\.name), ["idx_orders_user"])
        XCTAssertEqual(s.triggers.map(\.name), ["orders_ai"])
        let users = reader.firstRows(of: "users")
        XCTAssertNil(users.error)
        XCTAssertEqual(users.columns, ["id", "name", "email", "created", "avatar"])
        XCTAssertEqual(users.rows[1][1], .text("Gülşen"))
        XCTAssertEqual(users.rows[1][2], .null)
        if case .blob(let n, let summary) = users.rows[0][4] { XCTAssertEqual(n, 32); XCTAssertTrue(summary.hasPrefix("PNG")) } else { XCTFail("blob") }
        // A cell carrying a private-key marker is masked.
        XCTAssertTrue(users.rows[2][2].display.hasPrefix(Masking.mask))
        XCTAssertEqual(reader.firstRows(of: "weird \"name\"").rows.count, 1)
        XCTAssertEqual(reader.firstRows(of: "big_orders").rows.count, 2)
        XCTAssertNotNil(reader.firstRows(of: "no such table").error)
    }

    func testReadOnlyAndRefusesWrites() throws {
        let reader = try SQLiteReader(url: fixture("sample.sqlite"))
        XCTAssertThrowsError(try reader.query("DELETE FROM users", budget: 1, maxRows: 1))
        XCTAssertThrowsError(try reader.query("CREATE TABLE x(y)", budget: 1, maxRows: 1))
        XCTAssertEqual(reader.rowCount(of: "users"), 3)
    }

    func testProgressHandlerStopsRunawayQueries() throws {
        let reader = try SQLiteReader(url: fixture("sample.sqlite"))
        let started = Date()
        XCTAssertThrowsError(try reader.query("WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c", budget: 0.2, maxRows: 1))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0)
    }

    func testWALAndNotSQLite() throws {
        let wal = try SQLiteReader(url: fixture("wal.db"))
        XCTAssertTrue(wal.header.isWAL)
        XCTAssertEqual(try SQLiteSummary.read(wal).tables.first?.rowCount, 10)
        XCTAssertFalse(SQLiteReader.isSQLite(fixture("not-sqlite.db")))
        XCTAssertThrowsError(try SQLiteReader(url: fixture("not-sqlite.db")))
    }

    func testGolden() throws {
        var out = ""
        for name in ["sample.sqlite", "wal.db"] {
            let r = try SQLiteReader(url: fixture(name))
            out += "## \(name)\n" + (try SQLiteSummary.read(r)).describe()
            for t in try SQLiteSummary.read(r).tables {
                let rows = r.firstRows(of: t.object.name)
                out += "  \(t.object.name): " + rows.rows.map { $0.map(\.display).joined(separator: ",") }.joined(separator: " / ") + "\n"
            }
        }
        assertGoldenText(out, "sqlite.txt")
    }
}

final class JSONDocTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func testHARMasksSecrets() throws {
        let h = try HARReader.load(fixture("sample.har"))
        XCTAssertEqual(h.totalEntries, 4)
        XCTAssertEqual(h.entries.map(\.status), [200, 304, 500, 404])
        XCTAssertEqual(h.entries[0].host, "example.com")
        XCTAssertEqual(h.entries[0].startOffset, 0)
        XCTAssertEqual(h.entries[3].startOffset, 400, accuracy: 0.5)
        XCTAssertEqual(h.span, 410, accuracy: 0.5)
        XCTAssertEqual(h.entries[2].postSummary, "application/json · 27 bytes")
        let text = h.describe() + h.entries.map(DataViews.harDetail).joined()
        XCTAssertFalse(text.contains("FAKE"), "a fake secret leaked:\n\(text)")
        XCTAssertFalse(text.contains("secret body"))
        XCTAssertTrue(text.contains("lang=tr"))
        XCTAssertThrowsError(try HARReader.parse(Data("{\"nolog\":1}".utf8)))
        XCTAssertEqual(HARReader.approximateEntryCount(fixture("sample.har")), 4)
    }

    func testTerraformStateMasksSecrets() throws {
        let s = try TFStateReader.load(fixture("terraform.tfstate"))
        XCTAssertEqual(s.version, 4)
        XCTAssertEqual(s.resources.map(\.address), ["aws_instance.web", "aws_s3_bucket.assets", "data.aws_caller_identity.current",
                                                    "module.network.aws_vpc.main", "random_password.db"])
        XCTAssertEqual(s.resources[0].instances, 2)
        XCTAssertEqual(s.resources[0].provider, "hashicorp/aws")
        let byName = Dictionary(uniqueKeysWithValues: s.outputs.map { ($0.name, $0) })
        XCTAssertTrue(byName["db_password"]!.sensitive)
        for masked in ["db_password", "api_token", "conn", "generated"] {
            XCTAssertTrue(byName[masked]!.value.hasPrefix(Masking.mask), masked)
        }
        XCTAssertEqual(byName["url"]?.value, "https://example.com")
        XCTAssertEqual(byName["ports"]?.type, "list(number)")
        XCTAssertFalse(s.describe().contains("FAKE"))
        let v3 = try TFStateReader.load(fixture("v3.tfstate"))
        XCTAssertEqual(v3.resources.map(\.address), ["aws_instance.app", "module.db.aws_db_instance.main"])
        XCTAssertEqual(v3.outputs.first?.value, "10.0.0.1")
        XCTAssertThrowsError(try TFStateReader.parse(Data("[1,2]".utf8)))
        XCTAssertThrowsError(try TFStateReader.parse(Data("{\"a\":1}".utf8)))
    }

    func testGolden() throws {
        let out = "## sample.har\n" + (try HARReader.load(fixture("sample.har"))).describe()
            + "## terraform.tfstate\n" + (try TFStateReader.load(fixture("terraform.tfstate"))).describe()
            + "## v3.tfstate\n" + (try TFStateReader.load(fixture("v3.tfstate"))).describe()
        assertGoldenText(out, "har-tfstate.txt")
    }
}

final class TorrentTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    /// Hashes computed by the Python generator with its own bencoder (Fixtures/expected-hashes.txt).
    func expected() throws -> [String: [String: String]] {
        let text = try String(contentsOf: fixture("expected-hashes.txt"), encoding: .utf8)
        var out: [String: [String: String]] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            var kv: [String: String] = [:]
            for p in parts.dropFirst() { let x = p.split(separator: "="); kv[String(x[0])] = String(x[1]) }
            out[String(parts[0])] = kv
        }
        return out
    }

    func testInfoHashesMatchIndependentEncoder() throws {
        let exp = try expected()
        let single = try TorrentParser.load(fixture("single.torrent"))
        XCTAssertEqual(single.infoHashV1, exp["single.torrent"]?["btih"])
        XCTAssertEqual(single.files, [.init(path: "dikiz-sample.iso", length: 787_432, isPadding: false)])
        XCTAssertEqual(single.pieceCount, 4)
        XCTAssertTrue(single.isPrivate)
        XCTAssertEqual(single.trackers, [["udp://tracker.example.org:1337/announce"]])
        XCTAssertEqual(single.creationDate, Date(timeIntervalSince1970: 1_766_120_400))
        let multi = try TorrentParser.load(fixture("multi.torrent"))
        XCTAssertEqual(multi.infoHashV1, exp["multi.torrent"]?["btih"])
        XCTAssertEqual(multi.trackers.count, 2)
        XCTAssertEqual(multi.trackers[1].count, 2)
        XCTAssertEqual(multi.files.map(\.path), ["docs/readme.txt", ".pad/12768", "data/çay.csv"])
        XCTAssertTrue(multi.files[1].isPadding)
        XCTAssertEqual(multi.totalSize, 35_000, "padding files are not content")
        XCTAssertEqual(multi.webSeeds, ["https://mirror.example.org/files/"])
        let hybrid = try TorrentParser.load(fixture("hybrid.torrent"))
        XCTAssertEqual(hybrid.versionLabel, "v1 + v2 (hybrid)")
        XCTAssertEqual(hybrid.infoHashV1, exp["hybrid.torrent"]?["btih"])
        XCTAssertEqual(hybrid.infoHashV2, exp["hybrid.torrent"]?["btmh"])
        XCTAssertTrue(hybrid.magnet.contains("xt=urn:btmh:1220\(hybrid.infoHashV2!)"))
    }

    func testTrackerPasskeysAreMasked() throws {
        let passkey = "0123456789abcdef0123456789abcdef"
        let url = "https://t.example.org/\(passkey)/announce"
        let t = try TorrentParser.parse(Data("d8:announce\(url.utf8.count):\(url)4:infod6:lengthi5e4:name1:a12:piece lengthi16384e6:pieces20:aaaaaaaaaaaaaaaaaaaaee".utf8))
        XCTAssertEqual(t.shownTrackers, [["https://t.example.org/\(Masking.mask)/announce"]])
        XCTAssertFalse(t.describe().contains(passkey))
        XCTAssertFalse(t.magnet.contains("tr="))
    }

    func testBencodeRejectsMalformed() {
        for bad in ["", "i12", "i-e", "ie", "i99999999999999999999e", "5:abc", "l", "d3:abc", "di1e1:ae", "x", "2:", "-1:a"] {
            var d = BencodeDecoder(Data(bad.utf8))
            XCTAssertThrowsError(try d.decode(), bad)
        }
        var nested = BencodeDecoder(Data((String(repeating: "l", count: 100) + String(repeating: "e", count: 100)).utf8))
        XCTAssertThrowsError(try nested.decode())
        XCTAssertThrowsError(try TorrentParser.parse(Data("d3:fooi1ee".utf8)))
    }

    func testGolden() throws {
        var out = ""
        for name in ["single.torrent", "multi.torrent", "hybrid.torrent"] {
            out += "## \(name)\n" + (try TorrentParser.load(fixture(name))).describe()
        }
        assertGoldenText(out, "torrent.txt")
    }
}

final class ProfileVPNTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func testUnsignedProfileMasksSecrets() throws {
        let p = try ConfigProfileReader.load(fixture("wifi.mobileconfig"))
        XCTAssertFalse(p.signed)
        XCTAssertEqual(p.displayName, "Synthetic Office Wi-Fi")
        XCTAssertEqual(p.payloads.map(\.friendlyType), ["Wi-Fi", "VPN", "Root certificate", "Certificate (PKCS#12)", "Removal password"])
        XCTAssertEqual(p.payloads[0].detail, "SSID ExampleNet · WPA2")
        XCTAssertEqual(p.payloads[1].detail, "IKEv2 · vpn.example.org")
        XCTAssertEqual(p.payloads[2].detail, "Dikiz Test Signer")
        XCTAssertTrue(p.hasRemovalPassword)
        let text = p.describe() + (p.tree.xmlSource ?? "")
        XCTAssertFalse(text.contains("FAKE"), "a fake secret leaked")
        XCTAssertFalse(text.contains(Data("FAKE-PKCS12".utf8).map { String(format: "%02x", $0) }.joined(separator: " ")))
    }

    func testSignedProfileIsUnwrapped() throws {
        let p = try ConfigProfileReader.load(fixture("signed.mobileconfig"))
        XCTAssertTrue(p.signed)
        XCTAssertEqual(p.signers, ["Dikiz Test Signer"])
        XCTAssertEqual(p.signatureStatus, "signature valid (certificate trust not checked)")
        XCTAssertEqual(p.displayName, "Signed Synthetic Profile")
        XCTAssertEqual(p.payloads.count, 2)
        XCTAssertFalse(p.describe().contains("FAKE"))
        XCTAssertThrowsError(try ConfigProfileReader.load(fixture("garbage.mobileconfig")))
    }

    func testOpenVPNAndWireGuardMasking() throws {
        let o = try VPNConfigParser.load(fixture("client.ovpn"))
        XCTAssertEqual(o.kind, .openVPN)
        XCTAssertEqual(o.summary.first?.1, "vpn.example.org 1194, vpn2.example.org 443 tcp")
        XCTAssertEqual(o.blocks.map(\.tag), ["ca", "cert", "key", "tls-auth"])
        XCTAssertEqual(o.blocks.map(\.masked), [false, false, true, true])
        XCTAssertEqual(o.blocks[0].summary, "Dikiz Test Signer")
        XCTAssertFalse(o.maskedText.contains("FAKE"))
        XCTAssertFalse(o.maskedText.contains("PRIVATE KEY"))
        XCTAssertTrue(o.maskedText.contains("auth SHA256"))
        XCTAssertFalse(SecretGuard.containsSecret(o.maskedText))
        let text = try String(contentsOf: fixture("wireguard-sample.conf"), encoding: .utf8)
        let wg = VPNConfigParser.parse(text)
        XCTAssertEqual(wg.kind, .wireGuard)
        XCTAssertFalse(wg.maskedText.contains("FAKE"))
        XCTAssertTrue(wg.maskedText.contains("PUBLICx"))
        XCTAssertTrue(wg.summary.contains { $0.0 == "Endpoint" && $0.1 == "vpn.example.org:51820" })
        // Commented-out, setenv, URL and misplaced secrets.
        let odd = VPNConfigParser.parse("""
        client
        # password: FAKE1
        ;auth-token FAKE2
        setenv API_TOKEN FAKE3
        setenv FRIENDLY_NAME Office
        http-proxy http://ada:FAKE4@proxy.example.org:8080
        <key>FAKE5</key>
        <auth-gen-token-secret>
        FAKE6
        </auth-gen-token-secret>
        <connection>
        remote vpn.example.org 443
        password FAKE7
        </connection>
        verb 3
        """)
        XCTAssertEqual(odd.kind, .openVPN)
        XCTAssertFalse(odd.maskedText.contains("FAKE"), odd.maskedText)
        XCTAssertTrue(odd.maskedText.contains("setenv FRIENDLY_NAME Office"))
        XCTAssertTrue(odd.maskedText.contains("remote vpn.example.org 443"))
        XCTAssertTrue(odd.maskedText.hasSuffix("verb 3"))
        let wgOdd = VPNConfigParser.parse("[Interface]\n#PrivateKey = FAKE1\nPrivateKey=FAKE2\n[Peer]\n# PresharedKey = FAKE3\nPublicKey = PUBLICx\n")
        XCTAssertFalse(wgOdd.maskedText.contains("FAKE"), wgOdd.maskedText)
        XCTAssertFalse(VPNConfigParser.parse("[Peer]\nPresharedKey = FAKE1\n").maskedText.contains("FAKE"))
        // Unterminated secret block is masked too.
        let cut = VPNConfigParser.parse("client\n<key>\n-----BEGIN PRIVATE KEY-----\nFAKE\n")
        XCTAssertFalse(cut.maskedText.contains("FAKE"))
    }

    func testGolden() throws {
        let out = "## wifi.mobileconfig\n" + (try ConfigProfileReader.load(fixture("wifi.mobileconfig"))).describe()
            + "## signed.mobileconfig\n" + (try ConfigProfileReader.load(fixture("signed.mobileconfig"))).describe()
            + "## client.ovpn\n" + (try VPNConfigParser.load(fixture("client.ovpn"))).describe()
            + "\n## wireguard-sample.conf\n" + VPNConfigParser.parse(try String(contentsOf: fixture("wireguard-sample.conf"), encoding: .utf8)).describe()
        assertGoldenText(out, "profiles-vpn.txt")
    }
}

final class MaskingAndL10nTests: XCTestCase {
    func testSecretNames() {
        for s in ["password", "Password", "PreSharedKey", "SharedSecret", "api_key", "x-api-key", "access_token", "Authorization", "Cookie",
                  "client_secret", "RemovalPassword", "AuthPassword", "db_pwd", "psk", "secret_key", "AWS_SECRET_ACCESS_KEY"] {
            XCTAssertTrue(Masking.isSecretName(s), s)
        }
        for s in ["PayloadIdentifier", "PayloadType", "name", "host", "key", "PublicKey", "author", "monkey", "id", "SSID_STR", "url", "Content-Type"] {
            XCTAssertFalse(Masking.isSecretName(s), s)
        }
    }

    func testSecretValues() {
        for s in ["AKIAABCDEFGHIJKLMNOP", "ghp_abcdefghijklmnopqrstuvwxyz0123456789", "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.abc123def456",
                  "Zx9Qp2Lm8Rt4Vw6Yb1Nc3Kd5Fg7Hj0Sa", "-----BEGIN RSA PRIVATE KEY-----\nabc"] {
            XCTAssertTrue(Masking.looksSecretValue(s), s)
        }
        for s in ["https://example.com/path", "a4cf80e7a73f129591bb22c787dc7fce590dce81", "00000000-1111-2222-3333-444444444444",
                  "Hello world, this is a sentence.", "i-0123456789abcdef0", "short"] {
            XCTAssertFalse(Masking.looksSecretValue(s), s)
        }
        let m = Masking.mask
        XCTAssertEqual(Masking.maskURL("https://x.test/a?lang=tr&token=abc#frag"), "https://x.test/a?lang=tr&token=\(m)#frag")
        XCTAssertEqual(Masking.maskURL("https://ada:hunter2@x.test:8443/a/b"), "https://\(m)@x.test:8443/a/b")
        XCTAssertEqual(Masking.maskURL("https://x.test/cb#access_token=abc&state=1"), "https://x.test/cb#access_token=\(m)&state=1")
        XCTAssertEqual(Masking.maskURL("https://x.test/static/a4cf80e7a73f129591bb22c787dc7fce590dce81.js"), "https://x.test/static/a4cf80e7a73f129591bb22c787dc7fce590dce81.js")
        XCTAssertEqual(Masking.maskURL("https://t.test/a4cf80e7a73f129591bb22c787dc7fce/announce", passkeys: true), "https://t.test/\(m)/announce")
        XCTAssertEqual(Masking.maskURL("https://t.test/announce?passkey=abc"), "https://t.test/announce?passkey=\(m)")
        XCTAssertEqual(Masking.maskURL("/relative?x=1"), "/relative?x=1")
        XCTAssertEqual(Masking.maskURL(""), "")
        XCTAssertTrue(SecretGuard.containsSecret(String(repeating: "x", count: 40_000) + "-----BEGIN PRIVATE KEY-----"))
        XCTAssertFalse(SecretGuard.containsSecret(String(repeating: "x", count: 40_000)))
    }

    func testTurkishTableIsComplete() {
        let english = DataL10n.table.table("en"), turkish = DataL10n.table.table("tr")
        XCTAssertGreaterThan(english.count, 150)
        for (key, en) in english {
            let count = { (s: String) in s.components(separatedBy: "%").count - 1 }
            let tr = turkish[key] ?? ""
            XCTAssertEqual(count(en), count(tr), "specifier count differs: \(en) -> \(tr)")
            XCTAssertFalse(tr.isEmpty, en)
        }
        XCTAssertEqual(DataL10n.fill("%2$@ / %1$@ %@", ["a", "b"]), "b / a a")
        XCTAssertEqual(DataL10n.fill("%@%%", ["5"]), "5%")
        DataL10n.languageOverride = "tr"
        XCTAssertEqual(LF("Showing the first %@ of %@ rows.", "10", "20"), "20 satırın ilk 10 satırı gösteriliyor.")
        XCTAssertEqual(DataFormat.count(1_234_567), "1.234.567")
        XCTAssertEqual(DataFormat.percent(0.5), "%50")
        DataL10n.languageOverride = "en"
        XCTAssertEqual(DataFormat.count(1_234_567), "1,234,567")
        XCTAssertEqual(DataFormat.bytes(1_234_567), "1.2 MB")
        XCTAssertEqual(DataFormat.bytes(999), "999 bytes")
        XCTAssertEqual(DataFormat.bytes(1), "1 byte")
        XCTAssertEqual(LF("%@ rows", "1"), "1 row")
    }

    func testDetection() {
        XCTAssertEqual(DataKind.detect(url: fixture("people.csv")), .delimited)
        XCTAssertEqual(DataKind.detect(url: fixture("wal.db")), .sqlite)
        XCTAssertEqual(DataKind.detect(url: fixture("v2.xlf")), .localisation(.xliff))
        XCTAssertEqual(DataKind.detect(url: fixture("client.ovpn")), .vpn)
        let noExt = try? tempFile("database", try Data(contentsOf: fixture("sample.sqlite")))
        XCTAssertEqual(noExt.flatMap { DataKind.detect(url: $0) }, .sqlite)
        let torrent = try? tempFile("download", try Data(contentsOf: fixture("single.torrent")))
        XCTAssertEqual(torrent.flatMap { DataKind.detect(url: $0) }, .torrent)
    }
}
