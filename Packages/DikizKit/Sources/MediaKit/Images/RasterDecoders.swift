import Foundation

// Own decoders for raster formats ImageIO does not read (QOI, PCX, XBM, XPM, WBMP).
// Written from the format specifications; every read is bounds-checked and sizes are capped
// by RGBAImage (64 MP), so malformed files end in an error, never a crash or a hang.

/// QOI, "Quite OK Image Format" (spec: qoiformat.org, public domain/MIT reference).
enum QOIDecoder {
    struct Header: Equatable { let width: Int; let height: Int; let channels: Int; let colorspace: Int }

    static func header(_ bytes: [UInt8]) throws -> Header {
        var r = BinaryReader(bytes)
        guard try r.ascii(4) == "qoif" else { throw MediaParseError.badMagic("QOI") }
        let w = Int(try r.u32be()), h = Int(try r.u32be())
        let ch = Int(try r.u8()), cs = Int(try r.u8())
        guard ch == 3 || ch == 4 else { throw MediaParseError.invalid("channels \(ch)") }
        return Header(width: w, height: h, channels: ch, colorspace: cs)
    }

    static func decode(_ bytes: [UInt8]) throws -> RGBAImage {
        let h = try header(bytes)
        try RGBAImage.checkSize(h.width, h.height)
        // One byte codes at most 62 pixels.
        guard (bytes.count - 14) * 62 >= h.width * h.height else { throw MediaParseError.truncated }
        var img = try RGBAImage(width: h.width, height: h.height)
        var index = [UInt8](repeating: 0, count: 64 * 4)
        var r: UInt8 = 0, g: UInt8 = 0, b: UInt8 = 0, a: UInt8 = 255
        var p = 14
        let end = bytes.count
        var run = 0
        let total = h.width * h.height
        var px = 0
        img.pixels.withUnsafeMutableBufferPointer { out in
            while px < total {
                if run > 0 {
                    run -= 1
                } else {
                    guard p < end else { break }
                    let b1 = bytes[p]; p += 1
                    if b1 == 0xFE {
                        guard p + 3 <= end else { p = end; break }
                        r = bytes[p]; g = bytes[p + 1]; b = bytes[p + 2]; p += 3
                    } else if b1 == 0xFF {
                        guard p + 4 <= end else { p = end; break }
                        r = bytes[p]; g = bytes[p + 1]; b = bytes[p + 2]; a = bytes[p + 3]; p += 4
                    } else {
                        switch b1 >> 6 {
                        case 0:
                            let i = Int(b1 & 0x3F) * 4
                            r = index[i]; g = index[i + 1]; b = index[i + 2]; a = index[i + 3]
                        case 1:
                            r = r &+ ((b1 >> 4) & 3) &- 2
                            g = g &+ ((b1 >> 2) & 3) &- 2
                            b = b &+ (b1 & 3) &- 2
                        case 2:
                            guard p < end else { p = end; break }
                            let b2 = bytes[p]; p += 1
                            let vg = (b1 & 0x3F) &- 32
                            r = r &+ vg &- 8 &+ ((b2 >> 4) & 0x0F)
                            g = g &+ vg
                            b = b &+ vg &- 8 &+ (b2 & 0x0F)
                        default:
                            run = Int(b1 & 0x3F)
                        }
                    }
                    let hash = (Int(r) * 3 + Int(g) * 5 + Int(b) * 7 + Int(a) * 11) % 64 * 4
                    index[hash] = r; index[hash + 1] = g; index[hash + 2] = b; index[hash + 3] = a
                }
                let o = px * 4
                out[o] = r; out[o + 1] = g; out[o + 2] = b; out[o + 3] = a
                px += 1
            }
        }
        if px < total { throw MediaParseError.truncated }
        return img
    }
}

/// ZSoft PCX (versions 0-5): 1/2/4/8-bit palettes, 24-bit (3 planes), 32-bit (4 planes), EGA planar.
enum PCXDecoder {
    struct Header: Equatable {
        let version: Int, encoding: Int, bitsPerPixel: Int, planes: Int, bytesPerLine: Int
        let width: Int, height: Int
    }

