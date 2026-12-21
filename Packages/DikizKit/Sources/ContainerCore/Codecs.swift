import Compression
import ContainerCoreC
import Foundation
import libzstd

/// Single-stream compressors. Each one decodes as a pull stream with no disk writes and no
/// external programs: gzip through the system zlib, xz/brotli through Apple's Compression, bzip2 through
/// the system libbz2, zstd through the vendored libzstd (BSD), LZ4 frames with an own decoder, and the
/// legacy .lzma / .Z formats through libarchive's built-in raw filters.
public enum Codec: String, Sendable, CaseIterable {
    case gzip, bzip2, xz, lzma, zstd, lz4, brotli, compress

    public var displayName: String {
        switch self {
        case .gzip: return "gzip"
        case .bzip2: return "bzip2"
        case .xz: return "xz"
        case .lzma: return "LZMA"
        case .zstd: return "Zstandard"
        case .lz4: return "LZ4"
        case .brotli: return "Brotli"
        case .compress: return "compress (.Z)"
        }
    }

    /// Codec by magic bytes. Brotli has no magic (extension only); LZMA-alone is a heuristic.
    public static func sniff(_ head: Data) -> Codec? {
        if head.hasPrefixBytes([0x1F, 0x8B]) { return .gzip }
        if head.hasPrefixBytes([0x42, 0x5A, 0x68]), head.count > 3, (0x31...0x39).contains(head.u8(3)) { return .bzip2 }
        if head.hasPrefixBytes([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return .xz }
        if head.hasPrefixBytes([0x28, 0xB5, 0x2F, 0xFD]) { return .zstd }
        if head.count >= 4, head.u8(1) == 0x2A, head.u8(2) == 0x4D, head.u8(3) == 0x18, head.u8(0) & 0xF0 == 0x50 { return .zstd } // skippable frame
        if head.hasPrefixBytes([0x04, 0x22, 0x4D, 0x18]) || head.hasPrefixBytes([0x02, 0x21, 0x4C, 0x18]) { return .lz4 }
        if head.hasPrefixBytes([0x1F, 0x9D]) { return .compress }
        if looksLikeLZMAAlone(head) { return .lzma }
        return nil
    }

    /// LZMA-alone header: properties byte (lc/lp/pb) then a plausible dictionary size and
    /// either "unknown" or a sane uncompressed size.
    static func looksLikeLZMAAlone(_ head: Data) -> Bool {
        guard head.count >= 13 else { return false }
        let props = head.u8(0)
        guard props < 225 else { return false }
        let dict = UInt32(head.u8(1)) | UInt32(head.u8(2)) << 8 | UInt32(head.u8(3)) << 16 | UInt32(head.u8(4)) << 24
        guard dict >= 4096, dict <= 1 << 30, isLZMADictionary(dict) else { return false }
        var size: UInt64 = 0
        for i in 0..<8 { size |= UInt64(head.u8(5 + i)) << (8 * UInt64(i)) }
        return size == UInt64.max || size < 1 << 42
    }

    /// Encoders write 2^n or 2^n + 2^(n-1) (xz-utils uses the same test for .lzma files).
    private static func isLZMADictionary(_ d: UInt32) -> Bool {
        let low = d & (~d &+ 1)
        return d == low || d == low &* 3
    }

    /// Codec from a file extension (used for brotli and as a hint).
    public static func forExtension(_ ext: String) -> Codec? {
        switch ext.lowercased() {
        case "gz", "tgz", "gzip", "cpgz": return .gzip
        case "bz2", "tbz", "tbz2", "bz": return .bzip2
        case "xz", "txz": return .xz
        case "lzma", "tlz": return .lzma
        case "zst", "tzst", "zstd": return .zstd
        case "lz4", "tlz4": return .lz4
        case "br": return .brotli
        case "z", "taz": return .compress
        default: return nil
        }
    }

    /// A decoding stream over `upstream`. Past `deadline` its reads throw `.budgetExceeded`, also
    /// while a crafted file makes it cross endless empty members or frames.
    public func decoder(over upstream: ByteStream, deadline: Date? = nil) throws -> ByteStream {
        switch self {
        case .gzip: return try GzipDecoder(upstream, deadline: deadline)
        case .xz: return CompressionDecoder(upstream, algorithm: COMPRESSION_LZMA, restartMagic: [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00], deadline: deadline)
        case .brotli: return CompressionDecoder(upstream, algorithm: COMPRESSION_BROTLI, restartMagic: nil, deadline: deadline)
        case .bzip2: return Bzip2Decoder(upstream, deadline: deadline)
        case .zstd: return try ZstdDecoder(upstream, deadline: deadline)
        case .lz4: return LZ4FrameDecoder(upstream, deadline: deadline)
        case .lzma: return try LibarchiveFilterDecoder(upstream, filter: .lzma, deadline: deadline)
        case .compress: return try LibarchiveFilterDecoder(upstream, filter: .compress, deadline: deadline)
        }
    }
}

// MARK: - Shared read loop

/// Read loop of the decoders below. A subclass decodes some input into the given space in `step` and
/// returns the bytes it wrote. One read may cross any number of empty members, so the deadline is
/// checked on every pass. Bytes decoded before an error are handed out first; the error follows on the
/// next read.
class PullDecoder: ByteStream {
    let input: StreamReader
    private let deadline: Date?
    var finished = false
    private var pendingError: Error?
    private static let maxChunk = 1 << 20
    var sourceConsumed: UInt64 { input.sourceConsumed }

