import Foundation

/// `.env` value masking (values masked by default; thumbnails show key names only).
///
/// **Fails closed.** A line is shown only when it is understood: blank, a comment without `=`
/// or `:`, or an assignment whose value is replaced by the mask. Everything else (the rest of a
/// damaged or unquoted multi-line value, prose, stray tokens) is replaced as a whole. Commented
/// assignments (`# OLD_KEY=...`) are masked like live ones.
///
/// `.envrc` (direnv) is shell code: there, lines without an assignment stay readable, but from
/// the first `NAME=` of a line on everything is masked, and long tokens are masked anywhere.
///
/// The only env masker: CodePreview, PlainPreview, the text thumbnails and files inside archives
/// use it, so the same file looks the same everywhere.
public enum EnvMasking {
    /// Fixed-width mask: never reveals the value's length.
    public static let mask = "••••••"

    public enum Dialect: Equatable, Sendable {
        /// `KEY=value` files (`.env`, `.env.local`, `.flaskenv`, `prod.env`).
        case dotenv
        /// Shell code with assignments (`.envrc`).
        case shell
    }

    public struct Result: Equatable, Sendable {
        public var text: String
        public var maskedValues: Int
        /// Live assignments (not the commented-out ones).
        public var keys = 0
    }

    // MARK: - Names

    private static let backupSuffixes = ["~", ".bak", ".old", ".orig", ".backup", ".save", ".swp"]
    private static let templateWords = ["example", "sample", "template", "dist", "defaults"]

    /// The dialect of an env file by name, or nil when the name is not an env file. Backup copies
    /// (`.env~`, `.env.bak`) and templates (`.env.example`, `.env.sample`, `.env.defaults`,
    /// `.env.template`, `.env.dist`) count: masking has no exceptions (owner rule, 2026-12-19),
    /// because people do paste real values into "templates". The Show values switch reveals them.
    public static func dialect(forFileName fileName: String) -> Dialect? {
        let name = withoutBackupSuffix(fileName)
        if let dialect = dialect(ofName: name) { return dialect }
        // The template of an env name (`prod.env.dist`, `app.env-example`).
        for word in templateWords where name.hasSuffix(word) {
            let stem = name.dropLast(word.count)
            if let separator = stem.last, "._-".contains(separator) { return dialect(ofName: String(stem.dropLast())) }
        }
        return nil
    }

    private static func dialect(ofName name: String) -> Dialect? {
        if name.hasPrefix(".envrc") { return .shell }
        if name == ".flaskenv" || name == ".dev.vars" || name.hasPrefix(".dev.vars.") { return .dotenv }
        if name == ".env" || [".env.", ".env-", ".env_"].contains(where: name.hasPrefix) { return .dotenv }
        return name.hasSuffix(".env") && name.count > 4 ? .dotenv : nil
    }

    private static func withoutBackupSuffix(_ fileName: String) -> String {
        var name = fileName.lowercased()
        while let suffix = backupSuffixes.first(where: { name.hasSuffix($0) && name.count > $0.count }) {
            name.removeLast(suffix.count)
        }
        return name
    }

    // MARK: - Masking

    /// Masks every value. Key names, blank lines, plain comments and line endings stay.
    public static func mask(_ text: String, dialect: Dialect = .dotenv) -> Result {
        var masker = run(text, dialect, wantsKeys: false)
        return Result(text: String(decoding: masker.takeOutput(), as: UTF8.self), maskedValues: masker.masked, keys: masker.keyCount)
    }

    /// Thumbnail form: the live assignments only (`KEY=••••••`), one per line.
    public static func keysOnly(_ text: String, dialect: Dialect = .dotenv) -> String {
        var keys = run(text, dialect, wantsKeys: true).keys
        if keys.last == 10 { keys.removeLast() }
        return String(decoding: keys, as: UTF8.self)
    }

    private static func run(_ text: String, _ dialect: Dialect, wantsKeys: Bool) -> EnvMasker {
        var text = text
        return text.withUTF8 { bytes in
            var masker = EnvMasker(bytes: bytes, dialect: dialect, wantsKeys: wantsKeys)
            if !bytes.isEmpty { masker.run() }
            return masker
        }
    }
}

