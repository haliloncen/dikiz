import XCTest
@testable import PackageKit

final class LocalisationTests: XCTestCase {
    /// Every L("…") key used in the module has a Turkish translation, and none is stale.
    func testTurkishTableIsComplete() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/PackageKit").standardizedFileURL
        let regex = try NSRegularExpression(pattern: #"\bL\("([^"\\]+)"\)"#)
        var keys = Set<String>()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        for f in files {
            let s = try String(contentsOf: f, encoding: .utf8)
            for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)) { keys.insert(String(s[Range(m.range(at: 1), in: s)!])) }
        }
        XCTAssertGreaterThan(keys.count, 100)
        let turkish = Loc.table.table("tr")
        XCTAssertEqual(keys.filter { turkish[$0] == nil && turkish["\($0)##other"] == nil }.sorted(), [])
        XCTAssertEqual(Set(Loc.table.table("en").keys), Set(turkish.keys), "en.strings and tr.strings list the same keys")
    }

    func testCounts() {
        Loc.forcedLanguage = "en"
        XCTAssertEqual([0, 1, 3].map { Loc.n($0, "%d files") }, ["0 files", "1 file", "3 files"])
        Loc.forcedLanguage = "tr"
        defer { Loc.forcedLanguage = nil }
        XCTAssertEqual(Loc.n(3, "%d files"), "3 dosya")
        for noun in ["files", "members", "packages", "targets", "Swift packages", "projects"] {
            XCTAssertNotNil(Loc.table.table("tr")["%d \(noun)##other"], noun)
        }
    }

    func testTurkishReport() throws {
        Loc.forcedLanguage = "tr"
        defer { Loc.forcedLanguage = nil }
        let text = try PackageInspector.inspect(url: fixture("apk/demo.apk")).report.plainText
        XCTAssertTrue(text.contains("== Özet =="), text)
        XCTAssertFalse(text.contains("== Summary =="))
    }
}
