import Foundation

/// HTML escaping and small text helpers shared by every renderer in this module.
public enum HTMLText {
    /// Escapes text content and attribute values (`&`, `<`, `>`, `"`, `'`).
    public static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count + 16)
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            case "\u{0}": out += "\u{FFFD}"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    /// Escapes a substring.
    public static func escape<S: StringProtocol>(_ s: S) -> String { escape(String(s)) }

    /// A safe fragment identifier from arbitrary text ("Başlık 1" -> "başlık-1").
    public static func slug(_ text: String) -> String {
        var out = ""
        var lastDash = false
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                lastDash = false
            } else if (ch == " " || ch == "-" || ch == "_") && !lastDash && !out.isEmpty {
                out.append("-")
                lastDash = true
            }
            if out.count >= 64 { break }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "section" : out
    }

    /// True when the text contains letters that only Turkish uses (sets `<html lang="tr">`,
    /// which gives WebKit the right İ/ı casing and hyphenation).
    public static func looksTurkish(_ text: String) -> Bool {
        var hits = 0
        for u in text.unicodeScalars.prefix(20_000) {
            switch u {
            // l10n-scan: off (letters of Turkish text being processed)
            case "ğ", "Ğ", "ı", "İ", "ş", "Ş": hits += 1
            // l10n-scan: on
            default: break
            }
            if hits >= 3 { return true }
        }
        return false
    }

    /// Strips ANSI escape sequences (CSI ... letter, OSC ... BEL/ST).
    public static func stripANSI(_ s: String) -> String {
        guard s.contains("\u{1B}") else { return s }
        var out = ""
        var it = s.unicodeScalars.makeIterator()
        while let c = it.next() {
            if c != "\u{1B}" { out.unicodeScalars.append(c); continue }
            guard let n = it.next() else { break }
            if n == "[" {
                while let x = it.next() { if (0x40...0x7E).contains(x.value) { break } }
            } else if n == "]" {
                var prevEsc = false
                while let x = it.next() {
                    if x == "\u{07}" || (prevEsc && x == "\\") { break }
                    prevEsc = (x == "\u{1B}")
                }
            }
        }
        return out
    }

    /// Converts ANSI SGR colour codes to escaped HTML spans (8/16 colours, bold); other
    /// escape sequences are dropped. Used for notebook tracebacks and stream output.
    public static func ansiToHTML(_ s: String) -> String {
        guard s.contains("\u{1B}") else { return escape(s) }
        var out = ""
        var open = false
        var text = ""
        func flushText() { out += escape(text); text = "" }
        var it = s.unicodeScalars.makeIterator()
        while let c = it.next() {
            if c != "\u{1B}" { text.unicodeScalars.append(c); continue }
            guard let n = it.next() else { break }
            guard n == "[" else { continue }
            var params = ""
            var final: Unicode.Scalar = "m"
            while let x = it.next() {
                if (0x40...0x7E).contains(x.value) { final = x; break }
                params.unicodeScalars.append(x)
            }
            guard final == "m" else { continue }
            flushText()
            if open { out += "</span>"; open = false }
            var classes: [String] = []
            for p in params.split(separator: ";").compactMap({ Int($0) }) {
                switch p {
                case 1: classes.append("ansi-bold")
                case 30...37: classes.append("ansi-fg\(p - 30)")
                case 90...97: classes.append("ansi-fg\(p - 90)")
                case 40...47: classes.append("ansi-bg\(p - 40)")
                default: break
                }
            }
            if !classes.isEmpty {
                out += "<span class=\"\(classes.joined(separator: " "))\">"
                open = true
            }
        }
        flushText()
        if open { out += "</span>" }
        return out
    }

    /// Plain text with collapsed whitespace (for titles, summaries, thumbnails).
    public static func collapseWhitespace(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// First `max` characters with an ellipsis.
    public static func clip(_ s: String, _ max: Int) -> String {
        s.count <= max ? s : String(s.prefix(max - 1)) + "…"
    }
}
