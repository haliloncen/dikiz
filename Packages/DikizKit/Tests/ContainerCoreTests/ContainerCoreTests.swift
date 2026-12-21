import XCTest
@testable import ContainerCore

/// The ZipArchive API other modules build on (`entries`, `entry(named:)`, `data(for:maxBytes:)`).
final class ZipArchiveTests: XCTestCase {
    func testListsAndExtractsStoredAndDeflated() throws {
        let zip = try ZipArchive(url: fixture("sample.zip"))
        XCTAssertEqual(zip.entries.map(\.name).sorted(), ["a.txt", "dir/b.txt"])
        let a = try XCTUnwrap(zip.entry(named: "a.txt"))
        XCTAssertEqual(a.method, 0)
        XCTAssertEqual(String(decoding: try zip.data(for: a), as: UTF8.self), "hello stored\n")
        let b = try XCTUnwrap(zip.entry(named: "dir/b.txt"))
        XCTAssertEqual(b.method, 8)
        XCTAssertTrue(String(decoding: try zip.data(for: b), as: UTF8.self).hasPrefix("deflate me deflate me"))
        XCTAssertThrowsError(try zip.data(for: b, maxBytes: 10))
    }

    func testTruncatedAndGarbageInputThrowInsteadOfCrashing() throws {
        let full = try Data(contentsOf: fixture("sample.zip"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zipfuzz-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var rng = SystemRandomNumberGenerator()
        for i in 0..<200 {
            var d = full
            if i % 2 == 0 { d = d.prefix(Int.random(in: 0..<d.count, using: &rng)) }
            else { for _ in 0..<8 { d[Int.random(in: 0..<d.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) } }
            let url = dir.appendingPathComponent("\(i).zip")
            try d.write(to: url)
            if let z = try? ZipArchive(url: url) { for e in z.entries.prefix(4) { _ = try? z.data(for: e, maxBytes: 1 << 20) } }
        }
    }
}
