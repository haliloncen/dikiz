import Foundation

/// Text that names a value kept elsewhere: `${NAME}`, `$NAME`, `$(command)`, `{{ template }}`,
/// `%NAME%`, `<placeholder>`. A default written inside one (`${NAME:-value}`, `${name:value}`,
/// `{{ default "value" .Values.x }}`) is a value like any other.
enum References {
    /// Longest reference that is looked at.
    static let maxLength = 1024

    /// `r` holds references and nothing else but signs between them, and none has a default that
    /// `isHarmless` rejects.
    static func isWhole(_ r: Range<Int>, _ b: UnsafePointer<UInt8>, isHarmless: (Range<Int>) -> Bool) -> Bool {
        guard r.count >= 2 else { return false }
        let first = b[r.lowerBound], last = b[r.upperBound - 1]
        if first == 60 { return last == 62 || memmem(b + r.lowerBound, r.count, "</", 2) != nil } // also a text with tags
        if first == 37 { return isPercent(r, b) }
        var i = r.lowerBound
        var found = false, isBare = false, hasSigns = false
        while i < r.upperBound {
            let c = b[i], next = i + 1 < r.upperBound ? b[i + 1] : 0
            if c == 36, next == 36 { i += 1; continue }                         // compose writes `$$NAME`
            if c == 123, next == 37, let end = memmem(b + i, r.upperBound - i, "%}", 2) {    // {% if x %}
                i = UnsafeRawPointer(end) - UnsafeRawPointer(b) + 2
                found = true
                continue
            }
            if c == 36 || (c == 123 && next == 123) {
                if let reference = braces(i, r.upperBound, b) {
                    if let value = reference.value {
                        if !value.isEmpty, !isHarmless(value) { return false }
                    } else if next != 123 || c == 36 && b[i + 2] != 123, (i..<reference.end).contains(where: { b[$0] == 34 || b[$0] == 39 || b[$0] == 96 }) {
                        return false                                            // `${encode("x")}`: an expression with a text in it
                    }
                    i = reference.end
                    // `{{ dir }}/file`: a path.
                    if i < r.upperBound, b[i] == 47 {
                        while i < r.upperBound, InlineSecrets.isNameByte(b[i]) || b[i] == 47 { i += 1 }
                    }
                } else if c == 36, next == 40, let end = parentheses(i + 1, r.upperBound, b) {
                    i = end
                } else if c == 36, isUpper(next) || next == 95 {
                    i += 1
                    while i < r.upperBound, isUpper(b[i]) || isDigit(b[i]) || b[i] == 95 { i += 1 }
                    if i < r.upperBound, isLetter(b[i]) { return false }
                    isBare = true
                } else { return false }
                found = true
                continue
            }
            if isLetter(c) || isDigit(c) || c >= 0x7F { return false }
            if c != 58, c != 47, c != 44, c != 32 { hasSigns = true }
            i += 1
        }
        return found && !(isBare && hasSigns)                                   // `$A!x` is a password
    }

    /// The default when `r` is one reference with one, else `r`.
    static func valuePart(of r: Range<Int>, _ b: UnsafePointer<UInt8>) -> Range<Int> {
        guard r.count > 4, let reference = braces(r.lowerBound, r.upperBound, b), reference.end == r.upperBound,
              let value = reference.value, !value.isEmpty else { return r }
        return value
    }

    /// Defaults of references whose own name `isSensitive`, anywhere in the text. `isCode`: a dash
    /// or "=" after the name is arithmetic, no default. `isShell`: a colon alone takes a piece of the
    /// value (`${NAME:offset}`).
    static func defaults(_ b: UnsafePointer<UInt8>, _ n: Int, isCode: Bool, isShell: Bool, isSensitive: (Range<Int>) -> Bool, _ found: (Range<Int>) -> Void) {
        var from = 0
        while from + 4 < n, let hit = memmem(b + from, n - from, "${", 2) {
            let at = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
            from = at + 2
            let name = self.name(from, n, b)
            guard name.count >= 3, name.upperBound < n else { continue }
            let c = b[name.upperBound]
            if isShell, c == 58, at + 3 < n, ![45, 61].contains(b[min(n - 1, name.upperBound + 1)]) { continue }
            guard c == 58 || (!isCode && (c == 45 || c == 61)), isSensitive(name),
                  let reference = braces(at, n, b), let value = reference.value, !value.isEmpty else { continue }
            found(value)
            from = reference.end
        }
        from = 0
        while from + 4 < n, let hit = memmem(b + from, n - from, "{{", 2) {
            let at = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
            guard let close = memmem(b + at + 2, n - at - 2, "}}", 2) else { return }
            let end = UnsafeRawPointer(close) - UnsafeRawPointer(b)
            from = end + 2
            guard end - at <= maxLength, let value = templateValue(at + 2..<end, b), !value.isEmpty else { continue }
            var i = at + 2
            while i < end {
                if i == value.lowerBound { i = value.upperBound; continue }
                let start = i
                while i < end, InlineSecrets.isNameByte(b[i]) { i += 1 }
                if i - start >= 3, isSensitive(start..<i) { found(value); break }
                if i == start { i += 1 }
            }
        }
    }

