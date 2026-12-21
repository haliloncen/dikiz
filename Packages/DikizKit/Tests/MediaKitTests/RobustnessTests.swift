import AppKit
import COpenEXR
import Core
import RenderKit
import XCTest
@testable import MediaKit

/// Damaged input must never crash or hang: 200 deterministic mutations per fixture (text fixtures
/// also with CRLF and CR line ends) through the parser (each call < 1 s), and 40 of them through
/// the full thumbnail and preview paths, drawing included.
final class RobustnessTests: XCTestCase {
    /// DIKIZ_FUZZ_FACTOR=50 runs 50 times as many (other) mutations for a long search by hand.
    static let factor = max(1, Int(ProcessInfo.processInfo.environment["DIKIZ_FUZZ_FACTOR"] ?? "") ?? 1)
    static let mutationsPerFixture = 200 * factor
    static let viewMutationsPerFixture = 40 * factor
    static let timeCap: Double = 1.0

    /// All fixtures plus the CRLF and CR forms of the text ones.
    func allInputs() throws -> [(name: String, url: URL, kind: MediaKind)] {
        var inputs = mediaFixtures.map { (name: $0.0, url: fixture($0.0), kind: $0.1) }
        for name in textFixtures {
            let kind = try XCTUnwrap(mediaFixtures.first { $0.0 == name }?.1)
            for end in [LineEnd.crlf, .cr] {
                let data = end.applied(to: try Data(contentsOf: fixture(name)))
                inputs.append((name + (end == .cr ? " (CR)" : " (CRLF)"), try tempFile(data, ext: fixture(name).pathExtension), kind))
            }
        }
        let exr = try exrFixture()
        inputs.append(("dwaa.exr", exr.0, exr.1))
        let tiled = try exrFile(width: 48, height: 40, compression: EXR_COMPRESSION_ZIP, channels: ["B", "G", "N.X", "N.Y", "N.Z", "R"], tile: 16) { _, _, x, y in Float(x * y) / 100 }
        inputs.append(("tiled.exr", tiled, .exr))
        return inputs
    }

    /// Parser entry for a kind, independent of the views.
    func parse(_ kind: MediaKind, _ url: URL, _ data: Data) {
        switch kind {
        case .subtitles:
            if let loaded = try? SubtitleRender.load(url) { _ = loaded.doc.dump() }
        case .qoi, .apng, .pcx, .xbm, .xpm, .wbmp, .psb:
            _ = try? NicheImages.decode(kind: kind, data: data)
        case .exr:
            if let f = try? EXRFile(url: url) {
                for p in f.parts { for l in p.layers.prefix(4) { _ = try? f.decode(part: p.index, layer: l, maxSide: 256, seconds: 0.8) } }
            }
        case .eps: _ = try? EPSFile.read(url: url)
        case .woff, .woff2: _ = try? WebFont.parse(data); _ = try? FontRender.load(url)
        case .xiphAudio: if let m = try? XiphMetadata.read(url: url) { _ = m.dump(); _ = m.cover }
        case .midi: if let m = try? MIDIFile.parse(data) { _ = m.dump() }
        case .matroska: if let m = try? MatroskaInfo.read(url: url) { _ = m.dump() }
        }
    }

    func exrFixture() throws -> (URL, MediaKind) {
        let url = try exrFile(width: 48, height: 40, compression: EXR_COMPRESSION_DWAA, parts: ["a", "b"], channels: ["A", "B", "G", "R", "x.Z"]) { _, _, x, y in
            Float(x * y) / 100
        }
        return (url, .exr)
    }

    func testMutatedFixturesNeverCrashOrHang() throws {
        let inputs = try allInputs()
        var slowest: (Double, String) = (0, "-")
        for (i, (name, url, kind)) in inputs.enumerated() {
            let original = try Data(contentsOf: url)
            let ext = url.pathExtension
            var rng = SplitMix64(state: 0xD1C1_2000 &+ UInt64(i))
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("mediakit-fuzz-\(UUID().uuidString).\(ext)")
            defer { try? FileManager.default.removeItem(at: work) }
            for n in 0..<RobustnessTests.mutationsPerFixture {
                let m = mutate(original, &rng)
                try m.write(to: work)
                let t0 = DispatchTime.now()
                autoreleasepool { parse(kind, work, m) }
                let s = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
                if s > slowest.0 { slowest = (s, "\(name)#\(n)") }
                XCTAssertLessThan(s, RobustnessTests.timeCap, "\(name) mutation \(n) took \(s) s")
            }
        }
        print("PERF fuzz mutations=\(inputs.count * RobustnessTests.mutationsPerFixture) slowest=\(String(format: "%.3f", slowest.0))s at \(slowest.1)")
    }

    func testEveryTruncationOfSmallFixtures() throws {
        for (name, kind) in mediaFixtures {
            let data = try Data(contentsOf: fixture(name))
            let step = max(1, data.count / 64)
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("mediakit-trunc-\(UUID().uuidString).\(fixture(name).pathExtension)")
            defer { try? FileManager.default.removeItem(at: work) }
            for n in stride(from: 0, to: data.count, by: step) {
                let d = data.prefix(n)
                try d.write(to: work)
                autoreleasepool { parse(kind, work, Data(d)) }
            }
        }
    }

