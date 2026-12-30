import AppKit
import COpenEXR
import Core
import XCTest
@testable import MediaKit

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

    func testAPNGWithALargeCanvasIsDeclined() throws {
        XCTAssertThrowsError(try NicheImages.imageIO(largePicture, format: "APNG", maxPixelSize: 256)) {
            guard case MediaParseError.tooLarge(let size) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual(size, "24000x24000")
        }
        XCTAssertThrowsError(try NicheImages.imageIO(largePicture, format: "APNG", maxPixelSize: nil))
        XCTAssertNil(try MediaThumbnails.drawing(for: thumbnailInput(try tempFile(largePicture, ext: "apng"))))
        XCTAssertNoThrow(try NicheImages.imageIO(try picture(300, 200), format: "APNG", maxPixelSize: 256))
    }

    func testEmbeddedPictures() throws {
        XCTAssertNil(ImageIOHelper.image(from: largePicture))
        XCTAssertNil(ImageIOHelper.image(from: largePicture, maxPixelSize: 256))
        XCTAssertEqual(ImageIOHelper.image(from: try picture(300, 200))?.width, 300)
        XCTAssertEqual(ImageIOHelper.image(from: try picture(300, 200), maxPixelSize: 100)?.width, 100)
    }

    func testOwnDecodersUseTheSameLimit() {
        XCTAssertEqual(RGBAImage.maxPixels, Limits.pictureMaxPixels)
        XCTAssertNoThrow(try RGBAImage.checkSize(8192, 8192))
        XCTAssertThrowsError(try RGBAImage.checkSize(8193, 8192))
    }

    /// The image keeps the pixels alive after the value it came from is changed and gone.
    func testImageOwnsItsPixels() throws {
        var made: CGImage?
        do {
            var pixels = try RGBAImage(width: 40, height: 30, fill: (10, 200, 30, 255))
            made = pixels.cgImage()
            for i in pixels.pixels.indices { pixels.pixels[i] = 0 }
        }
        let bytes = try XCTUnwrap(made?.dataProvider?.data) as Data
        XCTAssertEqual(bytes.count, 40 * 30 * 4)
        XCTAssertEqual(Array(bytes.suffix(4)), [10, 200, 30, 255])
        XCTAssertNil(RGBAImage(width: 40, height: 30, pixels: [0]).cgImage())
    }

    /// A tile is unpacked as a whole: 20 megapixels are read, more are not. The file is a small one whose header is changed.
    func testLargeTilesOfAnEXRFile() throws {
        func message(width: Int, height: Int) throws -> String {
            let url = try exrFile(width: 8, height: 8, compression: EXR_COMPRESSION_ZIP, channels: ["Y"], tile: 8) { _, _, _, _ in 0.5 }
            var data = try Data(contentsOf: url)
            func put(_ values: [Int], after name: String) throws {
                let start = try XCTUnwrap(data.range(of: Data(name.utf8))).upperBound + 4      // the length of the value
                let bytes = values.flatMap { v in withUnsafeBytes(of: UInt32(v).littleEndian) { Array($0) } }
                data.replaceSubrange(start..<start + bytes.count, with: bytes)
            }
            try put([0, 0, width - 1, height - 1], after: "dataWindow\0box2i\0")
            try put([width, height], after: "tiles\0tiledesc\0")
            try data.write(to: url)
            let file = try EXRFile(url: url)
            do {
                _ = try file.decode(part: 0, layer: try XCTUnwrap(file.parts.first?.layers.first), maxSide: 64, seconds: 5)
                return ""
            } catch { return "\(error)" }
        }
        let refused = String(cString: exr_get_default_error_message(exr_result_t(EXR_ERR_INVALID_ARGUMENT.rawValue)))
        XCTAssertFalse(try message(width: 5000, height: 4000).contains(refused))
        XCTAssertTrue(try message(width: 5000, height: 4001).contains(refused))
    }
}