    // MARK: - Parts

    /// `${…}`, `${{ … }}` or `{{ … }}` at `i`: its end and the value written in it.
    private static func braces(_ i: Int, _ limit: Int, _ b: UnsafePointer<UInt8>) -> (end: Int, value: Range<Int>?)? {
        let e = min(limit, i + maxLength)
        let open = b[i] == 36 ? i + 1 : i
        guard open + 1 < e, b[open] == 123 else { return nil }
        if b[open + 1] == 123 {
            guard let close = memmem(b + open + 2, e - open - 2, "}}", 2) else { return nil }
            let end = UnsafeRawPointer(close) - UnsafeRawPointer(b)
            return (end + 2, templateValue(open + 2..<end, b))
        }
        guard open > i else { return nil }
        var depth = 1, close = open + 1
        while close < e {
            if b[close] == 123 { depth += 1 } else if b[close] == 125 { depth -= 1; if depth == 0 { break } } else if b[close] == 10 { return nil }
            close += 1
        }
        guard close < e else { return nil }
        let name = self.name(open + 1, close, b)
        guard name.upperBound < close, !name.isEmpty else { return (close + 1, nil) }
        var value = name.upperBound + 1..<close
        switch b[name.upperBound] {
        case 45, 61: break                                                      // ${NAME-value} ${NAME=value}
        case 58:
            guard let c = value.first.map({ b[$0] }) else { return (close + 1, nil) }
            if c == 45 || c == 61 { value = value.lowerBound + 1..<close }      // ${NAME:-value} ${NAME:=value}
            else if c == 63 || c == 43 { return (close + 1, nil) }              // ${NAME:?message} ${NAME:+other}
            else if isSource(name, b) || isSubstring(value, b) { return (close + 1, nil) }
        default: return (close + 1, nil)                                        // ${NAME%x} ${NAME[0]} ${call(x)}
        }
        return (close + 1, value)
    }

    /// The name after `${`. A dash ends the name of an environment variable (`${NAME-value}`), not of
    /// a property (`${app.db-password}`).
    private static func name(_ from: Int, _ e: Int, _ b: UnsafePointer<UInt8>) -> Range<Int> {
        var i = from
        var isVariable = true
        while i < e, i - from < 128, InlineSecrets.isNameByte(b[i]), !(b[i] == 45 && isVariable) {
            if !isUpper(b[i]), !isDigit(b[i]), b[i] != 95 { isVariable = false }
            i += 1
        }
        return from..<i
    }

    /// `${env:NAME}`, `${file:/path}`, `${secret:name}`: the word names the place of the value.
    private static func isSource(_ name: Range<Int>, _ b: UnsafePointer<UInt8>) -> Bool {
        guard name.allSatisfy({ b[$0] >= 97 && b[$0] <= 122 || isDigit(b[$0]) }) else { return false }
        let text = String(decoding: UnsafeBufferPointer(start: b + name.lowerBound, count: name.count), as: UTF8.self)
        return ["secret", "secrets"].contains(text) || !SecretNames.isSensitiveKey(text)
    }

