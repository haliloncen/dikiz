import Core
import RenderKit
import XCTest
@testable import ContainerCore

/// Crafted headers: numbers at the edges of their type, input that decodes to nothing for minutes,
/// paths that are folders all the way down. The random mutations are in `RobustnessTests`.
final class HostileInputTests: LaneTestCase {
    static let edges: [UInt64] = [1 << 31, (1 << 32) - 1, (1 << 63) - 1, 1 << 63, UInt64.max]

    /// What the preview does with a file, off the main thread; returns how long it took.
    @discardableResult
    private func preview(_ data: Data, _ name: String, limit: TimeInterval = RobustnessTests.caseLimit,
                         file: StaticString = #filePath, line: UInt = #line) -> TimeInterval {
        let t = Date()
        autoreleasepool {
            guard let doc = try? ArchiveInspector.open(data: data, name: name, depth: 0) else { return }
            _ = doc.tree
            let deadline = t.addingTimeInterval(ArchiveLimits.firstContentTime)
            for i in doc.listing.items.prefix(3) where deadline > Date() { _ = doc.content(for: i, deadline: deadline) }
            for i in doc.listing.items.prefix(50) { _ = EntryViews.infoRows(i) }
            for w in doc.warnings { _ = ArchiveBrowserView.warningText(w) }
        }
        let dt = Date().timeIntervalSince(t)
        XCTAssertLessThan(dt, limit, name, file: file, line: line)
        return dt
    }

    // MARK: numbers

    func testCraftedFilesThatCrashedTheFirstVersion() throws {
        let files = try FileManager.default.contentsOfDirectory(at: fixture("crafted"), includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 4)
        for f in files {
            preview(try Data(contentsOf: f), f.lastPathComponent)
            _ = try? ArchiveThumbnails.drawing(for: ThumbnailInput(url: f, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil))
        }
        // The deb still lists, only its size row is left out.
        let deb = try ArchiveInspector.open(url: fixture("crafted/installed-size.deb"))
        XCTAssertEqual(deb.summary?.rows.first { $0.key == "Version" }?.value, "1")
    }

    func testEdgeValuesInTarFields() {
        let data = Make.padded(Data("abc".utf8)) + Data(count: 1024)
        for v in Self.edges {
            let binary = Data([0x80, 0, 0, 0]) + Make.be(v, 8)
            let text = Data(String(v, radix: 8).utf8.prefix(12))
            for type: Character in ["0", "1", "2", "5", "S", "L", "K", "x", "g", "D"] {
                for at in [100, 124, 136, 386, 398, 410, 483] {
                    for value in [binary, text] {
                        preview(Make.tarHeader("a/b", size: 3, type: type, fields: [(at, value)]) + data, "x.tar")
                    }
                }
            }
            for key in ["size", "mtime", "GNU.sparse.realsize", "GNU.sparse.size", "GNU.sparse.map"] {
                for value in ["\(v)", "-\(v)", "\(v)\(v)", "\(v),\(v)", "0,\(v)", "nan", "inf", "1e308"] {
                    preview(Make.pax([(key, value), ("GNU.sparse.realsize", "3")]) + Make.tarHeader("a", size: 3) + data, "x.tar")
                    preview(Make.pax([(key, value)]) + Make.tarHeader("a", size: 3) + data, "x.tar")
                }
            }
            let map = Make.padded(Data("2\n\(v)\n\(v)\n0\n\(v)\n".utf8))
            preview(Make.pax([("GNU.sparse.major", "1"), ("GNU.sparse.realsize", "100")]) + Make.tarHeader("a", size: UInt64(map.count)) + map, "x.tar")
            preview(Make.pax([("GNU.sparse.major", "1"), ("GNU.sparse.realsize", "100")]) + Make.tarHeader("a", size: 512)
                        + Make.padded(Data("\(v)\n1\n".utf8)), "x.tar")
        }
    }

    func testEdgeValuesInRpmAndDebFields() {
        let names = Data("x\0dir/\0file\0".utf8)
        for v in Self.edges {
            var store = names + Data(count: 4)                  // numbers start at 16
            store += Make.be(v, 8) + Make.be(v, 8)
            let base: [(tag: UInt32, type: UInt32, offset: UInt32, count: UInt32)] = [(1000, 6, 0, 1), (1117, 8, 7, 1), (1118, 8, 2, 1)]
            for type: UInt32 in [2, 3, 4, 5] {
                for tag: UInt32 in [1006, 1009, 1028, 1030, 1034, 1116, 5008, 5009] {
                    preview(Make.rpm(base + [(tag, type, 16, 1)], store: store), "x.rpm")
                }
            }
            let n = UInt32(truncatingIfNeeded: v)
            for tag: UInt32 in [1000, 1117, 1116] {
                preview(Make.rpm([(tag, 8, 0, n)], store: store), "x.rpm")
                preview(Make.rpm([(tag, 4, n, 1)], store: store), "x.rpm")
                preview(Make.rpm([(tag, 5, 16, n)], store: store), "x.rpm")
            }
            var d = Make.rpm(base, store: store)
            let header = 96 + 16                                // entry count and store size of the main header
            for at in [header + 8, header + 12, 96 + 8, 96 + 12] {
                d.replaceSubrange(at..<(at + 4), with: Make.be(v, 4))
                preview(d, "x.rpm")
            }
            for control in ["Installed-Size: \(v)", "Installed-Size: -\(v)", "Package: x\nInstalled-Size: \(v)\(v)"] {
                guard let gz = try? Make.gzip(Make.tar([("./control", Data("Package: x\n\(control)\n".utf8))])) else { return XCTFail("gzip") }
                preview(Make.ar([("debian-binary", Data("2.0\n".utf8)), ("control.tar.gz", gz)]), "x.deb")
            }
            var ar = Make.ar([("debian-binary", Data("2.0\n".utf8)), ("data.tar", Make.tar([("a", Data())]))])
            let size = Data("\(v)".utf8.prefix(10))
            ar.replaceSubrange(8 + 48..<(8 + 48 + size.count), with: size)
            preview(ar, "x.deb")
        }
    }