    static func header(_ bytes: [UInt8]) throws -> Header {
        var r = BinaryReader(bytes)
        guard try r.u8() == 0x0A else { throw MediaParseError.badMagic("PCX") }
        let version = Int(try r.u8()), encoding = Int(try r.u8()), bpp = Int(try r.u8())
        let xmin = Int(try r.u16le()), ymin = Int(try r.u16le()), xmax = Int(try r.u16le()), ymax = Int(try r.u16le())
        try r.seek(65)
        let planes = Int(try r.u8()), bpl = Int(try r.u16le())
        guard xmax >= xmin, ymax >= ymin else { throw MediaParseError.invalid("window") }
        guard [1, 2, 4, 8].contains(bpp), (1...4).contains(planes), bpl > 0 else { throw MediaParseError.unsupported("PCX \(bpp)x\(planes)") }
        let width = xmax - xmin + 1
        // Every plane has its own line, so one plane's line alone must cover the width.
        guard bpl >= (width * bpp + 7) / 8 else { throw MediaParseError.invalid("bytes per line") }
        return Header(version: version, encoding: encoding, bitsPerPixel: bpp, planes: planes, bytesPerLine: bpl,
                      width: width, height: ymax - ymin + 1)
    }

    static func decode(_ bytes: [UInt8]) throws -> RGBAImage {
        let h = try header(bytes)
        try RGBAImage.checkSize(h.width, h.height)
        let lineBytes = h.planes * h.bytesPerLine
        // Two bytes code at most 63; uncompressed data needs every byte.
        guard h.encoding == 1 ? (bytes.count - 128) * 63 >= lineBytes * h.height * 2 : bytes.count - 128 >= lineBytes * h.height else {
            throw MediaParseError.truncated
        }
        var img = try RGBAImage(width: h.width, height: h.height)
        // Palettes: 16-colour EGA palette in the header, 256-colour palette after a 0x0C marker at the end.
        var palette16: [(UInt8, UInt8, UInt8)] = (0..<16).map { i in (bytes[16 + i * 3], bytes[17 + i * 3], bytes[18 + i * 3]) }
        if h.bitsPerPixel == 1 && h.planes == 1 { palette16[0] = (0, 0, 0); palette16[1] = (255, 255, 255) }
        var palette256: [(UInt8, UInt8, UInt8)]? = nil
        if h.bitsPerPixel == 8 && h.planes == 1 {
            if bytes.count >= 128 + 769, bytes[bytes.count - 769] == 0x0C {
                let base = bytes.count - 768
                palette256 = (0..<256).map { i in (bytes[base + i * 3], bytes[base + i * 3 + 1], bytes[base + i * 3 + 2]) }
            } else {
                palette256 = (0..<256).map { i in (UInt8(i), UInt8(i), UInt8(i)) }
            }
        }
        var p = 128
        let dataEnd = palette256 != nil && bytes.count >= 128 + 769 && bytes[bytes.count - 769] == 0x0C ? bytes.count - 769 : bytes.count
        var line = [UInt8](repeating: 0, count: lineBytes)
        for y in 0..<h.height {
            // RLE (encoding 1) or raw (encoding 0) scanline of all planes.
            var i = 0
            while i < lineBytes {
                guard p < dataEnd else { throw MediaParseError.truncated }
                let b = bytes[p]; p += 1
                if h.encoding == 1 && b >= 0xC0 {
                    let count = Int(b & 0x3F)
                    guard p < dataEnd else { throw MediaParseError.truncated }
                    let v = bytes[p]; p += 1
                    var k = 0
                    while k < count && i < lineBytes { line[i] = v; i += 1; k += 1 }
                } else {
                    line[i] = b; i += 1
                }
            }
            for x in 0..<h.width {
                switch (h.bitsPerPixel, h.planes) {
                case (8, 1):
                    let c = palette256![Int(line[x])]
                    img.set(x, y, c.0, c.1, c.2)
                case (8, 3), (8, 4):
                    let r = line[x], g = line[h.bytesPerLine + x], b = line[2 * h.bytesPerLine + x]
                    let a: UInt8 = h.planes == 4 ? line[3 * h.bytesPerLine + x] : 255
                    img.set(x, y, r, g, b, a)
                case (1, _):
                    var idx = 0
                    for plane in 0..<h.planes {
                        let byte = line[plane * h.bytesPerLine + x / 8]
                        idx |= Int((byte >> (7 - UInt8(x % 8))) & 1) << plane
                    }
                    let c = palette16[idx & 15]
                    img.set(x, y, c.0, c.1, c.2)
                case (2, 1), (4, 1):
                    let bpp = h.bitsPerPixel
                    let bit = x * bpp
                    let byte = line[bit / 8]
                    let shift = 8 - bpp - (bit % 8)
                    let idx = Int((byte >> UInt8(shift)) & UInt8((1 << bpp) - 1))
                    let c = palette16[idx & 15]
                    img.set(x, y, c.0, c.1, c.2)
                default:
                    throw MediaParseError.unsupported("PCX \(h.bitsPerPixel)x\(h.planes)")
                }
            }
        }
        return img
    }
}