    init(input upstream: ByteStream, deadline: Date?) {
        input = StreamReader(upstream)
        self.deadline = deadline
    }

    func step(_ dst: UnsafeMutableRawBufferPointer) throws -> Int { fatalError("subclass") }

    final func read(max: Int) throws -> Data {
        if let e = pendingError { throw e }
        guard !finished, max > 0 else { return Data() }
        let capacity = min(max, Self.maxChunk)
        var out = Data(count: capacity)
        var made = 0
        do {
            try out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                while made < capacity && !finished {
                    try checkDeadline(deadline)
                    made += try step(UnsafeMutableRawBufferPointer(rebasing: dst[made...]))
                }
            }
        } catch {
            pendingError = error
            if made == 0 { throw error }
        }
        // A copy when little was decoded, so the caller does not keep the whole chunk alive.
        return made == capacity ? out : made < capacity / 2 ? out.subdata(in: 0..<made) : out.prefix(made)
    }
}

// MARK: - Apple Compression (raw DEFLATE, xz, brotli)

/// Wraps a `compression_stream` and pulls input from a `StreamReader`.
final class CompressionDecoder: PullDecoder {
    private let algorithm: compression_algorithm
    private let restartMagic: [UInt8]?
    private let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    private var live = false
    private var betweenMembers = false
    private var finalize = false

    init(_ upstream: ByteStream, algorithm: compression_algorithm, restartMagic: [UInt8]?, deadline: Date? = nil) {
        self.algorithm = algorithm
        self.restartMagic = restartMagic
        super.init(input: upstream, deadline: deadline)
    }

    deinit {
        if live { compression_stream_destroy(stream) }
        stream.deallocate()
    }

    override func step(_ dst: UnsafeMutableRawBufferPointer) throws -> Int {
        if betweenMembers { try nextMember(); return 0 }
        if !live {
            guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
                throw ContainerError.corrupt("decoder init")
            }
            live = true
            finalize = false
        }
        var status = COMPRESSION_STATUS_OK
        var consumed = 0, made = 0, atEnd = false
        try input.consumeBuffered { src in
            atEnd = src.isEmpty
            let dummy: UInt8 = 0
            withUnsafePointer(to: dummy) { dp in
                stream.pointee.src_ptr = src.baseAddress?.assumingMemoryBound(to: UInt8.self) ?? dp
                stream.pointee.src_size = src.count
                stream.pointee.dst_ptr = dst.baseAddress!.assumingMemoryBound(to: UInt8.self)
                stream.pointee.dst_size = dst.count
                status = compression_stream_process(stream, atEnd || finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                consumed = src.count - stream.pointee.src_size
                made = dst.count - stream.pointee.dst_size
            }
            return consumed
        }
        switch status {
        case COMPRESSION_STATUS_END:
            compression_stream_destroy(stream)
            live = false
            betweenMembers = true
        case COMPRESSION_STATUS_OK:
            // No progress: it wants more input than is buffered, or the data ends early.
            if consumed == 0 && made == 0 {
                if atEnd || finalize { throw ContainerError.truncated }
                finalize = try !input.fillMore()
            }
        default:
            throw ContainerError.corrupt("compressed data")
        }
        return made
    }

