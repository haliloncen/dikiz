import Core
import Foundation

/// Growable raw byte buffer: run copies with memcpy instead of byte-wise array appends.
final class ByteSink {
    private var base: UnsafeMutablePointer<UInt8>
    private var capacity: Int
    private(set) var count = 0
    private var indentBudget: Int

    /// `source`: bytes of the text that is reformatted. Indentation may add a multiple of that;
    /// after it, lines start at the margin, so hostile nesting cannot blow up the output.
    init(capacity: Int, source: Int) {
        self.capacity = max(64, capacity)
        indentBudget = (1 << 20) + 8 * source
        base = .allocate(capacity: self.capacity)
    }
    deinit { base.deallocate() }

    private func reserve(_ extra: Int) {
        guard count + extra > capacity else { return }
        let grown = max(count + extra, capacity * 2)
        let next = UnsafeMutablePointer<UInt8>.allocate(capacity: grown)
        memcpy(next, base, count)
        base.deallocate()
        base = next
        capacity = grown
    }
    var isEmpty: Bool { count == 0 }
    func append(_ b: UInt8) { reserve(1); base[count] = b; count += 1 }
    func append(_ p: UnsafePointer<UInt8>, _ n: Int) {
        guard n > 0 else { return }
        reserve(n); memcpy(base + count, p, n); count += n
    }
    func newline(indent: Int) {
        var n = indent
        if n > 16 { // shallow nesting is cheap: not counted
            if n > indentBudget { n = 0 }
            indentBudget -= n
        }
        let at = count
        if at + n + 1 > capacity { reserve(n + 1) }
        let p = base + at
        p.pointee = 10
        if n > 0 { memset(p + 1, 32, n) }
        count = at + n + 1
    }
    func indent(_ n: Int) {
        guard n > 0, n <= indentBudget else { return }
        indentBudget -= n
        reserve(n); memset(base + count, 32, n); count += n
    }
    /// `append(10)` and `indent(n)` in one go; returns where the new line starts.
    func breakLine(indent n: Int) -> Int {
        let start = count + 1, blanks = n > 0 && n <= indentBudget ? n : 0
        reserve(1 + blanks)
        let p = base + start
        p[-1] = 10
        if blanks > 0 { memset(p, 32, blanks); indentBudget -= blanks }
        count = start + blanks
        return start
    }
    var string: String { String(decoding: UnsafeBufferPointer(start: base, count: count), as: UTF8.self) }
}

/// Re-indents minified JSON (also JSONC/JSON5-ish) at the byte level. Tolerant: invalid or
/// truncated input is still re-indented, strings and comments are copied verbatim, nothing is
/// evaluated. Linear time; indentation is capped (`ByteSink.indent`).
public enum JSONPretty {
    public static let maxIndentLevels = 32

    public static func format(_ text: String, indent: Int = 2) -> String {
        var input = text
        return input.withUTF8 { src -> String in
            let n = src.count
            guard n > 0, let p = src.baseAddress else { return "" }
            let out = ByteSink(capacity: n * 2 + 64, source: n)
            var depth = 0
            var i = 0
            func newline() { out.newline(indent: min(depth, maxIndentLevels) * indent) }
            func nextNonSpace(_ from: Int) -> Int {
                var j = from
                while j < n, p[j] <= 32, p[j] == 32 || p[j] == 9 || p[j] == 10 || p[j] == 13 { j += 1 }
                return j
            }
            while i < n {
                let c = p[i]
                switch c {
                case 34, 39: // " or ' string: copy through the closing quote (or line end for safety).
                    let begin = i
                    i += 1
                    while i < n {
                        let d = p[i]
                        i += 1
                        if d == 92 { i = min(n, i + 1); continue }
                        if d == c { break }
                    }
                    out.append(p + begin, i - begin)
                case 123, 91: // { [
                    out.append(c)
                    let j = nextNonSpace(i + 1)
                    if j < n, src[j] == (c == 123 ? 125 : 93) {
                        out.append(src[j]); i = j + 1
                    } else {
                        depth += 1; newline(); i += 1
                    }
                case 125, 93: // } ]
                    depth = max(0, depth - 1)
                    newline(); out.append(c); i += 1
                case 44: // ,
                    out.append(c); i += 1
                    let j = nextNonSpace(i)
                    if j + 1 < n, src[j] == 47, src[j + 1] == 47 { out.append(32); i = j } else { newline() }
                case 58: // :
                    out.append(58); out.append(32); i += 1
                case 32, 9, 10, 13:
                    i += 1
                case 47 where i + 1 < n && src[i + 1] == 47: // // comment
                    while i < n, src[i] != 10, src[i] != 13 { out.append(src[i]); i += 1 }
                    let j = nextNonSpace(i)
                    if j < n, src[j] != 125, src[j] != 93 { newline() }
                case 47 where i + 1 < n && src[i + 1] == 42: // /* comment */
                    out.append(47); out.append(42); i += 2
                    while i < n {
                        if src[i] == 42, i + 1 < n, src[i + 1] == 47 { out.append(42); out.append(47); i += 2; break }
                        out.append(src[i]); i += 1
                    }
                default: // number, literal or stray bytes: copy up to the next structural byte
                    let begin = i
                    i += 1
                    while i < n {
                        let d = p[i]
                        if d == 44 || d == 125 || d == 93 || d == 58 || d <= 32 || d == 34 || d == 39 || d == 123 || d == 91 || d == 47 { break }
                        i += 1
                    }
                    out.append(p + begin, i - begin)
                }
            }
            return out.string
        }
    }
}