/// One pass over the UTF-8 bytes, line by line. `open` carries a value that spans lines.
private struct EnvMasker {
    private let b: UnsafePointer<UInt8> // valid only while `run()` executes
    private let count: Int
    private let dialect: EnvMasking.Dialect
    private var out: [UInt8] = []
    private let wantsKeys: Bool
    private(set) var keys: [UInt8] = []
    private(set) var masked = 0
    private(set) var keyCount = 0

    /// A value that continues on the next line; those lines are hidden (shown empty, so line
    /// numbers still match the file).
    private enum Open: Equatable {
        case none
        case quote(UInt8)
        case brackets(depth: Int, inString: Bool)
        case backslash
    }
    private var open: Open = .none
    /// The open value started in a comment: only further comment lines continue it.
    private var openInComment = false
    /// The line above belongs to a broken value (a stray line, a quote that closed in the middle of a
    /// line): a name must look like an environment variable to be shown.
    private var damaged = false
    /// The line above ends in a long unbroken run: an unquoted value may be wrapped over lines.
    private var longRun = false

    private static let mask = Array(EnvMasking.mask.utf8)

    init(bytes: UnsafeBufferPointer<UInt8>, dialect: EnvMasking.Dialect, wantsKeys: Bool) {
        self.wantsKeys = wantsKeys
        b = bytes.baseAddress ?? UnsafePointer(bitPattern: 1)!
        count = bytes.count
        self.dialect = dialect
        out.reserveCapacity(bytes.count + 64)
    }

    mutating func takeOutput() -> [UInt8] {
        defer { out = [] }
        return out
    }

    mutating func run() {
        var start = 0
        while true {
            var end = start
            while end < count, b[end] != 10, b[end] != 13 { end += 1 } // LF, CRLF and lone CR
            line(start, end)
            guard end < count else { return }
            out.append(b[end])
            start = end + 1
            if b[end] == 13, start < count, b[start] == 10 { out.append(10); start += 1 }
        }
    }

    // MARK: Lines

    private mutating func line(_ s: Int, _ e: Int) {
        let c = skipSpaces(s, e)
        let isComment = c < e && b[c] == 35
        if open != .none {
            if openInComment ? !isComment : leavesBrackets(s, e) {
                open = .none // the value ended without its closing mark
            } else {
                continueValue(openInComment ? skipHashes(c, e) : c, e)
                return
            }
        }
        let afterRun = longRun
        longRun = false
        if c == e { copy(s, e); return }
        if isComment { comment(s, c, e); return }
        if let value = assignment(c, e, afterRun: afterRun), !damaged || isSound(c, value, e) {
            damaged = false
            openInComment = false
            longRun = endsInLongRun(value, e)
            let from = out.count
            emit(s, value, e)
            keyCount += 1
            if wantsKeys { keys.append(contentsOf: out[from...]); keys.append(10) }
            return
        }
        switch dialect {
        case .dotenv:
            hide()
            longRun = endsInLongRun(c, e)
            damaged = damaged || looksLikePieceOfValue(c, e)
        case .shell:
            openInComment = false
            shellCode(s, e)
        }
    }

    /// In a damaged part of the file: `NAME=value` with a conventional name and a value that ends here.
    private func isSound(_ c: Int, _ value: Int, _ e: Int) -> Bool {
        let key = word("export", c, e) ?? c, v = skipSpaces(value, e)
        guard v < e, b[v] != 61, openState(v, e) == .none else { return false }
        var p = key, upper = false, lower = false, underscore = false
        while p < e, b[p] != 61, b[p] != 58, !isSpace(b[p]) {
            if b[p] == 95 { underscore = true } else if b[p] >= 65, b[p] <= 90 { upper = true } else if isLetter(b[p]) { lower = true } else if !isKeyByte(b[p]) || b[p] == 45 || b[p] == 46 { return false }
            p += 1
        }
        return !lower || (underscore && !upper)
    }

    /// A stray line that is one long word or has a quote: the value it belongs to may go on below.
    private func looksLikePieceOfValue(_ c: Int, _ e: Int) -> Bool {
        if b[c] == 91, b[e - 1] == 93 { return false } // "[section]"
        let words = UnsafeBufferPointer(start: b + c, count: e - c)
        return words.contains(where: isQuote) || (e - c >= 4 && !words.contains(where: isSpace) && !words.allSatisfy(isLetter))
    }

