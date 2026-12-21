import Foundation

/// Errors of the media parsers. Never carries file contents or paths.
public enum MediaParseError: Error, CustomStringConvertible, Equatable {
    case truncated
    case badMagic(String)
    case invalid(String)
    case tooLarge(String)
    case unsupported(String)

    public var description: String {
        switch self {
        case .truncated: return L10n.t("The file is cut short.")
        case .badMagic(let f): return L10n.f("Not a %@ file.", "\(f)")
        case .invalid(let why): return L10n.t("Damaged file") + " (\(why))."
        case .tooLarge(let what): return L10n.t("Too large") + " (\(what))."
        case .unsupported(let what): return L10n.t("Not supported") + ": \(what)."
        }
    }
}

/// Bounds-checked little/big-endian reader over a byte array. Every read throws `.truncated`
/// instead of trapping, so malformed files can never crash a parser.
struct BinaryReader {
    let bytes: [UInt8]
    var offset: Int

    init(_ bytes: [UInt8], offset: Int = 0) { self.bytes = bytes; self.offset = offset }
    init(_ data: Data, offset: Int = 0) { self.bytes = [UInt8](data); self.offset = offset }

    var remaining: Int { max(0, bytes.count - offset) }
    var atEnd: Bool { offset >= bytes.count }

    mutating func need(_ n: Int) throws {
        guard n >= 0, offset >= 0, n <= bytes.count - offset else { throw MediaParseError.truncated }
    }
    mutating func skip(_ n: Int) throws { try need(n); offset += n }
    mutating func seek(_ to: Int) throws {
        guard to >= 0, to <= bytes.count else { throw MediaParseError.truncated }
        offset = to
    }

    mutating func u8() throws -> UInt8 { try need(1); defer { offset += 1 }; return bytes[offset] }
    mutating func u16be() throws -> UInt16 { try need(2); defer { offset += 2 }; return UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1]) }
    mutating func u16le() throws -> UInt16 { try need(2); defer { offset += 2 }; return UInt16(bytes[offset + 1]) << 8 | UInt16(bytes[offset]) }
    mutating func u24be() throws -> UInt32 {
        try need(3); defer { offset += 3 }
        return UInt32(bytes[offset]) << 16 | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2])
    }
    mutating func u32be() throws -> UInt32 {
        try need(4); defer { offset += 4 }
        return UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }
    mutating func u32le() throws -> UInt32 {
        try need(4); defer { offset += 4 }
        return UInt32(bytes[offset + 3]) << 24 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset])
    }
    mutating func u64le() throws -> UInt64 {
        let lo = UInt64(try u32le()), hi = UInt64(try u32le())
        return hi << 32 | lo
    }
    mutating func u64be() throws -> UInt64 {
        let hi = UInt64(try u32be()), lo = UInt64(try u32be())
        return hi << 32 | lo
    }
    mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
        try need(n); defer { offset += n }
        return bytes[offset..<(offset + n)]
    }
    mutating func data(_ n: Int) throws -> Data { Data(try take(n)) }
    mutating func ascii(_ n: Int) throws -> String { String(decoding: try take(n), as: UTF8.self) }
    func peek(_ n: Int) -> ArraySlice<UInt8> { bytes[min(offset, bytes.count)..<min(bytes.count, offset + max(0, n))] }
}

extension Data {
    /// True when the data starts with the given bytes.
    func hasPrefixBytes(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
        guard offset >= 0, count >= offset + prefix.count else { return false }
        var i = startIndex + offset
        for b in prefix { if self[i] != b { return false }; i += 1 }
        return true
    }
}

