import AppKit
import RenderKit
import XCTest
@testable import DiagramKit

/// Pictures are measured by their header before they are decoded.
final class PictureLimitTests: XCTestCase {
    /// The header of an animated PNG of 24,000 × 24,000 pixels (85 bytes, no pixel data).
    static let large = "iVBORw0KGgoAAAANSUhEUgAAXcAAAF3ACAIAAAAsluMEAAAACGFjVEwAAAABAAAAALQt6aAAAAAISURBVHicAwAAAAABSAaJ0gAAAABJRU5ErkJggg=="

    /// ImageIO wants a thousandth of the pixel data (macOS 27.0 is stricter than 27.3), so there is padding.
    private let largePicture = Data(base64Encoded: PictureLimitTests.large)! + Data(count: 24_000 * 24_000 / 250)

    private func picture(_ width: Int, _ height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage())).representation(using: .png, properties: [:]))
    }

    private func svg(_ picture: Data) -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"90\" height=\"60\"><image width=\"90\" height=\"60\" href=\"data:image/png;base64,\(picture.base64EncodedString())\"/></svg>".utf8)
    }

    private func thumbnail(_ data: Data) throws -> ThumbnailDrawing? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("picture-\(UUID().uuidString).svg")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        return try SVGSupport.thumbnail(url: url, maximumSize: CGSize(width: 128, height: 128), pixels: CGSize(width: 128, height: 128))
    }

    func testSVGWithALargePicture() throws {
        XCTAssertNil(try thumbnail(svg(largePicture)))
        let drawable = try XCTUnwrap(SVGSupport.drawable(svg(largePicture)))
        XCTAssertEqual(drawable.omitted, 1)
        XCTAssertNotNil(SVGSupport.image(from: drawable.data))
        let ordinary = svg(try picture(300, 200))
        XCTAssertEqual(SVGSupport.drawable(ordinary)?.data, ordinary)
    }

    /// A picture whose size cannot be read stays in the drawing. CoreSVG asks the same library, so it costs nothing;
    /// how much data ImageIO wants differs between versions of macOS.
    func testAPictureThatCannotBeReadTakesNoMemory() throws {
        func peak() -> UInt64 {
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
            }
            XCTAssertEqual(result, 0)
            return usage.ri_lifetime_max_phys_footprint
        }
        let header = try XCTUnwrap(Data(base64Encoded: PictureLimitTests.large))
        XCTAssertNil(SourcePicture.pixelSize(header))
        for padding in [0, 100_000, 1_600_000, 1_700_000] {
            let data = svg(header + Data(count: padding))
            guard SourcePicture.pixelSize(header + Data(count: padding)) == nil else { continue }
            XCTAssertEqual(SVGSupport.drawable(data)?.omitted, 0)
            let before = peak()
            var rect = CGRect(x: 0, y: 0, width: 180, height: 120)
            XCTAssertNotNil(SVGSupport.image(from: data)?.cgImage(forProposedRect: &rect, context: nil, hints: nil))
            XCTAssertLessThan(peak() - before, 200 << 20, "\(padding)")   // decoded, it would take 2.2 GB
        }
    }

    func testPicturesInDiagrams() throws {
        XCTAssertNil(ImageDecoding.cgImage(from: largePicture, maxPixel: 2048))
        XCTAssertNil(ImageDecoding.cgImage(from: svg(largePicture), maxPixel: 2048))
        XCTAssertEqual(ImageDecoding.cgImage(from: try picture(300, 200), maxPixel: 2048)?.width, 300)
        XCTAssertNotNil(ImageDecoding.cgImage(from: svg(try picture(300, 200)), maxPixel: 2048))
    }

    /// All pictures of a drawing share one budget; what does not fit is drawn as a placeholder.
    func testPicturesOfADiagramShareABudget() throws {
        let data = try picture(1000, 1000)
        let budget = PictureBudget(bytes: 1001 * 1001 * 4 * 2, work: 3_000_000)
        let images = (0..<5).map { _ in ImageDecoding.cgImage(from: data, maxPixel: 2048, budget: budget) }
        XCTAssertEqual(images.map { $0?.width ?? 0 }, [1000, 512, 512, 0, 0])
    }

    func testExcalidrawTriesAPictureOnce() throws {
        let element: [String: Any] = ["type": "image", "fileId": "f", "x": 0, "y": 0, "width": 10, "height": 10]
        let json = try JSONSerialization.data(withJSONObject: ["type": "excalidraw", "elements": [element, element],
                                                               "files": ["f": ["dataURL": "data:image/png;base64,\(largePicture.base64EncodedString())"]]] as [String: Any])
        let scene = try Excalidraw.scene(from: json)
        let images = scene.items.compactMap { item -> SceneImage? in if case .image(let image) = item { image } else { nil } }
        XCTAssertEqual(images.count, 2)
        XCTAssertTrue(images.allSatisfy { $0.image == nil })
    }
}