    func testHeaderBombsAreRejectedQuickly() throws {
        // Huge dimensions with no data behind them must fail before allocating the picture.
        var qoi = Data("qoif".utf8); qoi.append(contentsOf: [0x7F, 0xFF, 0xFF, 0xFF, 0x7F, 0xFF, 0xFF, 0xFF, 4, 0])
        var pcx = Data([10, 5, 1, 8, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF]); pcx.append(Data(count: 116))
        let wbmp = Data([0, 0, 0xFF, 0xFF, 0x7F, 0xFF, 0xFF, 0x7F])
        let xbm = Data("#define a_width 60000\n#define a_height 60000\nstatic char a_bits[] = { 0x01 };".utf8)
        let xpm = Data("/* XPM */\nstatic char *a[] = { \"60000 60000 2 1\", \"a c red\", \"b c blue\" };".utf8)
        // 8192 x 8192 passes the size limit, so here only the missing data can stop the 256 MB picture.
        var qoi2 = Data("qoif".utf8); qoi2.append(contentsOf: [0, 0, 0x20, 0, 0, 0, 0x20, 0, 4, 0]); qoi2.append(Data(count: 64))
        var pcx2 = Data([10, 5, 1, 8, 0, 0, 0, 0, 0xFF, 0x1F, 0xFF, 0x1F]); pcx2.append(Data(count: 53)); pcx2.append(contentsOf: [1, 0, 0x20]); pcx2.append(Data(count: 100))
        let wbmp2 = Data([0, 0, 0xC0, 0x00, 0xC0, 0x00, 0xFF])
        let xbm2 = Data("#define a_width 8192\n#define a_height 8192\nstatic char a_bits[] = { 0x01 };".utf8)
        for (kind, data) in [(MediaKind.qoi, qoi), (.pcx, pcx), (.wbmp, wbmp), (.xbm, xbm), (.xpm, xpm), (.qoi, qoi2), (.pcx, pcx2), (.wbmp, wbmp2), (.xbm, xbm2)] {
            let t0 = Date()
            XCTAssertThrowsError(try NicheImages.decode(kind: kind, data: data), kind.rawValue)
            XCTAssertLessThan(Date().timeIntervalSince(t0), 0.2, kind.rawValue)
        }
    }

    /// The same mutations through the code the extensions call, drawn to pixels. Matroska goes through
    /// its page builder here; the WebKit player (a process per page) gets a smaller test of its own.
    @MainActor
    func testDamagedPreviewsAndThumbnailsDegrade() async throws {
        var slowest: (Double, String) = (0, "-")
        let inputs = try allInputs()
        for (i, (name, source, kind)) in inputs.enumerated() {
            let original = try Data(contentsOf: source)
            var rng = SplitMix64(state: 77 &+ UInt64(i))
            for n in 0..<RobustnessTests.viewMutationsPerFixture {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("mediakit-view-\(UUID().uuidString).\(source.pathExtension)")
                defer { try? FileManager.default.removeItem(at: url) }
                try mutate(original, &rng).write(to: url)
                let t0 = Date()
                try autoreleasepool { if let d = try MediaThumbnails.drawing(for: thumbnailInput(url)) { _ = png(d) } }
                let thumb = Date().timeIntervalSince(t0)
                XCTAssertLessThan(thumb, Limits.thumbnailBudget, "\(name)#\(n)")
                let t1 = Date()
                let view: NSView
                if kind == .matroska {
                    guard let page = try? MatroskaRender.buildPage(url: url).0 else { continue }
                    view = page.view
                } else {
                    view = try await MediaPreview.makeView(for: previewInput(url))
                }
                autoreleasepool { XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 400, height: 300)), name) }
                let preview = Date().timeIntervalSince(t1)
                XCTAssertLessThan(preview, Limits.previewFirstContentBudget, "\(name)#\(n)")
                if max(thumb, preview) > slowest.0 { slowest = (max(thumb, preview), "\(name)#\(n)") }
            }
        }
        print("PERF view fuzz mutations=\(inputs.count * RobustnessTests.viewMutationsPerFixture) slowest=\(String(format: "%.3f", slowest.0))s at \(slowest.1)")
    }

    @MainActor
    func testDamagedMatroskaWithThePlayer() async throws {
        for (i, name) in ["matroska/sample.webm", "matroska/sample.mka"].enumerated() {
            let original = try Data(contentsOf: fixture(name))
            var rng = SplitMix64(state: 901 &+ UInt64(i))
            for n in 0..<8 {
                let view = try await MediaPreview.makeView(for: previewInput(try tempFile(mutate(original, &rng), ext: fixture(name).pathExtension)))
                XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 400, height: 300)), "\(name)#\(n)")
            }
        }
    }

    /// Previews dropped right away, also while the waveform is still being read. (The 20,000-cue
    /// subtitle preview in PerfTests covers the table that used to crash on release.)
    @MainActor
    func testPreviewChurnIsSafe() async throws {
        for _ in 0..<60 {
            for name in ["audio/sample.flac", "audio/sample.opus", "midi/sample.mid", "subs/sample.srt", "fonts/sample.woff2"] {
                let view = try await MediaPreview.makeView(for: previewInput(fixture(name)))
                view.layoutSubtreeIfNeeded()
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}
