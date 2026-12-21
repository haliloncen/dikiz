import CoreGraphics
import Foundation
import ImageIO

/// Image decoding for icons and screenshots (ImageIO), including Apple's "CgBI" crushed PNGs.
enum Images {
    static let maxBytes = 16 * 1024 * 1024

    static func decode(_ data: Data, maxPixel: Int = 1024) -> CGImage? {
        guard !data.isEmpty, data.count <= maxBytes else { return nil }
        if isCgBI(data), let img = decodeCgBI(data) { return img }
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { return nil }
        // Pick the largest representation (icns / ico hold several).
        var best = 0
        var bestWidth = 0
        for i in 0..<min(CGImageSourceGetCount(src), 32) {
            if let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any],
               let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
               w > bestWidth, w <= 8192, h <= 8192 {
                bestWidth = w
                best = i
            }
        }
        guard bestWidth > 0 else { return nil }          // absurd dimensions: a decompression bomb
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, best, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, best, nil)
    }

    static func decode(url: URL, maxPixel: Int = 1024) -> CGImage? {
        guard let d = try? FileWindow(url).head(maxBytes) else { return nil }
        return decode(d, maxPixel: maxPixel)
    }

    static func isCgBI(_ d: Data) -> Bool {
        d.count > 16 && d.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            && d.subdata(in: (d.startIndex + 12)..<(d.startIndex + 16)) == Data("CgBI".utf8)
    }

    /// CgBI: IDAT is raw DEFLATE (no zlib header) and pixels are premultiplied BGRA.
    static func decodeCgBI(_ d: Data) -> CGImage? {
        let r = ByteReader(d)
        var p = 8
        var width = 0, height = 0
        var idat = Data()
        while p + 12 <= d.count {
            guard let len = try? Int(r.u32be(p)), let type = try? r.bytes(p + 4, 4), len <= d.count - p - 12 else { return nil }
            let body = p + 8
            switch String(decoding: type, as: UTF8.self) {
            case "IHDR":
                guard let w = try? r.u32be(body), let h = try? r.u32be(body + 4), let depth = try? r.u8(body + 8),
                      let color = try? r.u8(body + 9), depth == 8, color == 6, (try? r.u8(body + 12)) == 0 else { return nil }
                width = Int(w); height = Int(h)
            case "IDAT": if let chunk = try? r.bytes(body, len) { idat.append(chunk) }
            case "IEND": p = d.count
            default: break
            }
            p = body + len + 4
        }
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        let stride = width * 4
        guard let raw = try? Decompress.rawDeflate(idat, maxOutput: (stride + 1) * height), raw.count == (stride + 1) * height else { return nil }
        var pixels = [UInt8](repeating: 0, count: stride * height)
        let src = [UInt8](raw)
        for y in 0..<height {
            let filter = src[y * (stride + 1)]
            let line = y * (stride + 1) + 1
            for x in 0..<stride {
                let a = x >= 4 ? Int(pixels[y * stride + x - 4]) : 0
                let b = y > 0 ? Int(pixels[(y - 1) * stride + x]) : 0
                let c = (x >= 4 && y > 0) ? Int(pixels[(y - 1) * stride + x - 4]) : 0
                let v = Int(src[line + x])
                let out: Int
                switch filter {
                case 0: out = v
                case 1: out = v + a
                case 2: out = v + b
                case 3: out = v + (a + b) / 2
                case 4:
                    let pa = abs(b - c), pb = abs(a - c), pc = abs(a + b - 2 * c)
                    out = v + (pa <= pb && pa <= pc ? a : (pb <= pc ? b : c))
                default: return nil
                }
                pixels[y * stride + x] = UInt8(truncatingIfNeeded: out)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        // BGRA in memory = 32-bit little-endian ARGB, premultiplied.
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func png(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