    /// 40 or more characters of a key or a hash up to the end of the line.
    private func endsInLongRun(_ s: Int, _ e: Int) -> Bool {
        guard e - s >= 40 else { return false }
        var i = e
        while i > e - 40, isTokenByte(b[i - 1]), b[i - 1] != 61 { i -= 1 }
        return i == e - 40
    }

    private mutating func comment(_ s: Int, _ c: Int, _ e: Int) {
        let body = skipHashes(c, e)
        if let value = assignment(body, e) {
            emit(s, value, e)
            openInComment = open != .none
            return
        }
        // "# ===== Database =====" is a heading, not an assignment.
        var from = body, to = e
        if body + 3 <= e, b[body] == 61, b[body + 1] == 61, b[body + 2] == 61 {
            while from < to, b[from] == 61 { from += 1 }
            while to > from, b[to - 1] == 61 || isSpace(b[to - 1]) { to -= 1 }
        }
        if contains(61, from, to) || contains(58, from, to) {
            copy(s, body)
            hide()
        } else {
            redactTokens(s, e) { word, count in word.hasLetter && (count >= 32 || (count >= 12 && word.hasDigit)) }
        }
    }

    /// A line of `.envrc` that does not start with an assignment.
    private mutating func shellCode(_ s: Int, _ e: Int) {
        var i = s + 1
        while i < e {
            // NAME= anywhere ("[ -f x ] && export TOKEN=abc"), not "==" and not " = ".
            if b[i] == 61, isKeyByte(b[i - 1]), i + 1 >= e || b[i + 1] != 61 { emit(s, i + 1, e); return }
            // "Authorization: ...", "password: ..." (not "https://").
            if b[i] == 58, i + 1 < e, b[i + 1] != 47, endsInSecretWord(s, i) {
                var value = skipSpaces(i + 1, e)
                value = word("Bearer", value, e) ?? word("Basic", value, e) ?? value
                var stop = value
                while stop < e, !isQuote(b[stop]) { stop += 1 }
                if stop > value {
                    copy(s, value)
                    hide()
                    if stop < e { shellCode(stop, e) }
                    return
                }
            }
            i += 1
        }
        redactTokens(s, e) { word, count in
            guard word.hasDigit, word.hasLetter else { return false }
            return word.hasSlash ? count >= 40 && word.hasUpper && word.hasLower : count >= 20
        }
    }

    /// Replaces the rest of the line by the mask.
    private mutating func hide() {
        out.append(contentsOf: Self.mask)
        masked += 1
    }

    /// Writes `[s, value)` as it is, masks `[value, e)` and records whether the value goes on.
    private mutating func emit(_ s: Int, _ value: Int, _ e: Int) {
        let v = skipSpaces(value, e)
        copy(s, v)
        guard v < e else { return } // empty value: nothing to hide
        if isQuote(b[v]) {
            out.append(b[v]); hide(); out.append(b[v])
        } else {
            hide()
        }
        open = openState(v, e)
    }

    // MARK: Assignments

    /// Start of the value when `[i, e)` is `KEY=value`, `KEY: value`, `export KEY=value`,
    /// `setenv KEY value` or `set -x KEY value`; nil otherwise.
    private func assignment(_ i: Int, _ e: Int, afterRun: Bool = false) -> Int? {
        var p = i
        var valueAfterSpace = false
        if let next = word("setenv", p, e) {
            p = next
            valueAfterSpace = true
        } else if let next = word("export", p, e) ?? word("declare", p, e) ?? word("typeset", p, e)
                    ?? word("readonly", p, e) ?? word("local", p, e) ?? word("set", p, e) {
            p = next
            while p < e, b[p] == 45 { // options: -x, -gx
                while p < e, !isSpace(b[p]) { p += 1 }
                p = skipSpaces(p, e)
                valueAfterSpace = true
            }
        }
        let key = p
        guard key < e, isLetter(b[key]) || b[key] == 95 else { return nil }
        while p < e, isKeyByte(b[p]) { p += 1 }
        guard p - key <= 128 else { return nil }
        let keyEnd = p
        if p + 1 < e, b[p] == 43, b[p + 1] == 61 { p += 1 } // KEY+=value
        let separator = skipSpaces(p, e)
        let value: Int
        if separator < e, b[separator] == 61 || b[separator] == 58 {
            value = separator + 1
        } else if valueAfterSpace, separator > keyEnd, separator < e {
            value = separator
        } else {
            return nil
        }
        return looksLikeToken(key, keyEnd, value, e, afterRun: afterRun) ? nil : value
    }

