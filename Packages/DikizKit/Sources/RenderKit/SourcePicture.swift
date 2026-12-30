import Core
import CoreGraphics
import Foundation
import ImageIO

/// The one way to decode a picture that comes from a file (ImageIO). Size, depth and layout are read from the
/// header first, and a picture that would need too much memory is refused before anything is decoded: a small
/// file can declare a picture of any size.
public struct SourcePicture {
    public enum Failure: Error, Equatable {
        /// Not a picture ImageIO reads, or one without a usable size.
        case unreadable
        case tooLarge(width: Int, height: Int)
    }

    /// Memory ImageIO needs to make a small version (measured on macOS 27.3 with 64 megapixel files).
    enum Layout: Equatable {
        /// Reduced row by row or block by block: 10 to 60 MB whatever the size.
        case streamed
        /// Decoded as a whole first, with this many bytes per pixel.
        case whole(Int)
    }

    public let width: Int
    public let height: Int
    /// Bits per component.
    public let depth: Int
    public let frames: Int
    /// Properties of the frame.
    public let properties: [CFString: Any]
    let layout: Layout
    private let source: CGImageSource
    private let index: Int
    /// Only the small version stored in the file may be used.
    private(set) var embeddedOnly = false

    /// Opens frame `index` of `data`. Throws `Failure` for a picture of more than `maxPixels` pixels, or one that
    /// takes more than `maxBytes` to decode, unless the file has a small version of it. PNG has a limit of its own
    /// (`Limits.pngMaxPixels`).
    public static func open(_ data: Data, index: Int = 0, maxPixels: Int = Limits.streamedPictureMaxPixels,
                            maxBytes: Int = Limits.pictureMaxBytes) throws -> SourcePicture {
        var picture = try read(data, index: index)
        guard picture.fits(maxPixels: maxPixels, maxBytes: maxBytes) else {
            guard picture.hasEmbeddedThumbnail(maxPixels: min(maxPixels, maxBytes / 8)) else {
                throw Failure.tooLarge(width: picture.width, height: picture.height)
            }
            picture.embeddedOnly = true
            return picture
        }
        return picture
    }

    /// Width and height from the header, whatever they are.
    public static func pixelSize(_ data: Data) -> (width: Int, height: Int)? {
        (try? read(data)).map { ($0.width, $0.height) }
    }

