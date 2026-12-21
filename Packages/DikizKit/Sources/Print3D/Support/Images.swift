import CoreGraphics
import Foundation
import ImageIO

/// A preview image stored inside a file (slicer thumbnail, CAD preview, ...).
public struct EmbeddedImage: Sendable, Equatable {
    public enum Format: String, Sendable { case png, jpeg, qoi, bmp, rgba }
    public var format: Format
    public var width: Int
    public var height: Int
    public var data: Data
    /// Where it came from ("Metadata/plate_1.png", "thumbnail 300x300", ...), shown in the card.
    public var source: String

    public init(format: Format, width: Int = 0, height: Int = 0, data: Data, source: String) {
        self.format = format; self.width = width; self.height = height; self.data = data; self.source = source
    }

    public var pixelArea: Int { width * height }

    /// Decodes the image (ImageIO for PNG/JPEG/BMP, own decoders for QOI and raw RGBA).
    public func cgImage() -> CGImage? {
        switch format {
        case .png, .jpeg, .bmp: return ImageDecoding.decode(data)
        case .qoi: return QOI.decode(data)
        case .rgba: return ImageDecoding.rgbaImage(data, width: width, height: height, bottomUp: true)
        }
    }

    /// Fills in width/height from the image header when the container did not say.
    func withMeasuredSize() -> EmbeddedImage {
        guard width == 0 || height == 0 else { return self }
        var copy = self
        if let size = ImageDecoding.pixelSize(of: self) { copy.width = size.0; copy.height = size.1 }
        return copy
    }
}

