import Foundation

/// Errors shared by every reader in ContainerCore. Messages are English; the view localises
/// the user-visible ones through `L10n`.
public enum ContainerError: Error, Equatable, CustomStringConvertible {
    case truncated
    case corrupt(String)
    case unsupported(String)
    case encrypted
    case tooLarge(UInt64)
    case budgetExceeded
    case notFound

    public var description: String {
        switch self {
        case .truncated: return "truncated data"
        case .corrupt(let s): return "corrupt: \(s)"
        case .unsupported(let s): return "unsupported: \(s)"
        case .encrypted: return "encrypted"
        case .tooLarge(let n): return "too large (\(n) bytes)"
        case .budgetExceeded: return "budget exceeded"
        case .notFound: return "entry not found"
        }
    }
}

/// Throws `.budgetExceeded` once `deadline` has passed (nil = no limit). Readers call it on every
/// pass of a loop whose length a file controls, even when the pass produces no output.
@inline(__always) func checkDeadline(_ deadline: Date?) throws {
    if let deadline, Date() >= deadline { throw ContainerError.budgetExceeded }
}

/// Random-access bytes: a file (read with pread, never mapped) or memory.
public protocol RandomAccessSource: AnyObject {
    var size: UInt64 { get }
    /// Exactly `count` bytes at `offset`, or `.truncated`.
    func read(at offset: UInt64, count: Int) throws -> Data
}

public extension RandomAccessSource {
    /// Up to `count` bytes at `offset` (short at the end of the source).
    func readUpTo(at offset: UInt64, count: Int) throws -> Data {
        guard offset < size else { return Data() }
        return try read(at: offset, count: Int(min(UInt64(count), size - offset)))
    }
}

/// A regular file opened read-only. Reads with `pread`, so it is safe to share between readers.
public final class FileSource: RandomAccessSource {
    public let size: UInt64
    private let fd: Int32

    public init(url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw ContainerError.unsupported("cannot open file (errno \(errno))") }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            throw ContainerError.unsupported("not a regular file")
        }
        self.fd = fd
        self.size = UInt64(max(0, st.st_size))
    }

    deinit { close(fd) }

    public func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= size, UInt64(count) <= size - offset else { throw ContainerError.truncated }
        if count == 0 { return Data() }
        var data = Data(count: count)
        var done = 0
        try data.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) in
            while done < count {
                let n = pread(fd, buf.baseAddress! + done, count - done, off_t(offset) + off_t(done))
                if n < 0 { if errno == EINTR { continue }; throw ContainerError.truncated }
                if n == 0 { throw ContainerError.truncated }
                done += n
            }
        }
        return data
    }
}

/// Bytes in memory (nested archives, tests).
public final class DataSource: RandomAccessSource {
    public let data: Data
    public var size: UInt64 { UInt64(data.count) }
    public init(_ data: Data) { self.data = data }

    public func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= size, UInt64(count) <= size - offset else { throw ContainerError.truncated }
        let start = data.startIndex + Int(offset)
        return data.subdata(in: start..<(start + count))
    }
}

/// A window of another source (an ar member, an RPM payload, a zip after a CRX header).
public final class SubrangeSource: RandomAccessSource {
    public let base: RandomAccessSource
    public let offset: UInt64
    public let size: UInt64

    public init(_ base: RandomAccessSource, offset: UInt64, length: UInt64) {
        self.base = base
        self.offset = min(offset, base.size)
        self.size = min(length, base.size - self.offset)
    }

    public func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= size, UInt64(count) <= size - offset else { throw ContainerError.truncated }
        return try base.read(at: self.offset + offset, count: count)
    }
}

// MARK: - Sequential streams

/// Pull-based byte stream. `read(max:)` returns an empty Data only at the end.
public protocol ByteStream: AnyObject {
    func read(max: Int) throws -> Data
    /// Bytes of the underlying (compressed) source consumed so far, for progress bands.
    var sourceConsumed: UInt64 { get }
}

/// Sequential view of a random-access source. With a deadline every read checks it.
public final class SourceStream: ByteStream {
    let source: RandomAccessSource
    private let deadline: Date?
    private(set) var position: UInt64 = 0
    public var sourceConsumed: UInt64 { position }

    public init(_ source: RandomAccessSource, deadline: Date? = nil) { self.source = source; self.deadline = deadline }

    public func read(max: Int) throws -> Data {
        try checkDeadline(deadline)
        guard position < source.size, max > 0 else { return Data() }
        let n = Int(min(UInt64(max), source.size - position))
        let d = try source.read(at: position, count: n)
        position += UInt64(n)
        return d
    }

    /// Fast skip without reading (plain tar on disk).
    func skip(_ n: UInt64) -> UInt64 {
        let k = min(n, source.size - position)
        position += k
        return k
    }
}

/// Buffered reader over a `ByteStream` with exact reads, skips and a decoded-bytes counter.
public final class StreamReader {
    let stream: ByteStream
    private var buffer = Data()
    private var bufferStart = 0
    /// Decoded bytes handed out (or skipped) so far.
    public private(set) var position: UInt64 = 0
    private(set) var atEnd = false
    public var chunkSize = 256 * 1024

    public init(_ stream: ByteStream) { self.stream = stream }

    public var sourceConsumed: UInt64 { stream.sourceConsumed }

    private var available: Int { buffer.count - bufferStart }

