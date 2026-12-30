import Foundation

/// Breaks the long lines of minified JavaScript, TypeScript, CSS and SCSS so they can be read and
/// coloured: a new line after `;`, `{`, `}` and, in long runs, after `,`. Works on tokens, so
/// strings, template literals, regular expressions and comments are copied as they are. Display
/// only: nothing but white space is added, and short lines of the source are left alone, so one
/// embedded data line does not reformat a hand-written file. Linear time.
public enum CodePretty {
    public enum Flavour: Sendable { case javascript, css, scss }

    /// Source lines up to this many bytes are kept as they are. (Closure Compiler breaks its
    /// output every 500 characters.)
    static let keptLine = 300
    /// A line this long ends after the next comma.
    static let commaBreak = 110
    static let maxIndentLevels = 24

    public struct Formatted: Sendable {
        public let text: String
        /// For each line of `text`: its source line (0-based) and whether it continues it.
        public let sourceLine: [Int]
        public let isContinuation: [Bool]
    }

    /// nil when there was nothing to break.
    public static func format(_ text: String, _ flavour: Flavour) -> Formatted? {
        var input = text
        return input.withUTF8 { src -> Formatted? in
            guard let base = src.baseAddress, src.count > keptLine else { return nil }
            var f = Formatter(p: base, n: src.count, flavour: flavour)
            f.run()
            guard f.breaks > 0 else { return nil }
            return Formatted(text: f.out.string, sourceLine: f.sourceLine, isContinuation: f.isContinuation)
        }
    }

    private enum ByteKind: UInt8 { case other, blank, newline, word, quote }
    private static let kinds: [ByteKind] = (0..<256).map { b in
        switch b {
        case 32, 9: return .blank
        case 10, 13: return .newline
        case 34, 39: return .quote
        case 48...57, 65...90, 97...122, 95, 36, 128...255: return .word
        default: return .other
        }
    }

    /// Words before which a `/` starts a regular expression, not a division.
    private static let wordsBeforeRegex: Set<String> = ["return", "typeof", "case", "in", "of", "delete", "void", "throw", "new", "do", "else",
                                                        "instanceof", "yield", "await"]
    /// Words that go on after a `}` on the same line.
    private static let wordsAfterBrace: Set<String> = ["else", "catch", "finally", "while", "from", "of", "in", "as", "instanceof", "satisfies"]

    private struct Formatter {
        let p: UnsafePointer<UInt8>
        let n: Int
        let flavour: Flavour
        let out: ByteSink
        var sourceLine = [0]
        var isContinuation = [false]
        var breaks = 0

        private var i = 0
        private var line = 0
        /// The current source line is long enough to be broken up; it ends at `lineEnd`.
        private var active = false
        private var lineEnd = -1
        private var outLineStart = 0
        private var wantsBreak = false
        private var extraIndent = 0
        /// One entry per open brace: parentheses open around it, and whether it was expanded.
        private var braces: [(parens: Int, expanded: Bool)] = []
        private var parens = 0
        private var level = 0
        /// The last significant byte and, if it ended a word, that word.
        private var last: UInt8 = 0
        private var lastWord = 0..<0
        /// Bytes that may be read ahead in vain (a `/` or `#{` that is never closed), so damaged
        /// files stay linear.
        private var lookahead: Int

        init(p: UnsafePointer<UInt8>, n: Int, flavour: Flavour) {
            self.p = p; self.n = n; self.flavour = flavour
            out = ByteSink(capacity: n + n / 4 + 64, source: n)
            lookahead = n + 4_000
        }

        mutating func run() {
            CodePretty.kinds.withUnsafeBufferPointer { kinds in
                enterLine(at: 0)
                while i < n { step(kinds) }
            }
        }

