import Foundation

/// Decides whether `$…$` in prose is TeX or just two dollar signs (prices, shell and template
/// variables). Notes are full of the latter, and typesetting them destroys text, so a span
/// that is not clearly math stays text.
enum InlineMathRule {
    /// The opening `$` must not follow a letter, a digit or another `$`. Han and kana are
    /// allowed: Chinese and Japanese text puts math next to characters without a space.
    static func canOpen(_ p: [UInt8], at i: Int) -> Bool {
        guard i > 0 else { return true }
        let b = p[i - 1]
        if b < 0x80 { return !(isLetterOrDigit(b) || b == 36) }
        var start = i - 1
        while start > 0, i - start < 4, p[start] & 0xC0 == 0x80 { start -= 1 }
        return !isAlphabeticScript(p[start..<i])
    }

    /// The closing `$` must not be followed by a letter, a digit, `{` or `(`. The one exception
    /// is an ordinal after a one-letter variable: `$n$th`.
    static func canClose(_ p: [UInt8], at k: Int, openedAt i: Int) -> Bool {
        guard k + 1 < p.count else { return true }
        let b = p[k + 1]
        if b < 0x80 {
            if b == 123 /* { */ || b == 40 /* ( */ { return false }
            guard isLetterOrDigit(b) else { return true }
            return k == i + 2 && isLetter(p[i + 1]) && p[k + 1] == 116 && k + 2 < p.count && p[k + 2] == 104
                && !(k + 3 < p.count && isLetterOrDigit(p[k + 3]))
        }
        var end = k + 2
        while end < p.count, end - k < 5, p[end] & 0xC0 == 0x80 { end += 1 }
        return !isAlphabeticScript(p[(k + 1)..<end])
    }

    /// Checks the text between the dollars of an inline span.
    static func accepts(_ tex: String) -> Bool {
        let c = Array(tex.unicodeScalars)
        guard let first = c.first, let last = c.last else { return false }
        let hasCommand = c.contains("\\")
        // Markdown or HTML structure inside the span: the dollars belong to different pieces of text.
        if contains(c, "**") || contains(c, "](") || c.contains("`") || hasHTMLTag(c) { return false }
        if !hasCommand && c.contains("\"") { return false }
        guard bracesBalanced(c) else { return false }
        // `${HOST}:$`, `${word}" …`: a shell or template variable.
        if let end = templateVariableEnd(c) {
            let rest = c[end...]
            if !(end == c.count && end == 3) && !rest.contains(where: { isTeX($0) }) { return false }
        }
        if readsLikeProse(c) { return false }
        // A dangling separator means the closing dollar starts the next variable: `$HOME/$`.
        if c.count > 1 && "/:(~".unicodeScalars.contains(last) { return false }
        if c.contains(where: { isTeX($0) }) { return true }

        // No TeX character at all: only short expressions such as `x`, `O(n)`, `a + b`, `2n` or `1`.
        if c.count > 1 && "+-,;[*".unicodeScalars.contains(last) { return false }
        if "'’)],;:?!/".unicodeScalars.contains(first) { return false }
        if c.contains("–") || c.contains("—") { return false }
        guard bracketsBalanced(c) else { return false }
        let spaced = c.contains { $0.properties.isWhitespace }
        let hasWord = longestLetterRun(c) >= 2
        if spaced && hasWord && !isShortSum(c) { return false }
        if startsWithNumber(c) {
            if hasWord { return false } // $600/ay, $10/mo, $5 US
            if spaced && !c.contains(where: { "+-*/<>".unicodeScalars.contains($0) }) { return false }
        }
        return true
    }

    /// `$$…$$` is explicit, but `kill $$ and echo $$` is not math either.
    static func acceptsDisplay(_ tex: String) -> Bool {
        let c = Array(tex.unicodeScalars)
        return c.contains(where: { isTeX($0) }) || !readsLikeProse(c)
    }

    // MARK: Pieces

    static func isLetter(_ b: UInt8) -> Bool { (b >= 65 && b <= 90) || (b >= 97 && b <= 122) }
    static func isLetterOrDigit(_ b: UInt8) -> Bool { isLetter(b) || (b >= 48 && b <= 57) }

    /// True when the single character in `bytes` is a letter of a script written with spaces.
    static func isAlphabeticScript(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let u = String(decoding: bytes, as: UTF8.self).unicodeScalars.first else { return false }
        return u.value < 0x2E80 && u.properties.isAlphabetic
    }

    static func isTeX(_ u: Unicode.Scalar) -> Bool {
        switch u {
        case "\\", "^", "_", "{", "}", "=": return true
        default: return false
        }
    }