/// Re-indents minified XML lexically. Never resolves entities or DTDs (they are copied as text),
/// never loads anything. Text-only elements stay on one line (`<a>text</a>`).
public enum XMLPretty {
    public static func format(_ text: String, indent: Int = 2) -> String {
        var input = text
        return input.withUTF8 { src -> String in
            let n = src.count
            guard n > 0, let p = src.baseAddress else { return "" }
            let out = ByteSink(capacity: n * 2 + 64, source: n)
            var depth = 0
            var i = 0
            var lastWasOpen = false
            var lastWasText = false
            func newline() {
                if !out.isEmpty { out.newline(indent: min(depth, JSONPretty.maxIndentLevels) * indent) }
            }
            func hasPrefix(_ s: StaticString, at j: Int) -> Bool {
                let len = s.utf8CodeUnitCount
                return j + len <= n && memcmp(p + j, s.utf8Start, len) == 0
            }
            func copy(until terminator: StaticString) {
                let len = terminator.utf8CodeUnitCount
                while i < n {
                    if hasPrefix(terminator, at: i) {
                        for _ in 0..<len { out.append(src[i]); i += 1 }
                        return
                    }
                    out.append(src[i]); i += 1
                }
            }
            /// Copies one tag `<...>` honouring quoted attribute values. Returns true for `/>`.
            @discardableResult
            func copyTag() -> Bool {
                let begin = i
                defer { out.append(p + begin, i - begin) }
                var quote: UInt8 = 0
                var prev: UInt8 = 0
                while i < n {
                    let c = p[i]
                    i += 1
                    if quote != 0 { if c == quote { quote = 0 }; prev = c; continue }
                    if c == 34 || c == 39 { quote = c; prev = c; continue }
                    if c == 62 { return prev == 47 }
                    prev = c
                }
                return false
            }
            while i < n {
                if src[i] == 60 { // <
                    if hasPrefix("<!--", at: i) {
                        newline(); copy(until: "-->"); lastWasOpen = false; lastWasText = false
                    } else if hasPrefix("<![CDATA[", at: i) {
                        if !lastWasOpen { newline() }
                        copy(until: "]]>"); lastWasText = true; lastWasOpen = false
                    } else if hasPrefix("<?", at: i) {
                        newline(); copy(until: "?>"); lastWasOpen = false; lastWasText = false
                    } else if hasPrefix("<!", at: i) {
                        newline(); copyTag(); lastWasOpen = false; lastWasText = false
                    } else if i + 1 < n, src[i + 1] == 47 { // </
                        depth = max(0, depth - 1)
                        if !(lastWasText || lastWasOpen) { newline() }
                        copyTag(); lastWasOpen = false; lastWasText = false
                    } else {
                        newline()
                        let selfClosing = copyTag()
                        if !selfClosing { depth += 1; lastWasOpen = true } else { lastWasOpen = false }
                        lastWasText = false
                    }
                } else {
                    // Text run up to the next '<'.
                    let j = memchr(p + i, 60, n - i).map { p.distance(to: $0.assumingMemoryBound(to: UInt8.self)) } ?? n
                    var a = i, b = j
                    while a < b, src[a] == 32 || src[a] == 9 || src[a] == 10 || src[a] == 13 { a += 1 }
                    while b > a, src[b - 1] == 32 || src[b - 1] == 9 || src[b - 1] == 10 || src[b - 1] == 13 { b -= 1 }
                    if a < b {
                        if !lastWasOpen { newline() }
                        out.append(p + a, b - a)
                        lastWasText = true
                    }
                    i = j
                }
            }
            return out.string
        }
    }
}

/// Hard-wraps display lines longer than `limit` UTF-16 units (TextKit lays out a whole paragraph
/// at once, so one 3 MB line would freeze the view) into pieces that are still short enough to be
/// coloured. Returns the new text and, for every display line, the source line it belongs to and
/// whether it is a continuation.
public enum LongLines {
    public struct Wrapped: Sendable {
        public let text: String
        /// For each display line: source line number (0-based).
        public let sourceLine: [Int]
        /// For each display line: true when it continues the previous source line.
        public let isContinuation: [Bool]
        public let wrappedLines: Int
    }

    /// nil when no line exceeds `limit`.
    public static func wrap(_ text: String, index known: LineIndex? = nil, limit: Int = Limits.longLineFold) -> Wrapped? {
        let ns = text as NSString
        let index = known ?? LineIndex(ns)
        guard index.longestLine > limit else { return nil }
        var pieces: [String] = []
        pieces.reserveCapacity(index.count + 16)
        var source: [Int] = []
        var cont: [Bool] = []
        var wrapped = 0
        let piece = min(limit, Limits.longLineNoColour)
        for line in 0..<index.count {
            let full = index.rangeWithTerminator(of: line)
            let content = index.contentRange(of: line, in: ns)
            let terminator = ns.substring(with: NSRange(location: content.location + content.length,
                                                        length: full.length - content.length))
            if content.length <= limit {
                pieces.append(ns.substring(with: full)); source.append(line); cont.append(false)
                continue
            }
            wrapped += 1
            var start = content.location
            let end = content.location + content.length
            var first = true
            while start < end {
                var len = min(piece, end - start)
                // Do not split a surrogate pair.
                if start + len < end, CFStringIsSurrogateHighCharacter(ns.character(at: start + len - 1)) { len -= 1 }
                let part = ns.substring(with: NSRange(location: start, length: len))
                start += len
                pieces.append(part + (start < end ? "\n" : terminator))
                source.append(line); cont.append(!first)
                first = false
            }
        }
        return Wrapped(text: pieces.joined(), sourceLine: source, isContinuation: cont, wrappedLines: wrapped)
    }
}
