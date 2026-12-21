import Foundation

/// Bounds-checked reader over a byte array (little and big endian). Every read throws on
/// truncation instead of trapping, so mutated/truncated files never crash a parser.
public struct ByteReader {
    public enum Failure: Error, Equatable { case eof, invalid(String) }

    public let bytes: [UInt8]
    public var pos: Int

    public init(_ bytes: [UInt8], pos: Int = 0) { self.bytes = bytes; self.pos = pos }
    public init(_ data: Data) { self.init([UInt8](data)) }

    public var count: Int { bytes.count }
    public var remaining: Int { max(0, bytes.count - pos) }
    public var atEnd: Bool { pos >= bytes.count }

    @inline(__always) private func need(_ n: Int) throws {
        guard n >= 0, pos >= 0, pos <= bytes.count, n <= bytes.count - pos else { throw Failure.eof }
    }

    public mutating func u8() throws -> UInt8 { try need(1); defer { pos += 1 }; return bytes[pos] }

    public mutating func u16le() throws -> UInt16 {
        try need(2); defer { pos += 2 }
        return UInt16(bytes[pos]) | UInt16(bytes[pos + 1]) << 8
    }

    public mutating func i16le() throws -> Int16 { Int16(bitPattern: try u16le()) }

    public mutating func u32le() throws -> UInt32 {
        try need(4); defer { pos += 4 }
        return UInt32(bytes[pos]) | UInt32(bytes[pos + 1]) << 8 | UInt32(bytes[pos + 2]) << 16 | UInt32(bytes[pos + 3]) << 24
    }

    public mutating func u16be() throws -> UInt16 {
        try need(2); defer { pos += 2 }
        return UInt16(bytes[pos]) << 8 | UInt16(bytes[pos + 1])
    }

    public mutating func u32be() throws -> UInt32 {
        try need(4); defer { pos += 4 }
        return UInt32(bytes[pos]) << 24 | UInt32(bytes[pos + 1]) << 16 | UInt32(bytes[pos + 2]) << 8 | UInt32(bytes[pos + 3])
    }

    /// Unsigned big-endian integer of `width` bytes (1...8).
    public mutating func uintBE(_ width: Int) throws -> UInt64 {
        guard (1...8).contains(width) else { throw Failure.invalid("width") }
        try need(width)
        var v: UInt64 = 0
        for i in 0..<width { v = v << 8 | UInt64(bytes[pos + i]) }
        pos += width
        return v
    }

    public mutating func f32be() throws -> Float { Float(bitPattern: try u32be()) }

    public mutating func skip(_ n: Int) throws { try need(n); pos += n }

    public mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
        try need(n); defer { pos += n }
        return bytes[pos..<(pos + n)]
    }

    public mutating func seek(_ p: Int) throws {
        guard p >= 0, p <= bytes.count else { throw Failure.eof }
        pos = p
    }

    /// Peeks `n` bytes at `offset` without moving (nil when out of range).
    public func peek(_ offset: Int, _ n: Int) -> ArraySlice<UInt8>? {
        guard offset >= 0, n >= 0, offset <= bytes.count, n <= bytes.count - offset else { return nil }
        return bytes[offset..<(offset + n)]
    }
}

extension Array where Element == UInt8 {
    /// First index of `needle` at or after `from`, with the match ending at or before `limit`.
    public func byteIndex(of needle: [UInt8], from: Int = 0, limit: Int? = nil) -> Int? {
        let start = Swift.max(0, from), end = Swift.min(limit ?? count, count)
        guard !needle.isEmpty, start < end, needle.count <= end - start else { return nil }
        return withUnsafeBytes { hay in
            needle.withUnsafeBytes { n in
                guard let base = hay.baseAddress, let np = n.baseAddress,
                      let hit = memmem(base + start, end - start, np, n.count) else { return nil }
                return UnsafeRawPointer(hit) - base
            }
        }
    }

    public func hasPrefixBytes(_ p: [UInt8]) -> Bool {
        count >= p.count && Array(self[0..<p.count]) == p
    }
}
