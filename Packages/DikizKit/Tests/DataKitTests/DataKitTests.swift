import AppKit
import Core
import RenderKit
import SQLite3
import XCTest
@testable import DataKit

/// Every previewable fixture of DataKit.
let previewFixtures = [
    "people.csv", "turkish-semicolon.csv", "sample.tsv", "pipes.psv", "noheader.tab", "ragged.csv", "bom-utf8.csv",
    "Info.plist", "binary.plist", "keyed.plist", "openstep.plist", "App.entitlements", "broken.plist",
    "en.lproj/Localizable.strings", "tr.lproj/Localizable.strings", "Localizable.stringsdict", "Localizable.xcstrings",
    "tr.po", "Localizable.xliff", "v2.xlf", "app_tr.arb", "billion-laughs.xliff",
    "sample.sqlite", "wal.db", "not-sqlite.db", "sample.har", "terraform.tfstate", "v3.tfstate",
    "single.torrent", "multi.torrent", "hybrid.torrent",
    "wifi.mobileconfig", "signed.mobileconfig", "garbage.mobileconfig", "client.ovpn",
    "leaky.mobileconfig", "signed-ber-sha1.mobileconfig", "signed-ber-sha256.mobileconfig", "signed-der-sha1.mobileconfig",
    "minimal.ovpn", "comments-only.ovpn", "crlf.strings", "suggestions.xliff", "v2only.torrent",
]

let thumbnailFixtures = [
    "people.csv", "turkish-semicolon.csv", "sample.tsv", "Localizable.xcstrings", "tr.po", "Localizable.xliff",
    "sample.sqlite", "sample.har", "terraform.tfstate",
]

/// Deterministic generator, so a failing mutation can be reproduced.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func previewInput(_ url: URL) -> PreviewInput {
    PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: "data", settings: SharedSettings())
}

func thumbnailInput(_ url: URL) -> ThumbnailInput {
    ThumbnailInput(url: url, maximumSize: CGSize(width: 512, height: 512), scale: 1, contentType: nil)
}

/// All text a view hierarchy can show (labels, text views, table and outline cells).
@MainActor
func visibleText(_ view: NSView) -> String {
    var out = ""
    if let field = view as? NSTextField { out += field.stringValue + "\n" }
    if let text = view as? NSTextView { out += text.string + "\n" }
    if let outline = view as? NSOutlineView {
        outline.expandItem(nil, expandChildren: true)
        for row in 0..<outline.numberOfRows {
            for column in outline.tableColumns {
                let value = outline.dataSource?.outlineView?(outline, objectValueFor: column, byItem: outline.item(atRow: row))
                out += "\(value ?? "")\t"
            }
            out += "\n"
        }
    } else if let table = view as? NSTableView {
        for row in 0..<table.numberOfRows {
            for column in table.tableColumns {
                out += "\(table.dataSource?.tableView?(table, objectValueFor: column, row: row) ?? "")\t"
            }
            out += "\n"
        }
    }
    for sub in view.subviews { out += visibleText(sub) }
    return out
}

