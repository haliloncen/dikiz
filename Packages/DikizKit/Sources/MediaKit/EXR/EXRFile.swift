import COpenEXR
import CoreGraphics
import Foundation

/// An OpenEXR file opened with the vendored OpenEXRCore (all compressions incl. DWAA/DWAB),
/// with its parts, channels and layers. Decoding samples the data window down to the size the
/// caller asks for, so previews and thumbnails never hold more than they show.
let exrOK = exr_result_t(EXR_ERR_SUCCESS.rawValue)

final class EXRFile {
    struct Channel: Equatable { let name: String; let pixelType: Int32; let xSampling: Int; let ySampling: Int }

    /// A displayable layer: channels sharing a prefix ("" = the default layer, "ViewLayer.Combined").
    struct Layer: Equatable {
        let name: String
        var r: String?, g: String?, b: String?, a: String?, y: String?
        /// Fallback for layers with a single arbitrary channel (Z, depth, mask): shown as grey.
        var single: String?
        /// X, Y, Z shown as red, green, blue (normals, positions, motion vectors).
        var isVector = false
        var isDisplayable: Bool { y != nil || r != nil || g != nil || b != nil || single != nil }
        var label: String {
            if !name.isEmpty { return name }
            if isVector { return b == nil ? "XY" : "XYZ" }
            if r == nil && g == nil && b == nil, let y { return y }
            return "RGBA"
        }
    }

    struct Part {
        let index: Int
        let name: String?
        let storage: String
        let isDeep: Bool
        let compression: String
        let dataWindow: (x: Int, y: Int, width: Int, height: Int)
        let displayWindow: (x: Int, y: Int, width: Int, height: Int)
        let channels: [Channel]
        let layers: [Layer]
        let attributes: [(String, String)]
    }

    struct FloatImage {
        let width: Int
        let height: Int
        var rgba: [Float]
        var chunksDecoded = 0
        var chunksFailed = 0
        var timedOut = false
    }

    private var ctxt: exr_context_t?
    let parts: [Part]

    init(url: URL) throws {
        var c: exr_context_t?
        let rv = url.withUnsafeFileSystemRepresentation { path -> exr_result_t in
            guard let path else { return exr_result_t(EXR_ERR_INVALID_ARGUMENT.rawValue) }
            return dikiz_exr_open(path, &c)
        }
        guard rv == exrOK, let c else {
            if c != nil { var cc = c; exr_finish(&cc) }
            throw MediaParseError.invalid("OpenEXR: \(String(cString: exr_get_default_error_message(rv)))")
        }
        ctxt = c
        var count: Int32 = 0
        guard exr_get_count(c, &count) == exrOK, count > 0, count < 10_000 else {
            var cc: exr_context_t? = c; exr_finish(&cc); ctxt = nil
            throw MediaParseError.invalid("no parts")
        }
        parts = (0..<Int(count)).map { EXRFile.readPart(c, $0) }
    }

    deinit { if ctxt != nil { exr_finish(&ctxt) } }