    func testEdgeValuesInXarTable() throws {
        let toc = """
        <xar><toc><creation-time>2023</creation-time><file id="1"><name>a</name><type>file</type><mode>0644</mode><data><length>3</length>\
        <offset>20</offset><size>3</size><encoding style="application/octet-stream"/></data></file></toc></xar>
        """
        for v in Self.edges {
            for field in ["<length>3", "<offset>20", "<size>3", "<mode>0644"] {
                let name = field.prefix { $0 != ">" } + ">"
                for value in ["\(v)", "-\(v)", "\(v)0"] {
                    let d = try Make.xar(toc: Data(toc.replacingOccurrences(of: field, with: name + value).utf8)) + Data(count: 64)
                    preview(d, "x.xar")
                }
            }
            for at in [8, 16] {
                var d = try Make.xar(toc: Data(toc.utf8))
                d.replaceSubrange(at..<(at + 8), with: Make.be(v, 8))
                preview(d, "x.xar")
            }
        }
    }

    /// Every position of the binary headers, in both byte orders.
    func testEdgeValuesAnywhereInBinaryHeaders() throws {
        var cases = 0
        for name in ["zip64.zip", "sample.zip", "overlap.zip", "dikiz-demo.crx", "project.rar", "project-rar4.rar", "volume.part2.rar", "encrypted-headers.rar", "project.7z", "log.txt.zst",
                     "text.lz4", "text.lzma", "text.Z", "data.json.xz", "multi.gz", "demo.cpgz", "demo.yaa"] {
            let full = try Data(contentsOf: fixture(name))
            let places = full.count <= 600 ? Array(0..<full.count) : Array(0..<300) + Array((full.count - 300)..<full.count)
            for v in Self.edges {
                for p in places where p % 3 == 0 || v == UInt64.max {
                    for width in [4, 8] {
                        for bytes in [Make.le(v, width), Make.be(v, width)] {
                            var d = full
                            let n = min(width, d.count - p)
                            d.replaceSubrange(p..<(p + n), with: bytes.prefix(n))
                            preview(d, name)
                            cases += 1
                        }
                    }
                }
            }
        }
        // cpio keeps its numbers as text.
        let cpio = Data("070701".utf8) + Data(String(repeating: "00000001", count: 13).utf8) + Data("a\0\0\0".utf8)
        for i in 0..<13 {
            for v in ["FFFFFFFF", "80000000", "7FFFFFFF"] {
                var d = cpio
                d.replaceSubrange(6 + 8 * i..<(14 + 8 * i), with: Data(v.utf8))
                preview(d, "x.cpio")
                cases += 1
            }
        }
        print("PERF edge values cases=\(cases)")
    }

    func testShownNumbersAndDatesNeverTrap() {
        XCTAssertFalse(L10n.ratio(Double(UInt64.max)).isEmpty)
        XCTAssertFalse(L10n.ratio(.infinity).isEmpty)
        XCTAssertFalse(L10n.bytes(UInt64.max).isEmpty)
        for s in [Double.nan, .infinity, -.infinity, 1e300, -1e300, Double(UInt64.max)] { XCTAssertNil(Date.fromUnix(s)) }
        XCTAssertEqual(Date.fromUnix(0), Date(timeIntervalSince1970: 0))
    }

    // MARK: time