    /// The last line of an unquoted base64 value ("c2VjcmV0cGFzcw==", perhaps with a closing quote or
    /// bracket) has the shape `KEY=`. `afterRun`: the line above ends in a long run.
    private func looksLikeToken(_ key: Int, _ keyEnd: Int, _ value: Int, _ e: Int, afterRun: Bool) -> Bool {
        var end = value
        while end < e, b[end] == 61 { end += 1 }
        let padding = end - value + 1
        while end < e, isSpace(b[end]) || isQuote(b[end]) || [92, 44, 59, 41, 125].contains(b[end]) { end += 1 }
        let isEmpty = end == e
        if isEmpty, padding > 1 { return true }
        let w = Word(b, key, keyEnd), mixed = w.hasUpper && w.hasLower
        let hasSeparator = contains(95, key, keyEnd) || contains(45, key, keyEnd) || contains(46, key, keyEnd)
        // Base64 comes in groups of four; a wrapped value may be cut anywhere.
        if isEmpty, afterRun || (keyEnd - key + padding) % 4 == 0 { return hasSeparator ? mixed : mixed || w.hasDigit }
        guard skipSpaces(value, e) == e || keyEnd - key >= 16 else { return false }
        return w.hasDigit && mixed && !contains(95, key, keyEnd)
    }

    private static let secretWords: [[UInt8]] = ["pass", "pwd", "secret", "token", "key", "credential", "auth", "bearer", "login"].map { Array($0.utf8) }

    /// The name that ends at `e` speaks of a credential ("Authorization", "X-Api-Key").
    private func endsInSecretWord(_ s: Int, _ e: Int) -> Bool {
        var start = e
        while start > s, isKeyByte(b[start - 1]) { start -= 1 }
        guard e - start >= 3, e - start <= 64 else { return false }
        let name = (start..<e).map { b[$0] | 0x20 }
        return Self.secretWords.contains { w in name.indices.contains { name[$0...].starts(with: w) } }
    }

    /// Index after `text` and the spaces that must follow it.
    private func word(_ text: StaticString, _ i: Int, _ e: Int) -> Int? {
        let n = text.utf8CodeUnitCount
        guard i + n < e, memcmp(b + i, text.utf8Start, n) == 0, isSpace(b[i + n]) else { return nil }
        return skipSpaces(i + n, e)
    }

    // MARK: Values that span lines

    private func openState(_ v: Int, _ e: Int) -> Open {
        var first = v
        if b[v] == 36, v + 1 < e { first = v + 1 } // $( ... ), ${ ... }, $'...'
        switch b[first] {
        case let q where isQuote(q): return scanWords(first, e)
        case 40, 91, 123: return scanBrackets(first, e, depth: 0, inString: false)
        default:
            // In shell code a quote may open in the middle of a word and go on in the next line.
            return dialect == .shell ? scanWords(v, e) : endsWithBackslash(v, e) ? .backslash : .none
        }
    }

    /// After a quoted part: more quoted parts may follow on the same line; a comment ends it.
    private func scanWords(_ from: Int, _ e: Int) -> Open {
        var i = from
        while i < e {
            if isQuote(b[i]) {
                guard let close = closing(b[i], i + 1, e) else { return .quote(b[i]) }
                i = close + 1
                continue
            }
            if b[i] == 35, i > from, isSpace(b[i - 1]) { return .none }
            i += b[i] == 92 ? 2 : 1
        }
        return endsWithBackslash(from, e) ? .backslash : .none
    }

    /// Next `quote` that is not escaped with a backslash.
    private func closing(_ quote: UInt8, _ from: Int, _ e: Int) -> Int? {
        var i = from
        while i < e {
            if b[i] == 92 { i += 2; continue }
            if b[i] == quote { return i }
            i += 1
        }
        return nil
    }

    private func scanBrackets(_ from: Int, _ e: Int, depth: Int, inString: Bool) -> Open {
        var depth = depth, inString = inString
        var i = from
        while i < e {
            switch b[i] {
            case 92: i += 1
            case 34: inString.toggle()
            case 40, 91, 123: if !inString { depth += 1 }
            case 41, 93, 125: if !inString { depth -= 1; if depth <= 0 { return .none } }
            default: break
            }
            i += 1
        }
        return .brackets(depth: depth, inString: inString)
    }