    private static func readPart(_ c: exr_context_t, _ i: Int) -> Part {
        let idx = Int32(i)
        var namePtr: UnsafePointer<CChar>?
        let name = exr_get_name(c, idx, &namePtr) == exrOK ? namePtr.map { String(cString: $0) } : nil
        var storage = EXR_STORAGE_SCANLINE
        _ = exr_get_storage(c, idx, &storage)
        var comp = EXR_COMPRESSION_NONE
        _ = exr_get_compression(c, idx, &comp)
        var dw = exr_attr_box2i_t(), disp = exr_attr_box2i_t()
        _ = exr_get_data_window(c, idx, &dw)
        _ = exr_get_display_window(c, idx, &disp)
        var chlist: UnsafePointer<exr_attr_chlist_t>?
        var channels: [Channel] = []
        if exr_get_channels(c, idx, &chlist) == exrOK, let list = chlist?.pointee, let entries = list.entries {
            for k in 0..<Int(max(0, min(list.num_channels, 4096))) {
                let e = entries[k]
                let n = e.name.str.map { String(cString: $0) } ?? "?"
                channels.append(Channel(name: n, pixelType: Int32(e.pixel_type.rawValue), xSampling: Int(e.x_sampling), ySampling: Int(e.y_sampling)))
            }
        }
        let storageName: String
        switch storage {
        case EXR_STORAGE_SCANLINE: storageName = "scanline"
        case EXR_STORAGE_TILED: storageName = "tiled"
        case EXR_STORAGE_DEEP_SCANLINE: storageName = "deep scanline"
        case EXR_STORAGE_DEEP_TILED: storageName = "deep tiled"
        default: storageName = "unknown"
        }
        func box(_ b: exr_attr_box2i_t) -> (Int, Int, Int, Int) {
            (Int(b.min.x), Int(b.min.y), Int(b.max.x) - Int(b.min.x) + 1, Int(b.max.y) - Int(b.min.y) + 1)
        }
        return Part(index: i, name: name, storage: storageName,
                    isDeep: storage == EXR_STORAGE_DEEP_SCANLINE || storage == EXR_STORAGE_DEEP_TILED,
                    compression: String(cString: dikiz_exr_compression_name(comp)),
                    dataWindow: box(dw), displayWindow: box(disp), channels: channels,
                    layers: layers(of: channels), attributes: attributes(c, idx))
    }

    /// Groups channels by the prefix before the last dot. R/G/B/A/Y (any case, also "red" etc.)
    /// become colour slots; X/Y/Z become red/green/blue when the layer has no colour of its own
    /// (with an X, "Y" is a coordinate, not luminance); a layer with one other channel is shown as grey.
    static let maxLayers = 200

