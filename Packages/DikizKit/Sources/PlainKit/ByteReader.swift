import Foundation

/// Bounds-checked reads from a byte buffer. Every accessor returns nil past the end, so
/// parsers of hostile input never trap.
struct ByteReader {
    let bytes: [UInt8]

    init(_ data: Data) { self.bytes = [UInt8](data) }
    init(bytes: [UInt8]) { self.bytes = bytes }

    var count: Int { bytes.count }

    func u8(_ at: Int) -> UInt8? {
        guard at >= 0, at < bytes.count else { return nil }
        return bytes[at]
    }

    func u16(_ at: Int, bigEndian: Bool = false) -> UInt16? {
        guard at >= 0, at <= bytes.count - 2 else { return nil }
        let a = UInt16(bytes[at]), b = UInt16(bytes[at + 1])
        return bigEndian ? (a << 8 | b) : (b << 8 | a)
    }

    func u32(_ at: Int, bigEndian: Bool = false) -> UInt32? {
        guard at >= 0, at <= bytes.count - 4 else { return nil }
        var v: UInt32 = 0
        if bigEndian {
            for i in 0..<4 { v = v << 8 | UInt32(bytes[at + i]) }
        } else {
            for i in (0..<4).reversed() { v = v << 8 | UInt32(bytes[at + i]) }
        }
        return v
    }

    func u64(_ at: Int, bigEndian: Bool = false) -> UInt64? {
        guard at >= 0, at <= bytes.count - 8 else { return nil }
        var v: UInt64 = 0
        if bigEndian {
            for i in 0..<8 { v = v << 8 | UInt64(bytes[at + i]) }
        } else {
            for i in (0..<8).reversed() { v = v << 8 | UInt64(bytes[at + i]) }
        }
        return v
    }

    func hasPrefix(_ magic: [UInt8], at offset: Int = 0) -> Bool {
        guard offset >= 0, offset + magic.count <= bytes.count else { return false }
        for i in 0..<magic.count where bytes[offset + i] != magic[i] { return false }
        return true
    }

    /// NUL-terminated string in `[at, limit)`, printable ASCII/UTF-8 only, at most `maxLength`.
    func cString(_ at: Int, limit: Int, maxLength: Int = 1024) -> String? {
        guard at >= 0, at < bytes.count else { return nil }
        let end = min(limit, bytes.count, at + maxLength)
        guard end > at else { return nil }
        var j = at
        while j < end && bytes[j] != 0 { j += 1 }
        guard j > at else { return nil }
        let s = String(decoding: bytes[at..<j], as: UTF8.self)
        return s.unicodeScalars.contains { $0.value < 0x20 } ? nil : s
    }

    /// Fixed-width, NUL-padded name (segment names).
    func fixedString(_ at: Int, length: Int) -> String? {
        guard at >= 0, at + length <= bytes.count else { return nil }
        var j = at
        while j < at + length && bytes[j] != 0 { j += 1 }
        return String(decoding: bytes[at..<j], as: UTF8.self)
    }
}

/// Reads `length` bytes at `offset` from a file (bounded; empty on error).
enum FileSlice {
    static func read(_ url: URL, offset: UInt64, length: Int) -> Data {
        guard length > 0, let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: length) ?? Data()
        } catch {
            return Data()
        }
    }
}