final class PreviewRenderTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    @MainActor
    func testEveryFixtureRendersWithoutLeakingSecrets() async throws {
        for name in previewFixtures {
            let view = try await DataPreview.makeView(for: previewInput(fixture(name)))
            XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 800, height: 600)), name)
            let text = visibleText(view)
            XCTAssertFalse(text.isEmpty, "\(name) shows no text")
            XCTAssertFalse(text.contains("FAKE"), "\(name) leaks a fake secret")
            XCTAssertFalse(text.contains("PRIVATE KEY-----"), "\(name) leaks a key marker")
        }
    }

    @MainActor
    func testTurkishAndDarkRender() async throws {
        DataL10n.languageOverride = "tr"
        let view = try await DataPreview.makeView(for: previewInput(fixture("people.csv")))
        XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 800, height: 600), appearance: NSAppearance(named: .darkAqua)))
        XCTAssertTrue(visibleText(view).contains("satır"))
    }

    @MainActor
    func testSecretAndUnusableFilesGetCards() async throws {
        let pem = try tempFile("keys.csv", Data("name,key\nmine,-----BEGIN RSA PRIVATE KEY-----MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n".utf8))
        let secret = visibleText(try await DataPreview.makeView(for: previewInput(pem)))
        XCTAssertTrue(secret.contains("Content is not shown."), secret)
        XCTAssertFalse(secret.contains("FAKE"))
        XCTAssertNil(try DataThumbnails.drawing(for: thumbnailInput(pem)), "no thumbnail for a file with a key")

        let notDB = visibleText(try await DataPreview.makeView(for: previewInput(fixture("not-sqlite.db"))))
        XCTAssertTrue(notDB.contains("Not an SQLite database"), notDB)

        for (name, data) in [("empty.csv", Data()), ("empty.plist", Data()), ("empty.torrent", Data()), ("blob.bin", Data([0, 1, 2, 3]))] {
            let view = try await DataPreview.makeView(for: previewInput(try tempFile(name, data)))
            XCTAssertNotNil(Offscreen.png(of: view), name)
        }
    }

    /// Every page has the kit's header: title and facts on one line, banners in the warning or info hue.
    /// Tree and XML switch on a segment rail.
    @MainActor
    func testHeaderBannersAndRail() async throws {
        let csvView = try await DataPreview.makeView(for: previewInput(fixture("ragged.csv")))
        let csv = try XCTUnwrap(csvView as? DataPage)
        XCTAssertEqual(csv.header.title, "ragged.csv")
        XCTAssertTrue(csv.header.facts.contains("columns"), csv.header.facts)
        XCTAssertTrue(csv.header.banners.contains { $0.tone == .warning }, "\(csv.header.banners)")
        XCTAssertNotNil(Offscreen.png(of: csv, size: CGSize(width: 800, height: 400)))
        XCTAssertEqual(csv.body.frame.maxY, csv.header.frame.minY, accuracy: 0.5, "the body starts under the header")
        XCTAssertGreaterThan(csv.header.frame.height, DikizStyle.Size.headerHeight, "the banner is part of the header")

        let plistView = try await DataPreview.makeView(for: previewInput(fixture("Info.plist")))
        let plist = try XCTUnwrap(plistView as? DataPage)
        let tabs = try XCTUnwrap(plist.body as? TabbedView)
        XCTAssertEqual(tabs.rail.titles, ["Tree", "XML"])
        XCTAssertEqual(tabs.rail.accessibilityLabel(), "Views")
        XCTAssertNotNil(Offscreen.png(of: plist, size: CGSize(width: 800, height: 400)))
        XCTAssertEqual(tabs.rail.frame.height, SegmentRail.height)
        tabs.rail.choose(1)
        XCTAssertEqual(tabs.shown, 1)
        XCTAssertTrue(visibleText(plist).contains("<plist"), "the XML page is on show")
    }

    @MainActor
    func testCardsSayWhatHappened() async throws {
        let notDBView = try await DataPreview.makeView(for: previewInput(fixture("not-sqlite.db")))
        let notDB = try XCTUnwrap(notDBView as? CardView)
        XCTAssertEqual(notDB.kind, .unsupported)
        let pem = try tempFile("keys2.csv", Data("name,key\nmine,-----BEGIN RSA PRIVATE KEY-----MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n".utf8))
        let secret = try await DataPreview.makeView(for: previewInput(pem))
        XCTAssertEqual((secret as? CardView)?.kind, .withheld)
    }

    @MainActor
    func testGoldenImages() async throws {
        for name in ["people.csv", "Info.plist", "Localizable.xcstrings", "sample.sqlite", "sample.har", "terraform.tfstate",
                     "multi.torrent", "wifi.mobileconfig", "client.ovpn"] {
            let view = try await DataPreview.makeView(for: previewInput(fixture(name)))
            let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 800, height: 560)), name)
            if let problem = Golden.checkImage(png, golden: goldenURL("preview-\(name).png")) { XCTFail("\(name): \(problem)") }
        }
    }
}

final class ThumbnailTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    func testGoldenThumbnails() throws {
        for name in thumbnailFixtures {
            let drawing = try XCTUnwrap(try DataThumbnails.drawing(for: thumbnailInput(fixture(name))), name)
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: drawing), name)
            if let problem = Golden.checkImage(png, golden: goldenURL("thumb-\(name).png")) { XCTFail("\(name): \(problem)") }
        }
    }

    func testDeclinedTypes() throws {
        for name in ["Info.plist", "single.torrent", "wifi.mobileconfig", "client.ovpn", "not-sqlite.db"] {
            XCTAssertNil(try DataThumbnails.drawing(for: thumbnailInput(fixture(name))), name)
        }
    }

    func testSmallSizes() throws {
        for side in [16.0, 32, 64, 1024] {
            for name in thumbnailFixtures {
                let input = ThumbnailInput(url: fixture(name), maximumSize: CGSize(width: side, height: side), scale: 2, contentType: nil)
                if let d = try DataThumbnails.drawing(for: input) { XCTAssertNotNil(ThumbnailCanvas.png(of: d, scale: 2), "\(name) \(side)") }
            }
        }
    }
}

