import AppKit
import XCTest
@testable import DesignKit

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

    func testLargePicturesAreNotDecoded() throws {
        XCTAssertNil(ImageDecode.image(largePicture, maxPixel: 256, maxSourcePixels: 1_000_000_000))
        XCTAssertEqual(ImageDecode.pixelSize(largePicture)?.width, 24_000)
        let ordinary = try picture(300, 200)
        XCTAssertEqual(ImageDecode.image(ordinary, maxPixel: 256)?.width, 256)
        XCTAssertEqual(ImageDecode.image(ordinary, maxPixel: 1024)?.width, 300)
        XCTAssertNotNil(ImageDecode.image(ordinary, maxPixel: 256, maxSourcePixels: 60_000))
        XCTAssertNil(ImageDecode.image(ordinary, maxPixel: 256, maxSourcePixels: 59_999))
    }
}
