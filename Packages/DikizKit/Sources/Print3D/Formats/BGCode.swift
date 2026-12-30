import Core
import Foundation

/// Prusa binary G-code (.bgcode), written from the public format specification only
/// (libbgcode is AGPL and is not used or copied). Blocks: file/printer/print/slicer metadata
/// (INI), thumbnails (PNG/JPG/QOI) and G-code (deflate or heatshrink, optional MeatPack).
public enum BGCode {
    public enum BlockType: UInt16 { case fileMetadata = 0, gcode = 1, slicerMetadata = 2, printerMetadata = 3, printMetadata = 4, thumbnail = 5 }

    public struct Block: Sendable {
        public var type: UInt16
        public var compression: UInt16
        public var uncompressedSize: Int
        public var compressedSize: Int
        public var parameters: Data
        public var dataOffset: Int
        public var dataSize: Int { compression == 0 ? uncompressedSize : compressedSize }
    }

    public struct Document: Sendable {
        public var version: UInt32
        public var checksumType: UInt16
        public var blocks: [Block] = []
        public var metadata = GCode.Metadata()
        public var thumbnails: [EmbeddedImage] = []
        public var gcodeBlockCount: Int { blocks.filter { $0.type == BlockType.gcode.rawValue }.count }
        public var compressions: Set<UInt16> = []
        public var encodings: Set<UInt16> = []
    }

    static let maxBlock = 64 * 1024 * 1024
    /// G-code blocks hold 64 KB in practice. Unpacking one needs about eight times its size.
    static let maxGCodeBlock = 16 * 1024 * 1024
    /// Unpacked totals. Slicers write four metadata blocks of up to about 100 KB and a handful of
    /// thumbnails of a few hundred KB; a block that does not fit is skipped without unpacking it.
    static let maxMetadataBytes = 2 * 1024 * 1024
    static let maxMetadataLines = 50_000
    static let maxThumbnailBytes = 16 * 1024 * 1024
    static let maxThumbnails = 16

    public static func read(url: URL) throws -> (Document, Data) {
        let data = try FileReading.mappedForParsing(url, maxBytes: GCode.maxFileBytes)
        return (try parse(data), data)
    }

    /// Walks the block structure and decodes metadata and thumbnails (not the G-code).
    public static func parse(_ data: Data) throws -> Document {
        try parse(data, metadataBytes: maxMetadataBytes, thumbnailBytes: maxThumbnailBytes)
    }

