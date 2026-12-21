import Foundation

/// Deterministic, locale-light formatting (golden outputs must not depend on the machine).
public enum DataFormat {
    /// "512 bytes", "1.2 KB", "3.4 MB" (decimal units like Finder).
    public static func bytes(_ n: Int64) -> String {
        if n < 1000 { return LF("%@ bytes", "\(n)") }
        let units = ["KB", "MB", "GB", "TB", "PB"]
        var value = Double(n) / 1000
        var unit = 0
        while value >= 999.95 && unit < units.count - 1 { value /= 1000; unit += 1 }
        let text = value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value)
        return decimalSeparator(text) + " " + units[unit]
    }

    public static func bytes(_ n: Int) -> String { bytes(Int64(n)) }

    /// Grouped integer in the shown language's style: 1,234,567 (English) or 1.234.567 (Turkish).
    public static func count(_ n: Int) -> String {
        let negative = n < 0
        var digits = String(n.magnitude)
        var groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        groups.insert(digits, at: 0)
        return (negative ? "-" : "") + groups.joined(separator: DataL10n.locale.groupingSeparator ?? ",")
    }

    public static func count(_ n: Int64) -> String { count(Int(clamping: n)) }

    /// "12 ms", "1.4 s".
    public static func duration(milliseconds ms: Double) -> String {
        if ms < 0 { return "–" }
        if ms < 1000 { return String(format: "%.0f ms", ms) }
        return decimalSeparator(String(format: "%.1f", ms / 1000)) + " s"
    }

    /// Percentage in the shown language's style: "87%" (Turkish "%87", German "87 %").
    public static func percent(_ fraction: Double) -> String {
        let v = Int((max(0, min(1, fraction)) * 100).rounded(.down))
        let f = NumberFormatter()
        f.numberStyle = .percent
        f.maximumFractionDigits = 0
        f.locale = DataL10n.locale
        return f.string(from: NSNumber(value: Double(v) / 100)) ?? "\(v)%"
    }

    /// ISO-like UTC date "2026-12-19 05:01:00 UTC".
    public static func date(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return f.string(from: d)
    }

    /// Hex of the first `max` bytes: "89 50 4e 47 …".
    public static func hexPreview(_ data: Data, max: Int = 16) -> String {
        let head = data.prefix(max).map { String(format: "%02x", $0) }.joined(separator: " ")
        return data.count > max ? head + " …" : head
    }

    /// At most `max` characters of `s`. The cost depends on `max`, not on the length of `s`
    /// (a file may reference one megabyte-sized string thousands of times).
    static func clip(_ s: String, _ max: Int) -> String {
        guard s.utf8.count > max, let end = s.index(s.startIndex, offsetBy: max, limitedBy: s.endIndex), end < s.endIndex else { return s }
        return String(s[..<end])
    }

    /// Single-line, length-capped text for table cells.
    public static func cell(_ s: String, max: Int = 400) -> String {
        var out = clip(s, max)
        if out.utf8.count < s.utf8.count { out += "…" }
        if out.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\t" }) {
            out = out.replacingOccurrences(of: "\r\n", with: "⏎")
                .replacingOccurrences(of: "\n", with: "⏎")
                .replacingOccurrences(of: "\r", with: "⏎")
                .replacingOccurrences(of: "\t", with: "⇥")
        }
        return out
    }

    private static func decimalSeparator(_ s: String) -> String {
        s.replacingOccurrences(of: ".", with: DataL10n.locale.decimalSeparator ?? ".")
    }
}
