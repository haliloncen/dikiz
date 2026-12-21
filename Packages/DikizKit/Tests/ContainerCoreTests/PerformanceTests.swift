import AppKit
import Core
import RenderKit
import XCTest
@testable import ContainerCore

/// Warm medians against Core.Limits (preview first content 5 s, thumbnail 2 s) and the module's
/// own 2 s listing budget. Numbers are printed as "PERF ..." lines.
final class PerformanceTests: LaneTestCase {
    private func median(_ label: String, runs: Int = 5, _ body: () throws -> Void) rethrows -> TimeInterval {
        try body()      // warm-up
        var t: [TimeInterval] = []
        for _ in 0..<runs {
            let s = Date()
            try body()
            t.append(Date().timeIntervalSince(s))
        }
        let m = t.sorted()[runs / 2]
        print("PERF \(label) median=\(String(format: "%.1f", m * 1000))ms max=\(String(format: "%.1f", t.max()! * 1000))ms")
        return m
    }

    /// `n` files in a few thousand folders under one top folder.
    static func makeZip(entries n: Int) -> Data { Make.zip(names: (0..<n).map { "pkg/dir\($0 % 300)/sub\($0 % 17)/file-\($0).txt" }) }

    func testZipWith20kEntries() throws {
        let url = try tempFile(Self.makeZip(entries: 20_000), "many.zip")
        XCTAssertEqual(try ArchiveInspector.open(url: url).listing.items.count, 20_000)
        let m = try median("zip-20k-list") { _ = try ArchiveInspector.open(url: url) }
        XCTAssertLessThan(m, ArchiveLimits.listingTime)
    }

