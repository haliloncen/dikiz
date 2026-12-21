import CoreGraphics
import Foundation

/// Aseprite (.aseprite/.ase) reader written from the public file specification
/// (aseprite/docs/ase-file-specs.md); no Aseprite code is used. Decodes the header, layers,
/// palette, tags and composites the first frame (Normal blending).
public struct AsepriteFile {
    public struct Layer: Equatable {
        public var name: String
        public var type: Int          // 0 image, 1 group, 2 tilemap
        public var childLevel: Int
        public var flags: Int
        public var opacity: Int
        public var blendMode: Int
        public var visible: Bool { flags & 1 != 0 }
        public var isBackground: Bool { flags & 8 != 0 }
        public var isReference: Bool { flags & 64 != 0 }
    }

    public struct Tag: Equatable {
        public var name: String
        public var from: Int
        public var to: Int
    }

    public enum Failure: Error, Equatable { case notAseprite, truncated, tooLarge }

    public var width = 0
    public var height = 0
    public var depth = 32
    public var frameCount = 0
    public var flags = 0
    public var transparentIndex = 0
    public var layers: [Layer] = []
    public var tags: [Tag] = []
    public var palette: [UInt32] = []     // RGBA packed as r | g<<8 | b<<16 | a<<24
    public var totalDurationMS = 0
    /// Straight-alpha RGBA8 of frame 0, or nil when it could not be decoded.
    public var firstFrame: [UInt8]?
    public var usesOtherBlendModes = false
    public var tilemapCelsSkipped = 0
    /// True when `maxCelPixels` or `compositeSeconds` ran out and the remaining cels were not drawn.
    public var celsSkippedForBudget = false

    /// Largest canvas we composite (4096 x 4096 px).
    public static let maxPixels = 4096 * 4096
    /// Total cel area decoded for one frame (time and memory bound for crafted files).
    public static let maxCelPixels = 8 * 4096 * 4096
    /// Wall-clock limit for drawing the frame, so a slow or busy Mac still returns a picture
    /// inside the 2 s thumbnail budget.
    static let compositeSeconds = 1.2
    /// Frames walked for layer/tag/duration info (header data); pixels only for frame 0.
    public static let maxFramesWalked = 10_000

    public var colorModeName: String {
        switch depth { case 32: return "RGBA"; case 16: return "Grayscale"; case 8: return "Indexed"; default: return "\(depth)-bit" }
    }

    public static func isAseprite(_ head: [UInt8]) -> Bool {
        head.count >= 6 && head[4] == 0xE0 && head[5] == 0xA5
    }