    /// After a member ends: concatenated xz streams, or zero padding (multiples of 4 bytes) between them.
    private func nextMember() throws {
        guard let magic = restartMagic else { finished = true; return }
        let padding = try input.peek(4)
        if padding.count == 4 && padding.allSatisfy({ $0 == 0 }) { try input.skip(4); return }
        if try input.peek(magic.count).hasPrefixBytes(magic) { betweenMembers = false } else { finished = true }
    }
}

// MARK: - gzip (system zlib)

/// Metadata of the first gzip member (for the single-file card).
public struct GzipInfo: Sendable, Equatable {
    public var originalName: String?
    public var comment: String?
    public var modified: Date?
    public var os: UInt8 = 255
    public var members = 0
}

/// gzip = header + raw DEFLATE + CRC32/ISIZE trailer; several members may follow each other.
/// Uses the system zlib: Compression's raw DEFLATE decoder reports all input as consumed at the
/// end of a stream, so the trailer and the next member could not be found.
final class GzipDecoder: PullDecoder {
    private enum Phase { case header, body, trailer }
    private let strm = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private var phase = Phase.header
    private var crc: uLong = 0
    private var memberBytes: UInt32 = 0
    private(set) var info = GzipInfo()

    init(_ upstream: ByteStream, deadline: Date? = nil) throws {
        super.init(input: upstream, deadline: deadline)
        strm.initialize(to: z_stream())
        guard inflateInit2_(strm, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ContainerError.corrupt("zlib init")
        }
    }

    deinit { inflateEnd(strm); strm.deallocate() }

    override func step(_ dst: UnsafeMutableRawBufferPointer) throws -> Int {
        switch phase {
        case .header:
            if info.members > 0, try !input.peek(2).hasPrefixBytes([0x1F, 0x8B]) { finished = true; return 0 }
            try parseHeader(input)
            inflateReset(strm)
            crc = crc32(0, nil, 0)
            memberBytes = 0
            phase = .body
            return 0
        case .body:
            var rc: Int32 = 0
            var made = 0, atEnd = false
            let space = uInt(clamping: dst.count)
            try input.consumeBuffered { src in
                atEnd = src.isEmpty
                let count = uInt(clamping: src.count)
                strm.pointee.next_in = UnsafeMutablePointer(mutating: src.baseAddress?.assumingMemoryBound(to: Bytef.self))
                strm.pointee.avail_in = count
                strm.pointee.next_out = dst.baseAddress!.assumingMemoryBound(to: Bytef.self)
                strm.pointee.avail_out = space
                rc = inflate(strm, Z_NO_FLUSH)
                made = Int(space - strm.pointee.avail_out)
                return Int(count - strm.pointee.avail_in)
            }
            crc = crc32(crc, dst.baseAddress!.assumingMemoryBound(to: Bytef.self), uInt(made))
            memberBytes = memberBytes &+ UInt32(truncatingIfNeeded: made)
            switch rc {
            case Z_STREAM_END: phase = .trailer
            case Z_OK, Z_BUF_ERROR: if atEnd && made == 0 { throw ContainerError.truncated }
            default: throw ContainerError.corrupt("deflate data")
            }
            return made
        case .trailer:
            guard let t = try input.readExactly(8) else { throw ContainerError.truncated }
            guard UInt(t.u32(0)) == UInt(crc), t.u32(4) == memberBytes else { throw ContainerError.corrupt("gzip checksum") }
            phase = .header
            return 0
        }
    }