    static func contains(_ c: [Unicode.Scalar], _ pair: String) -> Bool {
        let p = Array(pair.unicodeScalars)
        guard c.count >= 2 else { return false }
        for i in 0..<(c.count - 1) where c[i] == p[0] && c[i + 1] == p[1] { return true }
        return false
    }

    /// `</x` or `<tag` with a known name of at least two letters (`a<b` stays math).
    static func hasHTMLTag(_ c: [Unicode.Scalar]) -> Bool {
        for i in c.indices where c[i] == "<" && i + 1 < c.count {
            if c[i + 1] == "/", i + 2 < c.count, isASCIILetter(c[i + 2]) { return true }
            var name = ""
            var j = i + 1
            while j < c.count, name.count < 12, isASCIILetter(c[j]) || ("0"..."9").contains(c[j]) { name.unicodeScalars.append(c[j]); j += 1 }
            if name.count >= 2, j < c.count, c[j] == ">" || c[j] == " " || c[j] == "/", HTMLSanitizer.notebookTags.contains(name.lowercased()) { return true }
        }
        return false
    }

    static func isASCIILetter(_ u: Unicode.Scalar) -> Bool { ("a"..."z").contains(u) || ("A"..."Z").contains(u) }

    static func bracesBalanced(_ c: [Unicode.Scalar]) -> Bool {
        var depth = 0
        var i = 0
        while i < c.count {
            if c[i] == "\\" { i += 2; continue }
            if c[i] == "{" { depth += 1 } else if c[i] == "}" { depth -= 1; if depth < 0 { return false } }
            i += 1
        }
        return depth == 0
    }

    /// Round and square brackets may mix (`[0, 1)`) but must close.
    static func bracketsBalanced(_ c: [Unicode.Scalar]) -> Bool {
        var depth = 0
        for u in c {
            if u == "(" || u == "[" { depth += 1 } else if u == ")" || u == "]" { depth -= 1; if depth < 0 { return false } }
        }
        return depth == 0
    }

    /// Index after a leading `{identifier}`.
    static func templateVariableEnd(_ c: [Unicode.Scalar]) -> Int? {
        guard c.count >= 3, c[0] == "{", isASCIILetter(c[1]) || c[1] == "_" else { return nil }
        var i = 2
        while i < c.count, isASCIILetter(c[i]) || ("0"..."9").contains(c[i]) || c[i] == "_" || c[i] == "." || c[i] == "-" { i += 1 }
        return i < c.count && c[i] == "}" ? i + 1 : nil
    }

    static func startsWithNumber(_ c: [Unicode.Scalar]) -> Bool {
        guard let u = c.first(where: { $0 != "~" && $0 != "≈" }) else { return false }
        return ("0"..."9").contains(u)
    }

    static func longestLetterRun(_ c: [Unicode.Scalar]) -> Int {
        var best = 0, run = 0
        for u in c {
            run = u.properties.isAlphabetic ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    /// `TP + FP`, `dx / dt`: short names with an operator between every two of them.
    static func isShortSum(_ c: [Unicode.Scalar]) -> Bool {
        let tokens = c.split(whereSeparator: { $0.properties.isWhitespace })
        guard tokens.count % 2 == 1, longestLetterRun(c) <= 3, !startsWithNumber(c) else { return false }
        return tokens.enumerated().allSatisfy { i, t in
            let isOperator = t.count == 1 && "+-*/<>·×≤≥".unicodeScalars.contains(t[t.startIndex])
            return isOperator == (i % 2 == 1)
        }
    }

    /// Two plain words in a row, outside TeX commands and their arguments (`\text{if x}`).
    static func readsLikeProse(_ c: [Unicode.Scalar]) -> Bool {
        var previous = 0 // letters of the previous token when it is a word
        var i = 0
        while i < c.count {
            if c[i].properties.isWhitespace { i += 1; continue }
            var letters = 0
            var isWord = true
            while i < c.count, !c[i].properties.isWhitespace {
                let u = c[i]
                if u == "\\" {
                    isWord = false
                    i += 1
                    while i < c.count, isASCIILetter(c[i]) { i += 1 }
                    if i < c.count, c[i] == "{" { // skip the first argument
                        var depth = 0
                        repeat {
                            if c[i] == "\\" { i += 1 } else if c[i] == "{" { depth += 1 } else if c[i] == "}" { depth -= 1 }
                            i += 1
                        } while i < c.count && depth > 0
                    }
                    continue
                }
                if u.properties.isAlphabetic { letters += 1 }
                else if !".,;:!?'’()-".unicodeScalars.contains(u) { isWord = false }
                i += 1
            }
            if isWord && letters >= 2 {
                if previous >= 2 && (previous >= 3 || letters >= 3) { return true }
                previous = letters
            } else {
                previous = 0
            }
        }
        return false
    }
}