    /// The header only, whatever the size.
    static func read(_ data: Data, index: Int = 0) throws -> SourcePicture {
        guard data.count >= 8, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) != nil else { throw Failure.unreadable }
        let frames = CGImageSourceGetCount(source)
        guard index >= 0, index < frames, let p = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let height = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { throw Failure.unreadable }
        return SourcePicture(source: source, index: index, width: width, height: height, frames: frames, properties: p, data: data)
    }

    private init(source: CGImageSource, index: Int, width: Int, height: Int, frames: Int, properties: [CFString: Any], data: Data) {
        self.source = source; self.index = index; self.width = width; self.height = height
        self.frames = frames; self.properties = properties
        depth = (properties[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? 8
        layout = PictureHeader.layout(type: CGImageSourceGetType(source) as String? ?? "", data: data, index: index, frames: frames, depth: depth,
                                      upright: ((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) == 1)
    }

    /// `width * height * bytes`, or `Int.max` when that is no number.
    static func size(_ width: Int, _ height: Int, bytes: Int = 1) -> Int {
        let (area, o1) = width.multipliedReportingOverflow(by: height)
        let (total, o2) = area.multipliedReportingOverflow(by: bytes)
        return o1 || o2 ? Int.max : total
    }

    public var pixels: Int { SourcePicture.size(width, height) }
    var isJPEG: Bool { type == "public.jpeg" }
    private var isHEIF: Bool { type == "public.heic" || type == "public.heif" }
    private var type: String? { CGImageSourceGetType(source) as String? }

    /// Memory for decoding the picture at full size.
    public var decodedBytes: Int {
        let plain = (isHEIF ? 8 : 4) * PictureHeader.widening(depth)
        guard case .whole(let bytes) = layout else { return SourcePicture.size(width, height, bytes: plain) }
        return SourcePicture.size(width, height, bytes: max(bytes, plain))
    }

    func fits(maxPixels: Int, maxBytes: Int) -> Bool {
        guard pixels <= maxPixels, type != "public.png" || pixels <= Limits.pngMaxPixels else { return false }
        guard case .whole(let bytes) = layout else { return true }
        return SourcePicture.size(width, height, bytes: bytes) <= maxBytes
    }

    /// HEIF files list the small versions they hold. ImageIO decodes the main picture when it is asked for a small
    /// version that is not there, so the list is read first.
    private func hasEmbeddedThumbnail(maxPixels: Int) -> Bool {
        guard let all = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
              let contents = all[kCGImagePropertyFileContentsDictionary] as? [CFString: Any],
              let images = contents[kCGImagePropertyImages] as? [[CFString: Any]], index < images.count,
              let small = images[index][kCGImagePropertyThumbnailImages] as? [[CFString: Any]], !small.isEmpty else { return false }
        return small.allSatisfy {
            guard let w = ($0[kCGImagePropertyWidth] as? NSNumber)?.intValue, let h = ($0[kCGImagePropertyHeight] as? NSNumber)?.intValue else { return false }
            return w > 0 && h > 0 && SourcePicture.size(w, h) <= maxPixels
        }
    }

    /// The picture with its longer side at most `maxPixel`, decoded now. `upright` applies the stored orientation.
    public func thumbnail(maxPixel: Int, upright: Bool = true) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, index, [
            embeddedOnly ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: upright,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// The picture at full size, decoded when it is drawn; nil when that takes more than `maxBytes`.
    public func image(maxBytes: Int = Limits.pictureMaxBytes) -> CGImage? {
        guard !embeddedOnly, decodedBytes <= maxBytes else { return nil }
        return CGImageSourceCreateImageAtIndex(source, index, nil)
    }
}

/// What the first bytes of a file say about the way ImageIO will decode it.
enum PictureHeader {
    /// 1 for up to 8 bits per component, 2 up to 16, 4 above.
    static func widening(_ depth: Int) -> Int { depth > 16 ? 4 : depth > 8 ? 2 : 1 }

    static func layout(type: String, data: Data, index: Int, frames: Int, depth: Int, upright: Bool) -> SourcePicture.Layout {
        let wide = widening(depth)
        switch type {
        case "public.jpeg", "public.heic", "public.heif", "com.microsoft.bmp": return .streamed
        case "com.adobe.photoshop-image": return depth > 16 ? .whole(16) : .streamed
        case "public.png": return frames > 1 ? .whole(8 * wide) : png(data, upright: upright)
        case "public.tiff": return index == 0 ? tiff(data, depth: depth, upright: upright) : .whole(4 * wide)
        case "org.webmproject.webp": return .whole(frames > 1 ? 16 : webPIsLossy(data) ? 4 : 8)
        case "public.jpeg-2000", "com.truevision.tga-image", "public.pbm": return .whole(4 * wide)
        case "public.radiance", "com.ilm.openexr-image": return .whole(24)
        // GIF, AVIF and everything not measured.
        default: return .whole(8 * wide)
        }
    }

    /// Animated PNGs (also with one frame) are composed on a canvas of their own; interlaced, palette and turned
    /// ones are decoded as a whole.
    static func png(_ data: Data, upright: Bool) -> SourcePicture.Layout {
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> SourcePicture.Layout in
            func u32(_ i: Int) -> Int { Int(UInt32(bigEndian: b.loadUnaligned(fromByteOffset: i, as: UInt32.self))) }
            guard b.count >= 33 else { return .whole(16) }
            let depth = Int(b[24]), palette = b[25] == 3, interlaced = b[28] != 0
            var at = 8, plain = false
            for _ in 0..<4096 where at + 12 <= b.count {
                let type = u32(at + 4)
                if type == 0x6163_544C /* acTL */ { return .whole(8 * widening(depth)) }
                if type == 0x4944_4154 /* IDAT */ { plain = true; break }
                at += 12 + u32(at)
            }
            guard plain else { return .whole(8 * widening(depth)) }
            if depth < 8, !interlaced, upright, !palette || depth == 1 { return .whole(1) }
            return palette || interlaced || !upright ? .whole(4 * widening(depth)) : .streamed
        }
    }

    /// Strips are read one after the other; tiles, separate planes and floating point numbers are not.
    static func tiff(_ data: Data, depth: Int, upright: Bool) -> SourcePicture.Layout {
        let whole = SourcePicture.Layout.whole(4 * widening(depth) - (depth > 16 ? 4 : 0))
        return data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> SourcePicture.Layout in
            guard b.count >= 8 else { return whole }
            let little = b[0] == 0x49
            func u16(_ i: Int) -> Int {
                let v = b.loadUnaligned(fromByteOffset: i, as: UInt16.self)
                return Int(little ? UInt16(littleEndian: v) : UInt16(bigEndian: v))
            }
            func u32(_ i: Int) -> Int {
                let v = b.loadUnaligned(fromByteOffset: i, as: UInt32.self)
                return Int(little ? UInt32(littleEndian: v) : UInt32(bigEndian: v))
            }
            let directory = u32(4)
            guard u16(2) == 42, upright, depth <= 16, directory + 2 <= b.count else { return whole }
            var bits = 1
            for i in 0..<u16(directory) {
                let entry = directory + 2 + i * 12
                guard entry + 12 <= b.count else { return whole }
                switch u16(entry) {
                case 258 where u32(entry + 4) == 1: bits = u16(entry + 8)   // BitsPerSample
                case 258: bits = 8
                case 284 where u16(entry + 8) != 1, 322: return whole       // PlanarConfiguration, TileWidth
                default: break
                }
            }
            return bits < 8 ? .whole(1) : .streamed
        }
    }

    /// Lossy WebP without transparency needs half the memory of the other kinds.
    static func webPIsLossy(_ data: Data) -> Bool {
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Bool in
            var at = 12
            for _ in 0..<64 where at + 8 <= b.count {
                switch b.loadUnaligned(fromByteOffset: at, as: UInt32.self).bigEndian {
                case 0x5650_3820: return true                  // "VP8 "
                case 0x5650_384C, 0x414C_5048: return false    // "VP8L", "ALPH"
                default: break
                }
                let size = Int(UInt32(littleEndian: b.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self)))
                at += 8 + size + (size & 1)
            }
            return false
        }
    }
}