    private func parseHeader(_ r: StreamReader) throws {
        guard let h = try r.readExactly(10) else { throw ContainerError.truncated }
        guard h.u8(0) == 0x1F, h.u8(1) == 0x8B, h.u8(2) == 8 else { throw ContainerError.corrupt("gzip header") }
        let flags = h.u8(3)
        if flags & 4 != 0 {
            guard let x = try r.readExactly(2) else { throw ContainerError.truncated }
            try r.skip(UInt64(x.u16(0)))
        }
        var name: String?, comment: String?
        if flags & 8 != 0 { name = try readZeroTerminated(r, cap: 4096) }
        if flags & 16 != 0 { comment = try readZeroTerminated(r, cap: 65_536) }
        if flags & 2 != 0 { _ = try r.readExactly(2) }
        if info.members == 0 {
            let mtime = h.u32(4)
            info.originalName = name
            info.comment = comment
            info.modified = mtime == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(mtime))
            info.os = h.u8(9)
        }
        info.members += 1
    }

    private func readZeroTerminated(_ r: StreamReader, cap: Int) throws -> String {
        var bytes = Data()
        while true {
            guard let b = try r.readExactly(1) else { throw ContainerError.truncated }
            if b.u8(0) == 0 { break }
            if bytes.count < cap { bytes.append(b) }
        }
        // RFC 1952: ISO 8859-1; many tools write UTF-8.
        return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) ?? ""
    }
}

// MARK: - bzip2 (system libbz2)

final class Bzip2Decoder: PullDecoder {
    private let strm = UnsafeMutablePointer<bz_stream>.allocate(capacity: 1)
    private var live = false
    private var betweenStreams = false

    init(_ upstream: ByteStream, deadline: Date? = nil) {
        super.init(input: upstream, deadline: deadline)
        strm.initialize(to: bz_stream())
    }

    deinit {
        if live { BZ2_bzDecompressEnd(strm) }
        strm.deallocate()
    }

    override func step(_ dst: UnsafeMutableRawBufferPointer) throws -> Int {
        if betweenStreams {
            betweenStreams = false
            let next = try input.peek(4)
            if next.count < 4 || !next.hasPrefixBytes([0x42, 0x5A, 0x68]) { finished = true; return 0 }
        }
        if !live {
            strm.pointee = bz_stream()
            guard BZ2_bzDecompressInit(strm, 0, 0) == BZ_OK else { throw ContainerError.corrupt("bzip2 init") }
            live = true
        }
        var rc: Int32 = 0
        var consumed = 0, made = 0
        let space = UInt32(clamping: dst.count)
        try input.consumeBuffered { src in
            let count = UInt32(clamping: src.count)
            strm.pointee.next_in = UnsafeMutablePointer(mutating: src.baseAddress?.assumingMemoryBound(to: CChar.self))
            strm.pointee.avail_in = count
            strm.pointee.next_out = dst.baseAddress!.assumingMemoryBound(to: CChar.self)
            strm.pointee.avail_out = space
            rc = BZ2_bzDecompress(strm)
            consumed = Int(count - strm.pointee.avail_in)
            made = Int(space - strm.pointee.avail_out)
            return consumed
        }
        switch rc {
        case BZ_STREAM_END:
            BZ2_bzDecompressEnd(strm)
            live = false
            betweenStreams = true
        case BZ_OK: if consumed == 0 && made == 0 { throw ContainerError.truncated }
        default: throw ContainerError.corrupt("bzip2 data")
        }
        return made
    }
}

// MARK: - zstd (vendored libzstd, BSD-3-Clause)

final class ZstdDecoder: PullDecoder {
    private let ds: OpaquePointer
    private var frameOpen = false

    init(_ upstream: ByteStream, deadline: Date? = nil) throws {
        guard let d = ZSTD_createDStream() else { throw ContainerError.corrupt("zstd init") }
        ds = d
        ZSTD_initDStream(ds)
        // 128 MB window at most (the zstd default limit); bigger frames are refused.
        ZSTD_DCtx_setParameter(ds, ZSTD_d_windowLogMax, 27)
        super.init(input: upstream, deadline: deadline)
    }

