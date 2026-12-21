import Compression
import CoreText
import Foundation

/// WOFF 1.0 / WOFF 2.0 container reader (W3C specs). Used for the header facts and the `name`
/// table; CoreText itself loads both formats for rendering.
struct WebFont {
    struct Table: Equatable { let tag: String; let length: Int; let compressedLength: Int }

    var format: String
    var flavor: String
    var tables: [Table] = []
    var totalSfntSize = 0
    var version = ""
    var hasMetadata = false
    var names: [Int: String] = [:]

    static func flavorName(_ v: UInt32) -> String {
        switch v {
        case 0x0001_0000: return "TrueType"
        case 0x4F54_544F: return "OpenType (CFF)"
        case 0x7474_6366: return L10n.t("TrueType collection")
        case 0x7472_7565: return "TrueType (Apple)"
        default: return String(format: "0x%08X", v)
        }
    }

    static func tag(_ v: UInt32) -> String {
        String(decoding: [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)], as: UTF8.self)
    }

    static func parse(_ data: Data) throws -> WebFont {
        if data.hasPrefixBytes(Array("wOFF".utf8)) { return try parseWOFF([UInt8](data)) }
        if data.hasPrefixBytes(Array("wOF2".utf8)) { return try parseWOFF2([UInt8](data)) }
        throw MediaParseError.badMagic("WOFF")
    }

    // MARK: WOFF 1

    static func parseWOFF(_ b: [UInt8]) throws -> WebFont {
        var r = BinaryReader(b)
        try r.skip(4)
        let flavor = try r.u32be()
        _ = try r.u32be() // length
        let numTables = Int(try r.u16be())
        try r.skip(2)
        let totalSfnt = Int(try r.u32be())
        let major = try r.u16be(), minor = try r.u16be()
        let metaOffset = try r.u32be()
        guard numTables > 0, numTables < 1000 else { throw MediaParseError.invalid("table count") }
        var font = WebFont(format: "WOFF", flavor: flavorName(flavor), totalSfntSize: totalSfnt, version: "\(major).\(minor)", hasMetadata: metaOffset != 0)
        try r.seek(44)
        var nameTable: Data?
        for _ in 0..<numTables {
            let tag = tag(try r.u32be())
            let offset = Int(try r.u32be()), compLength = Int(try r.u32be()), origLength = Int(try r.u32be())
            try r.skip(4)
            font.tables.append(Table(tag: tag, length: origLength, compressedLength: compLength))
            if tag == "name" {
                guard offset >= 0, compLength >= 0, offset + compLength <= b.count, origLength <= 16 * 1024 * 1024 else { continue }
                let raw = Data(b[offset..<(offset + compLength)])
                nameTable = compLength < origLength ? zlibInflate(raw, expected: origLength) : raw
            }
        }
        if let nameTable { font.names = parseNameTable([UInt8](nameTable)) }
        return font
    }

    /// zlib-format (RFC 1950) data with a known uncompressed size: skip the 2-byte header and
    /// inflate the raw DEFLATE stream with Compression (COMPRESSION_ZLIB is raw RFC 1951).
    static func zlibInflate(_ data: Data, expected: Int) -> Data? {
        guard expected > 0, expected <= 64 * 1024 * 1024, data.count > 2 else { return nil }
        let src = [UInt8](data.dropFirst(2))
        var out = [UInt8](repeating: 0, count: expected)
        let n = out.withUnsafeMutableBufferPointer { dst in
            src.withUnsafeBufferPointer { s in
                compression_decode_buffer(dst.baseAddress!, expected, s.baseAddress!, s.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == expected ? Data(out) : nil
    }

    // MARK: WOFF 2

    static let knownTags = ["cmap", "head", "hhea", "hmtx", "maxp", "name", "OS/2", "post", "cvt ", "fpgm", "glyf", "loca",
                            "prep", "CFF ", "VORG", "EBDT", "EBLC", "gasp", "hdmx", "kern", "LTSH", "PCLT", "VDMX", "vhea",
                            "vmtx", "BASE", "GDEF", "GPOS", "GSUB", "EBSC", "JSTF", "MATH", "CBDT", "CBLC", "COLR", "CPAL",
                            "SVG ", "sbix", "acnt", "avar", "bdat", "bloc", "bsln", "cvar", "fdsc", "feat", "fmtx", "fvar",
                            "gvar", "hsty", "just", "lcar", "mort", "morx", "opbd", "prop", "trak", "Zapf", "Silf", "Glat",
                            "Gloc", "Feat", "Sill"]

    static func base128(_ r: inout BinaryReader) throws -> Int {
        var v = 0
        for i in 0..<5 {
            let b = try r.u8()
            if i == 0 && b == 0x80 { throw MediaParseError.invalid("UIntBase128 leading zero") }
            if v & 0xFE00_0000 != 0 { throw MediaParseError.invalid("UIntBase128 overflow") }
            v = (v << 7) | Int(b & 0x7F)
            if b & 0x80 == 0 { return v }
        }
        throw MediaParseError.invalid("UIntBase128 too long")
    }

    static func parseWOFF2(_ b: [UInt8]) throws -> WebFont {
        var r = BinaryReader(b)
        try r.skip(4)
        let flavor = try r.u32be()
        _ = try r.u32be()
        let numTables = Int(try r.u16be())
        try r.skip(2)
        let totalSfnt = Int(try r.u32be())
        let totalCompressed = Int(try r.u32be())
        let major = try r.u16be(), minor = try r.u16be()
        let metaOffset = try r.u32be()
        try r.seek(48)
        guard numTables > 0, numTables < 1000 else { throw MediaParseError.invalid("table count") }
        var font = WebFont(format: "WOFF2", flavor: flavorName(flavor), totalSfntSize: totalSfnt, version: "\(major).\(minor)", hasMetadata: metaOffset != 0)
        var streamOffset = 0
        var nameRange: Range<Int>?
        for _ in 0..<numTables {
            let flags = try r.u8()
            let tagIndex = Int(flags & 0x3F)
            let tag = tagIndex == 63 ? Self.tag(try r.u32be()) : (tagIndex < knownTags.count ? knownTags[tagIndex] : "????")
            let transform = Int(flags >> 6)
            let origLength = try base128(&r)
            // glyf/loca are transformed with version 0, every other table with a non-zero version.
            let transformed = (tag == "glyf" || tag == "loca") ? transform == 0 : transform != 0
            let length = transformed ? try base128(&r) : origLength
            font.tables.append(Table(tag: tag, length: origLength, compressedLength: length))
            if tag == "name" && !transformed { nameRange = streamOffset..<(streamOffset + origLength) }
            streamOffset += length
        }
        if flavor == 0x7474_6366 {
            // Collection directory: skip; the stream offset is all we need.
            return font
        }
        let compStart = r.offset
        guard totalCompressed > 0, compStart + totalCompressed <= b.count, streamOffset > 0, streamOffset <= 256 * 1024 * 1024 else {
            throw MediaParseError.truncated
        }
        if let range = nameRange, let stream = brotli(Array(b[compStart..<(compStart + totalCompressed)]), expected: streamOffset),
           range.upperBound <= stream.count {
            font.names = parseNameTable(Array(stream[range]))
        }
        return font
    }

    /// Brotli via Apple's Compression framework.
    static func brotli(_ src: [UInt8], expected: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: expected)
        let n = out.withUnsafeMutableBufferPointer { dst in
            src.withUnsafeBufferPointer { s in
                compression_decode_buffer(dst.baseAddress!, expected, s.baseAddress!, s.count, nil, COMPRESSION_BROTLI)
            }
        }
        return n == expected ? out : nil
    }

    // MARK: name table

    /// nameID -> string, preferring Windows Unicode English, then any Unicode, then Mac Roman.
    static func parseNameTable(_ b: [UInt8]) -> [Int: String] {
        var r = BinaryReader(b)
        guard (try? r.u16be()) != nil, let count = try? r.u16be(), let storage = try? r.u16be() else { return [:] }
        var best: [Int: (Int, String)] = [:]
        for _ in 0..<min(Int(count), 2000) {
            guard let platform = try? r.u16be(), let encoding = try? r.u16be(), let language = try? r.u16be(),
                  let nameID = try? r.u16be(), let length = try? r.u16be(), let offset = try? r.u16be() else { break }
            let start = Int(storage) + Int(offset), end = start + Int(length)
            guard end <= b.count, length > 0 else { continue }
            let raw = Data(b[start..<end])
            let text: String?
            var score: Int
            if platform == 3 || platform == 0 {
                text = String(data: raw, encoding: .utf16BigEndian)
                score = platform == 3 && encoding == 1 ? 3 : 2
                if platform == 3 && language == 0x0409 { score += 2 }
            } else if platform == 1 && encoding == 0 {
                text = String(data: raw, encoding: .macOSRoman)
                score = language == 0 ? 1 : 0
            } else { continue }
            guard let t = text, !t.isEmpty else { continue }
            if best[Int(nameID)] == nil || best[Int(nameID)]!.0 < score { best[Int(nameID)] = (score, t) }
        }
        return best.mapValues { $0.1 }
    }
}