    /// Hides one line of an open value and looks for its end.
    private mutating func continueValue(_ from: Int, _ e: Int) {
        switch open {
        case .none: break
        case .quote(let q):
            guard let close = closing(q, from, e) else { return }
            open = scanWords(close + 1, e)
            let rest = skipSpaces(close + 1, e)
            damaged = rest < e && b[rest] != 35
            // It closed in a comment, so the closing quote was probably missing above, and this may be a
            // commented-out value that goes on below.
            if !openInComment, from < e, b[from] == 35, let value = assignment(skipHashes(from, e), e), skipSpaces(value, e) < e {
                let state = openState(skipSpaces(value, e), e)
                if state != .none { open = state; openInComment = true }
            }
        case .brackets(let depth, let inString): open = scanBrackets(from, e, depth: depth, inString: inString)
        case .backslash: open = endsWithBackslash(from, e) ? .backslash : .none
        }
    }

    /// `NAME=` at the start of a line ends an unbalanced `{`/`[` value (`PATTERN=[`).
    private func leavesBrackets(_ s: Int, _ e: Int) -> Bool {
        guard case .brackets = open else { return false }
        var p = word("export", s, e) ?? s
        let key = p
        while p < e, b[p] == 95 || (b[p] >= 65 && b[p] <= 90) || (p > key && b[p] >= 48 && b[p] <= 57) { p += 1 }
        return p > key && p < e && b[p] == 61
    }

    private func endsWithBackslash(_ from: Int, _ e: Int) -> Bool {
        var i = e
        while i > from, b[i - 1] == 92 { i -= 1 }
        return (e - i) % 2 == 1
    }

    // MARK: Tokens inside comments and shell code

    /// Character classes of a word.
    private struct Word {
        var hasDigit = false, hasUpper = false, hasLower = false, hasSlash = false
        var hasLetter: Bool { hasUpper || hasLower }
        init(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) {
            var i = s
            while i < e {
                let c = b[i]
                if c >= 97 { hasLower = hasLower || c <= 122 }
                else if c >= 65 { hasUpper = hasUpper || c <= 90 }
                else if c >= 48 { hasDigit = hasDigit || c <= 57 }
                else if c == 47 { hasSlash = true }
                i += 1
            }
        }
    }

    /// Copies `[s, e)` but masks words that look like a token, and `user:password@` in URLs.
    private mutating func redactTokens(_ s: Int, _ e: Int, isToken: (Word, Int) -> Bool) {
        var i = s
        while i < e {
            var j = i
            while j < e, isTokenByte(b[j]) { j += 1 }
            if j == i { out.append(b[i]); i += 1; continue }
            // No rule takes words below 12 characters for a token.
            if j - i >= 12, isToken(Word(b, i, j), j - i) { hide() } else { copy(i, j) }
            i = j
            if i + 3 < e, b[i] == 58, b[i + 1] == 47, b[i + 2] == 47 { // "://"
                var at = i + 3
                while at < e, b[at] != 64, b[at] != 47, !isSpace(b[at]) { at += 1 }
                if at < e, b[at] == 64 {
                    copy(i, i + 3)
                    hide()
                    i = at
                }
            }
        }
    }

    // MARK: Bytes

    private mutating func copy(_ s: Int, _ e: Int) {
        out.append(contentsOf: UnsafeBufferPointer(start: b + s, count: e - s))
    }

    private func contains(_ c: UInt8, _ s: Int, _ e: Int) -> Bool {
        s < e && memchr(b + s, Int32(c), e - s) != nil
    }

    private func skipSpaces(_ i: Int, _ e: Int) -> Int {
        var p = i
        while p < e, isSpace(b[p]) { p += 1 }
        return p
    }

    private func skipHashes(_ i: Int, _ e: Int) -> Int {
        var p = i
        while p < e, b[p] == 35 || isSpace(b[p]) { p += 1 }
        return p
    }

    private func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }
    private func isQuote(_ c: UInt8) -> Bool { c == 34 || c == 39 || c == 96 }
    private func isLetter(_ c: UInt8) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
    private func isKeyByte(_ c: UInt8) -> Bool { isLetter(c) || (c >= 48 && c <= 57) || c == 95 || c == 46 || c == 45 }
    private func isTokenByte(_ c: UInt8) -> Bool { isKeyByte(c) || c == 43 || c == 47 || c == 61 || c == 126 }
}
