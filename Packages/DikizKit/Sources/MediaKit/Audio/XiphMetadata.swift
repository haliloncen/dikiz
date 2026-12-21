import Foundation

/// Tags, technical facts and cover art of FLAC and Ogg (Vorbis, Opus, FLAC-in-Ogg, Speex) files,
/// read with our own parsers (FLAC metadata blocks, Ogg pages, Vorbis comments and
/// METADATA_BLOCK_PICTURE). AVFoundation plays these files but exposes neither the cover nor
/// clean tags (research F10).
struct XiphMetadata: Equatable {
    struct Picture: Equatable {
        var type: Int
        var mime: String
        var description: String
        var width: Int
        var height: Int
        var data: Data
    }

    var container = ""
    var codec = ""
    var sampleRate = 0
    var channels = 0
    var bitsPerSample = 0
    var totalSamples: UInt64 = 0
    var duration: Double?
    var vendor = ""
    var comments: [(String, String)] = []
    var pictures: [Picture] = []

    static func == (a: XiphMetadata, b: XiphMetadata) -> Bool {
        a.container == b.container && a.codec == b.codec && a.sampleRate == b.sampleRate && a.channels == b.channels
            && a.duration == b.duration && a.vendor == b.vendor && a.pictures == b.pictures
            && a.comments.map { $0.0 + "=" + $0.1 } == b.comments.map { $0.0 + "=" + $0.1 }
    }

    /// Header packets/blocks are read up to this size (covers can be several MB).
    static let maxHeaderBytes = 24 * 1024 * 1024
    static let maxComments = 2000

    func tag(_ key: String) -> String? {
        comments.first { $0.0.uppercased() == key.uppercased() }?.1
    }

    var cover: Picture? {
        pictures.first { $0.type == 3 } ?? pictures.first
    }

    /// Stable text dump for golden tests (picture bytes summarised).
    func dump() -> String {
        var s = "container: \(container)\ncodec: \(codec)\nrate: \(sampleRate)\nchannels: \(channels)\nbits: \(bitsPerSample)\n"
        s += "duration: \(duration.map { String(format: "%.3f", $0) } ?? "-")\nvendor: \(vendor)\n"
        for (k, v) in comments { s += "tag \(k)=\(v)\n" }
        for p in pictures { s += "picture type=\(p.type) mime=\(p.mime) \(p.width)x\(p.height) bytes=\(p.data.count) desc=\(p.description)\n" }
        return s
    }

    // MARK: entry

