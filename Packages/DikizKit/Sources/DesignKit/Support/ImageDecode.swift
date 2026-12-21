import Compression
import CoreGraphics
import Foundation
import ImageIO

/// Image decoding with size guards (ImageIO for raster data, CoreGraphics for PDF pages).
public enum ImageDecode {
    /// Largest side we decode at full size; anything larger is downsampled by ImageIO.
    public static let fullDecodeMaxPixels = 64 * 1024 * 1024
    // Images claiming more pixels than this are refused from the header, per use. ImageIO reads
    // about 320 megapixels of PNG per second on an M3 Max, so a thumbnail (2 s limit) spends at
    // most about 0.6 s and the main image of a preview (5 s) about 1.3 s on one image.
    public static let thumbnailMaxSourcePixels = 200_000_000
    public static let previewMaxSourcePixels = 400_000_000
    /// Figures inside a document and page grids: several are decoded for one preview.
    public static let inlineMaxSourcePixels = 100_000_000

    /// Pixel size from the image header without decoding.
    public static func pixelSize(_ data: Data) -> (width: Int, height: Int)? {
        guard !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, w > 0, h > 0 else { return nil }
        return (w, h)
    }

    /// Decodes the first image in `data`, downsampled so its longer side is at most `maxPixel`.
    /// PDF data renders its first page. Returns nil for anything unreadable or larger than
    /// `maxSourcePixels`.
    public static func image(_ data: Data, maxPixel: Int, maxSourcePixels: Int = previewMaxSourcePixels) -> CGImage? {
        guard data.count >= 8, maxPixel > 0 else { return nil }
        if data.starts(with: Array("%PDF".utf8)) { return pdfFirstPage(data, maxPixel: maxPixel) }
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { return nil }
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w > 0, h > 0, w <= maxSourcePixels / h else { return nil }
        if max(w, h) <= maxPixel && w * h <= fullDecodeMaxPixels {
            guard let lazy = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            return rasterized(lazy) ?? lazy
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Decodes now, into our own bitmap. ImageIO images decode on first draw (even with
    /// `ShouldCacheImmediately`), which would move the cost to the main thread.
    static func rasterized(_ image: CGImage) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// First page of a PDF rendered on white, longer side `maxPixel`.
    public static func pdfFirstPage(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              !doc.isEncrypted, doc.numberOfPages >= 1, let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0, box.width < 100_000, box.height < 100_000 else { return nil }
        let scale = CGFloat(maxPixel) / max(box.width, box.height)
        let w = max(1, Int(box.width * scale)), h = max(1, Int(box.height * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    /// Builds a CGImage from straight-alpha RGBA8 pixels.
    public static func rgbaImage(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, pixels.count >= width * height * 4,
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// zlib/gzip inflation with an output cap (Compression framework, raw DEFLATE).
public enum Inflate {
    public enum Failure: Error { case corrupt, tooLarge }

    /// Inflates a zlib stream (2-byte header) of known size.
    public static func zlib(_ input: ArraySlice<UInt8>, expected: Int) throws -> [UInt8] {
        guard expected >= 0 else { throw Failure.corrupt }
        if expected == 0 { return [] }
        guard input.count > 2 else { throw Failure.corrupt }
        let body = Array(input.dropFirst(2))
        var out = [UInt8](repeating: 0, count: expected)
        let written = out.withUnsafeMutableBufferPointer { dst in
            body.withUnsafeBufferPointer { src in
                compression_decode_buffer(dst.baseAddress!, expected, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else { throw Failure.corrupt }
        return out
    }

    /// Inflates raw DEFLATE data of unknown size, stopping at `maxOutput` bytes.
    public static func raw(_ input: [UInt8], maxOutput: Int) throws -> [UInt8] {
        guard !input.isEmpty else { throw Failure.corrupt }
        var out = [UInt8]()
        let chunk = 64 * 1024
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw Failure.corrupt }
        defer { compression_stream_destroy(stream) }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        return try input.withUnsafeBufferPointer { src -> [UInt8] in
            stream.pointee.src_ptr = src.baseAddress!
            stream.pointee.src_size = src.count
            var stalls = 0
            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - stream.pointee.dst_size
                if produced > 0 {
                    if out.count + produced > maxOutput { throw Failure.tooLarge }
                    out.append(contentsOf: UnsafeBufferPointer(start: buffer, count: produced))
                }
                switch status {
                case COMPRESSION_STATUS_END: return out
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && stream.pointee.src_size == 0 { return out } // truncated input
                    stalls = produced == 0 ? stalls + 1 : 0
                    if stalls > 4 { return out }
                default: throw Failure.corrupt
                }
            }
        }
    }

    /// Inflates a gzip member (RFC 1952 header skipped), capped at `maxOutput`.
    public static func gzip(_ input: [UInt8], maxOutput: Int) throws -> [UInt8] {
        var r = ByteReader(input)
        guard (try? r.u8()) == 0x1F, (try? r.u8()) == 0x8B, (try? r.u8()) == 8 else { throw Failure.corrupt }
        let flags = try r.u8()
        try r.skip(6)
        if flags & 4 != 0 { let xlen = Int(try r.u16le()); try r.skip(xlen) }
        if flags & 8 != 0 { while try r.u8() != 0 {} }
        if flags & 16 != 0 { while try r.u8() != 0 {} }
        if flags & 2 != 0 { try r.skip(2) }
        return try raw(Array(input[r.pos...]), maxOutput: maxOutput)
    }
}