/// X BitMap (C source, X10 `short` and X11 `char` arrays). 1 = foreground (black).
/// Parsed on bytes, so LF, CRLF and CR files all work.
enum XBMDecoder {
    static func decode(_ b: [UInt8]) throws -> RGBAImage {
        guard let open = b.firstIndex(of: UInt8(ascii: "{")) else {
            throw Bytes.find("#define", in: b) == nil ? MediaParseError.badMagic("XBM") : MediaParseError.truncated
        }
        // The #define lines come first; anything longer than this is not an XBM header.
        let head = String(decoding: b[..<min(open, 64 * 1024)], as: UTF8.self)
        var width: Int?, height: Int?
        for line in head.split(maxSplits: 64, whereSeparator: \.isNewline) {
            let parts = line.split(maxSplits: 3, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 3, parts[0] == "#define" else { continue }
            if parts[1].hasSuffix("_width") { width = Int(parts[2]) }
            if parts[1].hasSuffix("_height") { height = Int(parts[2]) }
        }
        guard let w = width, let h = height else { throw MediaParseError.badMagic("XBM") }
        try RGBAImage.checkSize(w, h)
        let unitBits = head.contains("short") ? 16 : 8
        let unitsPerRow = (w + unitBits - 1) / unitBits
        let needed = unitsPerRow * h
        // Every number takes at least a digit and a separator.
        guard (b.count - open) / 2 >= needed else { throw MediaParseError.truncated }
        var img = try RGBAImage(width: w, height: h, fill: (255, 255, 255, 255))
        var index = 0      // value number
        var p = open + 1
        while index < needed && p < b.count {
            // One number: 0x.. or decimal, up to the next comma or the closing brace.
            var v = 0, digits = 0, hex = false, negative = false
            while p < b.count {
                let c = b[p]
                if c == UInt8(ascii: ",") || c == UInt8(ascii: "}") { break }
                switch c {
                case UInt8(ascii: "0")...UInt8(ascii: "9"): v = (v &* (hex ? 16 : 10)) &+ Int(c - 0x30); digits += 1
                case UInt8(ascii: "x"), UInt8(ascii: "X"): hex = true; v = 0; digits = 0
                case UInt8(ascii: "a")...UInt8(ascii: "f") where hex: v = (v &* 16) &+ Int(c - 0x61 + 10); digits += 1
                case UInt8(ascii: "A")...UInt8(ascii: "F") where hex: v = (v &* 16) &+ Int(c - 0x41 + 10); digits += 1
                case UInt8(ascii: "-"): negative = true
                default: break
                }
                p += 1
            }
            if digits > 0 {
                if negative { v = 0 &- v }
                let y = index / unitsPerRow, x0 = (index % unitsPerRow) * unitBits
                for bit in 0..<min(unitBits, w - x0) where (v >> bit) & 1 == 1 { img.set(x0 + bit, y, 0, 0, 0) }
                index += 1
            }
            if p < b.count, b[p] == UInt8(ascii: "}") { break }
            p += 1
        }
        guard index >= needed else { throw MediaParseError.truncated }
        return img
    }
}

/// X PixMap 3 (C string array). Colours: #RGB/#RRGGBB/#RRRRGGGGBBBB, None and common X11 names.
enum XPMDecoder {
    static func decode(_ bytes: [UInt8]) throws -> RGBAImage {
        guard Bytes.find("XPM", in: bytes) != nil else { throw MediaParseError.badMagic("XPM") }
        let strings = cStrings(in: bytes, limit: 135_000)
        guard let first = strings.first else { throw MediaParseError.truncated }
        let values = String(decoding: first.prefix(200), as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Int($0) }
        guard values.count >= 4 else { throw MediaParseError.invalid("values line") }
        let (w, h, ncolors, cpp) = (values[0], values[1], values[2], values[3])
        guard (1...65535).contains(w), (1...65535).contains(h) else { throw MediaParseError.invalid("size") }
        guard (1...65536).contains(ncolors), (1...8).contains(cpp) else { throw MediaParseError.invalid("colours") }
        guard strings.count >= 1 + ncolors + h else { throw MediaParseError.truncated }
        var img = try RGBAImage(width: w, height: h)
        /// A pixel key is at most 8 bytes, so it fits one integer.
        func key(_ b: ArraySlice<UInt8>) -> UInt64 { b.reduce(0) { $0 << 8 | UInt64($1) } }
        var table: [UInt64: (UInt8, UInt8, UInt8, UInt8)] = [:]
        for s in strings[1...ncolors] where s.count >= cpp {
            table[key(s.prefix(cpp))] = color(fromSpec: String(decoding: s.dropFirst(cpp).prefix(200), as: UTF8.self))
        }
        for y in 0..<h {
            let row = strings[1 + ncolors + y]
            for x in 0..<min(w, row.count / cpp) {
                let at = row.startIndex + x * cpp
                let c = table[key(row[at..<(at + cpp)])] ?? (255, 0, 255, 255)
                img.set(x, y, c.0, c.1, c.2, c.3)
            }
        }
        return img
    }

