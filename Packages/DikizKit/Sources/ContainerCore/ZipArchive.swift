import Compression
import ContainerCoreC
import Foundation

/// Minimal read-only ZIP / Zip64 reader (central directory + stored/DEFLATE entries).
/// Never extracts to disk. Shared by Print3D (3MF), Ebook (EPUB/CBZ/ODF), Design (embedded
/// previews), Package (ipa/apk/jar) and Archive. Keep this API stable:
/// `ZipArchive(url:)`, `entries`, `entry(named:)`, `data(for:maxBytes:)`.
///
/// Additions (all additive): `init(data:)`, `init(source:)`, entry dates, Unix
/// modes, UTF-8 / Info-ZIP Unicode names, archive comment, SFX/CRX prefix tolerance, the bzip2 (12),
/// zstd (93) and xz (95) methods, an entry limit (`init(source:name:maxEntries:)`) and recovery of cut
/// downloads (`init(recovering:...)`).
public final class ZipArchive {
    public struct Entry: Sendable, Equatable {
        public let name: String
        public let method: UInt16          // 0 stored, 8 deflate, 12 bzip2, 93 zstd, 95 xz, 99 AES
        public let flags: UInt16
        public let crc32: UInt32
        public let compressedSize: UInt64
        public let uncompressedSize: UInt64
        public let localHeaderOffset: UInt64
        /// Last modification (extended timestamp if present, else MS-DOS time as stored).
        public var modified: Date? = nil
        /// Upper 16 bits of the external attributes when made on Unix (st_mode), else nil.
        public var unixMode: UInt32? = nil
        public var isDirectory: Bool { name.hasSuffix("/") || (unixMode.map { $0 & 0o170000 == 0o040000 } ?? false) }
        public var isEncrypted: Bool { flags & 1 != 0 || method == 99 }
        public var isSymlink: Bool { unixMode.map { $0 & 0o170000 == 0o120000 } ?? false }

        public init(name: String, method: UInt16, flags: UInt16, crc32: UInt32, compressedSize: UInt64,
                    uncompressedSize: UInt64, localHeaderOffset: UInt64, modified: Date? = nil, unixMode: UInt32? = nil) {
            self.name = name; self.method = method; self.flags = flags; self.crc32 = crc32
            self.compressedSize = compressedSize; self.uncompressedSize = uncompressedSize
            self.localHeaderOffset = localHeaderOffset; self.modified = modified; self.unixMode = unixMode
        }

        public var methodName: String {
            switch method {
            case 0: return "stored"
            case 8: return "deflate"
            case 9: return "deflate64"
            case 12: return "bzip2"
            case 14: return "lzma"
            case 93: return "zstd"
            case 95: return "xz"
            case 98: return "ppmd"
            case 99: return "aes"
            default: return "method \(method)"
            }
        }
    }

    public enum ZipError: Error, Equatable {
        case notZip, truncated, unsupportedMethod(UInt16), encrypted, tooLarge(UInt64), suspiciousRatio, corrupt(String)
    }

    public static let maxEntries = 500_000
    public let url: URL
    public private(set) var entries: [Entry] = []
    /// Archive comment (end of central directory), if any.
    public private(set) var comment: String?
    /// Bytes before the first local header (self-extractor stub, CRX header).
    public private(set) var prefixLength: UInt64 = 0
    /// Entries the archive says it has; `entries` holds fewer when an entry limit was given.
    public private(set) var declaredEntryCount = 0
    /// The central directory is missing and `entries` comes from the local headers.
    public private(set) var isRecovered = false
    let source: RandomAccessSource
    private var fileSize: UInt64 { source.size }
    private var byName: [String: Int]?
    private static let maxDirectoryBytes: UInt64 = 256 << 20

    public init(url: URL) throws {
        self.url = url
        do { self.source = try FileSource(url: url) } catch { throw ZipError.notZip }
        try readCentralDirectory()
    }

    /// Zip held in memory (nested archives, CRX payloads).
    public init(data: Data, name: String = "memory.zip") throws {
        self.url = URL(fileURLWithPath: "/" + name)
        self.source = DataSource(data)
        try readCentralDirectory()
    }

