import Foundation

/// Errors of the Print3D parsers. Every parser throws these (never traps) on bad input.
public enum Print3DError: Error, CustomStringConvertible, Equatable {
    case notRecognized(String)
    case truncated(String)
    case corrupt(String)
    case tooLarge(String)
    case unsupported(String)
    case timedOut(String)
    /// Readable file of the right type, but nothing in it can be drawn.
    case noGeometry(String)

    /// Case name only, for public log lines: the details may quote file content or a path.
    var logCode: String {
        switch self {
        case .notRecognized: return "not-recognized"
        case .truncated: return "truncated"
        case .corrupt: return "corrupt"
        case .tooLarge: return "too-large"
        case .unsupported: return "unsupported"
        case .timedOut: return "timed-out"
        case .noGeometry: return "no-geometry"
        }
    }

    /// Sentence for the preview card, in the user's language. The details stay out of it: they are
    /// parser jargon and only useful in tests.
    var userMessage: String {
        switch self {
        case .notRecognized: return L10n.t("The content does not match this file type.")
        case .truncated: return L10n.t("The file is incomplete.")
        case .corrupt: return L10n.t("The file is damaged and cannot be read.")
        case .tooLarge: return L10n.t("The file is too large to preview.")
        case .unsupported: return L10n.t("This variant of the format is not supported yet.")
        case .timedOut: return L10n.t("Reading the file took too long.")
        case .noGeometry: return L10n.t("No geometry found.")
        }
    }

    public var description: String {
        switch self {
        case .notRecognized(let s): return "not recognized: \(s)"
        case .truncated(let s): return "truncated: \(s)"
        case .corrupt(let s): return "corrupt: \(s)"
        case .tooLarge(let s): return "too large: \(s)"
        case .unsupported(let s): return "unsupported: \(s)"
        case .timedOut(let s): return "timed out: \(s)"
        case .noGeometry(let s): return "no geometry: \(s)"
        }
    }
}

/// Wall-clock budget shared by a parse/render pipeline. Parsers poll `expired` every few
/// thousand iterations and return what they have (degrade instead of timing out, contract §2.9).
public struct Deadline: Sendable {
    public let end: UInt64
    public init(seconds: TimeInterval) {
        end = DispatchTime.now().uptimeNanoseconds &+ UInt64(max(0, seconds) * 1e9)
    }
    public static var none: Deadline { Deadline(seconds: 3600) }
    public var expired: Bool { DispatchTime.now().uptimeNanoseconds >= end }
    public var remaining: TimeInterval {
        let now = DispatchTime.now().uptimeNanoseconds
        return now >= end ? 0 : Double(end - now) / 1e9
    }
}

extension Int {
    /// Converts a number that came out of a file. `Int(x)` traps on NaN, infinity and anything
    /// beyond Int.max; this maps NaN to 0 and clamps the rest, so later additions cannot overflow.
    /// Every float-to-integer conversion of file data in this module goes through here.
    @inline(__always) init<T: BinaryFloatingPoint>(clamped x: T) {
        if !(x > -1e15) { self = x.isNaN ? 0 : -1_000_000_000_000_000 } else if x > 1e15 { self = 1_000_000_000_000_000 } else { self = Int(x) }
    }
}

/// Little helpers over raw bytes. All reads are bounds-checked and return nil/0 when out of range.
struct ByteReader {
    let base: UnsafePointer<UInt8>
    let count: Int

    init(_ buffer: UnsafeRawBufferPointer) {
        if let b = buffer.baseAddress, buffer.count > 0 {
            base = b.assumingMemoryBound(to: UInt8.self)
            count = buffer.count
        } else {
            base = UnsafePointer(bitPattern: 1)!
            count = 0
        }
    }

    @inline(__always) func u8(_ i: Int) -> UInt8? { i >= 0 && i < count ? base[i] : nil }
    @inline(__always) func u16le(_ i: Int) -> UInt16? {
        guard i >= 0, i + 2 <= count else { return nil }
        return UInt16(base[i]) | UInt16(base[i + 1]) << 8
    }
    @inline(__always) func u32le(_ i: Int) -> UInt32? {
        guard i >= 0, i + 4 <= count else { return nil }
        return UInt32(base[i]) | UInt32(base[i + 1]) << 8 | UInt32(base[i + 2]) << 16 | UInt32(base[i + 3]) << 24
    }
    @inline(__always) func u32be(_ i: Int) -> UInt32? {
        guard i >= 0, i + 4 <= count else { return nil }
        return UInt32(base[i]) << 24 | UInt32(base[i + 1]) << 16 | UInt32(base[i + 2]) << 8 | UInt32(base[i + 3])
    }
    @inline(__always) func u64le(_ i: Int) -> UInt64? {
        guard let lo = u32le(i), let hi = u32le(i + 4) else { return nil }
        return UInt64(lo) | UInt64(hi) << 32
    }
    @inline(__always) func f32le(_ i: Int) -> Float? {
        guard let bits = u32le(i) else { return nil }
        return Float(bitPattern: bits)
    }
    func matches(_ ascii: String, at i: Int) -> Bool {
        let bytes = Array(ascii.utf8)
        guard i >= 0, i + bytes.count <= count else { return false }
        for (k, b) in bytes.enumerated() where base[i + k] != b { return false }
        return true
    }
    func string(_ range: Range<Int>, encoding: String.Encoding = .utf8) -> String {
        let lo = max(0, range.lowerBound), hi = min(count, range.upperBound)
        guard hi > lo else { return "" }
        let d = Data(bytes: base + lo, count: hi - lo)
        return String(data: d, encoding: encoding) ?? String(decoding: d, as: UTF8.self)
    }
}