    /// The contents of every C string literal, in order (escapes \" and \\ handled, comments skipped).
    static func cStrings(in b: [UInt8], limit: Int) -> [ArraySlice<UInt8>] {
        let quote = UInt8(ascii: "\""), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*"), backslash = UInt8(ascii: "\\")
        var out: [ArraySlice<UInt8>] = []
        var i = 0
        while i < b.count && out.count < limit {
            if b[i] == slash, i + 1 < b.count, b[i + 1] == star {
                guard let end = Bytes.find([star, slash], in: b, from: i + 2) else { break }
                i = end + 2
                continue
            }
            guard b[i] == quote else { i += 1; continue }
            let start = i + 1
            var escaped: [UInt8]?     // filled only when the literal has an escape
            i = start
            while i < b.count && b[i] != quote {
                if b[i] == backslash, i + 1 < b.count {
                    if escaped == nil { escaped = Array(b[start..<i]) }
                    i += 1
                }
                escaped?.append(b[i])
                i += 1
            }
            guard i < b.count else { break } // not closed
            out.append(escaped.map { $0[...] } ?? b[start..<i])
            i += 1
        }
        return out
    }

    static func color(fromSpec spec: String) -> (UInt8, UInt8, UInt8, UInt8) {
        // "c #ff0000 m black" -> prefer c, then g, g4, m.
        let parts = spec.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var byKey: [String: String] = [:]
        var i = 0
        while i < parts.count {
            let k = parts[i]
            if ["c", "m", "g", "g4", "s"].contains(k), i + 1 < parts.count {
                var v = parts[i + 1]; i += 2
                while i < parts.count, !["c", "m", "g", "g4", "s"].contains(parts[i]) { v += " " + parts[i]; i += 1 }
                byKey[k] = v
            } else { i += 1 }
        }
        let value = byKey["c"] ?? byKey["g"] ?? byKey["g4"] ?? byKey["m"] ?? "black"
        return parse(value)
    }