    private func fill(_ want: Int) throws {
        while available < want && !atEnd {
            let chunk = try stream.read(max: max(chunkSize, want - available))
            if chunk.isEmpty { atEnd = true; break }
            if bufferStart > 0 && bufferStart >= buffer.count / 2 {
                buffer = buffer.subdata(in: (buffer.startIndex + bufferStart)..<buffer.endIndex)
                bufferStart = 0
            }
            buffer.append(chunk)
        }
    }

    /// Runs `body` on the buffered bytes without copying them (refilled when empty; an empty buffer
    /// means the end of the stream) and consumes as many bytes as it returns. Decoders use this:
    /// thousands of tiny members or frames must not copy the rest of the buffer each time.
    func consumeBuffered(_ body: (UnsafeRawBufferPointer) throws -> Int) throws {
        if available == 0 { try fill(1) }
        let used = try buffer.withUnsafeBytes { try body(UnsafeRawBufferPointer(rebasing: $0[bufferStart...])) }
        bufferStart += used
        position += UInt64(used)
    }

    /// Appends another chunk behind the unconsumed bytes; false at the end of the stream.
    func fillMore() throws -> Bool {
        let before = available
        try fill(before + 1)
        return available > before
    }

    /// Exactly `n` bytes, or nil at a clean end of stream (0 bytes left). Throws `.truncated`
    /// when the stream ends in the middle.
    public func readExactly(_ n: Int) throws -> Data? {
        if n == 0 { return Data() }
        try fill(n)
        if available == 0 { return nil }
        guard available >= n else { throw ContainerError.truncated }
        let start = buffer.startIndex + bufferStart
        let d = buffer.subdata(in: start..<(start + n))
        bufferStart += n
        position += UInt64(n)
        return d
    }

    /// Up to `n` bytes (fewer only at the end).
    public func readUpTo(_ n: Int) throws -> Data {
        try fill(n)
        let k = min(n, available)
        let start = buffer.startIndex + bufferStart
        let d = buffer.subdata(in: start..<(start + k))
        bufferStart += k
        position += UInt64(k)
        return d
    }

    /// Peeks at up to `n` bytes without consuming them.
    public func peek(_ n: Int) throws -> Data {
        try fill(n)
        let k = min(n, available)
        let start = buffer.startIndex + bufferStart
        return buffer.subdata(in: start..<(start + k))
    }

    /// Skips `n` bytes; returns false if the stream ended first. Uses a fast path for
    /// uncompressed sources (no reads), otherwise decodes and drops.
    @discardableResult
    public func skip(_ n: UInt64, check: (() throws -> Void)? = nil) throws -> Bool {
        var left = n
        let fromBuffer = min(UInt64(available), left)
        bufferStart += Int(fromBuffer)
        position += fromBuffer
        left -= fromBuffer
        if left == 0 { return true }
        if let s = stream as? SourceStream {
            let k = s.skip(left)
            position += k
            return k == left
        }
        while left > 0 {
            try check?()
            let chunk = try stream.read(max: Int(min(left, UInt64(1 << 20))))
            if chunk.isEmpty { atEnd = true; return false }
            let k = min(UInt64(chunk.count), left)
            left -= k
            position += k
        }
        return true
    }

    /// Remaining bytes of the stream (bounded).
    public func readAll(max: Int) throws -> Data {
        var out = Data()
        while out.count < max {
            let d = try readUpTo(min(chunkSize, max - out.count))
            if d.isEmpty { break }
            out.append(d)
        }
        return out
    }
}

/// Stream that serves a prefix first, then continues with another stream (push-back).
final class PrefixedStream: ByteStream {
    private var prefix: Data
    private let rest: ByteStream
    init(prefix: Data, rest: ByteStream) { self.prefix = prefix; self.rest = rest }
    var sourceConsumed: UInt64 { rest.sourceConsumed }
    func read(max: Int) throws -> Data {
        if !prefix.isEmpty {
            let k = min(max, prefix.count)
            let d = prefix.prefix(k)
            prefix = prefix.dropFirst(k)
            return Data(d)
        }
        return try rest.read(max: max)
    }
}

// MARK: - Little helpers

extension Date {
    /// Unix time from a file, or nil when it is outside the years 1...9999 (damaged or crafted
    /// headers hold any 64-bit number, NaN included).
    static func fromUnix(_ seconds: Double) -> Date? {
        guard seconds >= -62_135_596_800, seconds < 253_402_300_800 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

extension Data {
    @inline(__always) func u8(_ i: Int) -> UInt8 { self[startIndex + i] }
    @inline(__always) func be16(_ i: Int) -> UInt16 { UInt16(u8(i)) << 8 | UInt16(u8(i + 1)) }
    @inline(__always) func be32(_ i: Int) -> UInt32 { UInt32(be16(i)) << 16 | UInt32(be16(i + 2)) }
    @inline(__always) func be64(_ i: Int) -> UInt64 { UInt64(be32(i)) << 32 | UInt64(be32(i + 4)) }

    /// Bytes `[from, from+count)` clamped to the data.
    func slice(_ from: Int, _ count: Int) -> Data {
        let a = Swift.max(0, Swift.min(from, self.count)), b = Swift.max(a, Swift.min(from + count, self.count))
        return subdata(in: (startIndex + a)..<(startIndex + b))
    }

    func hasPrefixBytes(_ bytes: [UInt8], at offset: Int = 0) -> Bool {
        guard count >= offset + bytes.count else { return false }
        for (i, b) in bytes.enumerated() where self[startIndex + offset + i] != b { return false }
        return true
    }
}
