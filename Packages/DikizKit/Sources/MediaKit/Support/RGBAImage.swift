import Core
import CoreGraphics
import Foundation
import ImageIO
import RenderKit

/// 8-bit RGBA pixels (straight alpha), the output of every own decoder.
public struct RGBAImage: Equatable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    /// Largest image our own decoders accept (64 megapixels = 256 MB of RGBA).
    static let maxPixels = Limits.pictureMaxPixels

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width; self.height = height; self.pixels = pixels
    }

    /// Throws unless our decoders accept this size. Decoders call it before the length of the data is
    /// checked and allocate only after that, so a tiny file that claims a huge picture costs nothing.
    static func checkSize(_ width: Int, _ height: Int) throws {
        guard width > 0, height > 0 else { throw MediaParseError.invalid("empty image") }
        guard width <= 65535, height <= 65535, width * height <= RGBAImage.maxPixels else {
            throw MediaParseError.tooLarge("\(width)x\(height)")
        }
    }

    init(width: Int, height: Int, fill: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 255)) throws {
        try RGBAImage.checkSize(width, height)
        self.width = width; self.height = height
        var p = [UInt8](repeating: 0, count: width * height * 4)
        if fill != (0, 0, 0, 0) {
            var pattern = fill
            p.withUnsafeMutableBytes { memset_pattern4($0.baseAddress!, &pattern, $0.count) }
        }
        self.pixels = p
    }

    @inline(__always) mutating func set(_ x: Int, _ y: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255) {
        let i = (y * width + x) * 4
        pixels[i] = r; pixels[i + 1] = g; pixels[i + 2] = b; pixels[i + 3] = a
    }

    var hasAlpha: Bool {
        var i = 3
        while i < pixels.count { if pixels[i] != 255 { return true }; i += 4 }
        return false
    }

    public func cgImage() -> CGImage? {
        guard pixels.count >= width * height * 4, !pixels.isEmpty else { return nil }
        // The image reads the array itself: a copy of a large picture would take 256 MB more.
        let owner = PixelOwner(pixels)
        let provider = pixels.withUnsafeBytes { bytes in
            CGDataProvider(dataInfo: Unmanaged.passRetained(owner).toOpaque(), data: bytes.baseAddress!, size: bytes.count) { info, _, _ in
                info.map { Unmanaged<PixelOwner>.fromOpaque($0).release() }
            }
        }
        guard let provider else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Keeps the storage of a pixel array alive, unchanged, as long as an image uses it.
private final class PixelOwner {
    let pixels: [UInt8]
    init(_ pixels: [UInt8]) { self.pixels = pixels }
}

enum ImageIOHelper {
    /// Longest side decoded when the caller names no size (an embedded picture can claim any size).
    static let defaultMaxSide = 4096

    /// Decodes image data with ImageIO (TIFF/JPEG/PNG previews embedded in other formats).
    static func image(from data: Data, maxPixelSize: Int? = nil) -> CGImage? {
        guard let picture = try? SourcePicture.open(data) else { return nil }
        if let cap = maxPixelSize ?? (max(picture.width, picture.height) > defaultMaxSide ? defaultMaxSide : nil) {
            return picture.thumbnail(maxPixel: cap)
        }
        return picture.image()
    }

    /// The picture of a file of its own, with this module's errors.
    static func open(_ data: Data, format: String) throws -> SourcePicture {
        do { return try SourcePicture.open(data) } catch SourcePicture.Failure.tooLarge(let width, let height) {
            throw MediaParseError.tooLarge("\(width)x\(height)")
        } catch { throw MediaParseError.badMagic(format) }
    }

    /// PNG data of a CGImage (tests, PNG export).
    static func png(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
