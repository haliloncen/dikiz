import Foundation

/// Errors from PackageKit's own parsers. Parsers never trap on hostile input: every read is
/// bounds-checked and every count is capped.
public enum ParseError: Error, Equatable, CustomStringConvertible {
    case truncated
    case invalid(String)
    case unsupported(String)
    case tooLarge(String)

    public var description: String {
        switch self {
        case .truncated: return "truncated"
        case .invalid(let s): return "invalid: \(s)"
        case .unsupported(let s): return "unsupported: \(s)"
        case .tooLarge(let s): return "too large: \(s)"
        }
    }

    /// Sentence for the preview (the technical `description` is shown next to it as a detail).
    var sentence: String {
        switch self {
        case .truncated: return L("The file ends too early (incomplete download or copy).")
        case .invalid: return L("The content does not match the file type.")
        case .unsupported: return L("This variant of the format is not supported.")
        case .tooLarge: return L("A value in the file is too large to read safely.")
        }
    }
}

/// Saturating multiply/add for sizes read from files (a hostile header must not trap).
func satMul(_ a: UInt64, _ b: UInt64) -> UInt64 {
    let (v, o) = a.multipliedReportingOverflow(by: b)
    return o ? .max : v
}

func satAdd(_ a: UInt64, _ b: UInt64) -> UInt64 {
    let (v, o) = a.addingReportingOverflow(b)
    return o ? .max : v
}

/// Bounds-checked reads at zero-based offsets. Parsers are written against this protocol, so the
/// same code reads bytes in memory (`ByteReader`) and parts of a huge file (`PagedReader`).
protocol ByteReading {
    var count: Int { get }
    func u8(_ o: Int) throws -> UInt8
    func bytes(_ o: Int, _ n: Int) throws -> Data
    /// Reader over a part; `n` is clipped to the end.
    func part(_ o: Int, _ n: Int) throws -> Self
}

extension ByteReading {
    func check(_ offset: Int, _ n: Int) throws {
        guard offset >= 0, n >= 0, offset <= count, n <= count - offset else { throw ParseError.truncated }
    }

    func u16le(_ o: Int) throws -> UInt16 { try check(o, 2); return UInt16(try u8(o)) | UInt16(try u8(o + 1)) << 8 }
    func u16be(_ o: Int) throws -> UInt16 { try check(o, 2); return UInt16(try u8(o)) << 8 | UInt16(try u8(o + 1)) }
    func u32le(_ o: Int) throws -> UInt32 { try check(o, 4); return UInt32(try u16le(o)) | UInt32(try u16le(o + 2)) << 16 }
    func u32be(_ o: Int) throws -> UInt32 { try check(o, 4); return UInt32(try u16be(o)) << 16 | UInt32(try u16be(o + 2)) }
    func u64le(_ o: Int) throws -> UInt64 { try check(o, 8); return UInt64(try u32le(o)) | UInt64(try u32le(o + 4)) << 32 }
    func u64be(_ o: Int) throws -> UInt64 { try check(o, 8); return UInt64(try u32be(o)) << 32 | UInt64(try u32be(o + 4)) }
    func u32(_ o: Int, bigEndian: Bool) throws -> UInt32 { bigEndian ? try u32be(o) : try u32le(o) }
    func u64(_ o: Int, bigEndian: Bool) throws -> UInt64 { bigEndian ? try u64be(o) : try u64le(o) }
    func u16(_ o: Int, bigEndian: Bool) throws -> UInt16 { bigEndian ? try u16be(o) : try u16le(o) }

    /// NUL-terminated (or `max`-bounded) string; invalid UTF-8 is replaced.
    func cString(_ o: Int, max: Int = 4096) throws -> String {
        try check(o, 0)
        let end = o + min(count - o, Swift.max(0, max))
        var out: [UInt8] = []
        var i = o
        while i < end { let b = try u8(i); if b == 0 { break }; out.append(b); i += 1 }
        return String(decoding: out, as: UTF8.self)
    }