final class FuzzTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    /// 200 truncations / byte flips per fixture; no crash, and each file stays under 1 s from bytes to
    /// view. Goes through `makeView` and a concurrency-pool thread, as the extensions do: their small
    /// stacks crash where the main thread does not.
    @MainActor
    func testMutatedFixturesNeverCrashOrHang() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("datafuzz-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var slowest = (0.0, "")
        for (n, name) in previewFixtures.enumerated() {
            let full = try Data(contentsOf: fixture(name))
            var rng = SeededRNG(state: UInt64(n) &* 1_000_003 &+ 42)
            let url = dir.appendingPathComponent("f\(n).\((name as NSString).pathExtension)")
            for i in 0..<200 {
                var d = full
                switch i % 5 {
                case 0: d = Data(d.prefix(Int.random(in: 0..<d.count, using: &rng)))
                case 1: for _ in 0..<8 { d[Int.random(in: 0..<d.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) }
                case 2: // duplicate a slice
                    let a = Int.random(in: 0..<d.count, using: &rng), b = min(d.count, a + Int.random(in: 1...256, using: &rng))
                    d.insert(contentsOf: Data(d[a..<b]), at: Int.random(in: 0...d.count, using: &rng))
                case 3: // digits become 9: lengths and counts overflow
                    for k in d.indices where (48...57).contains(d[k]) && Bool.random(using: &rng) { d[k] = 57 }
                default: d = Self.hugeNumber(in: d, using: &rng)
                }
                try d.write(to: url)
                let started = Date()
                let view = try await DataPreview.makeView(for: previewInput(url))
                if url.pathExtension == "sqlite" || url.pathExtension == "db", let reader = try? SQLiteReader(url: url),
                   let summary = try? SQLiteSummary.read(reader) {
                    for t in summary.tables { _ = reader.firstRows(of: t.object.name) }
                }
                _ = await Task.detached { (try? DataThumbnails.drawing(for: thumbnailInput(url))).flatMap { $0 }.flatMap { ThumbnailCanvas.png(of: $0) } }.value
                let elapsed = Date().timeIntervalSince(started)
                if elapsed > slowest.0 { slowest = (elapsed, "\(name) #\(i)") }
                XCTAssertLessThan(elapsed, 1.0, "\(name) mutation \(i)")
                if i % 20 == 0 { XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 500, height: 400))) }
            }
        }
        print("PERF fuzz slowest \(String(format: "%.0f", slowest.0 * 1000)) ms (\(slowest.1))")
    }

    /// Replaces one whole run of digits with a number at the edge of Int64.
    static func hugeNumber(in data: Data, using rng: inout SeededRNG) -> Data {
        var runs: [Range<Int>] = []
        var start: Int?
        for i in 0...data.count {
            let digit = i < data.count && (48...57).contains(data[data.startIndex + i])
            if digit, start == nil { start = i }
            if !digit, let s = start { runs.append(s..<i); start = nil }
        }
        guard let run = runs.randomElement(using: &rng) else { return data }
        let number = ["9223372036854775807", "9223372036854775808", "18446744073709551615", "-9223372036854775808", "1e30", "0"].randomElement(using: &rng)!
        var out = data
        out.replaceSubrange(run, with: Data(number.utf8))
        return out
    }
}

final class PerformanceTests: XCTestCase {
    override func setUp() { DataL10n.languageOverride = "en" }

    static func median(_ runs: Int = 7, _ body: () throws -> Void) rethrows -> Double {
        try body() // warm up
        var times: [Double] = []
        for _ in 0..<runs {
            let t = DispatchTime.now().uptimeNanoseconds
            try body()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
        }
        return times.sorted()[runs / 2]
    }

    @MainActor
    static func previewMedian(_ url: URL, runs: Int = 7) async throws -> Double {
        _ = try await DataPreview.makeView(for: previewInput(url))
        var times: [Double] = []
        for _ in 0..<runs {
            let t = DispatchTime.now().uptimeNanoseconds
            _ = try await DataPreview.makeView(for: previewInput(url))
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
        }
        return times.sorted()[runs / 2]
    }

    func report(_ what: String, _ ms: Double, budget: Double) {
        print("PERF \(what): median \(String(format: "%.1f", ms)) ms (budget \(Int(budget)) ms)")
        XCTAssertLessThanOrEqual(ms, budget, what)
    }

    static func csv(bytes: Int) -> Data {
        var s = "id,name,city,joined,score,active,note\n"
        s.reserveCapacity(bytes + 200)
        var i = 0
        while s.utf8.count < bytes {
            s += "\(i),Person \(i),İstanbul,2026-01-\(10 + i % 18),\(Double(i % 1000) / 7),true,\"note, with comma \(i)\"\n"
            i += 1
        }
        return Data(s.utf8)
    }

    /// Plan section 6: text thumbnail <= 50 ms.
    func testThumbnailBudgets() throws {
        let csv = try tempFile("t.csv", Self.csv(bytes: 1_000_000))
        for (what, url) in [("thumbnail CSV 1 MB", csv), ("thumbnail xcstrings", fixture("Localizable.xcstrings")),
                            ("thumbnail SQLite", fixture("sample.sqlite")), ("thumbnail HAR", fixture("sample.har"))] {
            let ms = try Self.median { _ = try DataThumbnails.drawing(for: thumbnailInput(url)).flatMap { ThumbnailCanvas.png(of: $0) } }
            report(what, ms, budget: 50)
        }
    }