/// Byte search and text clean-up shared by the parsers. Text formats are parsed on bytes: Swift
/// treats "\r\n" as ONE Character, so comparing Characters with "\n" silently misses CRLF files.
enum Bytes {
    /// Offset of the first `pattern` in `b[from..<to]` (memmem), nil when absent.
    static func find(_ pattern: [UInt8], in b: [UInt8], from: Int = 0, to: Int? = nil) -> Int? {
        let end = min(to ?? b.count, b.count)
        guard from >= 0, from < end, !pattern.isEmpty, end - from >= pattern.count else { return nil }
        return b.withUnsafeBytes { hay in
            pattern.withUnsafeBytes { needle in
                guard let base = hay.baseAddress, let n = needle.baseAddress,
                      let hit = memmem(base + from, end - from, n, needle.count) else { return nil }
                return UnsafeRawPointer(hit) - base
            }
        }
    }

    static func find(_ pattern: String, in b: [UInt8], from: Int = 0, to: Int? = nil) -> Int? {
        find(Array(pattern.utf8), in: b, from: from, to: to)
    }

    /// CRLF and lone CR become LF.
    static func normalizedNewlines(_ b: [UInt8]) -> [UInt8] {
        guard b.contains(0x0D) else { return b }
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            if b[i] == 0x0D {
                out.append(0x0A)
                i += i + 1 < b.count && b[i + 1] == 0x0A ? 2 : 1
            } else { out.append(b[i]); i += 1 }
        }
        return out
    }

    /// Hex digits of a byte range as bytes (everything else is skipped), at most `limit` bytes.
    static func hex(_ b: ArraySlice<UInt8>, limit: Int = .max) -> [UInt8] {
        var out: [UInt8] = []
        var hi: UInt8?
        for u in b {
            let v: UInt8
            switch u {
            case 0x30...0x39: v = u - 0x30
            case 0x41...0x46: v = u - 0x41 + 10
            case 0x61...0x66: v = u - 0x61 + 10
            default: continue
            }
            if let h = hi { out.append(h << 4 | v); hi = nil } else { hi = v }
            if out.count >= limit { break }
        }
        return out
    }
}

extension Array where Element == UInt8 {
    func hasPrefixBytes(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
        guard offset >= 0, count >= offset + prefix.count else { return false }
        for (i, b) in prefix.enumerated() where self[offset + i] != b { return false }
        return true
    }
}

/// Formatting helpers shared by the cards.
enum Fmt {
    /// Longest time we print (about 31 years); damaged files claim more, which would not even fit an Int.
    static let maxSeconds = 1e9

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds <= maxSeconds else { return "–" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        let ms = Int(((seconds - Double(total)) * 1000).rounded(.down))
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        if total < 10 { return String(format: "%d.%03d s", s, ms) }
        return String(format: "%d:%02d", m, s)
    }

    /// hh:mm:ss.mmm (subtitle cues).
    static func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, abs(seconds) <= maxSeconds else { return "–" }
        let sign = seconds < 0 ? "-" : ""
        let ms = Int((abs(seconds) * 1000).rounded())
        return String(format: "%@%02d:%02d:%02d.%03d", sign, ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    /// Decimal units like Finder; own formatting so the UI language and not the system locale decides.
    static func bytes(_ n: Int64) -> String {
        if n < 1000 { return L10n.n(Int(n), "%d bytes") }
        var v = Double(n) / 1000, unit = "KB"
        for next in ["MB", "GB", "TB"] where v >= 999.5 { v /= 1000; unit = next }
        let text = unit == "KB" || v >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v)
        return text.replacingOccurrences(of: ".", with: L10n.decimalSeparator) + " " + unit
    }

    static func hz(_ rate: Double) -> String {
        rate >= 1000 ? String(format: "%.1f kHz", rate / 1000).replacingOccurrences(of: ".0 kHz", with: " kHz") : String(format: "%.0f Hz", rate)
    }

    /// Frame rate from a frame duration in nanoseconds, up to 3 decimals without trailing zeros, as
    /// ffprobe shows it: 41708333 ns → "23.976 fps", 33366667 → "29.97 fps", 40000000 → "25 fps".
    static func fps(frameNanoseconds: UInt64) -> String {
        guard frameNanoseconds > 0 else { return "–" }
        var text = String(format: "%.3f", 1e9 / Double(frameNanoseconds))
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + " fps"
    }
}