    static func layers(of channels: [Channel]) -> [Layer] {
        var order: [String] = []
        var map: [String: Layer] = [:]
        var others: [String: [String]] = [:]
        for ch in channels where ch.xSampling == 1 && ch.ySampling == 1 {
            let prefix: String, last: String
            if let dot = ch.name.lastIndex(of: ".") {
                prefix = String(ch.name[..<dot]); last = String(ch.name[ch.name.index(after: dot)...])
            } else { prefix = ""; last = ch.name }
            if map[prefix] == nil { map[prefix] = Layer(name: prefix); order.append(prefix) }
            switch last.lowercased() {
            case "r", "red": map[prefix]!.r = ch.name
            case "g", "green": map[prefix]!.g = ch.name
            case "b", "blue": map[prefix]!.b = ch.name
            case "a", "alpha": map[prefix]!.a = ch.name
            case "y", "l", "luminance": map[prefix]!.y = ch.name
            default: others[prefix, default: []].append(ch.name)
            }
        }
        var result: [Layer] = []
        for p in order {
            var l = map[p]!
            var rest = others[p] ?? []
            func take(_ axis: String) -> String? {
                let i = rest.firstIndex { ($0.split(separator: ".").last ?? "").lowercased() == axis }
                return i.map { rest.remove(at: $0) }
            }
            if l.r == nil && l.g == nil && l.b == nil, let y = l.y, y.lowercased().hasSuffix("y"), let x = take("x") {
                l.r = x; l.g = y; l.b = take("z"); l.y = nil
                l.isVector = true
            }
            let hasColour = l.r != nil || l.g != nil || l.b != nil || l.y != nil
            if hasColour {
                result.append(l)
            } else if rest.isEmpty, let a = l.a {
                l.single = a; l.a = nil
                result.append(l)
            } else if rest.count == 1, !p.isEmpty {
                l.single = rest[0]
                result.append(l)
                continue
            }
            // Depth, ids, normals next to (or instead of) a colour layer: one grey layer per channel.
            for n in rest { result.append(Layer(name: n, single: n)) }
            if result.count >= maxLayers { break }
        }
        // The default/combined RGB layer first, then file order.
        func rank(_ l: Layer) -> Int {
            if l.name.isEmpty { return l.isVector ? 3 : 0 }
            if l.name.lowercased().hasSuffix("combined") || l.name.lowercased() == "rgba" { return 1 }
            if l.isVector { return 3 }
            return l.r != nil || l.y != nil ? 2 : 4
        }
        return result.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private static func attributes(_ c: exr_context_t, _ idx: Int32) -> [(String, String)] {
        var count: Int32 = 0
        guard exr_get_attribute_count(c, idx, &count) == exrOK else { return [] }
        var out: [(String, String)] = []
        let skip: Set<String> = ["channels", "compression", "dataWindow", "displayWindow", "lineOrder", "pixelAspectRatio",
                                 "screenWindowCenter", "screenWindowWidth", "name", "type", "chunkCount", "version", "tiles", "preview"]
        for k in 0..<min(count, 200) {
            var ap: UnsafePointer<exr_attribute_t>?
            guard exr_get_attribute_by_index(c, idx, EXR_ATTR_LIST_FILE_ORDER, k, &ap) == exrOK, let a = ap?.pointee,
                  let namePtr = a.name else { continue }
            let name = String(cString: namePtr)
            if skip.contains(name) { continue }
            let value: String
            switch a.type {
            case EXR_ATTR_STRING:
                value = a.string?.pointee.str.map { String(cString: $0) } ?? ""
            case EXR_ATTR_INT: value = "\(a.i)"
            case EXR_ATTR_FLOAT: value = String(format: "%g", a.f)
            case EXR_ATTR_DOUBLE: value = String(format: "%g", a.d)
            case EXR_ATTR_V2F:
                if let v = a.v2f?.pointee { value = String(format: "%g, %g", v.x, v.y) } else { continue }
            case EXR_ATTR_V2I:
                if let v = a.v2i?.pointee { value = "\(v.x), \(v.y)" } else { continue }
            case EXR_ATTR_RATIONAL:
                if let v = a.rational?.pointee { value = "\(v.num)/\(v.denom)" } else { continue }
            case EXR_ATTR_STRING_VECTOR:
                if let v = a.stringvector?.pointee, let strs = v.strings {
                    value = (0..<Int(max(0, min(v.n_strings, 16)))).compactMap { strs[$0].str.map { String(cString: $0) } }.joined(separator: ", ")
                } else { continue }
            default:
                value = a.type_name.map { String(cString: $0) } ?? "?"
            }
            // Attribute strings are metadata, but keep them short in the card.
            out.append((name, value.count > 160 ? String(value.prefix(160)) + "…" : value))
        }
        return out
    }

    /// Decodes `layer` of `part` sampled to fit `maxSide` (long side). Float RGBA.
    func decode(part: Int, layer: Layer, maxSide: Int, seconds: Double) throws -> FloatImage {
        guard let ctxt, part >= 0, part < parts.count else { throw MediaParseError.invalid("part") }
        let p = parts[part]
        if p.isDeep { throw MediaParseError.unsupported(L10n.t("deep data")) }
        let w = p.dataWindow.width, h = p.dataWindow.height
        guard w > 0, h > 0 else { throw MediaParseError.invalid("data window") }
        let scale = min(1.0, Double(maxSide) / Double(max(w, h)))
        let ow = max(1, Int((Double(w) * scale).rounded())), oh = max(1, Int((Double(h) * scale).rounded()))
        var out = [Float](repeating: 0, count: ow * oh * 4)
        var i = 3
        while i < out.count { out[i] = 1; i += 4 }
        let names: [String?]
        var luminance: Int32 = 0
        if let y = layer.y, layer.r == nil && layer.g == nil && layer.b == nil {
            names = [y, nil, nil, layer.a]; luminance = 1
        } else if let s = layer.single {
            names = [s, nil, nil, nil]; luminance = 1
        } else {
            names = [layer.r, layer.g, layer.b, layer.a]
        }
        let cStrings = names.map { $0.map { strdup($0) } ?? nil }
        defer { cStrings.forEach { free($0) } }
        var req = dikiz_exr_decode_request()
        req.part = Int32(part)
        req.channel = (UnsafePointer(cStrings[0]), UnsafePointer(cStrings[1]), UnsafePointer(cStrings[2]), UnsafePointer(cStrings[3]))
        req.luminance = luminance
        req.out_width = Int32(ow)
        req.out_height = Int32(oh)
        req.max_seconds = seconds
        let rv = out.withUnsafeMutableBufferPointer { buf -> exr_result_t in
            req.out = buf.baseAddress
            return dikiz_exr_decode_rgba(ctxt, &req)
        }
        guard rv == exrOK else {
            throw MediaParseError.invalid("OpenEXR: \(String(cString: exr_get_default_error_message(rv)))")
        }
        if req.chunks_decoded == 0 && (req.chunks_failed > 0 || req.timed_out != 0) { throw MediaParseError.invalid(L10n.t("no readable pixel data")) }
        // Channels that do not exist stay 0: a layer with only R and G shows like that, which is fine.
        if layer.r == nil && layer.g == nil && layer.b == nil && luminance == 0 {
            throw MediaParseError.invalid("layer has no colour channels")
        }
        return FloatImage(width: ow, height: oh, rgba: out, chunksDecoded: Int(req.chunks_decoded),
                          chunksFailed: Int(req.chunks_failed), timedOut: req.timed_out != 0)
    }
}

/// Exposure + sRGB transfer to 8-bit, alpha kept (premultiplied for display).
enum EXRToneMap {
    static func srgb(_ v: Float) -> Float {
        if !(v > 0) { return 0 }
        if v >= 1 { return 1 }
        return v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055
    }