    /// Parses `bytes`. With `decodePixels` false only metadata is read (fast path for cards).
    public init(bytes: [UInt8], decodePixels: Bool = true) throws {
        guard Self.isAseprite(bytes), bytes.count >= 128 else { throw Failure.notAseprite }
        var r = ByteReader(bytes)
        _ = try r.u32le()
        _ = try r.u16le()
        frameCount = Int(try r.u16le())
        width = Int(try r.u16le())
        height = Int(try r.u16le())
        depth = Int(try r.u16le())
        flags = Int(try r.u32le())
        try r.skip(2 + 4 + 4)
        transparentIndex = Int(try r.u8())
        try r.skip(3)
        let numColors = Int(try r.u16le())
        _ = numColors
        try r.seek(128)
        guard width > 0, height > 0, [8, 16, 32].contains(depth) else { throw Failure.notAseprite }
        let canComposite = decodePixels && width * height <= Self.maxPixels
        var canvas: [UInt8]? = canComposite ? [UInt8](repeating: 0, count: width * height * 4) : nil
        let bpp = depth / 8
        var pendingCels: [PendingCel] = []

        var frame = 0
        frameLoop: while frame < min(frameCount, Self.maxFramesWalked) && !r.atEnd {
          do {
            let frameStart = r.pos
            let frameBytes = Int(try r.u32le())
            let magic = try r.u16le()
            guard magic == 0xF1FA, frameBytes >= 16, frameBytes <= r.count - frameStart else { throw Failure.truncated }
            let oldChunks = Int(try r.u16le())
            totalDurationMS += Int(try r.u16le())
            try r.skip(2)
            let newChunks = Int(try r.u32le())
            let chunks = newChunks == 0 ? oldChunks : newChunks
            let frameEnd = frameStart + frameBytes
            var c = 0
            while c < chunks && r.pos + 6 <= frameEnd {
                let chunkStart = r.pos
                let size = Int(try r.u32le())
                let type = Int(try r.u16le())
                guard size >= 6, size <= frameEnd - chunkStart else { throw Failure.truncated }
                let chunkEnd = chunkStart + size
                if frame == 0 || type == 0x2018 {
                var cr = ByteReader(Array(bytes[(chunkStart + 6)..<chunkEnd]))
                switch type {
                case 0x2004 where frame == 0: // layer
                    let lf = Int(try cr.u16le()), lt = Int(try cr.u16le()), level = Int(try cr.u16le())
                    try cr.skip(4)
                    let blend = Int(try cr.u16le()), opacity = Int(try cr.u8())
                    try cr.skip(3)
                    let name = try Self.string(&cr)
                    layers.append(Layer(name: name, type: lt, childLevel: level, flags: lf, opacity: opacity, blendMode: blend))
                case 0x2019 where frame == 0: // palette
                    let size = Int(try cr.u32le()), first = Int(try cr.u32le()), last = Int(try cr.u32le())
                    try cr.skip(8)
                    guard size <= 65_536, first <= last, last < 65_536 else { break }
                    if palette.count < size { palette += [UInt32](repeating: 0, count: size - palette.count) }
                    for i in first...last {
                        let ef = try cr.u16le()
                        let rr = UInt32(try cr.u8()), gg = UInt32(try cr.u8()), bb = UInt32(try cr.u8()), aa = UInt32(try cr.u8())
                        if ef & 1 != 0 { _ = try Self.string(&cr) }
                        if i < palette.count { palette[i] = rr | gg << 8 | bb << 16 | aa << 24 }
                    }
                case 0x0004, 0x0011: // old palette (only if no new palette)
                    guard frame == 0 else { break }
                    let packets = Int(try cr.u16le())
                    var old = [UInt32](repeating: 0, count: 256)
                    var index = 0
                    for _ in 0..<packets {
                        index += Int(try cr.u8())
                        var n = Int(try cr.u8()); if n == 0 { n = 256 }
                        for _ in 0..<n {
                            var rr = UInt32(try cr.u8()), gg = UInt32(try cr.u8()), bb = UInt32(try cr.u8())
                            if type == 0x0011 { rr = rr * 255 / 63; gg = gg * 255 / 63; bb = bb * 255 / 63 }
                            if index < 256 { old[index] = rr | gg << 8 | bb << 16 | 0xFF << 24 }
                            index += 1
                        }
                    }
                    if palette.isEmpty { palette = Array(old.prefix(min(256, index))) }
                case 0x2018: // tags
                    let n = Int(try cr.u16le())
                    try cr.skip(8)
                    for _ in 0..<min(n, 4096) {
                        let from = Int(try cr.u16le()), to = Int(try cr.u16le())
                        try cr.skip(1 + 2 + 6 + 3 + 1)
                        tags.append(Tag(name: try Self.string(&cr), from: from, to: to))
                    }
                case 0x2005 where frame == 0 && canvas != nil: // cel
                    let layer = Int(try cr.u16le())
                    let x = Int(try cr.i16le()), y = Int(try cr.i16le())
                    let opacity = Int(try cr.u8())
                    let celType = Int(try cr.u16le())
                    let z = Int(try cr.i16le())
                    try cr.skip(5)
                    switch celType {
                    case 0, 2:
                        let w = Int(try cr.u16le()), h = Int(try cr.u16le())
                        guard w > 0, h > 0, w * h <= Self.maxPixels else { break }
                        // Kept compressed; inflated one at a time while compositing, so a small file
                        // full of highly compressible cels cannot exhaust memory.
                        pendingCels.append(PendingCel(layer: layer, x: x, y: y, opacity: opacity, z: z, w: w, h: h,
                                                      compressed: celType == 2, data: cr.bytes[cr.pos...]))
                    case 3: tilemapCelsSkipped += 1
                    default: break // linked cels cannot appear in frame 0
                    }
                default: break
                }
                }
                r.pos = chunkEnd
                c += 1
            }
            r.pos = frameEnd
            frame += 1
          } catch {
            // A damaged later frame keeps what was read; a damaged first frame with nothing
            // usable is an error.
            if frame == 0 && layers.isEmpty && pendingCels.isEmpty { throw Failure.truncated }
            break frameLoop
          }
        }

        // Composite frame 0 bottom-up (layer index + z-index order), skipping hidden layers and
        // children of hidden groups, reference layers and groups themselves.
        if var buffer = canvas {
            var hidden = [Bool](repeating: false, count: layers.count)
            var levelVisible: [Int: Bool] = [:]
            for (i, l) in layers.enumerated() {
                let parentVisible = l.childLevel == 0 ? true : (levelVisible[l.childLevel - 1] ?? true)
                let vis = parentVisible && l.visible && !l.isReference
                levelVisible[l.childLevel] = vis
                hidden[i] = !vis || l.type != 0
            }
            let layerOpacityValid = flags & 1 != 0
            let ordered = pendingCels.enumerated().sorted { a, b in
                let ka = a.element.layer + a.element.z, kb = b.element.layer + b.element.z
                if ka != kb { return ka < kb }
                if a.element.z != b.element.z { return a.element.z < b.element.z }
                return a.offset < b.offset
            }.map(\.element)
            var pixelBudget = Self.maxCelPixels
            let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(Self.compositeSeconds * 1e9)
            for cel in ordered {
                guard cel.layer >= 0, cel.layer < layers.count, !hidden[cel.layer] else { continue }
                let layer = layers[cel.layer]
                if layer.blendMode != 0 { usesOtherBlendModes = true }
                let opacity = cel.opacity * (layerOpacityValid ? layer.opacity : 255) / 255
                // The part of the cel that lands on the canvas.
                let x0 = max(0, -cel.x), x1 = min(cel.w, width - cel.x), y0 = max(0, -cel.y), y1 = min(cel.h, height - cel.y)
                guard opacity > 0, x0 < x1, y0 < y1 else { continue }
                pixelBudget -= cel.w * cel.h
                guard pixelBudget >= 0, DispatchTime.now().uptimeNanoseconds < deadline else { celsSkippedForBudget = true; break }
                let expected = cel.w * cel.h * bpp
                let pixels: [UInt8]
                if cel.compressed {
                    guard let raw = try? Inflate.zlib(cel.data, expected: expected) else { continue }
                    pixels = raw
                } else {
                    pixels = Array(cel.data.prefix(expected))
                }
                guard pixels.count >= expected else { continue }
                if !composite(pixels, cel: cel, rows: y0..<y1, columns: x0..<x1, opacity: opacity, skipTransparentIndex: !layer.isBackground,
                              deadline: deadline, into: &buffer) {
                    celsSkippedForBudget = true
                    break
                }
            }
            canvas = buffer
        }
        firstFrame = canvas
    }