    static func parse(_ data: Data, metadataBytes: Int, thumbnailBytes: Int) throws -> Document {
        try data.withReader { r in
            guard r.matches("GCDE", at: 0) else { throw Print3DError.notRecognized("bgcode magic") }
            guard let version = r.u32le(4), let checksum = r.u16le(8) else { throw Print3DError.truncated("bgcode header") }
            guard version >= 1 && version < 100 else { throw Print3DError.unsupported("bgcode version \(version)") }
            var doc = Document(version: version, checksumType: checksum)
            let checksumSize = checksum == 1 ? 4 : 0
            var p = 10
            while p + 8 <= r.count {
                guard let type = r.u16le(p), let comp = r.u16le(p + 2), let usize = r.u32le(p + 4) else { break }
                var headerSize = 8
                var csize = Int(usize)
                if comp != 0 {
                    guard let c = r.u32le(p + 8) else { throw Print3DError.truncated("bgcode block header") }
                    csize = Int(c); headerSize = 12
                }
                guard type <= 5 else { throw Print3DError.corrupt("bgcode block type \(type)") }
                let paramSize = type == BlockType.thumbnail.rawValue ? 6 : 2
                let paramStart = p + headerSize
                let dataStart = paramStart + paramSize
                let dataSize = comp == 0 ? Int(usize) : csize
                guard Int(usize) <= maxBlock, dataSize >= 0, dataStart + dataSize + checksumSize <= r.count else {
                    throw Print3DError.truncated("bgcode block")
                }
                let params = data.subdata(in: (data.startIndex + paramStart)..<(data.startIndex + dataStart))
                let block = Block(type: type, compression: comp, uncompressedSize: Int(usize), compressedSize: csize,
                                  parameters: params, dataOffset: dataStart)
                doc.blocks.append(block)
                doc.compressions.insert(comp)
                if type == BlockType.gcode.rawValue { doc.encodings.insert(params.withReader { $0.u16le(0) ?? 0 }) }
                p = dataStart + dataSize + checksumSize
                if doc.blocks.count >= 200_000 { break } // 64 KB each in practice: more than any print needs
            }
            var metadataBudget = ByteBudget(metadataBytes), lines = ByteBudget(maxMetadataLines)
            for block in doc.blocks {
                switch block.type {
                case BlockType.fileMetadata.rawValue, BlockType.printerMetadata.rawValue,
                     BlockType.printMetadata.rawValue, BlockType.slicerMetadata.rawValue:
                    guard metadataBudget.take(block.uncompressedSize), let raw = try? payload(of: block, in: data) else { continue }
                    var rest = Substring(String(decoding: raw, as: UTF8.self))
                    while !rest.isEmpty, lines.take(1) {
                        let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
                        let line = rest[..<end]
                        rest = end < rest.endIndex ? rest[rest.index(after: end)...] : ""
                        guard let eq = line.firstIndex(of: "=") else { continue }
                        doc.metadata.apply(key: String(line[..<eq]), value: String(line[line.index(after: eq)...]))
                    }
                default: break
                }
            }
            doc.thumbnails = thumbnails(doc.blocks, in: data, maxBytes: thumbnailBytes)
            if doc.metadata.slicer == nil, let producer = doc.metadata.values["producer"] { doc.metadata.slicer = GCode.cleanSlicer(producer) }
            doc.metadata.thumbnails = doc.thumbnails
            return doc
        }
    }

    /// The thumbnails in file order. When there are too many the largest pictures are kept: one of
    /// them is shown.
    private static func thumbnails(_ blocks: [Block], in data: Data, maxBytes: Int) -> [EmbeddedImage] {
        let formats: [EmbeddedImage.Format] = [.png, .jpeg, .qoi]
        var found: [(image: EmbeddedImage, block: Block)] = blocks.compactMap { block in
            guard block.type == BlockType.thumbnail.rawValue else { return nil }
            let (fmt, w, h) = block.parameters.withReader { (Int($0.u16le(0) ?? 9), Int($0.u16le(2) ?? 0), Int($0.u16le(4) ?? 0)) }
            guard fmt < formats.count else { return nil }
            let format = formats[fmt]
            return (EmbeddedImage(format: format, width: w, height: h, data: Data(),
                                  source: "thumbnail \(w)x\(h) \(format.rawValue.uppercased())"), block)
        }
        var budget = ByteBudget(maxBytes)
        var kept: [Int] = []
        for i in found.indices.sorted(by: { found[$0].image.pixelArea > found[$1].image.pixelArea }).prefix(maxThumbnails) {
            guard budget.take(found[i].block.uncompressedSize), let raw = try? payload(of: found[i].block, in: data) else { continue }
            found[i].image.data = raw
            kept.append(i)
        }
        return kept.sorted().map { found[$0].image }
    }

    /// Decompressed payload of a block.
    static func payload(of block: Block, in data: Data) throws -> Data {
        let start = data.startIndex + block.dataOffset
        let raw = data[start..<(start + block.dataSize)] // a slice: the file stays mapped
        switch block.compression {
        case 0: return Data(raw)
        case 1:
            let out = try Inflate.zlib(raw, maxOutput: block.uncompressedSize, expected: block.uncompressedSize)
            return out
        case 2: return try Heatshrink.decode(raw, windowBits: 11, lookaheadBits: 4, maxOutput: block.uncompressedSize)
        case 3: return try Heatshrink.decode(raw, windowBits: 12, lookaheadBits: 4, maxOutput: block.uncompressedSize)
        default: throw Print3DError.unsupported("bgcode compression \(block.compression)")
        }
    }