    /// Zip over any random-access source. With `maxEntries` only that many entries are read, however
    /// many there are; without it more than `ZipArchive.maxEntries` is an error.
    public init(source: RandomAccessSource, name: String = "archive.zip", maxEntries: Int? = nil) throws {
        self.url = URL(fileURLWithPath: "/" + name)
        self.source = source
        try readCentralDirectory(limit: maxEntries)
    }

    /// Entries of a zip without a (complete) central directory, such as a download that was cut: read
    /// from the local headers until the data ends. Modes and links are not known there.
    init(recovering source: RandomAccessSource, name: String, maxEntries: Int, deadline: Date?) throws {
        self.url = URL(fileURLWithPath: "/" + name)
        self.source = source
        isRecovered = true
        try readLocalHeaders(maxEntries: maxEntries, deadline: deadline)
    }

    public func entry(named name: String) -> Entry? {
        if byName == nil {
            var m = [String: Int]()
            m.reserveCapacity(entries.count)
            for (i, e) in entries.enumerated() where m[e.name] == nil { m[e.name] = i }
            byName = m
        }
        return byName?[name].map { entries[$0] }
    }

    /// True when two entries share local data (the overlapping-file zip-bomb pattern).
    public var hasOverlappingEntries: Bool {
        var offsets = Set<UInt64>()
        for e in entries where !e.isDirectory && e.compressedSize > 0 {
            if !offsets.insert(e.localHeaderOffset).inserted { return true }
        }
        return false
    }

    /// Uncompressed bytes of `entry`, refusing entries larger than `maxBytes`.
    /// `deadline` (none by default) stops slow or endless compressed data with
    /// `ContainerError.budgetExceeded`.
    public func data(for entry: Entry, maxBytes: Int = 64 * 1024 * 1024, deadline: Date? = nil) throws -> Data {
        if entry.isEncrypted { throw ZipError.encrypted }
        guard entry.uncompressedSize <= UInt64(maxBytes) else { throw ZipError.tooLarge(entry.uncompressedSize) }
        if entry.compressedSize > 0, entry.uncompressedSize / max(entry.compressedSize, 1) > 1000,
           entry.uncompressedSize > 16 * 1024 * 1024 { throw ZipError.suspiciousRatio }
        guard entry.compressedSize <= fileSize else { throw ZipError.truncated }
        // Packed data far larger than what it may unpack to: do not load gigabytes for it.
        guard entry.compressedSize / 2 <= UInt64(maxBytes) + (1 << 20) else { throw ZipError.tooLarge(entry.compressedSize) }
        let header = try read(at: entry.localHeaderOffset, count: 30)
        guard header.u32(0) == 0x04034b50 else { throw ZipError.corrupt("local header") }
        let (start, overflow) = entry.localHeaderOffset.addingReportingOverflow(30 + UInt64(header.u16(26)) + UInt64(header.u16(28)))
        if overflow { throw ZipError.truncated }
        let compressed = try read(at: start, count: Int(entry.compressedSize))
        switch entry.method {
        case 0:
            guard compressed.count == Int(entry.uncompressedSize) else { throw ZipError.corrupt("stored size") }
            return compressed
        case 8: return try inflate(compressed, expected: Int(entry.uncompressedSize))
        case 12, 14, 93, 95:
            let codec: Codec = entry.method == 12 ? .bzip2 : entry.method == 93 ? .zstd : .xz
            do {
                let raw = SourceStream(DataSource(compressed), deadline: deadline)
                let stream = entry.method == 14 ? try Self.lzmaStream(raw, entry: entry, deadline: deadline) : try codec.decoder(over: raw, deadline: deadline)
                let out = try StreamReader(stream).readAll(max: Int(entry.uncompressedSize) + 1)
                guard out.count == Int(entry.uncompressedSize) else { throw ZipError.corrupt("\(entry.methodName) size") }
                return out
            } catch let e as ZipError { throw e
            } catch ContainerError.budgetExceeded { throw ContainerError.budgetExceeded
            } catch { throw ZipError.corrupt(entry.methodName) }
        default: throw ZipError.unsupportedMethod(entry.method)
        }
    }

