import AppKit
import COpenEXR
import Core
import RenderKit
import XCTest
@testable import MediaKit

/// Median of 5 warm runs per row: thumbnails (512 px @2x, drawn to a bitmap) within 2 s and
/// previews (view factory) within 5 s; subtitle text thumbnail within 50 ms. Numbers are printed.
final class PerfTests: XCTestCase {
    func median(_ runs: Int = 5, _ body: () throws -> Void) rethrows -> Double {
        try body()
        var t: [Double] = []
        for _ in 0..<runs {
            let t0 = DispatchTime.now()
            try body()
            t.append(Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6)
        }
        return t.sorted()[runs / 2]
    }

    @MainActor
    func medianAsync(_ runs: Int = 5, _ body: () async throws -> Void) async rethrows -> Double {
        try await body()
        var t: [Double] = []
        for _ in 0..<runs {
            let t0 = DispatchTime.now()
            try await body()
            t.append(Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6)
        }
        return t.sorted()[runs / 2]
    }

    /// Larger, realistic inputs built in the test.
    func largeInputs() throws -> [(String, URL)] {
        var srt = ""
        for i in 1...20_000 { srt += "\(i)\n\(String(format: "%02d:%02d:%02d,%03d", i / 3600 % 100, i / 60 % 60, i % 60, 0)) --> \(String(format: "%02d:%02d:%02d,500", i / 3600 % 100, i / 60 % 60, i % 60))\nSatır \(i) <i>italik</i>\n\n" }
        let exr = try exrFile(width: 2048, height: 1024, compression: EXR_COMPRESSION_DWAB, channels: ["B", "G", "R"]) { _, c, x, y in
            c == "R" ? Float(x) / 2048 : c == "G" ? Float(y) / 1024 : Float((x ^ y) & 255) / 255
        }
        var notes = Data()
        for i in 0..<20_000 { notes.append(contentsOf: [10, 0x90 | UInt8(i % 4), UInt8(36 + i % 48), 90, 20, 0x80 | UInt8(i % 4), UInt8(36 + i % 48), 0]) }
        notes.append(contentsOf: [0, 0xFF, 0x2F, 0])
        var midi = Data("MThd".utf8); midi.append(contentsOf: [0, 0, 0, 6, 0, 0, 0, 1, 1, 0xE0]); midi.append(Data("MTrk".utf8))
        withUnsafeBytes(of: UInt32(notes.count).bigEndian) { midi.append(contentsOf: $0) }
        midi.append(notes)
        return [("large.srt (20k cues)", try tempFile(Data(srt.utf8), ext: "srt")), ("2048x1024 DWAB .exr", exr), ("20k-note .mid", try tempFile(midi, ext: "mid"))]
    }

    @MainActor
    func testMediansWithinBudgets() async throws {
        let rows = ["subs/sample.srt", "images/sample.qoi", "images/sample24.pcx", "images/sample.psb", "eps/dos_tiff.eps", "fonts/sample.woff2",
                    "audio/sample.flac", "midi/sample.mid", "matroska/sample.webm"].map { ($0, fixture($0)) } + (try largeInputs())
        for (name, url) in rows {
            let thumb = try median {
                if let d = try MediaThumbnails.drawing(for: thumbnailInput(url, side: 512, scale: 2)) { _ = png(d, scale: 2) }
            }
            let preview = try await medianAsync { _ = try await MediaPreview.makeView(for: previewInput(url)) }
            print("PERF \(name): thumbnail \(String(format: "%.1f", thumb)) ms, preview \(String(format: "%.1f", preview)) ms")
            XCTAssertLessThan(thumb, Limits.thumbnailBudget * 1000, name)
            XCTAssertLessThan(preview, Limits.previewFirstContentBudget * 1000, name)
            if name == "subs/sample.srt" { XCTAssertLessThan(thumb, 50, "text thumbnail budget") }
        }
    }
}