    /// Decodes the G-code blocks one after the other into ASCII G-code. Returns false when a block was
    /// damaged or `body` stopped early.
    static func forEachGCodeBlock(_ doc: Document, data: Data, _ body: (Data) -> Bool) -> Bool {
        var complete = true
        var meat = MeatPack()
        for block in doc.blocks where block.type == BlockType.gcode.rawValue {
            guard block.uncompressedSize <= maxGCodeBlock, let raw = try? payload(of: block, in: data) else { complete = false; continue }
            let encoding = block.parameters.withReader { $0.u16le(0) ?? 0 }
            var text = raw
            if encoding != 0 { text = Data(); meat.decode(raw, into: &text) }
            if !body(text) { return false }
        }
        return complete
    }

    /// Toolpath of the whole file; only one decoded block is in memory at a time. nil = no G-code blocks.
    static func toolpath(_ doc: Document, data: Data, minStep: Float, deadline: Deadline) -> Toolpath? {
        let blocks = doc.blocks.filter { $0.type == BlockType.gcode.rawValue }
        guard !blocks.isEmpty else { return nil }
        var reader = ToolpathParser.Reader(minStep: minStep, layerHeight: doc.metadata.layerHeight,
                                           expectedBytes: blocks.reduce(0) { $0 + $1.uncompressedSize })
        var rest = Data() // a line can continue in the next block
        let complete = forEachGCodeBlock(doc, data: data) { text in
            rest.append(text)
            guard !deadline.expired, rest.count < 4 * maxGCodeBlock,
                  let used = rest.withUnsafeBytes({ reader.consume($0, isLast: false, deadline: deadline) }) else { return false }
            rest = Data(rest.suffix(rest.count - used))
            return true
        }
        rest.withUnsafeBytes { _ = reader.consume($0, isLast: true, deadline: deadline) }
        var toolpath = reader.finish()
        if !complete { toolpath.partial = true }
        return toolpath
    }
}

/// Heatshrink (LZSS) decoder, written from the published bitstream description:
/// tag bit 1 = literal byte (8 bits); tag bit 0 = back-reference with an index of
/// `windowBits` bits and a count of `lookaheadBits` bits (both stored minus one), MSB first.
enum Heatshrink {
    static func decode(_ input: Data, windowBits: Int, lookaheadBits: Int, maxOutput: Int) throws -> Data {
        guard (4...15).contains(windowBits), (3...windowBits).contains(lookaheadBits) else { throw Print3DError.unsupported("heatshrink params") }
        var out = [UInt8]()
        out.reserveCapacity(maxOutput)
        input.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            let totalBits = b.count * 8
            var bit = 0
            @inline(__always) func read(_ n: Int) -> Int? {
                guard bit + n <= totalBits else { return nil }
                var v = 0
                for _ in 0..<n {
                    let byte = b[bit >> 3]
                    v = (v << 1) | Int((byte >> (7 - UInt8(bit & 7))) & 1)
                    bit += 1
                }
                return v
            }
            while out.count < maxOutput {
                guard let tag = read(1) else { break }
                if tag == 1 {
                    guard let lit = read(8) else { break }
                    out.append(UInt8(lit))
                } else {
                    guard let idx = read(windowBits), let cnt = read(lookaheadBits) else { break }
                    let offset = idx + 1, count = cnt + 1
                    guard offset <= out.count else { return } // corrupt reference
                    for _ in 0..<count where out.count < maxOutput { out.append(out[out.count - offset]) }
                }
            }
        }
        return Data(out)
    }

    /// Greedy encoder producing the same bitstream (tests/fixtures only).
    static func encode(_ input: Data, windowBits: Int, lookaheadBits: Int) -> Data {
        let src = [UInt8](input)
        var bits: [UInt8] = []
        func put(_ v: Int, _ n: Int) { for k in stride(from: n - 1, through: 0, by: -1) { bits.append(UInt8((v >> k) & 1)) } }
        let window = 1 << windowBits, maxLen = 1 << lookaheadBits
        var i = 0
        while i < src.count {
            var bestLen = 0, bestOff = 0
            let lo = max(0, i - window)
            var j = i - 1
            while j >= lo {
                var l = 0
                while l < maxLen && i + l < src.count && src[j + l] == src[i + l] { l += 1 }
                if l > bestLen { bestLen = l; bestOff = i - j; if l == maxLen { break } }
                j -= 1
            }
            if bestLen >= 2 {
                put(0, 1); put(bestOff - 1, windowBits); put(bestLen - 1, lookaheadBits)
                i += bestLen
            } else {
                put(1, 1); put(Int(src[i]), 8)
                i += 1
            }
        }
        var out = Data()
        var k = 0
        while k < bits.count {
            var byte: UInt8 = 0
            for t in 0..<8 { byte = byte << 1 | (k + t < bits.count ? bits[k + t] : 0) }
            out.append(byte)
            k += 8
        }
        return out
    }
}

