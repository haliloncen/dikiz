import XCTest
@testable import ContainerCore

final class L10nTests: XCTestCase {
    override func tearDown() { L10n.languageOverride = nil; L10n.timeZoneOverride = nil }

    /// Every literal passed to L10n.t / L10n.f / L10n.n in the sources has a Turkish entry (Resources/l10n/tr.strings).
    func testEveryLiteralHasATurkishTranslation() throws {
        let dir = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
            .appendingPathComponent("../../Sources/ContainerCore").standardizedFileURL
        let sources = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "L10n.swift" }
        XCTAssertGreaterThan(sources.count, 5)
        let re = try NSRegularExpression(pattern: #"L10n\.(?:t|f|n)\(([^\n]*)"#)
        let turkish = L10n.table.table("tr")
        func has(_ key: String) -> Bool { turkish[key] != nil || turkish[key + "##other"] != nil }
        let lit = try NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
        var missing = Set<String>()
        var found = 0
        for url in sources {
            let s = try String(contentsOf: url, encoding: .utf8)
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                var tail = String(s[Range(m.range(at: 1), in: s)!])
                // n(count, "key"): the key is the second argument.
                if s[Range(m.range, in: s)!].hasPrefix("L10n.n("), let comma = tail.firstIndex(of: ",") { tail = String(tail[tail.index(after: comma)...]).trimmingCharacters(in: .whitespaces) }
                if tail.hasPrefix("ext ==") { continue }        // the compared extension, not a key
                // Only literals directly in this call's first argument (the key of n()).
                guard let first = lit.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
                      tail.prefix(first.range.location).allSatisfy({ $0 != ")" && $0 != "(" }) else { continue }
                let key = String(tail[Range(first.range(at: 1), in: tail)!])
                if key.contains("\\(") { continue }
                found += 1
                if !has(key) { missing.insert(key) }
            }
        }
        XCTAssertGreaterThan(found, 60)
        XCTAssertEqual(missing.sorted(), [])
    }

    func testTurkishFormatting() {
        L10n.languageOverride = "tr-TR"
        XCTAssertEqual(L10n.bytes(1_560), "1,6 KB")
        XCTAssertEqual(L10n.saved(size: 100, packed: 36), "%64")
        XCTAssertEqual(L10n.n(1, "%d files"), "1 dosya")
        XCTAssertEqual(L10n.n(3, "%d files"), "3 dosya")
        L10n.languageOverride = "en-GB"
        XCTAssertEqual(L10n.bytes(1_560), "1.6 KB")
        XCTAssertEqual(L10n.bytes(999_999), "1 MB")
        XCTAssertEqual(L10n.ratio(6.78), "6.8:1")
        XCTAssertEqual(L10n.n(1, "%d files"), "1 file")
        XCTAssertEqual(L10n.n(2, "%d files"), "2 files")
        XCTAssertNil(L10n.saved(size: 10, packed: 12))
    }
}