    /// Plan section 6: 1 MB text preview, first content <= 150 ms.
    @MainActor
    func testPreviewBudgets() async throws {
        report("preview CSV 1 MB", try await Self.previewMedian(try tempFile("p.csv", Self.csv(bytes: 1_000_000))), budget: 150)
        report("preview CSV 50 MB", try await Self.previewMedian(try tempFile("big.csv", Self.csv(bytes: 50_000_000)), runs: 5), budget: 1000)

        var entries: [String: Any] = [:]
        for i in 0..<4000 {
            entries["key.\(i)"] = ["comment": "Comment \(i)", "localizations": ["tr": ["stringUnit": ["state": "translated", "value": "Değer \(i)"]]]]
        }
        let catalog = try JSONSerialization.data(withJSONObject: ["sourceLanguage": "en", "version": "1.0", "strings": entries])
        report("preview xcstrings \(catalog.count / 1000) KB", try await Self.previewMedian(try tempFile("c.xcstrings", catalog)), budget: 150)

        let har = Self.har(requests: 2000, bodyBytes: 0)
        report("preview HAR 2,000 requests, \(har.count / 1_000_000) MB", try await Self.previewMedian(try tempFile("h.har", har)), budget: 1000)
    }

    /// Requests as browsers export them: 40 headers each, tokens and cookies among them.
    static func har(requests: Int, bodyBytes: Int) -> Data {
        let headers = (0..<40).map { #"{"name":"X-Header-\#($0)","value":"value \#($0) of a header, about as long as they usually are; q=0.\#($0)"}"# }
        let token = "Zx9Qp2Lm8Rt4Vw6Yb1Nc3Kd5Fg7Hj0Sa"
        let body = String(repeating: "a", count: bodyBytes)
        var s = #"{"log":{"version":"1.2","creator":{"name":"x","version":"1"},"entries":["#
        s.reserveCapacity(requests * (4000 + bodyBytes))
        for i in 0..<requests {
            if i > 0 { s += "," }
            s += #"{"startedDateTime":"2026-12-19T05:00:\#(10 + i % 50).000Z","time":12.5,"request":{"method":"GET","url":"https://host\#(i % 9).example.com/item/\#(i)?page=\#(i)&token=\#(token)","cookies":[{"name":"sid","value":"\#(token)"}],"queryString":[{"name":"page","value":"\#(i)"}],"headers":["#
            s += headers.prefix(20).joined(separator: ",")
            s += #"]},"response":{"status":200,"statusText":"OK","headers":["#
            s += headers.suffix(20).joined(separator: ",")
            s += #"],"content":{"size":1000,"mimeType":"text/html","text":"\#(body)"}}}"#
        }
        return Data((s + "]}}").utf8)
    }

    /// The largest HAR the thumbnail parses (16 MB, 40 headers per request) within `Limits.thumbnailBudget`,
    /// and one near the preview limit within `Limits.previewFirstContentBudget`.
    @MainActor
    func testLargeHARBudgets() async throws {
        let har = Self.har(requests: 3900, bodyBytes: 0)
        XCTAssertGreaterThan(har.count, 14_000_000)
        XCTAssertLessThanOrEqual(Int64(har.count), DataThumbnails.jsonMaxBytes)
        let url = try tempFile("t.har", har)
        let ms = try Self.median(5) { _ = try XCTUnwrap(try DataThumbnails.drawing(for: thumbnailInput(url)).flatMap { ThumbnailCanvas.png(of: $0) }) }
        report("thumbnail HAR \(har.count / 1_000_000) MB, 3,900 requests", ms, budget: Limits.thumbnailBudget * 1000)
        let big = Self.har(requests: 5000, bodyBytes: 5700)
        XCTAssertGreaterThan(big.count, 44_000_000)
        XCTAssertLessThanOrEqual(Int64(big.count), HARReader.maxBytes)
        report("preview HAR \(big.count / 1_000_000) MB, 5,000 requests", try await Self.previewMedian(try tempFile("b.har", big), runs: 5),
               budget: Limits.previewFirstContentBudget * 1000)
    }

    @MainActor
    func testSQLiteBudget() async throws {
        let url = try tempFile("big.sqlite", Data())
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE events(id INTEGER PRIMARY KEY, name TEXT, at TEXT, value REAL);
        WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 200000)
        INSERT INTO events SELECT x, 'event ' || x, '2026-01-01', x * 1.5 FROM c;
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        report("preview SQLite 200,000 rows", try await Self.previewMedian(url), budget: 1000)
    }
}