    private struct PendingCel {
        var layer: Int, x: Int, y: Int, opacity: Int, z: Int, w: Int, h: Int
        var compressed: Bool
        var data: ArraySlice<UInt8>
    }

    /// Source-over blend of one cel. `rows`/`columns` are already clipped to the canvas and
    /// `pixels` holds at least w × h × bytes-per-pixel bytes (both checked by the caller).
    /// Returns false when the deadline passed before the last row.
    private func composite(_ pixels: [UInt8], cel: PendingCel, rows: Range<Int>, columns: Range<Int>, opacity: Int, skipTransparentIndex: Bool,
                           deadline: UInt64, into buffer: inout [UInt8]) -> Bool {
        let bpp = depth == 32 ? 4 : depth == 16 ? 2 : 1
        precondition(buffer.count >= width * height * 4 && pixels.count >= cel.w * cel.h * bpp)
        return pixels.withUnsafeBufferPointer { src in
            palette.withUnsafeBufferPointer { pal in
                buffer.withUnsafeMutableBufferPointer { dst in
                    for py in rows {
                        if py & 63 == 63, DispatchTime.now().uptimeNanoseconds >= deadline { return false }
                        var si = (py * cel.w + columns.lowerBound) * bpp
                        var di = ((cel.y + py) * width + cel.x + columns.lowerBound) * 4
                        for _ in columns {
                            defer { si += bpp; di += 4 }
                            let r: Int, g: Int, b: Int
                            var a: Int
                            switch bpp {
                            case 4: r = Int(src[si]); g = Int(src[si + 1]); b = Int(src[si + 2]); a = Int(src[si + 3])
                            case 2: r = Int(src[si]); g = r; b = r; a = Int(src[si + 1])
                            default:
                                let index = Int(src[si])
                                if (skipTransparentIndex && index == transparentIndex) || index >= pal.count { continue }
                                let c = pal[index]
                                r = Int(c & 0xFF); g = Int(c >> 8 & 0xFF); b = Int(c >> 16 & 0xFF); a = Int(c >> 24 & 0xFF)
                            }
                            a = a * opacity / 255
                            if a == 0 { continue }
                            if a == 255 {
                                dst[di] = UInt8(r); dst[di + 1] = UInt8(g); dst[di + 2] = UInt8(b); dst[di + 3] = 255
                                continue
                            }
                            let under = Int(dst[di + 3]) * (255 - a) / 255
                            let out = a + under
                            dst[di] = UInt8(clamping: (r * a + Int(dst[di]) * under) / out)
                            dst[di + 1] = UInt8(clamping: (g * a + Int(dst[di + 1]) * under) / out)
                            dst[di + 2] = UInt8(clamping: (b * a + Int(dst[di + 2]) * under) / out)
                            dst[di + 3] = UInt8(clamping: out)
                        }
                    }
                    return true
                }
            }
        }
    }

    public var firstFrameImage: CGImage? {
        guard let firstFrame else { return nil }
        return ImageDecode.rgbaImage(firstFrame, width: width, height: height)
    }