    static func read(url: URL) throws -> XiphMetadata {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: maxHeaderBytes) ?? Data()
        let size = (try? handle.seekToEnd()) ?? UInt64(head.count)
        var tail = Data()
        if size > UInt64(head.count) {
            let start = size > 65_536 ? size - 65_536 : 0
            try handle.seek(toOffset: start)
            tail = try handle.read(upToCount: 65_536) ?? Data()
        } else {
            tail = head.suffix(65_536)
        }
        return try parse(head: [UInt8](head), tail: [UInt8](tail))
    }

    static func parse(head: [UInt8], tail: [UInt8]) throws -> XiphMetadata {
        var start = 0
        // ID3v2 tag in front of a FLAC stream (some taggers write it).
        if head.hasPrefixBytes(Array("ID3".utf8)), head.count >= 10 {
            let size = (Int(head[6] & 0x7F) << 21) | (Int(head[7] & 0x7F) << 14) | (Int(head[8] & 0x7F) << 7) | Int(head[9] & 0x7F)
            start = 10 + size + ((head[5] & 0x10) != 0 ? 10 : 0)
        }
        if head.hasPrefixBytes(Array("fLaC".utf8), at: start) {
            var m = XiphMetadata(container: "FLAC", codec: "FLAC")
            try m.parseFLACBlocks(head, from: start + 4)
            return m
        }
        if head.hasPrefixBytes(Array("OggS".utf8)) {
            return try parseOgg(head: head, tail: tail)
        }
        throw MediaParseError.badMagic("FLAC/Ogg")
    }

    // MARK: FLAC

    /// Walks FLAC metadata blocks: STREAMINFO, VORBIS_COMMENT, PICTURE.
    mutating func parseFLACBlocks(_ b: [UInt8], from: Int) throws {
        var r = BinaryReader(b, offset: from)
        var sawStreamInfo = false
        for _ in 0..<1024 {
            let header = try r.u8()
            let type = header & 0x7F
            let length = Int(try r.u24be())
            guard length <= r.remaining else {
                if type == 6 || type == 4 { break } // cut by our read limit: keep what we have
                throw MediaParseError.truncated
            }
            let block = Array(try r.take(length))
            switch type {
            case 0: try parseStreamInfo(block); sawStreamInfo = true
            case 4: try parseVorbisComment(block, framing: false)
            case 6: if let p = try? XiphMetadata.parsePicture(block) { pictures.append(p) }
            default: break
            }
            if header & 0x80 != 0 { break }
        }
        if !sawStreamInfo { throw MediaParseError.invalid("FLAC without STREAMINFO") }
    }

    mutating func parseStreamInfo(_ b: [UInt8]) throws {
        guard b.count >= 18 else { throw MediaParseError.truncated }
        // 16 min block, 16 max block, 24 min frame, 24 max frame, then 20 rate, 3 ch-1, 5 bps-1, 36 samples.
        let x = b[10...17].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        sampleRate = Int(x >> 44)
        channels = Int((x >> 41) & 0x7) + 1
        bitsPerSample = Int((x >> 36) & 0x1F) + 1
        totalSamples = x & 0xF_FFFF_FFFF
        if sampleRate > 0 && totalSamples > 0 { duration = Double(totalSamples) / Double(sampleRate) }
    }

    /// Vorbis comment structure (little-endian lengths). Also decodes METADATA_BLOCK_PICTURE and COVERART.
    mutating func parseVorbisComment(_ b: [UInt8], framing: Bool) throws {
        var r = BinaryReader(b)
        let vendorLen = Int(try r.u32le())
        vendor = String(decoding: try r.take(vendorLen), as: UTF8.self)
        let count = Int(try r.u32le())
        for _ in 0..<min(count, XiphMetadata.maxComments) {
            let len = Int(try r.u32le())
            let raw = try r.take(len)
            guard let eq = raw.firstIndex(of: UInt8(ascii: "=")) else { continue }
            let key = String(decoding: raw[raw.startIndex..<eq], as: UTF8.self)
            let valueBytes = raw[(eq + 1)...]
            switch key.uppercased() {
            case "METADATA_BLOCK_PICTURE":
                if let d = Data(base64Encoded: Data(valueBytes), options: .ignoreUnknownCharacters), let p = try? XiphMetadata.parsePicture([UInt8](d)) {
                    pictures.append(p)
                }
            case "COVERART":
                if let d = Data(base64Encoded: Data(valueBytes), options: .ignoreUnknownCharacters) {
                    pictures.append(Picture(type: 3, mime: "image/jpeg", description: "", width: 0, height: 0, data: d))
                }
            default:
                comments.append((key, String(decoding: valueBytes.prefix(4096), as: UTF8.self)))
            }
        }
    }

    /// FLAC PICTURE block (big-endian).
    static func parsePicture(_ b: [UInt8]) throws -> Picture {
        var r = BinaryReader(b)
        let type = Int(try r.u32be())
        let mime = try r.ascii(Int(try r.u32be()))
        let desc = String(decoding: try r.take(Int(try r.u32be())), as: UTF8.self)
        let w = Int(try r.u32be()), h = Int(try r.u32be())
        try r.skip(8)
        let len = Int(try r.u32be())
        let data = try r.data(len)
        return Picture(type: type, mime: mime, description: desc, width: w, height: h, data: data)
    }

    // MARK: Ogg

    static let capture = Array("OggS".utf8)
    static let maxResyncBytes = 1024 * 1024

    struct OggPage { let headerType: UInt8; let granule: Int64; let serial: UInt32; let segments: [Int]; let bodyStart: Int }

    static func readPage(_ b: [UInt8], at offset: Int) throws -> OggPage {
        var r = BinaryReader(b, offset: offset)
        guard try r.ascii(4) == "OggS" else { throw MediaParseError.badMagic("Ogg") }
        _ = try r.u8()
        let type = try r.u8()
        let granule = Int64(bitPattern: try r.u64le())
        let serial = try r.u32le()
        try r.skip(8)
        let n = Int(try r.u8())
        let segs = try r.take(n).map { Int($0) }
        return OggPage(headerType: type, granule: granule, serial: serial, segments: segs, bodyStart: r.offset)
    }

    /// First `maxPackets` packets of the first logical stream.
    static func oggPackets(_ b: [UInt8], maxPackets: Int) throws -> (serial: UInt32, packets: [[UInt8]]) {
        var offset = 0
        var packets: [[UInt8]] = []
        var current: [UInt8] = []
        var serial: UInt32?
        while offset < b.count && packets.count < maxPackets {
            guard let page = try? readPage(b, at: offset) else {
                // Resync on the next capture pattern (damaged page).
                // A page is at most 65,307 bytes, so a file without one this close has no pages left.
                guard let next = Bytes.find(capture, in: b, from: offset + 1, to: offset + maxResyncBytes) else { break }
                offset = next; continue
            }
            let bodyLength = page.segments.reduce(0, +)
            guard page.bodyStart + bodyLength <= b.count else { break }
            if serial == nil { serial = page.serial }
            if page.serial == serial {
                var p = page.bodyStart
                for seg in page.segments {
                    current.append(contentsOf: b[p..<(p + seg)])
                    p += seg
                    if seg < 255 {
                        packets.append(current); current = []
                        if packets.count >= maxPackets { break }
                    }
                }
            }
            offset = page.bodyStart + bodyLength
        }
        if !current.isEmpty && packets.count < maxPackets { packets.append(current) } // cut by the read limit
        guard let s = serial else { throw MediaParseError.badMagic("Ogg") }
        return (s, packets)
    }

    static func parseOgg(head: [UInt8], tail: [UInt8]) throws -> XiphMetadata {
        let (serial, packets) = try oggPackets(head, maxPackets: 3)
        guard let first = packets.first else { throw MediaParseError.truncated }
        var m = XiphMetadata(container: "Ogg")
        var preSkip = 0
        if first.hasPrefixBytes([0x01] + Array("vorbis".utf8)) {
            m.codec = "Vorbis"
            var r = BinaryReader(first, offset: 7)
            _ = try r.u32le()
            m.channels = Int(try r.u8())
            m.sampleRate = Int(try r.u32le())
            if packets.count > 1, packets[1].hasPrefixBytes([0x03] + Array("vorbis".utf8)) {
                try? m.parseVorbisComment(Array(packets[1].dropFirst(7)), framing: true)
            }
        } else if first.hasPrefixBytes(Array("OpusHead".utf8)) {
            m.codec = "Opus"
            var r = BinaryReader(first, offset: 8)
            _ = try r.u8()
            m.channels = Int(try r.u8())
            preSkip = Int(try r.u16le())
            let inputRate = Int(try r.u32le())
            m.sampleRate = inputRate > 0 ? inputRate : 48_000
            if packets.count > 1, packets[1].hasPrefixBytes(Array("OpusTags".utf8)) {
                try? m.parseVorbisComment(Array(packets[1].dropFirst(8)), framing: false)
            }
        } else if first.hasPrefixBytes([0x7F] + Array("FLAC".utf8)) {
            m.codec = "FLAC"
            // 0x7F "FLAC" major minor u16 headers, "fLaC", STREAMINFO block.
            guard first.count >= 13 + 4 + 34 else { throw MediaParseError.truncated }
            try m.parseStreamInfo(Array(first[17...]))
            m.duration = nil
            if packets.count > 1, let t = packets[1].first, t & 0x7F == 4 {
                try? m.parseVorbisComment(Array(packets[1].dropFirst(4)), framing: false)
            }
        } else if first.hasPrefixBytes(Array("Speex   ".utf8)) {
            m.codec = "Speex"
            var r = BinaryReader(first, offset: 36)
            m.sampleRate = Int(try r.u32le())
            try r.skip(12)
            m.channels = Int(try r.u32le())
            if packets.count > 1 { try? m.parseVorbisComment(packets[1], framing: false) }
        } else {
            m.codec = L10n.t("unknown")
        }
        // Duration from the last page of this stream (granule position).
        var last: Int64 = -1
        var i = max(0, tail.count - 27)
        while i >= 0 && i < tail.count {
            if tail[i] == capture[0], tail.hasPrefixBytes(capture, at: i), let page = try? readPage(tail, at: i), page.serial == serial, page.granule > 0 {
                last = page.granule; break
            }
            i -= 1
        }
        if last > 0 {
            if m.codec == "Opus" { m.duration = Double(max(0, last - Int64(preSkip))) / 48_000 } else if m.sampleRate > 0 { m.duration = Double(last) / Double(m.sampleRate) }
        }
        return m
    }
}