        private mutating func step(_ kinds: UnsafeBufferPointer<ByteKind>) {
            let c = p[i]
            switch kinds[Int(c)] {
            case .blank:
                if wantsBreak || (active && level > 0 && out.count == outLineStart) { i += 1 } else { put(c) }
            case .newline:
                wantsBreak = false
                let end = i + (c == 13 && i + 1 < n && p[i + 1] == 10 ? 2 : 1)
                copy(to: end, lines: true)
            case .word:
                var j = i + 1
                while j < n, kinds[Int(p[j])] == .word { j += 1 }
                beforeToken()
                lastWord = i..<j
                last = p[j - 1]
                copy(to: j)
            case .quote:
                beforeToken()
                copy(to: stringEnd(i), lines: true)
                setLast(34)
            case .other:
                symbol(c)
            }
        }

        private mutating func symbol(_ c: UInt8) {
            switch c {
            case 123: // {
                if last == 35, flavour == .scss, let close = closingBrace(within: 200) { // #{$name}
                    copy(to: close + 1)
                    setLast(125)
                    return
                }
                beforeToken()
                put(c)
                var j = i
                while j < n, p[j] == 32 || p[j] == 9 { j += 1 }
                if j < n, p[j] == 125 { i = j; put(125); setLast(125); finishBrace(); return }
                braces.append((parens, active))
                parens = 0
                if active { level += 1; wantsBreak = true }
                setLast(c)
            case 125: // }
                if let open = braces.popLast() {
                    parens = open.parens
                    if open.expanded { level -= 1; extraIndent = 0; wantsBreak = active }
                }
                beforeToken()
                put(c)
                setLast(c)
                finishBrace()
            case 59: // ;
                wantsBreak = false
                put(c)
                setLast(c)
                if active, parens == 0 { extraIndent = 0; wantsBreak = true }
            case 44: // ,
                put(c)
                setLast(c)
                if active, out.count - outLineStart > CodePretty.commaBreak { extraIndent = 1; wantsBreak = true }
            case 40, 91: beforeToken(); parens += 1; put(c); setLast(c)
            case 41, 93: beforeToken(); parens = max(0, parens - 1); put(c); setLast(c)
            case 96 where flavour == .javascript:
                beforeToken()
                copy(to: templateEnd(i), lines: true)
                setLast(34)
            case 47: slash()
            default: beforeToken(); put(c); setLast(c)
            }
        }

        /// After a closing brace: a new line unless the statement clearly goes on.
        private mutating func finishBrace() {
            guard active else { return }
            extraIndent = 0
            var j = i
            while j < n, p[j] == 32 || p[j] == 9 { j += 1 }
            guard j < n else { return }
            if flavour == .javascript {
                if parens > 0 { return }
                if !(p[j] == 125 || CodePretty.kinds[Int(p[j])] == .word || p[j] == 64) { return } // `})`, `},`, `}.x`
                var k = j
                while k < n, k - j < 12, CodePretty.kinds[Int(p[k])] == .word { k += 1 }
                if CodePretty.wordsAfterBrace.contains(string(j..<k)) { return }
            }
            wantsBreak = true
        }

        private mutating func slash() {
            let next: UInt8 = i + 1 < n ? p[i + 1] : 0
            if next == 42 {
                var j = i + 2
                while j + 1 < n, !(p[j] == 42 && p[j + 1] == 47) { j += 1 }
                beforeToken()
                copy(to: min(n, j + 2), lines: true)
                if active { wantsBreak = true }
                return
            }
            if next == 47, flavour == .javascript || (flavour == .scss && parens == 0 && last != 58) {
                beforeToken()
                copy(to: lineEnd > i ? lineEnd : endOfLine(i))
                return
            }
            if flavour == .javascript, last != 60, regexCanStart, let end = regexEnd(i) { // `</tag>` is JSX
                beforeToken()
                copy(to: end)
                setLast(34)
                return
            }
            beforeToken()
            put(47)
            setLast(47)
        }

        private var regexCanStart: Bool {
            if last == 0 { return true }
            if !lastWord.isEmpty { return lastWord.count <= 10 && CodePretty.wordsBeforeRegex.contains(string(lastWord)) }
            return last != 41 && last != 93 && last != 34 && last != 47
        }

