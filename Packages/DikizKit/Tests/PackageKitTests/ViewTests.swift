import AppKit
import Core
import RenderKit
import XCTest
@testable import PackageKit

/// Offscreen rendering of every type: the preview view and the thumbnail drawing.
/// PNG goldens are kept for a representative subset (system fonts: 2% tolerance).
final class ViewTests: PackageTestCase {
    static let goldenPreviews: Set<String> = ["bundle-app", "ipa", "pkpass", "utm", "dmg-udzo", "wasm"]
    static let thumbnails: Set<String> = ["ipa", "apk", "aab", "xapk", "xcarchive", "xcarchive-ios", "ovf", "ova", "utm", "vmwarevm", "pvm",
                                          "wasm", "wasm-component", "wat", "pkpass", "pkpass-localised"]

    @MainActor
    private func view(_ url: URL, dark: Bool = false) async throws -> NSView {
        var settings = SharedSettings()
        settings.theme = dark ? .dark : .light
        return try await PackagePreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: "package", settings: settings))
    }

    private func all(_ box: Sandbox) throws -> [(URL, String)] {
        Samples.files.map { (fixture($0.path), $0.golden) } + (try Samples.bundles.map { (try box.bundle($0.path), $0.golden) })
    }

    /// DIKIZ_SHOTS=<dir> also writes every rendering there for a visual check.
    private func shot(_ name: String, _ png: Data) {
        guard let dir = ProcessInfo.processInfo.environment["DIKIZ_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    @MainActor
    func testEveryPreviewRenders() async throws {
        let box = try Sandbox()
        for (url, name) in try all(box) {
            let v = try await view(url)
            let png = try XCTUnwrap(Offscreen.png(of: v, size: CGSize(width: 640, height: 560)), name)
            XCTAssertGreaterThan(png.count, 4000, "\(name): nearly empty rendering")
            shot("preview-\(name)", png)
            if Self.goldenPreviews.contains(name), let diff = Golden.checkImage(png, golden: golden("preview-\(name).png")) { XCTFail("\(name): \(diff)") }
        }
    }

    @MainActor
    func testDarkAppearance() async throws {
        let v = try await view(fixture("wasm/demo.wasm"), dark: true)
        let png = try XCTUnwrap(Offscreen.png(of: v, size: CGSize(width: 640, height: 560), appearance: NSAppearance(named: .darkAqua)))
        shot("preview-dark", png)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        let corner = try XCTUnwrap(rep.colorAt(x: 2, y: rep.pixelsHigh - 3)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(corner.brightnessComponent, 0.35, "dark background expected")
    }

    func testThumbnails() throws {
        let box = try Sandbox()
        for (url, name) in try all(box) {
            let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil)
            let drawing = try PackageThumbnails.drawing(for: input)
            guard Self.thumbnails.contains(name) else {
                XCTAssertNil(drawing, "\(name): the system icon should stay")
                continue
            }
            let d = try XCTUnwrap(drawing, name)
            XCTAssertLessThanOrEqual(d.contextSize.width, 128)
            XCTAssertLessThanOrEqual(d.contextSize.height, 128)
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 2), name)
            shot("thumb-\(name)", png)
            if let diff = Golden.checkImage(png, golden: golden("thumb-\(name).png")) { XCTFail("\(name): \(diff)") }
        }
    }

    func testTinyThumbnailSizesDoNotCrash() throws {
        let box = try Sandbox()
        for (url, name) in try all(box) where Self.thumbnails.contains(name) {
            for side in [1, 16, 32] {
                let input = ThumbnailInput(url: url, maximumSize: CGSize(width: side, height: side), scale: 2, contentType: nil)
                if let d = try PackageThumbnails.drawing(for: input) { XCTAssertNotNil(ThumbnailCanvas.png(of: d, scale: 2), name) }
            }
        }
    }
}
