import AppKit
import Core
import RenderKit
import XCTest
@testable import DiagramKit

/// Real files, read where they are and never copied into the repository.
final class DiagramCorpusTests: XCTestCase {
    /// lottie-ios ships about 200 real animations next to its sources.
    static let lottieSamples = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
        .appendingPathComponent("../../.build/checkouts/lottie-ios/Tests/Samples").standardizedFileURL

    static func files(in dir: URL, _ extensions: Set<String>) -> [URL] {
        let all = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { extensions.contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
    }

    /// A folder of your own: DIKIZ_DIAGRAM_CORPUS=<dir> DIKIZ_DIAGRAM_DUMP=<dir> swift test --filter testCorpusFolder
    @MainActor
    func testCorpusFolder() async throws {
        guard let path = ProcessInfo.processInfo.environment["DIKIZ_DIAGRAM_CORPUS"] else { throw XCTSkip("DIKIZ_DIAGRAM_CORPUS not set") }
        let root = URL(fileURLWithPath: path)
        for url in Self.files(in: root, ["svg", "svgz", "drawio", "dio", "excalidraw", "gv", "dot", "json", "lottie", "riv"]) {
            let name = url.path.replacingOccurrences(of: root.path + "/", with: "").replacingOccurrences(of: "/", with: "_")
            var start = Date()
            var note = ""
            do {
                let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 512, height: 512), scale: 1, contentType: nil)
                if let d = try DiagramThumbnails.drawing(for: input) { dump(ThumbnailCanvas.png(of: d), "thumb-\(name).png") } else { note = "declined" }
            } catch { note = "\(error)" }
            let thumb = Date().timeIntervalSince(start) * 1000
            start = Date()
            let view = try await DiagramPreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
            dump(Offscreen.png(of: view, size: CGSize(width: 900, height: 600)), "preview-\(name).png")
            print(String(format: "CORPUS %@ thumb=%.0fms preview=%.0fms %@ %@", name, thumb, Date().timeIntervalSince(start) * 1000, "\(type(of: view))", note))
        }
    }

    /// Every real animation is recognised from its first 64 KB, loads, and draws in time.
    func testRealLottieSamples() throws {
        let files = Self.files(in: Self.lottieSamples, ["json", "lottie"])
        guard files.count > 100 else { throw XCTSkip("lottie-ios samples are not checked out") }
        var refused: [String] = [], unrecognised: [String] = [], blank: [String] = []
        var slowest = (0.0, "")
        for url in files {
            let name = url.lastPathComponent
            if url.pathExtension == "json", !LottieSupport.looksLikeLottie(try FileReading.prefix(of: url, maxBytes: LottieSupport.sniffBytes)) { unrecognised.append(name) }
            let start = Date()
            do {
                let box = try LottieSupport.thumbnail(url: url, maximumSize: CGSize(width: 256, height: 256))
                if box == nil { blank.append(name) }
            } catch { refused.append("\(name): \(error)") }
            let t = Date().timeIntervalSince(start)
            if t > slowest.0 { slowest = (t, name) }
        }
        // None comes near the memory limit for gradients.
        let pixels = try onMain { () -> CGFloat in
            try files.map { url -> CGFloat in
                let view = try LottieSupport.makeView(url: url)
                let player = try XCTUnwrap((view as? DiagramDocumentView)?.contentView as? LottiePlayerView)
                return player.animationView.layer.map(LottieSupport.gradientPixels) ?? 0
            }.max() ?? 0
        }
        XCTAssertLessThan(pixels, LottieSupport.maxGradientPixels / 2)
        print("LOTTIE-SAMPLES gradient_pixels_max=\(Int(pixels))")
        XCTAssertEqual(refused, [])
        XCTAssertEqual(unrecognised, [])
        XCTAssertEqual(blank, [])
        XCTAssertLessThan(slowest.0, Limits.thumbnailBudget, slowest.1)
        print("LOTTIE-SAMPLES files=\(files.count) slowest=\(slowest.1) \(Int(slowest.0 * 1000))ms")
    }
}

/// Runs `body` as main-actor code in a synchronous test (XCTest calls those on the main thread).
func onMain<T>(_ body: @MainActor () throws -> T) rethrows -> T { try MainActor.assumeIsolated(body) }