    static func parse(_ value: String) -> (UInt8, UInt8, UInt8, UInt8) {
        let v = value.lowercased()
        if v == "none" || v == "transparent" { return (0, 0, 0, 0) }
        if v.hasPrefix("#") {
            let hex = Array(v.dropFirst())
            let n = hex.count / 3
            guard n >= 1, n <= 4, hex.count == n * 3 else { return (255, 0, 255, 255) }
            func comp(_ i: Int) -> UInt8 {
                // UInt32 also refuses a sign ("#-1-1-1" would give a negative component).
                guard let x = UInt32(String(hex[(i * n)..<(i * n + n)]), radix: 16) else { return 0 }
                switch n {
                case 1: return UInt8(x * 17)
                case 2: return UInt8(x)
                case 3: return UInt8(x >> 4)
                default: return UInt8(x >> 8)
                }
            }
            return (comp(0), comp(1), comp(2), 255)
        }
        let key = v.replacingOccurrences(of: " ", with: "")
        if let c = x11[key] { return (c.0, c.1, c.2, 255) }
        if key.hasPrefix("gray") || key.hasPrefix("grey"), let pct = Int(key.dropFirst(4)), pct >= 0, pct <= 100 {
            let g = UInt8((Double(pct) * 2.55).rounded())
            return (g, g, g, 255)
        }
        return (128, 128, 128, 255)
    }

    /// Common X11 colour names (values from the X11 rgb.txt, MIT/X11 licence).
    static let x11: [String: (UInt8, UInt8, UInt8)] = [
        "black": (0, 0, 0), "white": (255, 255, 255), "red": (255, 0, 0), "green": (0, 255, 0), "blue": (0, 0, 255),
        "yellow": (255, 255, 0), "cyan": (0, 255, 255), "magenta": (255, 0, 255), "gray": (190, 190, 190), "grey": (190, 190, 190),
        "darkgray": (169, 169, 169), "darkgrey": (169, 169, 169), "lightgray": (211, 211, 211), "lightgrey": (211, 211, 211),
        "dimgray": (105, 105, 105), "dimgrey": (105, 105, 105), "orange": (255, 165, 0), "brown": (165, 42, 42),
        "pink": (255, 192, 203), "purple": (160, 32, 240), "navy": (0, 0, 128), "navyblue": (0, 0, 128),
        "darkgreen": (0, 100, 0), "darkblue": (0, 0, 139), "darkred": (139, 0, 0), "gold": (255, 215, 0),
        "silver": (192, 192, 192), "maroon": (176, 48, 96), "olive": (128, 128, 0), "teal": (0, 128, 128),
        "violet": (238, 130, 238), "salmon": (250, 128, 114), "tan": (210, 180, 140), "khaki": (240, 230, 140),
        "lightblue": (173, 216, 230), "skyblue": (135, 206, 235), "steelblue": (70, 130, 180), "forestgreen": (34, 139, 34),
        "gray50": (127, 127, 127), "grey50": (127, 127, 127), "beige": (245, 245, 220), "ivory": (255, 255, 240),
        "coral": (255, 127, 80), "tomato": (255, 99, 71), "turquoise": (64, 224, 208), "chocolate": (210, 105, 30),
        "firebrick": (178, 34, 34), "seagreen": (46, 139, 87), "slategray": (112, 128, 144), "slategrey": (112, 128, 144),
        "lightyellow": (255, 255, 224), "darkorange": (255, 140, 0), "orchid": (218, 112, 214), "wheat": (245, 222, 179),
    ]
}

/// WAP bitmap, type 0 (monochrome, 1 = white).
enum WBMPDecoder {
    static func uintvar(_ r: inout BinaryReader) throws -> Int {
        var v = 0
        for _ in 0..<5 {
            let b = try r.u8()
            v = (v << 7) | Int(b & 0x7F)
            if b & 0x80 == 0 { return v }
        }
        throw MediaParseError.invalid("multi-byte integer")
    }

    static func decode(_ bytes: [UInt8]) throws -> RGBAImage {
        var r = BinaryReader(bytes)
        let type = try uintvar(&r)
        guard type == 0 else { throw MediaParseError.unsupported("WBMP type \(type)") }
        let fix = try r.u8()
        guard fix & 0x9F == 0 else { throw MediaParseError.badMagic("WBMP") }
        let w = try uintvar(&r), h = try uintvar(&r)
        try RGBAImage.checkSize(w, h)
        let rowBytes = (w + 7) / 8
        try r.need(rowBytes * h)
        var img = try RGBAImage(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let byte = bytes[r.offset + y * rowBytes + x / 8]
                let white = (byte >> (7 - UInt8(x % 8))) & 1 == 1
                let v: UInt8 = white ? 255 : 0
                img.set(x, y, v, v, v)
            }
        }
        return img
    }
}