    deinit { ZSTD_freeDStream(ds) }

    override func step(_ dst: UnsafeMutableRawBufferPointer) throws -> Int {
        var rc = 0
        var consumed = 0, made = 0, atEnd = false
        try input.consumeBuffered { src in
            atEnd = src.isEmpty
            if atEnd && !frameOpen { return 0 }
            var inBuf = ZSTD_inBuffer(src: src.baseAddress, size: src.count, pos: 0)
            var outBuf = ZSTD_outBuffer(dst: dst.baseAddress!, size: dst.count, pos: 0)
            rc = ZSTD_decompressStream(ds, &outBuf, &inBuf)
            consumed = inBuf.pos
            made = outBuf.pos
            return consumed
        }
        if atEnd && !frameOpen { finished = true; return 0 }
        if ZSTD_isError(rc) != 0 { throw ContainerError.corrupt("zstd data") }
        if consumed == 0 && made == 0 { throw ContainerError.truncated }
        frameOpen = rc != 0
        return made
    }

    /// Frame content size from the first frame header, if recorded.
    static func contentSize(_ head: Data) -> UInt64? {
        head.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> UInt64? in
            guard let base = b.baseAddress else { return nil }
            let v = ZSTD_getFrameContentSize(base, head.count)
            // ZSTD_CONTENTSIZE_UNKNOWN = -1, ZSTD_CONTENTSIZE_ERROR = -2
            return v >= UInt64.max - 1 ? nil : v
        }
    }
}

// MARK: - LZ4 frame format (own decoder, spec: lz4_Frame_format.md / lz4_Block_format.md)

final class LZ4FrameDecoder: PullDecoder {
    private var history = [UInt8]()     // last 64 KB of output (dependent blocks)
    private var pending = [UInt8]()
    private var pendingStart = 0
    private var inFrame = false
    private var legacy = false
    private var dependentBlocks = false
    private var blockChecksum = false
    private var contentChecksum = false
    private var blockMax = 4 << 20
    private(set) var declaredContentSize: UInt64?

    init(_ upstream: ByteStream, deadline: Date? = nil) { super.init(input: upstream, deadline: deadline) }