/// MeatPack decoder (4-bit packing of common G-code characters), from the algorithm's
/// public description: table 0-9 '.', ' ' (or 'E' in no-spaces mode), '\n', 'G', 'X'; 0xF =
/// full byte follows; 0xFF 0xFF + command byte toggles packing / no-spaces.
struct MeatPack {
    static let table: [UInt8] = Array("0123456789. \nGX".utf8)
    var packing = false
    var noSpaces = false
    private var signal = 0

    mutating func decode(_ input: Data, into out: inout Data) {
        let b = [UInt8](input)
        var i = 0
        var buffer = [UInt8]()
        buffer.reserveCapacity(b.count * 2)
        @inline(__always) func char(_ code: UInt8) -> UInt8 {
            if code == 11 && noSpaces { return 69 } // 'E'
            return MeatPack.table[Int(code)]
        }
        while i < b.count {
            let byte = b[i]
            if byte == 0xFF {
                if i + 2 < b.count && b[i + 1] == 0xFF {
                    switch b[i + 2] {
                    case 251: packing = true
                    case 250: packing = false
                    case 247: noSpaces = true
                    case 246: noSpaces = false
                    case 249: packing = false; noSpaces = false
                    default: break
                    }
                    i += 3
                    continue
                }
            }
            if !packing { buffer.append(byte); i += 1; continue }
            let lo = byte & 0x0F, hi = byte >> 4
            i += 1
            if lo == 0x0F && hi == 0x0F {
                if i < b.count { buffer.append(b[i]); i += 1 }
                if i < b.count { buffer.append(b[i]); i += 1 }
            } else if lo == 0x0F {
                if i < b.count { buffer.append(b[i]); i += 1 }
                buffer.append(char(hi))
            } else if hi == 0x0F {
                buffer.append(char(lo))
                if i < b.count { buffer.append(b[i]); i += 1 }
            } else {
                buffer.append(char(lo)); buffer.append(char(hi))
            }
        }
        out.append(contentsOf: buffer)
    }

    /// Encoder for tests: packs a G-code string (keeps every character, escapes non-table ones).
    static func encode(_ text: String, noSpaces: Bool = false) -> Data {
        var out: [UInt8] = [0xFF, 0xFF, 251]
        if noSpaces { out += [0xFF, 0xFF, 247] }
        var codes: [(UInt8, UInt8?)] = []  // (nibble, full byte if nibble == 0xF)
        for c in text.utf8 {
            if noSpaces && c == 69 { codes.append((11, nil)); continue }
            if noSpaces && c == 32 { codes.append((0xF, c)); continue }
            if let idx = table.firstIndex(of: c) { codes.append((UInt8(idx), nil)) } else { codes.append((0xF, c)) }
        }
        if codes.count % 2 == 1 { codes.append((12, nil)) } // pad with a newline (harmless)
        var k = 0
        while k < codes.count {
            let a = codes[k], b = codes[k + 1]
            out.append(a.0 | (b.0 << 4))
            if let fa = a.1 { out.append(fa) }
            if let fb = b.1 { out.append(fb) }
            k += 2
        }
        return Data(out)
    }
}
