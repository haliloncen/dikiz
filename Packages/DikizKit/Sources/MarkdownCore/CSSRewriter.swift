import Foundation

/// Walks CSS once and hands every `url(…)` and `@import` to the caller. Strings, comments and
/// quoted URLs (which may contain `)`) are kept intact. Linear in the size of the style sheet.
enum CSSRewriter {
    /// - url: replacement for `url(reference)`, e.g. `url("data:…")` or `none`.
    /// - importing: replacement for a whole `@import` statement (usually the imported rules).
    static func rewrite(_ css: String, url: (String) -> String, importing: (String) -> String) -> String {
        let b = Array(css.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            let c = b[i]
            switch c {
            case 47 /* / */ where i + 1 < b.count && b[i + 1] == 42 /* * */:
                let end = HTMLSanitizer.find(b, from: i + 2, "*/").map { $0 + 2 } ?? b.count
                out.append(contentsOf: b[i..<end])
                i = end
            case 34, 39 /* " ' */:
                let end = string(b, at: i).end
                out.append(contentsOf: b[i..<end])
                i = end
            case 92 /* \ */:
                let end = min(i + 2, b.count)
                out.append(contentsOf: b[i..<end])
                i = end
            case _ where (c == 117 || c == 85) /* u */ && startsURL(b, i):
                let (reference, end) = urlArgument(b, at: i + 4)
                out.append(contentsOf: Array(url(reference).utf8))
                i = end
            case 64 /* @ */ where HTMLSanitizer.hasPrefixCI(b, i, "@import"):
                let (reference, end) = importStatement(b, at: i + 7)
                out.append(contentsOf: Array(importing(reference).utf8))
                i = end
            default:
                out.append(c)
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// `url("…")` for a reference, escaped so that it cannot end the string.
    static func quoted(_ reference: String) -> String {
        var s = ""
        for u in reference.unicodeScalars {
            switch u {
            case "\"": s += "%22"
            case "\\": s += "%5C"
            case "\n", "\r", "\u{0C}": continue
            default: s.unicodeScalars.append(u)
            }
        }
        return "url(\"\(s)\")"
    }

    // MARK: Tokens

    private static func startsURL(_ b: [UInt8], _ i: Int) -> Bool {
        guard HTMLSanitizer.hasPrefixCI(b, i, "url(") else { return false }
        return i == 0 || !(HTMLSanitizer.isNameChar(b[i - 1]) && b[i - 1] != 58 /* : */)
    }

    /// A quoted string starting at `i`: its unescaped value and the offset after the closing quote.
    private static func string(_ b: [UInt8], at i: Int) -> (value: String, end: Int) {
        let quote = b[i]
        var value: [UInt8] = []
        var j = i + 1
        while j < b.count && b[j] != quote {
            if b[j] == 92 { j = unescape(b, at: j, into: &value); continue }
            if b[j] == 10 { return (String(decoding: value, as: UTF8.self), j) } // unterminated: CSS ends it here
            value.append(b[j])
            j += 1
        }
        return (String(decoding: value, as: UTF8.self), min(j + 1, b.count))
    }

    /// A backslash escape at `i`; returns the offset after it.
    private static func unescape(_ b: [UInt8], at i: Int, into out: inout [UInt8]) -> Int {
        var j = i + 1
        guard j < b.count else { return j }
        if b[j] == 10 { return j + 1 } // line continuation
        var code: UInt32 = 0
        while j < b.count, j - i <= 6, let d = MHTMLArchive.hexValue(b[j]) { code = code * 16 + UInt32(d); j += 1 }
        if j == i + 1 { out.append(b[j]); return j + 1 }
        if j < b.count, HTMLSanitizer.isSpace(b[j]) { j += 1 }
        out.append(contentsOf: Array(String(Character(Unicode.Scalar(code).flatMap { $0.value == 0 ? nil : $0 } ?? "\u{FFFD}")).utf8))
        return j
    }

    /// The argument of `url(`; returns the reference and the offset after `)`.
    private static func urlArgument(_ b: [UInt8], at start: Int) -> (String, Int) {
        var i = start
        while i < b.count && HTMLSanitizer.isSpace(b[i]) { i += 1 }
        if i < b.count, b[i] == 34 || b[i] == 39 {
            let (value, end) = string(b, at: i)
            var j = end
            while j < b.count && b[j] != 41 && b[j] != 59 && b[j] != 125 { j += 1 }
            return (value, j < b.count && b[j] == 41 ? j + 1 : j)
        }
        var value: [UInt8] = []
        while i < b.count && b[i] != 41 {
            if b[i] == 92 { i = unescape(b, at: i, into: &value); continue }
            value.append(b[i])
            i += 1
        }
        return (String(decoding: value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), min(i + 1, b.count))
    }

    /// The rest of an `@import`; returns the reference and the offset after `;`.
    private static func importStatement(_ b: [UInt8], at start: Int) -> (String, Int) {
        var i = start
        while i < b.count && HTMLSanitizer.isSpace(b[i]) { i += 1 }
        var reference = ""
        if i < b.count, b[i] == 34 || b[i] == 39 { (reference, i) = string(b, at: i) }
        else if HTMLSanitizer.hasPrefixCI(b, i, "url(") { (reference, i) = urlArgument(b, at: i + 4) }
        while i < b.count && b[i] != 59 && b[i] != 125 { i += 1 }
        return (reference, i < b.count && b[i] == 59 ? i + 1 : i)
    }
}