    /// Method 14: a 4-byte zip header (version, properties size) and 5 property bytes precede raw
    /// LZMA1. Rewritten as an .lzma header (properties + size) for the .lzma decoder.
    static func lzmaStream(_ raw: ByteStream, entry: Entry, deadline: Date? = nil) throws -> ByteStream {
        let r = StreamReader(raw)
        guard let h = try r.readExactly(9), h.u16(2) == 5 else { throw ContainerError.corrupt("zip lzma header") }
        var head = Data(h.slice(4, 5))
        let size = entry.flags & 2 != 0 ? UInt64.max : entry.uncompressedSize      // bit 1: end marker present
        withUnsafeBytes(of: size.littleEndian) { head.append(contentsOf: $0) }
        return try Codec.lzma.decoder(over: PrefixedStream(prefix: head, rest: StreamReaderStream(r)), deadline: deadline)
    }

    // MARK: - Internals

    private func read(at offset: UInt64, count: Int) throws -> Data {
        do { return try source.read(at: offset, count: count) } catch { throw ZipError.truncated }
    }

    private func readCentralDirectory(limit: Int? = nil) throws {
        guard fileSize >= 22 else { throw ZipError.notZip }
        let tailSize = Int(min(fileSize, 65_535 + 22))
        let tailStart = fileSize - UInt64(tailSize)
        let tail = try read(at: tailStart, count: tailSize)
        var eocd = -1
        var i = tail.count - 22
        while i >= 0 { if tail.u32(i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw ZipError.notZip }
        var count = UInt64(tail.u16(eocd + 10))
        var cdSize = UInt64(tail.u32(eocd + 12))
        var cdOffset = UInt64(tail.u32(eocd + 16))
        let commentLen = Int(tail.u16(eocd + 20))
        if commentLen > 0, eocd + 22 + commentLen <= tail.count {
            let c = tail.subdata(in: (tail.startIndex + eocd + 22)..<(tail.startIndex + eocd + 22 + commentLen))
            comment = String(data: c, encoding: .utf8) ?? Self.cp437(c)
        }
        var eocdPosition = tailStart + UInt64(eocd)
        // Zip64 end of central directory locator sits right before the EOCD.
        if eocd >= 20, tail.u32(eocd - 20) == 0x07064b50 {
            let eocd64Offset = tail.u64(eocd - 20 + 8)
            let rec = try read(at: eocd64Offset, count: 56)
            guard rec.u32(0) == 0x06064b50 else { throw ZipError.corrupt("zip64 eocd") }
            count = rec.u64(32); cdSize = rec.u64(40); cdOffset = rec.u64(48)
            eocdPosition = eocd64Offset
        }
        guard limit != nil || count <= UInt64(Self.maxEntries) else { throw ZipError.tooLarge(count) }
        guard cdSize <= fileSize else { throw ZipError.truncated }
        guard limit != nil || cdSize <= Self.maxDirectoryBytes else { throw ZipError.tooLarge(cdSize) }
        let maxEntries = min(limit ?? Self.maxEntries, Self.maxEntries)
        // Self-extractors and CRX files prepend data without fixing the offsets: the real
        // central directory ends right before the (Zip64) EOCD record.
        var delta: UInt64 = 0
        if eocdPosition >= cdSize {
            let actual = eocdPosition - cdSize
            if actual > cdOffset, (try? read(at: cdOffset, count: 4).u32(0)) != 0x02014b50,
               (try? read(at: actual, count: 4).u32(0)) == 0x02014b50 {
                delta = actual - cdOffset
                cdOffset = actual
            }
        }
        prefixLength = delta
        guard cdOffset <= fileSize, cdSize <= fileSize - cdOffset else { throw ZipError.truncated }
        let cut = cdSize > Self.maxDirectoryBytes
        let cd = try read(at: cdOffset, count: Int(min(cdSize, Self.maxDirectoryBytes)))
        var p = 0
        var list: [Entry] = []
        list.reserveCapacity(Int(min(count, UInt64(min(maxEntries, 100_000)))))
        while list.count < maxEntries, p + 46 <= cd.count, cd.u32(p) == 0x02014b50 {
            let nameLen = Int(cd.u16(p + 28)), extraLen = Int(cd.u16(p + 30)), commentLen = Int(cd.u16(p + 32))
            guard p + 46 + nameLen + extraLen + commentLen <= cd.count else {
                if cut { break }
                throw ZipError.truncated
            }
            let hostOS = cd.u16(p + 4) >> 8
            let external = cd.u32(p + 38)
            let f = Self.fields(cd, fixedAt: p + 8, nameAt: p + 46, nameLen: nameLen, extraLen: extraLen, offset: cd.u32(p + 42))
            let mode: UInt32? = (hostOS == 3 || hostOS == 19) && external >> 16 != 0 ? external >> 16 : nil
            let (adjusted, ovf) = f.offset.addingReportingOverflow(delta)
            list.append(Entry(name: f.name, method: f.method, flags: f.flags, crc32: f.crc, compressedSize: f.compressed,
                              uncompressedSize: f.uncompressed, localHeaderOffset: ovf ? f.offset : adjusted,
                              modified: f.modified, unixMode: mode))
            p += 46 + nameLen + extraLen + commentLen
        }
        if list.isEmpty && count > 0 { throw ZipError.corrupt("central directory") }
        entries = list
        // Without a Zip64 record the stored count wraps at 65,536, so it is only a lower bound.
        let more = cut || (p + 46 <= cd.count && cd.u32(p) == 0x02014b50)
        declaredEntryCount = more ? max(Int(clamping: count), list.count + 1) : list.count
    }

    /// What local and central headers share: ten fixed fields in the same order, name and extra fields.
    private struct Fields {
        var name: String, method: UInt16, flags: UInt16, crc: UInt32
        var compressed: UInt64, uncompressed: UInt64, offset: UInt64
        var modified: Date?
    }

    /// `fixedAt` points at the flags (flags, method, time, date, CRC-32, sizes follow each other).
    private static func fields(_ d: Data, fixedAt q: Int, nameAt: Int, nameLen: Int, extraLen: Int, offset: UInt32) -> Fields {
        let nameData = d.subdata(in: (d.startIndex + nameAt)..<(d.startIndex + nameAt + nameLen))
        let flags = d.u16(q)
        var f = Fields(name: decodeName(nameData, utf8Flag: flags & 0x800 != 0), method: d.u16(q + 2), flags: flags, crc: d.u32(q + 8),
                       compressed: UInt64(d.u32(q + 12)), uncompressed: UInt64(d.u32(q + 16)), offset: UInt64(offset),
                       modified: Date.fromDOS(date: d.u16(q + 6), time: d.u16(q + 4)))
        var e = nameAt + nameLen
        let extraEnd = e + extraLen
        while e + 4 <= extraEnd {
            let id = d.u16(e), size = Int(d.u16(e + 2))
            let end = e + 4 + size
            guard end <= extraEnd else { break }
            if id == 0x0001 {                                   // Zip64 extended information
                var v = e + 4
                if f.uncompressed == 0xFFFF_FFFF, v + 8 <= end { f.uncompressed = d.u64(v); v += 8 }
                if f.compressed == 0xFFFF_FFFF, v + 8 <= end { f.compressed = d.u64(v); v += 8 }
                if f.offset == 0xFFFF_FFFF, v + 8 <= end { f.offset = d.u64(v); v += 8 }
            } else if id == 0x5455, size >= 5, d.u8(e + 4) & 1 != 0 {   // extended timestamp
                f.modified = Date(timeIntervalSince1970: TimeInterval(Int32(bitPattern: d.u32(e + 5))))
            } else if id == 0x7075, size >= 6, d.u8(e + 4) == 1 {        // Info-ZIP Unicode path
                let raw = nameData.withUnsafeBytes { UInt32(zlibCRC32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))) }
                if d.u32(e + 5) == raw, let u = String(data: d.subdata(in: (d.startIndex + e + 9)..<(d.startIndex + end)), encoding: .utf8) {
                    f.name = u
                }
            }
            e = end
        }
        return f
    }

    // MARK: recovery

    private func readLocalHeaders(maxEntries: Int, deadline: Date?) throws {
        var list: [Entry] = []
        var p: UInt64 = 0
        while list.count < maxEntries, let h = try? source.read(at: p, count: 30), h.u32(0) == 0x04034b50 {
            if let deadline, Date() >= deadline { break }
            let nameLen = Int(h.u16(26)), extraLen = Int(h.u16(28))
            guard let whole = try? source.read(at: p, count: 30 + nameLen + extraLen) else { break }
            var f = Self.fields(whole, fixedAt: 6, nameAt: 30, nameLen: nameLen, extraLen: extraLen, offset: 0)
            let start = p + UInt64(whole.count)
            var next = start
            if f.flags & 8 != 0, f.compressed == 0 {        // written as a stream: the sizes follow the data
                guard let d = dataDescriptor(after: start, deadline: deadline) else {
                    list.append(entry(f, at: p))            // cut inside this entry
                    break
                }
                f.crc = d.crc; f.compressed = d.compressed; f.uncompressed = d.uncompressed
                next = d.end
            } else {
                let (end, overflow) = start.addingReportingOverflow(f.compressed)
                next = overflow ? UInt64.max : end
            }
            list.append(entry(f, at: p))
            p = next
        }
        entries = list
        declaredEntryCount = list.count
    }

    private func entry(_ f: Fields, at offset: UInt64) -> Entry {
        Entry(name: f.name, method: f.method, flags: f.flags, crc32: f.crc, compressedSize: f.compressed,
              uncompressedSize: f.uncompressed, localHeaderOffset: offset, modified: f.modified)
    }

    /// The data descriptor whose packed size matches its distance from `start` (PK 7 8, CRC-32, sizes
    /// in 4 or 8 bytes).
    private func dataDescriptor(after start: UInt64, deadline: Date?) -> (crc: UInt32, compressed: UInt64, uncompressed: UInt64, end: UInt64)? {
        let chunk = 1 << 20, longest = 24
        let signature = Data([0x50, 0x4B, 0x07, 0x08])
        var p = start
        while let d = try? source.readUpTo(at: p, count: chunk + longest), d.count >= 16 {
            if let deadline, Date() >= deadline { return nil }
            var from = d.startIndex
            while let hit = d.range(of: signature, in: from..<d.endIndex) {
                let i = hit.lowerBound - d.startIndex
                let distance = p + UInt64(i) - start
                if i + 16 <= d.count, UInt64(d.u32(i + 8)) == distance, Self.isRecordStart(d, i + 16) || i + 16 == d.count {
                    return (d.u32(i + 4), distance, UInt64(d.u32(i + 12)), p + UInt64(i + 16))
                }
                if i + 24 <= d.count, d.u64(i + 8) == distance { return (d.u32(i + 4), distance, d.u64(i + 16), p + UInt64(i + 24)) }
                from = hit.upperBound
            }
            if d.count < chunk + longest { return nil }
            p += UInt64(chunk)
        }
        return nil
    }

    private static func isRecordStart(_ d: Data, _ i: Int) -> Bool { i + 2 <= d.count && d.u8(i) == 0x50 && d.u8(i + 1) == 0x4B }

    /// UTF-8 when flagged or when the bytes are valid non-ASCII UTF-8 (macOS, Linux tools);
    /// otherwise IBM code page 437 as the format says.
    static func decodeName(_ data: Data, utf8Flag: Bool) -> String {
        if utf8Flag { return String(decoding: data, as: UTF8.self) }
        if data.allSatisfy({ $0 < 0x80 }) { return String(decoding: data, as: UTF8.self) }
        if let s = String(data: data, encoding: .utf8) { return s }
        return cp437(data)
    }

    static func cp437(_ data: Data) -> String {
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
        return String(data: data, encoding: enc) ?? String(decoding: data, as: UTF8.self)
    }

    private func inflate(_ input: Data, expected: Int) throws -> Data {
        if expected == 0 { return Data() }
        guard !input.isEmpty else { throw ZipError.corrupt("inflate") }
        var out = Data(count: expected)
        let written = out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, expected,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else { throw ZipError.corrupt("inflate") }
        return out
    }
}

private func zlibCRC32(_ crc: uLong, _ p: UnsafePointer<UInt8>?, _ n: uInt) -> uLong { crc32(crc, p, n) }

extension Data {
    @inline(__always) func u16(_ i: Int) -> UInt16 {
        UInt16(self[startIndex + i]) | UInt16(self[startIndex + i + 1]) << 8
    }
    @inline(__always) func u32(_ i: Int) -> UInt32 {
        UInt32(u16(i)) | UInt32(u16(i + 2)) << 16
    }
    @inline(__always) func u64(_ i: Int) -> UInt64 {
        UInt64(u32(i)) | UInt64(u32(i + 4)) << 32
    }
}