        // MARK: Token ends

        private func stringEnd(_ start: Int) -> Int {
            let quote = p[start]
            var j = start + 1
            while j < n {
                if p[j] == 92 { j += 2; continue }
                if p[j] == quote { return j + 1 }
                if p[j] == 10 || p[j] == 13 { return j } // not closed: strings end with the line
                j += 1
            }
            return n
        }

        /// End of a template literal; `${…}` may hold strings, braces and further templates.
        private func templateEnd(_ start: Int) -> Int {
            var depth: [Int] = [-1] // -1: template text, otherwise open braces of an expression
            var j = start + 1
            while j < n {
                let c = p[j]
                if depth[depth.count - 1] < 0 {
                    if c == 92 { j += 2; continue }
                    if c == 96 { depth.removeLast(); if depth.isEmpty { return j + 1 } } else if c == 36, j + 1 < n, p[j + 1] == 123 { depth.append(0); j += 1 }
                } else {
                    switch c {
                    case 34, 39: j = stringEnd(j); continue
                    case 96: depth.append(-1)
                    case 123: depth[depth.count - 1] += 1
                    case 125: if depth[depth.count - 1] == 0 { depth.removeLast() } else { depth[depth.count - 1] -= 1 }
                    default: break
                    }
                }
                j += 1
            }
            return n
        }

        private mutating func regexEnd(_ start: Int) -> Int? {
            var j = start + 1, inClass = false
            let limit = min(4_000, lookahead)
            while j < n, p[j] != 10, p[j] != 13, j - start < limit {
                switch p[j] {
                case 92: j += 1
                case 91: inClass = true
                case 93: inClass = false
                case 47 where !inClass:
                    j += 1
                    while j < n, (p[j] | 0x20) >= 97, (p[j] | 0x20) <= 122 { j += 1 }
                    return min(j, n)
                default: break
                }
                j += 1
            }
            lookahead -= j - start
            return nil
        }

        private mutating func closingBrace(within limit: Int) -> Int? {
            let end = min(n, i + min(limit, max(0, lookahead)))
            var j = i
            while j < end { if p[j] == 125 { return j }; j += 1 }
            lookahead -= j - i
            return nil
        }

        private func endOfLine(_ from: Int) -> Int {
            var j = from
            while j < n, p[j] != 10, p[j] != 13 { j += 1 }
            return j
        }

        private func string(_ r: Range<Int>) -> String { UnsafeBufferPointer(start: p + r.lowerBound, count: r.count).string }

        // MARK: Output

        private mutating func setLast(_ c: UInt8) { last = c; lastWord = 0..<0 }

        private mutating func put(_ c: UInt8) { out.append(c); i += 1 }

        /// Copies the source up to `end`; `lines` when the range may hold line breaks.
        private mutating func copy(to end: Int, lines: Bool = false) {
            let stop = min(end, n), start = i
            out.append(p + start, stop - start)
            i = stop
            guard lines, stop > lineEnd else { return }
            var j = max(start, lineEnd)
            while j < stop {
                if p[j] == 10 || (p[j] == 13 && !(j + 1 < n && p[j + 1] == 10)) {
                    line += 1
                    sourceLine.append(line)
                    isContinuation.append(false)
                    outLineStart = out.count - (stop - j - 1)
                    enterLine(at: j + 1)
                }
                j += 1
            }
        }

        private mutating func enterLine(at start: Int) {
            lineEnd = endOfLine(start)
            active = lineEnd - start > CodePretty.keptLine
            extraIndent = 0
        }

        private mutating func beforeToken() {
            if wantsBreak {
                wantsBreak = false
                if out.count > outLineStart {
                    outLineStart = out.breakLine(indent: active ? indentation : 0)
                    sourceLine.append(line)
                    isContinuation.append(true)
                    breaks += 1
                    return
                }
            }
            if active, out.count == outLineStart { out.indent(indentation) }
        }

        private var indentation: Int { min(level + extraIndent, CodePretty.maxIndentLevels) * 2 }
    }
}