/// What all pictures of one document may cost together. Pictures get smaller once three quarters are used;
/// after that there are placeholders.
public final class PictureBudget {
    /// Memory of the decoded pictures.
    private(set) var bytes: Int
    /// Source pixels, as decoding time: a pixel of a JPEG takes about an eighth of one in a PNG.
    private(set) var work: Int
    /// Kept for small versions.
    private let reserve: Int
    private let lock = NSLock()

    static let smallSide = 512

    /// The default for `work` is about 2 s of PNG decoding.
    public init(bytes: Int = Limits.diagramPictureBytes, work: Int = 400_000_000) {
        self.bytes = bytes; self.work = work; reserve = bytes / 4
    }

    static func work(of picture: SourcePicture) -> Int {
        picture.isJPEG ? picture.pixels / 8 : picture.pixels
    }

    /// Decodes `data` with its longer side at most `maxPixel`, or smaller when little is left. nil for anything
    /// unreadable, larger than `maxPixels` source pixels or beyond the budget.
    public func thumbnail(_ data: Data, maxPixel: Int, maxPixels: Int = Limits.streamedPictureMaxPixels) -> CGImage? {
        guard let picture = try? SourcePicture.open(data, maxPixels: maxPixels), let side = take(picture, maxPixel: maxPixel) else { return nil }
        return picture.thumbnail(maxPixel: side)
    }

    /// Reserves a picture; returns the side to decode it at.
    func take(_ picture: SourcePicture, maxPixel: Int) -> Int? {
        let cost = PictureBudget.work(of: picture)
        lock.lock()
        defer { lock.unlock() }
        guard cost <= work else { return nil }
        for side in [maxPixel, min(maxPixel, PictureBudget.smallSide)] {
            let scale = min(1, Double(side) / Double(max(picture.width, picture.height)))
            let need = Int((Double(picture.width) * scale + 1) * (Double(picture.height) * scale + 1)) * 4
            guard need <= (side > PictureBudget.smallSide ? bytes - reserve : bytes) else { continue }
            bytes -= need
            work -= cost
            return side
        }
        return nil
    }

    /// Reserves a picture drawn by other means.
    public func take(bytes need: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard need <= bytes else { return false }
        bytes -= need
        return true
    }
}