enum ImageDecoding {
    static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// Decodes PNG/JPEG/BMP data with ImageIO; nil for anything else or broken data.
    static func decode(_ data: Data) -> CGImage? {
        guard data.count >= 8 else { return nil }
        let options = [kCGImageSourceShouldCache: true] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetCount(src) > 0 else { return nil }
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0, h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        // Refuse absurd dimensions before decoding (a 1-KB PNG can declare 100k x 100k).
        guard w > 0, h > 0, w <= 8192, h <= 8192 else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, options)
    }

    static func pixelSize(of image: EmbeddedImage) -> (Int, Int)? {
        switch image.format {
        case .qoi:
            return image.data.withReader { r in
                guard r.matches("qoif", at: 0), let w = r.u32be(4), let h = r.u32be(8) else { return nil }
                return (Int(w), Int(h))
            }
        case .rgba: return nil
        default:
            guard let src = CGImageSourceCreateWithData(image.data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
            else { return nil }
            return (w, h)
        }
    }

    /// Builds an image from 8-bit RGBA pixels (straight alpha). `bottomUp` flips rows.
    static func rgbaImage(_ pixels: Data, width: Int, height: Int, bottomUp: Bool) -> CGImage? {
        guard width > 0, height > 0, width <= 8192, height <= 8192, pixels.count >= width * height * 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeBytes { src in
            let s = src.bindMemory(to: UInt8.self)
            for y in 0..<height {
                let sy = bottomUp ? height - 1 - y : y
                for x in 0..<width {
                    let si = (sy * width + x) * 4, di = (y * width + x) * 4
                    let a = UInt16(s[si + 3])
                    // premultiply
                    buffer[di] = UInt8((UInt16(s[si]) * a + 127) / 255)
                    buffer[di + 1] = UInt8((UInt16(s[si + 1]) * a + 127) / 255)
                    buffer[di + 2] = UInt8((UInt16(s[si + 2]) * a + 127) / 255)
                    buffer[di + 3] = UInt8(a)
                }
            }
        }
        return makeImage(premultipliedRGBA: buffer, width: width, height: height)
    }

    static func makeImage(premultipliedRGBA buffer: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(buffer) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Wraps a Windows DIB (BITMAPINFOHEADER + pixels, as stored in OLE "Preview" streams)
    /// into a BMP file so ImageIO can decode it.
    static func bmpFromDIB(_ dib: Data) -> Data? {
        guard dib.count > 40 else { return nil }
        return dib.withReader { r -> Data? in
            guard let headerSize = r.u32le(0), headerSize >= 12, headerSize <= 124,
                  let bitCount = r.u16le(14) else { return nil }
            let colors = r.u32le(32) ?? 0
            let paletteEntries = bitCount <= 8 ? (colors == 0 ? 1 << Int(bitCount) : Int(min(colors, 256))) : Int(min(colors, 256))
            let compression = r.u32le(16) ?? 0
            let masks = (compression == 3 && headerSize == 40) ? 12 : 0
            let pixelOffset = 14 + Int(headerSize) + masks + paletteEntries * 4
            var out = Data([0x42, 0x4D])
            var size = UInt32(14 + dib.count).littleEndian
            out.append(Data(bytes: &size, count: 4))
            out.append(contentsOf: [0, 0, 0, 0])
            var off = UInt32(pixelOffset).littleEndian
            out.append(Data(bytes: &off, count: 4))
            out.append(dib)
            return out
        }
    }
}

/// Decoder for the "Quite OK Image" format (spec: qoiformat.org, public domain/MIT reference).
/// Written from the specification; used by PrusaSlicer thumbnails in G-code and bgcode.
enum QOI {
    static func decode(_ data: Data, maxPixels: Int = 4096 * 4096) -> CGImage? {
        data.withReader { r -> CGImage? in
            guard r.matches("qoif", at: 0), let w32 = r.u32be(4), let h32 = r.u32be(8) else { return nil }
            let w = Int(w32), h = Int(h32)
            guard w > 0, h > 0, w <= 8192, h <= 8192, w * h <= maxPixels else { return nil }
            let total = w * h
            var out = [UInt8](repeating: 0, count: total * 4)
            var index = [UInt32](repeating: 0, count: 64)   // packed RGBA
            var pr: UInt8 = 0, pg: UInt8 = 0, pb: UInt8 = 0, pa: UInt8 = 255
            var p = 14
            var run = 0
            let end = r.count - 8 // 8-byte end marker
            var px = 0
            while px < total {
                if run > 0 {
                    run -= 1
                } else if p < end {
                    let b1 = r.base[p]; p += 1
                    if b1 == 0xFE {
                        guard p + 3 <= r.count else { break }
                        pr = r.base[p]; pg = r.base[p + 1]; pb = r.base[p + 2]; p += 3
                    } else if b1 == 0xFF {
                        guard p + 4 <= r.count else { break }
                        pr = r.base[p]; pg = r.base[p + 1]; pb = r.base[p + 2]; pa = r.base[p + 3]; p += 4
                    } else {
                        switch b1 >> 6 {
                        case 0:
                            let v = index[Int(b1 & 0x3F)]
                            pr = UInt8(v >> 24); pg = UInt8((v >> 16) & 0xFF); pb = UInt8((v >> 8) & 0xFF); pa = UInt8(v & 0xFF)
                        case 1:
                            pr = pr &+ ((b1 >> 4) & 3) &- 2
                            pg = pg &+ ((b1 >> 2) & 3) &- 2
                            pb = pb &+ (b1 & 3) &- 2
                        case 2:
                            guard p < r.count else { break }
                            let b2 = r.base[p]; p += 1
                            let vg = (b1 & 0x3F) &- 32
                            pr = pr &+ vg &- 8 &+ ((b2 >> 4) & 0x0F)
                            pg = pg &+ vg
                            pb = pb &+ vg &- 8 &+ (b2 & 0x0F)
                        default:
                            run = Int(b1 & 0x3F)
                        }
                    }
                    let h = (Int(pr) * 3 + Int(pg) * 5 + Int(pb) * 7 + Int(pa) * 11) % 64
                    index[h] = UInt32(pr) << 24 | UInt32(pg) << 16 | UInt32(pb) << 8 | UInt32(pa)
                } else {
                    break // truncated: leave the rest transparent
                }
                let o = px * 4
                let a = UInt16(pa)
                out[o] = UInt8((UInt16(pr) * a + 127) / 255)
                out[o + 1] = UInt8((UInt16(pg) * a + 127) / 255)
                out[o + 2] = UInt8((UInt16(pb) * a + 127) / 255)
                out[o + 3] = pa
                px += 1
            }
            return ImageDecoding.makeImage(premultipliedRGBA: out, width: w, height: h)
        }
    }

    /// Minimal encoder (RGB/RGBA runs, index, raw) used by tests to build fixtures.
    static func encode(rgba: [UInt8], width: Int, height: Int) -> Data {
        var out = Data("qoif".utf8)
        func be32(_ v: Int) { out.append(contentsOf: [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]) }
        be32(width); be32(height); out.append(4); out.append(0)
        var index = [UInt32](repeating: 0, count: 64)
        var prev: UInt32 = 0x0000_00FF
        var run = 0
        let total = width * height
        for i in 0..<total {
            let r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2], a = rgba[i * 4 + 3]
            let v = UInt32(r) << 24 | UInt32(g) << 16 | UInt32(b) << 8 | UInt32(a)
            if v == prev {
                run += 1
                if run == 62 || i == total - 1 { out.append(0xC0 | UInt8(run - 1)); run = 0 }
                continue
            }
            if run > 0 { out.append(0xC0 | UInt8(run - 1)); run = 0 }
            let h = (Int(r) * 3 + Int(g) * 5 + Int(b) * 7 + Int(a) * 11) % 64
            if index[h] == v {
                out.append(UInt8(h))
            } else {
                index[h] = v
                if UInt8(prev & 0xFF) == a {
                    out.append(0xFE); out.append(contentsOf: [r, g, b])
                } else {
                    out.append(0xFF); out.append(contentsOf: [r, g, b, a])
                }
            }
            prev = v
        }
        out.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 1])
        return out
    }
}

/// Base64 that tolerates line breaks, comment prefixes and padding noise.
enum Base64Loose {
    static func decode(_ text: [UInt8]) -> Data? {
        // Padding inside (concatenated blocks) is dropped too, then added back at the end.
        var clean = text.filter { c in (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 43 || c == 47 }
        while clean.count % 4 != 0 { clean.append(61) }
        return Data(base64Encoded: Data(clean))
    }
}