    override func step(_ dst: UnsafeMutableRawBufferPointer) throws -> Int {
        if pendingStart == pending.count {
            pending = []
            pendingStart = 0
            try nextBlock()
        }
        let k = min(dst.count, pending.count - pendingStart)
        if k > 0 { pending.withUnsafeBytes { dst.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[pendingStart..<(pendingStart + k)])) } }
        pendingStart += k
        return k
    }

    private func nextBlock() throws {
        if !inFrame {
            guard let m = try input.readExactly(4) else { finished = true; return }
            let magic = m.u32(0)
            if magic & 0xFFFF_FFF0 == 0x184D_2A50 {      // skippable frame
                guard let s = try input.readExactly(4) else { throw ContainerError.truncated }
                guard try input.skip(UInt64(s.u32(0))) else { throw ContainerError.truncated }
                return
            }
            if magic == 0x184C_2102 { legacy = true; inFrame = true; blockMax = 8 << 20; return }
            guard magic == 0x184D_2204 else {
                if legacy { finished = true; return }        // trailing data after legacy frames
                throw ContainerError.corrupt("lz4 magic")
            }
            legacy = false
            guard let fd = try input.readExactly(2) else { throw ContainerError.truncated }
            let flg = fd.u8(0), bd = fd.u8(1)
            guard flg >> 6 == 1 else { throw ContainerError.unsupported("lz4 frame version") }
            dependentBlocks = flg & 0x20 == 0
            blockChecksum = flg & 0x10 != 0
            contentChecksum = flg & 0x04 != 0
            let sizeCode = Int((bd >> 4) & 7)
            guard sizeCode >= 4 else { throw ContainerError.corrupt("lz4 block size") }
            blockMax = 1 << (8 + 2 * sizeCode)
            if flg & 0x08 != 0 {
                guard let cs = try input.readExactly(8) else { throw ContainerError.truncated }
                declaredContentSize = cs.u64(0)
            }
            if flg & 0x01 != 0 { guard try input.readExactly(4) != nil else { throw ContainerError.truncated } }
            guard try input.readExactly(1) != nil else { throw ContainerError.truncated }   // header checksum
            inFrame = true
            history.removeAll(keepingCapacity: true)
            return
        }
        guard let sz = try input.readExactly(4) else {
            if legacy { finished = true; return }
            throw ContainerError.truncated
        }
        let raw = sz.u32(0)
        if legacy {
            if raw == 0x184C_2102 { return }                  // next legacy frame
            if raw == 0x184D_2204 || raw & 0xFFFF_FFF0 == 0x184D_2A50 {
                finished = true                                  // mixed legacy/modern frames: stop here
                return
            }
            guard Int(raw) <= LZ4Block.maxCompressedSize(blockMax) else { throw ContainerError.corrupt("lz4 legacy block") }
            guard let block = try input.readExactly(Int(raw)) else { throw ContainerError.truncated }
            pending = try LZ4Block.decode(block, history: [], maxOutput: blockMax)
            return
        }
        if raw == 0 {                                          // EndMark
            if contentChecksum { guard try input.readExactly(4) != nil else { throw ContainerError.truncated } }
            inFrame = false
            return
        }
        let stored = raw & 0x8000_0000 != 0
        let size = Int(raw & 0x7FFF_FFFF)
        guard size <= blockMax else { throw ContainerError.corrupt("lz4 block too big") }
        guard let block = try input.readExactly(size) else { throw ContainerError.truncated }
        if blockChecksum { guard try input.readExactly(4) != nil else { throw ContainerError.truncated } }
        pending = stored ? [UInt8](block) : try LZ4Block.decode(block, history: history, maxOutput: blockMax)
        guard dependentBlocks else { return }
        if pending.count >= 65_536 {
            history = Array(pending.suffix(65_536))
        } else {
            history.append(contentsOf: pending)
            if history.count > 65_536 { history.removeFirst(history.count - 65_536) }
        }
    }
}

/// Adapts a StreamReader back to ByteStream.
final class StreamReaderStream: ByteStream {
    let reader: StreamReader
    init(_ r: StreamReader) { reader = r }
    var sourceConsumed: UInt64 { reader.sourceConsumed }
    func read(max: Int) throws -> Data { try reader.readUpTo(max) }
}

/// LZ4 block decoder (bounds-checked). `history` is the preceding output for dependent blocks.
public enum LZ4Block {
    static func maxCompressedSize(_ n: Int) -> Int { n + n / 255 + 16 }

    public static func decode(_ input: Data, history: [UInt8], maxOutput: Int) throws -> [UInt8] {
        // One input byte stands for at most 255 output bytes, so a tiny block reserves little. The
        // output is one fixed buffer: growing an array while copying out of it copies it every time.
        let base = history.count
        let end = base + min(maxOutput, (input.count + 1) * 255)
        let all = try [UInt8](unsafeUninitializedCapacity: end) { out, written in
            if base > 0 { out.baseAddress!.initialize(from: history, count: base) }
            var o = base
            try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                let s = src.bindMemory(to: UInt8.self)
                let n = s.count
                var i = 0
                /// Length field: 15 in the token means more bytes follow, up to the first one below 255.
                func length(_ nibble: UInt8, _ what: String) throws -> Int {
                    var len = Int(nibble)
                    guard len == 15 else { return len }
                    while true {
                        guard i < n else { throw ContainerError.corrupt(what) }
                        let b = s[i]; i += 1
                        len += Int(b)
                        if b != 255 { return len }
                    }
                }
                while i < n {
                    let token = s[i]; i += 1
                    let lit = try length(token >> 4, "lz4 literal length")
                    guard lit <= n - i else { throw ContainerError.corrupt("lz4 literals") }
                    guard lit <= end - o else { throw ContainerError.corrupt("lz4 output too big") }
                    if lit > 0 { memcpy(out.baseAddress! + o, s.baseAddress! + i, lit) }
                    i += lit
                    o += lit
                    if i == n { break }                         // last sequence: literals only
                    guard i + 2 <= n else { throw ContainerError.corrupt("lz4 offset") }
                    let offset = Int(s[i]) | Int(s[i + 1]) << 8; i += 2
                    guard offset > 0, offset <= o else { throw ContainerError.corrupt("lz4 match offset") }
                    var left = try length(token & 15, "lz4 match length") + 4
                    guard left <= end - o else { throw ContainerError.corrupt("lz4 output too big") }
                    // An overlapping match repeats its pattern: each copy doubles what can be copied next.
                    let from = o - offset
                    while left > 0 {
                        let k = min(left, o - from)
                        memcpy(out.baseAddress! + o, out.baseAddress! + from, k)
                        o += k
                        left -= k
                    }
                }
            }
            written = o
        }
        return base == 0 ? all : Array(all[base...])
    }
}