    static func string(_ r: inout ByteReader) throws -> String {
        let n = Int(try r.u16le())
        return String(decoding: try r.take(n), as: UTF8.self)
    }
}

/// Adobe Swatch Exchange (.ase files that start with "ASEF"): named colours and groups.
public struct SwatchFile {
    public struct Swatch: Equatable {
        public var name: String
        public var model: String
        public var red: Double, green: Double, blue: Double
        public var group: String?
        public var hex: String { String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255)) }
    }
    public enum Failure: Error { case notSwatches }

    public var version = ""
    public var swatches: [Swatch] = []
    public var groups: [String] = []

    public static func isSwatchFile(_ head: [UInt8]) -> Bool { head.hasPrefixBytes(Array("ASEF".utf8)) }

    public init(bytes: [UInt8]) throws {
        guard Self.isSwatchFile(bytes) else { throw Failure.notSwatches }
        var r = ByteReader(bytes, pos: 4)
        let major = try r.u16be(), minor = try r.u16be()
        version = "\(major).\(minor)"
        let blocks = Int(try r.u32be())
        var group: String?
        for _ in 0..<min(blocks, 100_000) {
            guard r.remaining >= 6 else { break }
            let type = try r.u16be()
            let length = Int(try r.u32be())
            guard length >= 0, length <= r.remaining else { break }
            var br = ByteReader(Array(try r.take(length)))
            switch type {
            case 0xC001:
                let name = (try? Self.utf16(&br)) ?? ""
                group = name; groups.append(name)
            case 0xC002:
                group = nil
            case 0x0001:
                let name = (try? Self.utf16(&br)) ?? ""
                guard let model = try? String(decoding: br.take(4), as: UTF8.self) else { continue }
                func f() -> Double { Double((try? br.f32be()) ?? 0) }
                var rgb = (0.0, 0.0, 0.0)
                switch model.trimmingCharacters(in: .whitespaces).uppercased() {
                case "RGB": rgb = (f(), f(), f())
                case "CMYK":
                    let c = f(), m = f(), y = f(), k = f()
                    rgb = ((1 - c) * (1 - k), (1 - m) * (1 - k), (1 - y) * (1 - k))
                case "GRAY": let g = f(); rgb = (g, g, g)
                case "LAB": rgb = Self.labToRGB(f() * 100, f(), f())
                default: continue
                }
                func clamp(_ v: Double) -> Double { v.isFinite ? max(0, min(1, v)) : 0 }
                swatches.append(Swatch(name: name, model: model.trimmingCharacters(in: .whitespaces), red: clamp(rgb.0), green: clamp(rgb.1), blue: clamp(rgb.2), group: group))
            default: break
            }
        }
    }

    static func utf16(_ r: inout ByteReader) throws -> String {
        let n = Int(try r.u16be())
        var units: [UInt16] = []
        for _ in 0..<n { units.append(try r.u16be()) }
        while units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }

    /// CIE L*a*b* (D50) to sRGB, approximate.
    static func labToRGB(_ l: Double, _ a: Double, _ b: Double) -> (Double, Double, Double) {
        let fy = (l + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
        func finv(_ t: Double) -> Double { t * t * t > 0.008856 ? t * t * t : (t - 16.0 / 116) / 7.787 }
        let x = 0.9642 * finv(fx), y = 1.0 * finv(fy), z = 0.8249 * finv(fz)
        var r = 3.1338561 * x - 1.6168667 * y - 0.4906146 * z
        var g = -0.9787684 * x + 1.9161415 * y + 0.0334540 * z
        var bl = 0.0719453 * x - 0.2289914 * y + 1.4052427 * z
        func gamma(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(max(0, v), 1 / 2.4) - 0.055 }
        r = gamma(r); g = gamma(g); bl = gamma(bl)
        return (r, g, bl)
    }

    /// Renders the swatches as a grid image (preview and thumbnail).
    public func gridImage(maxSide: Int = 512) -> CGImage? {
        guard !swatches.isEmpty else { return nil }
        let n = min(swatches.count, 256)
        let cols = Int(ceil(sqrt(Double(n))))
        let rows = Int(ceil(Double(n) / Double(cols)))
        let cell = max(4, maxSide / max(cols, rows))
        let w = cols * cell, h = rows * cell
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let gap = CGFloat(max(1, cell / 16))
        for i in 0..<n {
            let s = swatches[i]
            let c = i % cols, row = i / cols
            ctx.setFillColor(CGColor(srgbRed: s.red, green: s.green, blue: s.blue, alpha: 1))
            ctx.fill(CGRect(x: CGFloat(c * cell) + gap, y: CGFloat(h - (row + 1) * cell) + gap, width: CGFloat(cell) - 2 * gap, height: CGFloat(cell) - 2 * gap))
        }
        return ctx.makeImage()
    }
}