    /// Fixed-width field padded with NULs or spaces.
    func fixedString(_ o: Int, _ n: Int) throws -> String {
        String(decoding: try bytes(o, n).prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    func hasPrefix(_ magic: [UInt8], at o: Int = 0) -> Bool {
        guard o >= 0, o <= count, magic.count <= count - o else { return false }
        for (k, b) in magic.enumerated() where (try? u8(o + k)) != b { return false }
        return true
    }
}

/// `ByteReading` over bytes in memory.
struct ByteReader: ByteReading {
    let data: Data
    init(_ data: Data) { self.data = data }

    func part(_ o: Int, _ n: Int) throws -> ByteReader {
        try check(o, 0)
        let start = data.startIndex + o
        return ByteReader(data[start..<(start + min(max(0, n), data.count - o))])
    }

    var count: Int { data.count }

    @inline(__always) func check(_ offset: Int, _ n: Int) throws {
        guard offset >= 0, n >= 0, offset <= data.count, n <= data.count - offset else { throw ParseError.truncated }
    }

    func u8(_ o: Int) throws -> UInt8 {
        try check(o, 1)
        return data[data.startIndex + o]
    }

    func u16le(_ o: Int) throws -> UInt16 {
        try check(o, 2)
        let i = data.startIndex + o
        return UInt16(data[i]) | UInt16(data[i + 1]) << 8
    }

    func u16be(_ o: Int) throws -> UInt16 {
        try check(o, 2)
        let i = data.startIndex + o
        return UInt16(data[i]) << 8 | UInt16(data[i + 1])
    }

    func u32le(_ o: Int) throws -> UInt32 {
        try check(o, 4)
        let i = data.startIndex + o
        return UInt32(data[i]) | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2]) << 16 | UInt32(data[i + 3]) << 24
    }

    func u32be(_ o: Int) throws -> UInt32 {
        try check(o, 4)
        let i = data.startIndex + o
        return UInt32(data[i]) << 24 | UInt32(data[i + 1]) << 16 | UInt32(data[i + 2]) << 8 | UInt32(data[i + 3])
    }

    func u64le(_ o: Int) throws -> UInt64 {
        UInt64(try u32le(o)) | UInt64(try u32le(o + 4)) << 32
    }

    func u64be(_ o: Int) throws -> UInt64 {
        UInt64(try u32be(o)) << 32 | UInt64(try u32be(o + 4))
    }

    func u32(_ o: Int, bigEndian: Bool) throws -> UInt32 { bigEndian ? try u32be(o) : try u32le(o) }
    func u64(_ o: Int, bigEndian: Bool) throws -> UInt64 { bigEndian ? try u64be(o) : try u64le(o) }
    func u16(_ o: Int, bigEndian: Bool) throws -> UInt16 { bigEndian ? try u16be(o) : try u16le(o) }

    func bytes(_ o: Int, _ n: Int) throws -> Data {
        try check(o, n)
        return data.subdata(in: (data.startIndex + o)..<(data.startIndex + o + n))
    }

    /// NUL-terminated (or `max`-bounded) string; invalid UTF-8 is replaced.
    func cString(_ o: Int, max: Int = 4096) throws -> String {
        try check(o, 0)
        let end = min(data.count, o + max)
        var i = o
        while i < end && data[data.startIndex + i] != 0 { i += 1 }
        return String(decoding: data[(data.startIndex + o)..<(data.startIndex + i)], as: UTF8.self)
    }

