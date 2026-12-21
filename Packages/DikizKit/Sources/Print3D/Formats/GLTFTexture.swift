import CoreGraphics
import Foundation
import ImageIO

/// A glTF base-colour texture reduced to at most 256×256 sRGB pixels: enough for one colour per
/// triangle, which is what the mesh model keeps (a baked ambient-occlusion map or a painted model
/// keeps its light and dark areas instead of turning into the neutral model colour).
struct GLTFTexture {
    static let maxSide = 256
    /// Larger images are not decoded at all (a few bytes of PNG can declare 100k × 100k).
    static let maxSourceSide = 8192
    static let maxBytes = 64 * 1024 * 1024

    let width: Int
    let height: Int
    /// RGBA, premultiplied, first row = top of the image (glTF's v = 0).
    let pixels: [UInt8]
    let wrapS: Int
    let wrapT: Int

    init?(data: Data, wrapS: Int = 10497, wrapT: Int = 10497) {
        guard data.count >= 8, data.count <= GLTFTexture.maxBytes,
              let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0, h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        guard w > 0, h > 0, w <= GLTFTexture.maxSourceSide, h <= GLTFTexture.maxSourceSide else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: GLTFTexture.maxSide,
                       kCGImageSourceCreateThumbnailWithTransform: false] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let tw = max(1, min(image.width, GLTFTexture.maxSide)), th = max(1, min(image.height, GLTFTexture.maxSide))
        var buffer = [UInt8](repeating: 0, count: tw * th * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: tw * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: tw, height: th))
            return true
        }
        guard drawn else { return nil }
        width = tw; height = th; pixels = buffer
        self.wrapS = wrapS; self.wrapT = wrapT
    }

    /// Texel index along one axis for a texture coordinate (glTF sampler wrap modes).
    static func wrap(_ t: Float, _ mode: Int, _ size: Int) -> Int {
        guard t.isFinite else { return 0 }
        var x: Float
        switch mode {
        case 33071: x = min(max(t, 0), 1) // CLAMP_TO_EDGE
        case 33648: // MIRRORED_REPEAT
            let p = t - 2 * (t / 2).rounded(.down)
            x = p > 1 ? 2 - p : p
        default: x = t - t.rounded(.down) // REPEAT
        }
        return min(size - 1, max(0, Int(x * Float(size))))
    }

    /// sRGB colour (0...1, straight alpha dropped) at a texture coordinate.
    func sample(u: Float, v: Float) -> SIMD3<Float> {
        let x = GLTFTexture.wrap(u, wrapS, width), y = GLTFTexture.wrap(v, wrapT, height)
        let p = (y * width + x) * 4
        let a = Float(pixels[p + 3])
        guard a > 0 else { return SIMD3(repeating: 1) }
        return SIMD3(Float(pixels[p]), Float(pixels[p + 1]), Float(pixels[p + 2])) / a
    }
}