// MARK: - libarchive raw filters (.lzma alone, .Z)

/// Feeds a ByteStream into libarchive (format "raw", one specific filter). Never enables
/// program-based filters.
final class LibarchiveFilterDecoder: ByteStream {
    enum Filter { case lzma, compress }
    private let bridge: LibarchiveBridge
    private let a: OpaquePointer
    private let deadline: Date?
    private var started = false
    private var finished = false
    var sourceConsumed: UInt64 { bridge.upstream.sourceConsumed }

    init(_ upstream: ByteStream, filter: Filter, deadline: Date? = nil) throws {
        guard let a = archive_read_new() else { throw ContainerError.corrupt("libarchive") }
        self.a = a
        self.deadline = deadline
        bridge = LibarchiveBridge(upstream)
        switch filter {
        case .lzma: archive_read_support_filter_lzma(a)
        case .compress: archive_read_support_filter_compress(a)
        }
        archive_read_support_format_raw(a)
        bridge.attach(a)
        guard archive_read_open1(a) == ARCHIVE_OK else {
            throw failure("open failed")               // deinit frees `a`
        }
    }

    /// The source's own error (a deadline, a short file) when that is why libarchive stopped.
    private func failure(_ fallback: String) -> Error {
        bridge.error ?? ContainerError.corrupt(archive_error_string(a).map { String(cString: $0) } ?? fallback)
    }

    deinit { archive_read_free(a) }

    func read(max: Int) throws -> Data {
        if finished || max <= 0 { return Data() }
        try checkDeadline(deadline)
        if !started {
            var entry: OpaquePointer?
            guard archive_read_next_header(a, &entry) == ARCHIVE_OK else { throw failure("raw header") }
            started = true
        }
        let max = min(max, 1 << 20)
        var out = Data(count: max)
        let n = out.withUnsafeMutableBytes { archive_read_data(a, $0.baseAddress, max) }
        if n < 0 { throw failure("data") }
        if n == 0 { finished = true; return Data() }
        return out.prefix(n)
    }
}

/// libarchive read callback that pulls from a ByteStream (keeps the current chunk alive).
final class LibarchiveBridge {
    let upstream: ByteStream
    /// Why the last read failed (the C callback can only say "failed").
    private(set) var error: Error?
    private let buffer: UnsafeMutableRawPointer
    private let capacity = 256 * 1024

    init(_ upstream: ByteStream) {
        self.upstream = upstream
        buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
    }

    deinit { buffer.deallocate() }

    func attach(_ a: OpaquePointer) {
        archive_read_set_callback_data(a, Unmanaged.passUnretained(self).toOpaque())
        archive_read_set_read_callback(a) { _, client, out in
            guard let client, let out else { return -1 }
            let me = Unmanaged<LibarchiveBridge>.fromOpaque(client).takeUnretainedValue()
            let chunk: Data
            do { chunk = try me.upstream.read(max: me.capacity) } catch { me.error = error; return -1 }
            chunk.withUnsafeBytes { src in
                if let b = src.baseAddress { me.buffer.copyMemory(from: b, byteCount: chunk.count) }
            }
            out.pointee = UnsafeRawPointer(me.buffer)
            return la_ssize_t(chunk.count)
        }
    }
}