    @MainActor
    func testFirstContentOf20kEntryZip() async throws {
        L10n.languageOverride = "en"
        let url = try tempFile(Self.makeZip(entries: 20_000), "many.zip")
        let input = PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: "archive", settings: SharedSettings())
        var t: [TimeInterval] = []
        for _ in 0..<6 {
            let s = Date()
            let v = try await ArchivePreview.makeView(for: input)
            XCTAssertNotNil(Offscreen.png(of: v, size: CGSize(width: 800, height: 500)))
            t.append(Date().timeIntervalSince(s))
        }
        let m = t.dropFirst().sorted()[2]
        print("PERF zip-20k-first-content median=\(String(format: "%.1f", m * 1000))ms")
        XCTAssertLessThan(m, Limits.previewFirstContentBudget)
    }

    /// All items at the top level: an outline view that gets its data before it has a size makes a
    /// cell for every row (350 folders took 33 s, 20,000 files never finished).
    @MainActor
    func testFirstContentWithManyRootRows() async throws {
        L10n.languageOverride = "en"
        for (label, names) in [("1000-root-folders", (0..<1000).map { "folder-\($0)/file.txt" }), ("20k-root-files", (0..<20_000).map { "file-\($0).txt" })] {
            let url = try tempFile(Make.zip(names: names), "root.zip")
            let input = PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: "archive", settings: SharedSettings())
            var t: [TimeInterval] = []
            for _ in 0..<4 {
                let s = Date()
                let v = try await ArchivePreview.makeView(for: input)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: .borderless, backing: .buffered, defer: true)
                window.contentView = v
                window.layoutIfNeeded()
                XCTAssertNotNil(Offscreen.png(of: v, size: CGSize(width: 800, height: 500)))
                t.append(Date().timeIntervalSince(s))
                let outline = try XCTUnwrap(v.firstDescendant(NSOutlineView.self))
                XCTAssertGreaterThanOrEqual(outline.numberOfRows, names.count)
                var made = 0
                outline.enumerateAvailableRowViews { _, _ in made += 1 }
                XCTAssertLessThan(made, 200, "only rows on screen may have views")
            }
            let m = t.dropFirst().sorted()[1]
            print("PERF \(label)-first-content median=\(String(format: "%.1f", m * 1000))ms max=\(String(format: "%.1f", t.max()! * 1000))ms")
            XCTAssertLessThan(t.max()!, 1)
        }
    }

    func testLZ4WithDefaultSettings() throws {
        var rng = SeededRNG(seed: 6)
        var plain = Data()
        while plain.count < 48 << 20 { plain += Data("line \(rng.next() % 5000) of a log file, level=info, id=\(rng.next() % 100)\n".utf8) }
        let file = Make.lz4(plain)
        XCTAssertGreaterThanOrEqual(file.count, 8 << 20)
        let m = try median("lz4-\(file.count >> 20)MB-decode", runs: 3) {
            let s = try Codec.lz4.decoder(over: SourceStream(DataSource(file)))
            var n = 0
            while case let d = try s.read(max: 1 << 20), !d.isEmpty { n += d.count }
            XCTAssertEqual(n, plain.count)
        }
        XCTAssertLessThan(m, 1)
        let doc = try median("lz4-\(file.count >> 20)MB-preview", runs: 3) {
            let doc = try ArchiveInspector.open(data: file, name: "a.log.lz4", depth: 0)
            _ = doc.content(for: doc.listing.items[0])
        }
        XCTAssertLessThan(doc, 1)
    }

    /// 2 MB of JSON on one line: 5 s and 600 MB are the plan's limits.
    @MainActor
    func testSingleLineJSON() async throws {
        L10n.languageOverride = "en"
        let record = #"{"id":12345,"name":"synthetic","tags":["a","b"],"ok":true},"#
        let json = "[" + String(repeating: record, count: (2 << 20) / record.utf8.count - 2) + "0]"
        let word = String(repeating: "0123456789abcdef", count: (2 << 20) / 16 - 1)
        for (name, text) in [("data.json", json), ("data.txt", word)] {
            let url = try tempFile(try Make.gzip(Data(text.utf8)), name + ".gz")
            let before = Self.footprint()
            let s = Date()
            let v = try await ArchivePreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: "archive", settings: SharedSettings()))
            XCTAssertNotNil(Offscreen.png(of: v, size: CGSize(width: 800, height: 500)))
            let dt = Date().timeIntervalSince(s)
            let used = Self.footprint() - before
            print("PERF single-line-\(name).gz \(text.utf8.count >> 10) KB first-content=\(String(format: "%.2f", dt))s memory=+\(used >> 20)MB")
            XCTAssertLessThan(dt, Limits.previewFirstContentBudget)
            XCTAssertLessThan(used, 600 << 20)
            XCTAssertNotNil(v.findText())
        }
    }

    /// What Activity Monitor calls "Memory".
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    func testStreamingTarGz() throws {
        // 100 MB of incompressible-ish data in 50 files, gzip level 1.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var rng = SeededRNG(seed: 5)
        var block = Data(capacity: 2 << 20)
        while block.count < 2 << 20 { withUnsafeBytes(of: rng.next() & 0x0F0F_0F0F_0F0F_0F0F) { block.append(contentsOf: $0) } }
        for i in 0..<50 { try block.write(to: dir.appendingPathComponent("part-\(i).bin")) }
        for (flag, ext) in [("--gzip", "tar.gz"), ("--xz", "tar.xz")] {
            let out = dir.deletingLastPathComponent().appendingPathComponent("\(dir.lastPathComponent).\(ext)")
            defer { try? FileManager.default.removeItem(at: out) }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            p.arguments = ["--options", "compression-level=1", flag, "-cf", out.path, "-C", dir.path, "."]
            try p.run(); p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
            let doc = try ArchiveInspector.open(url: out)
            print("PERF \(ext)-100MB listed=\(doc.listing.files.count)/50 partial=\(doc.listing.partial.map { "\($0)" } ?? "no")")
            let m = try median("\(ext)-100MB-list", runs: 5) { _ = try ArchiveInspector.open(url: out) }
            // Either complete or cut at the listing budget; first content stays inside 5 s.
            XCTAssertLessThan(m, ArchiveLimits.listingTime + 0.5)
            if ext == "tar.gz" { XCTAssertNil(doc.listing.partial) }
        }
    }

    func testThumbnails() throws {
        for name in ["demo.cbz", "demo.cbr", "demo.cb7", "dikiz_demo-1.2.0-py3-none-any.whl", "dikiz-demo_1.0-1_arm64.deb"] {
            let input = ThumbnailInput(url: fixture(name), maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil)
            let m = try median("thumb-\(name)") {
                let d = try XCTUnwrap(try ArchiveThumbnails.drawing(for: input))
                XCTAssertNotNil(ThumbnailCanvas.png(of: d, scale: 2))
            }
            XCTAssertLessThan(m, Limits.thumbnailBudget)
        }
    }
}