    /// Fixed-width field padded with NULs or spaces.
    func fixedString(_ o: Int, _ n: Int) throws -> String {
        let d = try bytes(o, n)
        let trimmed = d.prefix { $0 != 0 }
        return String(decoding: trimmed, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    func hasPrefix(_ magic: [UInt8], at o: Int = 0) -> Bool {
        guard o >= 0, o + magic.count <= data.count else { return false }
        for (k, b) in magic.enumerated() where data[data.startIndex + o + k] != b { return false }
        return true
    }
}

/// Reads parts of a file without mapping all of it.
struct FileWindow {
    let url: URL
    let size: UInt64

    init(_ url: URL) throws {
        self.url = url
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attrs[.type] as? FileAttributeType) == .typeRegular else { throw ParseError.invalid("not a regular file") }
        self.size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= size else { throw ParseError.truncated }
        let n = Int(min(UInt64(count), size - offset))
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        let d = try handle.read(upToCount: n) ?? Data()
        guard d.count == n else { throw ParseError.truncated }
        return d
    }

    func head(_ n: Int) throws -> Data { try read(at: 0, count: n) }

    func tail(_ n: Int) throws -> Data {
        let k = UInt64(max(0, n))
        return try read(at: size > k ? size - k : 0, count: Int(min(size, k)))
    }
}

/// `ByteReading` over a part of a file, in cached 64 KB pages: headers, tables and strings spread
/// over a multi-gigabyte binary cost a few pages, not a copy of the file. Not thread-safe.
final class PagedReader: ByteReading {
    private static let pageSize = 64 * 1024
    private static let maxPages = 256            // 16 MB
    /// Open file and its pages, shared by all parts.
    private final class Pages {
        let handle: FileHandle
        var cache: [UInt64: Data] = [:]
        init(_ h: FileHandle) { handle = h }
        deinit { try? handle.close() }
    }
    private let pages: Pages
    private let base: UInt64
    let count: Int
    private var current: Data = Data()
    private var currentIndex = UInt64.max

    convenience init(_ w: FileWindow, offset: UInt64 = 0, size: UInt64 = .max) throws {
        guard offset <= w.size else { throw ParseError.truncated }
        self.init(Pages(try FileHandle(forReadingFrom: w.url)), base: offset, count: Int(clamping: min(size, w.size - offset)))
    }

    private init(_ pages: Pages, base: UInt64, count: Int) { self.pages = pages; self.base = base; self.count = count }

    func part(_ o: Int, _ n: Int) throws -> PagedReader {
        try check(o, 0)
        return PagedReader(pages, base: base + UInt64(o), count: min(max(0, n), count - o))
    }

    func u8(_ o: Int) throws -> UInt8 {
        guard o >= 0, o < count else { throw ParseError.truncated }
        let at = base + UInt64(o)
        let index = at / UInt64(Self.pageSize), inPage = Int(at % UInt64(Self.pageSize))
        if index != currentIndex { current = try page(index); currentIndex = index }
        guard inPage < current.count else { throw ParseError.truncated }      // the file shrank
        return current[current.startIndex + inPage]
    }

    func bytes(_ o: Int, _ n: Int) throws -> Data {
        try check(o, n)
        if n == 0 { return Data() }
        if n <= 4096 { return Data(try (o..<(o + n)).map { try u8($0) }) }
        try pages.handle.seek(toOffset: base + UInt64(o))
        let d = try pages.handle.read(upToCount: n) ?? Data()
        guard d.count == n else { throw ParseError.truncated }
        return d
    }

    private func page(_ i: UInt64) throws -> Data {
        if let p = pages.cache[i] { return p }
        try pages.handle.seek(toOffset: i * UInt64(Self.pageSize))
        let d = try pages.handle.read(upToCount: Self.pageSize) ?? Data()
        if pages.cache.count >= Self.maxPages { pages.cache.removeAll(keepingCapacity: true) }
        pages.cache[i] = d
        return d
    }
}

/// Simple wall-clock budget for loops over attacker-controlled counts.
struct Deadline {
    let end: Date
    init(seconds: TimeInterval) { end = Date().addingTimeInterval(seconds) }
    var expired: Bool { Date() >= end }
}

enum LEB128 {
    /// Unsigned LEB128, at most 10 bytes. Returns value and bytes consumed.
    static func unsigned(_ r: some ByteReading, _ o: Int) throws -> (UInt64, Int) {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var i = 0
        while true {
            let b = try r.u8(o + i)
            i += 1
            if shift < 64 { result |= UInt64(b & 0x7F) << shift }
            if b & 0x80 == 0 { return (result, i) }
            shift += 7
            if i >= 10 { throw ParseError.invalid("leb128 too long") }
        }
    }
}