/// Fast ASCII number parsing (no locale, no allocation). Used by the hot loops of the
/// 3MF/OBJ/PLY/G-code scanners. Accepts `[+-]digits[.digits][(e|E)[+-]digits]`.
enum FastNumber {
    static let pow10: [Double] = (0..<23).map { pow(10.0, Double($0)) }

    /// Parses a number starting at `p` (not past `end`); returns the value and the index after it.
    @inline(__always)
    static func parseDouble(_ p: UnsafePointer<UInt8>, _ start: Int, _ end: Int) -> (Double, Int)? {
        var i = start
        guard i < end else { return nil }
        var negative = false
        if p[i] == 45 { negative = true; i += 1 } else if p[i] == 43 { i += 1 }
        var mantissa: UInt64 = 0
        var digits = 0
        var exponent = 0
        var any = false
        while i < end {
            let c = p[i] &- 48
            if c > 9 { break }
            any = true
            if digits < 18 { mantissa = mantissa &* 10 &+ UInt64(c); if mantissa > 0 { digits += 1 } } else { exponent += 1 }
            i += 1
        }
        if i < end && p[i] == 46 {
            i += 1
            while i < end {
                let c = p[i] &- 48
                if c > 9 { break }
                any = true
                if digits < 18 { mantissa = mantissa &* 10 &+ UInt64(c); if mantissa > 0 { digits += 1 }; exponent -= 1 }
                i += 1
            }
        }
        guard any else { return nil }
        if i < end && (p[i] == 101 || p[i] == 69) {
            var j = i + 1
            var eneg = false
            if j < end && p[j] == 45 { eneg = true; j += 1 } else if j < end && p[j] == 43 { j += 1 }
            var e = 0
            var eany = false
            while j < end {
                let c = p[j] &- 48
                if c > 9 { break }
                if e < 10_000 { e = e * 10 + Int(c) }
                eany = true
                j += 1
            }
            if eany { exponent += eneg ? -e : e; i = j }
        }
        var value = Double(mantissa)
        if exponent != 0 {
            if exponent > 0 {
                value *= exponent < pow10.count ? pow10[exponent] : pow(10.0, Double(exponent))
            } else {
                let ne = -exponent
                value /= ne < pow10.count ? pow10[ne] : pow(10.0, Double(ne))
            }
        }
        if !value.isFinite { value = 0 }
        return (negative ? -value : value, i)
    }

    @inline(__always)
    static func parseInt(_ p: UnsafePointer<UInt8>, _ start: Int, _ end: Int) -> (Int, Int)? {
        var i = start
        guard i < end else { return nil }
        var negative = false
        if p[i] == 45 { negative = true; i += 1 } else if p[i] == 43 { i += 1 }
        var v = 0
        var any = false
        while i < end {
            let c = p[i] &- 48
            if c > 9 { break }
            if v < Int.max / 20 { v = v * 10 + Int(c) }
            any = true
            i += 1
        }
        return any ? (negative ? -v : v, i) : nil
    }

    static func double(_ s: Substring) -> Double? {
        var s = s
        return s.withUTF8 { buf -> Double? in
            guard let b = buf.baseAddress else { return nil }
            var i = 0
            while i < buf.count && (b[i] == 32 || b[i] == 9) { i += 1 }
            return parseDouble(b, i, buf.count)?.0
        }
    }
    static func double(_ s: String) -> Double? { double(Substring(s)) }
}

extension Data {
    /// Executes `body` with a raw pointer view (empty data gets a valid empty reader).
    func withReader<T>(_ body: (ByteReader) throws -> T) rethrows -> T {
        try withUnsafeBytes { try body(ByteReader($0)) }
    }

    func hasPrefix(_ bytes: [UInt8]) -> Bool {
        guard count >= bytes.count else { return false }
        for (i, b) in bytes.enumerated() where self[startIndex + i] != b { return false }
        return true
    }
}

/// Byte helpers used by text-ish formats.
enum ASCII {
    @inline(__always) static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 13 || c == 10 }
    @inline(__always) static func lower(_ c: UInt8) -> UInt8 { (c >= 65 && c <= 90) ? c + 32 : c }
    @inline(__always) static func upper(_ c: UInt8) -> UInt8 { (c >= 97 && c <= 122) ? c - 32 : c }
    @inline(__always) static func isLetter(_ c: UInt8) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
    @inline(__always) static func isDigit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }

    /// Fraction of bytes in `data` that look like text (printable ASCII, tab, CR, LF, or UTF-8 high bytes).
    static func textRatio(_ data: Data) -> Double {
        guard !data.isEmpty else { return 0 }
        var ok = 0
        for c in data where c == 9 || c == 10 || c == 13 || (c >= 32 && c < 127) || c >= 0x80 { ok += 1 }
        return Double(ok) / Double(data.count)
    }
}

extension String {
    /// Trims spaces, tabs and line breaks.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