    /// 4096-entry lookup of the sRGB curve on [0, 1] (fast path for previews).
    static let lut: [UInt8] = (0..<4096).map { UInt8((srgb(Float($0) / 4095) * 255).rounded()) }

    static func image(_ img: EXRFile.FloatImage, exposure: Float) -> CGImage? {
        let gain = powf(2, exposure)
        let n = img.width * img.height
        var bytes = [UInt8](repeating: 0, count: n * 4)
        img.rgba.withUnsafeBufferPointer { src in
            bytes.withUnsafeMutableBufferPointer { dst in
                for i in 0..<n {
                    // Written as comparisons that are false for NaN: max(NaN, 0) is NaN, and UInt8(NaN) traps.
                    let alpha = src[i * 4 + 3]
                    let a: Float = alpha > 0 ? (alpha < 1 ? alpha : 1) : 0
                    for c in 0..<3 {
                        var v = src[i * 4 + c] * gain * a
                        if !(v > 0) { v = 0 } else if v > 1 { v = 1 }
                        dst[i * 4 + c] = lut[Int(v * 4095)]
                    }
                    dst[i * 4 + 3] = UInt8((a * 255).rounded())
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: img.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Exposure that maps the 99th percentile of luminance near 0.9 (used for thumbnails and as
    /// the "auto" button): HDR renders with sun or lamps are otherwise mostly white.
    static func autoExposure(_ img: EXRFile.FloatImage) -> Float {
        var lum: [Float] = []
        let n = img.width * img.height
        let step = max(1, n / 20_000)
        lum.reserveCapacity(n / step + 1)
        var i = 0
        while i < n {
            let r = img.rgba[i * 4], g = img.rgba[i * 4 + 1], b = img.rgba[i * 4 + 2]
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if l.isFinite && l > 0 { lum.append(l) }
            i += step
        }
        guard !lum.isEmpty else { return 0 }
        lum.sort()
        let p99 = lum[min(lum.count - 1, Int(Float(lum.count) * 0.99))]
        guard p99 > 0 else { return 0 }
        let ev = log2f(0.9 / p99)
        return max(-10, min(10, ev))
    }
}