    /// `${NAME:0:4}`, `${NAME: -4}`, `${NAME:$i}`: a piece of the value.
    private static func isSubstring(_ r: Range<Int>, _ b: UnsafePointer<UInt8>) -> Bool {
        if b[r.lowerBound] == 36, r.count < 2 || b[r.lowerBound + 1] != 123 { return true }
        let colon = r.contains { b[$0] == 58 }
        return (colon || r.count <= 3 || b[r.lowerBound] == 32) && r.allSatisfy { isDigit(b[$0]) || b[$0] == 58 || b[$0] == 45 || b[$0] == 32 || b[$0] == 36 }
    }

    /// The literal of a template that is a value: after `default` (`default "x" .y`, `.y | default "x"`,
    /// `default('x')`), after `||`, or the first word (`{{ "x" | b64enc }}`).
    private static func templateValue(_ r: Range<Int>, _ b: UnsafePointer<UInt8>) -> Range<Int>? {
        var i = r.lowerBound
        while i < r.upperBound, b[i] == 45 || b[i] == 32 { i += 1 }
        if let value = literal(i, r.upperBound, b) {
            var p = value.upperBound
            while p < r.upperBound, [92, 34, 39, 96, 32].contains(b[p]) { p += 1 }
            if p == r.upperBound || b[p] == 124 || b[p] == 45 { return value.contains { isLetter(b[$0]) || isDigit(b[$0]) } ? value : nil }
        }
        while i < r.upperBound {
            var after: Int?
            if b[i] == 124, i + 1 < r.upperBound, b[i + 1] == 124 { after = i + 2 }
            else if b[i] == 100, i + 7 <= r.upperBound, memcmp(b + i, "default", 7) == 0, !InlineSecrets.isNameByte(b[i - 1]),
                    i + 7 < r.upperBound, b[i + 7] == 32 || b[i + 7] == 40 { after = i + 7 }
            if var p = after {
                while p < r.upperBound, b[p] == 32 || b[p] == 40 { p += 1 }
                if let value = literal(p, r.upperBound, b) { return value }
                i = p
            } else { i += 1 }
        }
        return nil
    }

    /// The content of a string literal at `i`; its quotes may be escaped (`\"x\"` in JSON).
    private static func literal(_ i: Int, _ e: Int, _ b: UnsafePointer<UInt8>) -> Range<Int>? {
        var i = i
        let isEscaped = i < e && b[i] == 92
        if isEscaped { i += 1 }
        guard i < e, b[i] == 34 || b[i] == 39 || b[i] == 96 else { return nil }
        var close = i + 1
        while close < e, b[close] != b[i] { close += !isEscaped && b[close] == 92 && b[i] == 34 ? 2 : 1 }
        guard close < e else { return i + 1..<e }
        return i + 1..<max(i + 1, isEscaped && b[close - 1] == 92 ? close - 1 : close)
    }

    private static func parentheses(_ open: Int, _ limit: Int, _ b: UnsafePointer<UInt8>) -> Int? {
        var depth = 0, i = open
        while i < min(limit, open + maxLength) {
            if b[i] == 40 { depth += 1 } else if b[i] == 41 { depth -= 1; if depth == 0 { return i + 1 } }
            i += 1
        }
        return nil
    }

    /// `%NAME%`, `% statement %` (of `{% … %}`), `%env(NAME)%`, `%{lookup('x')}`, `%(name)s`, and the short ones of printf (`%s`, `%1$s`).
    private static func isPercent(_ r: Range<Int>, _ b: UnsafePointer<UInt8>) -> Bool {
        let inner = r.lowerBound + 1..<r.upperBound - 1, second = b[r.lowerBound + 1], last = b[r.upperBound - 1]
        if last == 37, r.count > 2, second == 32 || second == 45 { return true }
        if last == 37 { return !inner.isEmpty && inner.allSatisfy { InlineSecrets.isNameByte(b[$0]) || b[$0] == 40 || b[$0] == 41 || b[$0] == 58 } }
        if second == 123 { return last == 125 }
        if second == 40 { return r.count >= 4 && b[r.upperBound - 2] == 41 }
        return r.count <= 5 && (isLetter(last) || last == 64) && inner.allSatisfy { isDigit(b[$0]) || [36, 46, 108, 104, 113, 122, 45].contains(b[$0]) }
    }

    private static func isUpper(_ c: UInt8) -> Bool { c >= 65 && c <= 90 }
    private static func isLetter(_ c: UInt8) -> Bool { c | 0x20 >= 97 && c | 0x20 <= 122 }
    private static func isDigit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
}