    /// Megabytes that decode to (nearly) nothing: every loop has to look at the clock.
    func testInputThatDecodesToNothingStopsInTime() throws {
        let empty = try Make.gzip(Data())
        let files: [(String, Data)] = [
            ("skippable.lz4", Make.repeated(Data([0x50, 0x2A, 0x4D, 0x18, 0, 0, 0, 0]), total: 40 << 20)),
            ("empty-frames.lz4", Make.repeated(Data([0x04, 0x22, 0x4D, 0x18, 0x60, 0x70, 0x73, 0, 0, 0, 0]), total: 20 << 20)),
            ("empty.gz", Make.repeated(empty, total: 20 << 20)),
            ("empty.zst", Make.repeated(Data([0x28, 0xB5, 0x2F, 0xFD, 0x20, 0x00, 0x01, 0x00, 0x00]), total: 9 << 20)),
            ("empty.bz2", Make.repeated(Data([0x42, 0x5A, 0x68, 0x39, 0x17, 0x72, 0x45, 0x38, 0x50, 0x90, 0, 0, 0, 0]), total: 7 << 20)),
        ]
        for (name, data) in files {
            // The pattern itself is valid: a short piece (a multiple of every record length) opens without an error.
            let piece = try ArchiveInspector.open(data: Data(data.prefix(20 * 14 * 9 * 11 * 8)), name: name, depth: 0)
            XCTAssertNil(piece.singleError, name)
            XCTAssertFalse(piece.singleTimedOut, name)
            let dt = preview(data, name, limit: ArchiveLimits.firstContentTime + 0.5)
            print("PERF hang \(name) \(data.count >> 20) MB \(String(format: "%.2f", dt))s")
        }
    }

    func testRpmWithManyTagsIntoOneStoreStopsInTime() throws {
        var store = Data(repeating: UInt8(ascii: "a"), count: 8 << 20)
        store[store.count - 1] = 0
        let tags = (0..<20_000).map { i in (tag: UInt32(1000 + i % 200), type: UInt32(6), offset: UInt32(i), count: UInt32(1)) }
        let dt = preview(Make.rpm(tags, store: store), "tags.rpm")
        // A long directory name shared by every file would be copied into every path.
        let n = 50_000
        let dir = Data(repeating: UInt8(ascii: "d"), count: 60_000) + Data([0])
        let files = Make.repeated(Data("f\0".utf8), total: 2 * n).prefix(2 * n)
        let s = Data("x\0\0\0".utf8) + Data(count: 4 * n) + dir + files
        let shared = Make.rpm([(1000, 6, 0, 1), (1116, 4, 4, UInt32(n)), (1118, 8, UInt32(4 + 4 * n), 1), (1117, 8, UInt32(4 + 4 * n + dir.count), UInt32(n))], store: s)
        let dt2 = preview(shared, "dirs.rpm", limit: 2)
        let listing = try ArchiveInspector.open(data: shared, name: "dirs.rpm", depth: 0).listing
        XCTAssertEqual(listing.partial, .entries(listing.items.count))
        print("PERF hang rpm-20k-tags \(String(format: "%.2f", dt))s rpm-shared-dir \(String(format: "%.2f", dt2))s")
    }

    func testDebControlStopsInTime() throws {
        let lines = Make.repeated(Data("K: v\n".utf8), total: 30 << 20)
        let gz = try Make.gzip(Make.tar([("./control", lines)]))
        preview(Make.ar([("debian-binary", Data("2.0\n".utf8)), ("control.tar.gz", gz)]), "x.deb", limit: 2)
    }

    // MARK: depth and size

    func testVeryDeepPaths() async throws {
        let deep = (0..<200).map { "r\($0)/" + String(repeating: "d/", count: 30_000) + "f.txt" }
        let shallow = ["ok/readme.txt"]
        let data = Make.zip(names: deep + shallow)
        let url = try tempFile(data, "deep.zip")
        let t = Date()
        let doc = try ArchiveInspector.open(url: url)
        let tree = doc.tree
        func depth(_ n: TreeNode) -> Int { 1 + (n.children.map(depth).max() ?? 0) }
        XCTAssertLessThanOrEqual(depth(tree), ArchiveLimits.treeDepth + 1)
        XCTAssertTrue(doc.warnings.contains(.deepPaths(200)), "\(doc.warnings)")
        XCTAssertEqual(doc.listing.items.count, 201)
        // The rest of the path is one row: nothing is lost.
        var node = try XCTUnwrap(tree.children.first { $0.name == "r0" })
        while let next = node.children.first { node = next }
        XCTAssertTrue(node.name.hasSuffix("/f.txt"))
        XCTAssertNotNil(node.item)
        let view = try await ArchivePreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: "archive", settings: SharedSettings()))
        await MainActor.run { XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 800, height: 500))) }
        let dt = Date().timeIntervalSince(t)
        print("PERF deep-paths 200x30000 \(String(format: "%.2f", dt))s")
        XCTAssertLessThan(dt, Limits.previewFirstContentBudget)
    }

    func testTreeKeepsFilesUnderAFileName() {
        let items = ["a", "a/b", "a/b/c", "a"].enumerated().map { ArchiveItem(index: $0.offset, path: $0.element, kind: .file, size: 1) }
        let root = TreeNode.build(items, includeMeta: false)
        XCTAssertEqual(root.children.map(\.name), ["a", "a"])
        let folder = root.children.first { $0.isDirectory }
        XCTAssertEqual(folder?.children.map(\.name), ["b"])
        XCTAssertEqual(folder?.children.first?.children.map(\.name), ["c"])
    }
}
