import Core
import XCTest
@testable import ContainerCore

/// Damaged input must end in an error or a partial listing: no crash, no hang, no huge allocation.
final class RobustnessTests: LaneTestCase {
    static let mutationsPerFixture = 200
    static let caseLimit: TimeInterval = 1.0        // contract: one case under a second

    private func exercise(_ data: Data, _ name: String) {
        guard let doc = try? ArchiveInspector.open(data: data, name: name, depth: 0) else { return }
        for i in doc.listing.items.prefix(4) { _ = doc.content(for: i) }
        if ComicBook.extensions.contains((name as NSString).pathExtension) {
            for p in ComicBook.pages(of: doc).prefix(2) { _ = ComicBook.pageImage(doc, p, maxPixels: 256) }
        }
    }

    private func mutate(_ full: Data, _ i: Int, _ rng: inout SeededRNG) -> Data {
        var d = full
        switch i % 4 {
        case 0: return Data(d.prefix(Int.random(in: 0..<d.count, using: &rng)))
        case 1: for _ in 0..<8 { d[Int.random(in: 0..<d.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) }
        case 2:     // length fields blown up
            let p = Int.random(in: 0..<max(1, d.count - 4), using: &rng)
            for k in 0..<min(4, d.count - p) { d[p + k] = 0xFF }
        default:    // a block removed or repeated
            let a = Int.random(in: 0..<d.count, using: &rng), n = Int.random(in: 1...64, using: &rng)
            let cut = d[a..<min(a + n, d.count)]
            if Bool.random(using: &rng) { d.removeSubrange(a..<min(a + n, d.count)) } else { d.insert(contentsOf: cut, at: a) }
        }
        return d
    }

    func testMutatedFixturesNeverCrashOrHang() throws {
        var rng = SeededRNG(seed: 42)
        var slowest: (TimeInterval, String) = (0, "")
        var cases = 0
        for url in allFixtures() {
            let full = try Data(contentsOf: url)
            for i in 0..<Self.mutationsPerFixture {
                let d = mutate(full, i, &rng)
                let t = Date()
                autoreleasepool { exercise(d, url.lastPathComponent) }
                let dt = Date().timeIntervalSince(t)
                if dt > slowest.0 { slowest = (dt, "\(url.lastPathComponent)#\(i)") }
                cases += 1
            }
        }
        print("PERF fuzz cases=\(cases) slowest=\(String(format: "%.3f", slowest.0))s \(slowest.1)")
        XCTAssertLessThan(slowest.0, Self.caseLimit, slowest.1)
    }

    /// Apple Archive only reads from files, so its mutations go through a temp file.
    func testMutatedAppleArchives() throws {
        var rng = SeededRNG(seed: 43)
        for name in ["demo.aar", "demo.yaa"] {
            let full = try Data(contentsOf: fixture(name))
            let url = try tempFile(full, name)
            for i in 0..<Self.mutationsPerFixture {
                try mutate(full, i, &rng).write(to: url)
                let t = Date()
                if let doc = try? ArchiveInspector.open(url: url) { for it in doc.listing.items.prefix(4) { _ = doc.content(for: it) } }
                XCTAssertLessThan(Date().timeIntervalSince(t), Self.caseLimit, "\(name)#\(i)")
            }
        }
    }

    func testRandomBytesBehindEveryMagic() {
        var rng = SeededRNG(seed: 44)
        let magics: [[UInt8]] = [[0x50, 0x4B, 3, 4], [0x50, 0x4B, 5, 6], Array("Cr24".utf8), [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C],
                                 [0x52, 0x61, 0x72, 0x21, 0x1A, 7, 0], [0x52, 0x61, 0x72, 0x21, 0x1A, 7, 1, 0], Array("!<arch>\ndebian-binary   ".utf8),
                                 [0xED, 0xAB, 0xEE, 0xDB], Array("xar!".utf8), Array("070701".utf8), [0x1F, 0x8B, 8], Array("BZh9".utf8),
                                 [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0], [0x28, 0xB5, 0x2F, 0xFD], [4, 0x22, 0x4D, 0x18], [0x1F, 0x9D, 0x90], []]
        for m in magics {
            for ext in ["zip", "br", "lzma", "bin"] {
                for n in [0, 1, 20, 600, 5000] {
                    let d = Data(m) + Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &rng) })
                    let t = Date()
                    exercise(d, "x." + ext)
                    XCTAssertLessThan(Date().timeIntervalSince(t), Self.caseLimit)
                }
            }
        }
    }

    /// 2 GB of zeros in a few KB: the head is shown, the rest is never inflated.
    func testSingleFileBombIsCapped() throws {
        let zeros = Data(count: 4 << 20)
        let member = try Make.gzip(zeros)
        var bomb = Data()
        for _ in 0..<256 { bomb.append(member) }           // 1 GB when inflated
        let t = Date()
        let doc = try ArchiveInspector.open(data: bomb, name: "zeros.gz", depth: 0)
        guard let item = doc.listing.items.first else { return XCTFail("no item") }
        _ = doc.content(for: item)
        XCTAssertLessThanOrEqual(doc.singleHead?.data.count ?? 0, ArchiveLimits.singleFileHeadBytes)
        XCTAssertLessThan(Date().timeIntervalSince(t), Self.caseLimit)
    }

    /// A tar stream that inflates for ever: the listing stops at its time budget with a band.
    func testStreamingListingStopsAtTimeBudget() throws {
        let zeros = Data(count: 4 << 20)
        let size = Data([0x80, 0, 0, 0, 0, 0, 0, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF])      // ~550 GB
        let header = Make.tarHeader("huge.bin", fields: [(124, size)])
        var bomb = try Make.gzip(header)
        let member = try Make.gzip(zeros)
        for _ in 0..<2000 { bomb.append(member) }          // 8 GB when inflated
        let t = Date()
        let doc = try ArchiveInspector.open(data: bomb, name: "huge.tgz", depth: 0, budget: ScanBudget(time: 0.5))
        XCTAssertLessThan(Date().timeIntervalSince(t), 1.0)
        XCTAssertNotNil(doc.listing.partial)
        XCTAssertEqual(doc.listing.items.first?.path, "huge.bin")
    }
}
