import Foundation

/// Code-aware pre-pass that protects TeX math from the Markdown parser.
///
/// `$…$` (inline) and `$$…$$` (display) outside fenced code and code spans are replaced with
/// tokens `U+E000 <n> U+E001` that cmark keeps as plain text; the HTML walker turns tokens in
/// text nodes into `<span class="math">` elements (KaTeX typesets them in the page) and puts
/// the original source back anywhere else (code, URLs). The opening `$` must be followed by a
/// non-space and the closing `$` must follow a non-space; `\$` is a literal dollar.
/// `InlineMathRule` then sorts out prices and shell variables.
public struct MathStore {
    public struct Item: Equatable {
        public let tex: String
        public let display: Bool
        /// The exact source text (with dollars) for restoring.
        public let source: String
    }
    public private(set) var items: [Item] = []

    static let open: UInt8 = 0xEE          // U+E000 = EE 80 80, U+E001 = EE 80 81
    static let tokenStart = "\u{E000}"
    static let tokenEnd = "\u{E001}"
    /// Maximum math spans per document (more are left as text).
    static let maxItems = 5_000
    static let maxSpanBytes = 8 * 1024
    static let maxInlineBytes = 2 * 1024

    public init() {}

    mutating func add(tex: String, display: Bool, source: String) -> String {
        items.append(Item(tex: tex, display: display, source: source))
        return "\(MathStore.tokenStart)\(items.count - 1)\(MathStore.tokenEnd)"
    }

    /// Replaces math in `markdown` with tokens.
    public static func protect(_ markdown: String) -> (String, MathStore) {
        var store = MathStore()
        guard markdown.contains("$") else { return (markdown, store) }
        var out: [UInt8] = []
        out.reserveCapacity(markdown.utf8.count + 64)
        var paragraph: [UInt8] = []
        var fence = FenceTracker()

        func flushParagraph() {
            if !paragraph.isEmpty {
                store.scan(paragraph, into: &out)
                paragraph.removeAll(keepingCapacity: true)
            }
        }

        let bytes = Array(markdown.utf8)
        var lineStart = 0
        while lineStart < bytes.count {
            var lineEnd = lineStart
            while lineEnd < bytes.count && bytes[lineEnd] != 10 { lineEnd += 1 }
            let line = bytes[lineStart..<lineEnd]
            let withNewline = bytes[lineStart..<min(lineEnd + 1, bytes.count)]
            if fence.isCode(line) || line.allSatisfy({ $0 == 32 || $0 == 9 || $0 == 13 }) {
                flushParagraph()
                out.append(contentsOf: withNewline)
            } else {
                paragraph.append(contentsOf: withNewline)
            }
            lineStart = lineEnd + 1
        }
        flushParagraph()
        return (String(decoding: out, as: UTF8.self), store)
    }

    /// Scans one paragraph (no fences, no blank lines) and appends it with math replaced.
    /// Linear: every `$` looks no further than the next one, code spans are found by index.
    mutating func scan(_ p: [UInt8], into out: inout [UInt8]) {
        var i = 0
        let n = p.count
        let ticks = BacktickRuns(p)
        func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 10 || b == 9 || b == 13 }
        while i < n {
            let b = p[i]
            if b == 92 /* \ */ && i + 1 < n {
                out.append(b); out.append(p[i + 1]); i += 2; continue
            }
            if b == 96 /* ` */ {
                // A code span is copied as is; an unmatched run is plain text.
                let end = ticks.codeSpanEnd(at: i) ?? ticks.runEnd(at: i)
                out.append(contentsOf: p[i..<end])
                i = end
                continue
            }
            if b == 36 /* $ */ && items.count < MathStore.maxItems {
                if i + 1 < n && p[i + 1] == 36 {
                    // Display: $$ ... $$
                    var k = i + 2
                    var close = -1
                    while k + 1 < n && k - i < MathStore.maxSpanBytes {
                        if p[k] == 92 { k += 2; continue }
                        if p[k] == 36 && p[k + 1] == 36 { close = k; break }
                        k += 1
                    }
                    if close > i + 2 {
                        let tex = String(decoding: p[(i + 2)..<close], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !tex.isEmpty && InlineMathRule.acceptsDisplay(tex) {
                            let source = String(decoding: p[i..<(close + 2)], as: UTF8.self)
                            out.append(contentsOf: Array(add(tex: tex, display: true, source: source).utf8))
                            i = close + 2
                            continue
                        }
                    }
                    out.append(36); out.append(36); i += 2; continue
                }
                // GitHub's alternative inline form: $`x`$
                if i + 1 < n && p[i + 1] == 96 && ticks.runEnd(at: i + 1) == i + 2,
                   let end = ticks.codeSpanEnd(at: i + 1), end < n, p[end] == 36, end - 1 > i + 2 {
                    let tex = String(decoding: p[(i + 2)..<(end - 1)], as: UTF8.self)
                    out.append(contentsOf: Array(add(tex: tex, display: false, source: String(decoding: p[i...end], as: UTF8.self)).utf8))
                    i = end + 1
                    continue
                }
                // Inline: $x$
                if i + 1 < n && !isSpace(p[i + 1]) && InlineMathRule.canOpen(p, at: i) {
                    var k = i + 1
                    var close = -1
                    // A backtick ends the search: "$10 and `$HOME`" is not math.
                    while k < n && k - i < MathStore.maxInlineBytes && p[k] != 96 {
                        if p[k] == 92 { k += 2; continue }
                        if p[k] == 36 {
                            if !isSpace(p[k - 1]) && InlineMathRule.canClose(p, at: k, openedAt: i) { close = k }
                            break
                        }
                        k += 1
                    }
                    if close > i + 1 {
                        let tex = String(decoding: p[(i + 1)..<close], as: UTF8.self)
                        if InlineMathRule.accepts(tex) {
                            let source = String(decoding: p[i...close], as: UTF8.self)
                            out.append(contentsOf: Array(add(tex: tex, display: false, source: source).utf8))
                            i = close + 1
                            continue
                        }
                    }
                }
            }
            out.append(b)
            i += 1
        }
    }

    /// Splits text into plain runs and math items (for the walker and thumbnails).
    public func segments(_ text: String) -> [(text: String, math: Item?)] {
        guard !items.isEmpty, text.contains(MathStore.tokenStart) else { return [(text, nil)] }
        let b = Array(text.utf8)
        var result: [(String, Item?)] = []
        var plainStart = 0
        var i = 0
        while i + 2 < b.count {
            // U+E000, digits, U+E001
            guard b[i] == MathStore.open, b[i + 1] == 0x80, b[i + 2] == 0x80 else { i += 1; continue }
            var j = i + 3
            var index = 0
            while j < b.count, j - i < 12, b[j] >= 48, b[j] <= 57 { index = index * 10 + Int(b[j] - 48); j += 1 }
            guard j > i + 3, j + 2 < b.count, b[j] == MathStore.open, b[j + 1] == 0x80, b[j + 2] == 0x81, index < items.count else { i += 3; continue }
            if i > plainStart { result.append((String(decoding: b[plainStart..<i], as: UTF8.self), nil)) }
            result.append(("", items[index]))
            i = j + 3
            plainStart = i
        }
        if plainStart < b.count { result.append((String(decoding: b[plainStart...], as: UTF8.self), nil)) }
        return result
    }

    /// Puts the original `$…$` source back (code blocks, code spans, URLs).
    public func restore(_ text: String) -> String {
        guard !items.isEmpty, text.contains(MathStore.tokenStart) else { return text }
        return segments(text).map { $0.math?.source ?? $0.text }.joined()
    }
}

/// Backtick runs of one paragraph, indexed by length, so that a code span's end is found
/// without rescanning the text for every run.
struct BacktickRuns {
    private let bytes: [UInt8]
    private var starts: [Int: [Int]] = [:] // run length -> ascending start offsets

    init(_ p: [UInt8]) {
        bytes = p
        var i = 0
        while i < p.count {
            guard p[i] == 96 else { i += 1; continue }
            var end = i
            while end < p.count && p[end] == 96 { end += 1 }
            starts[end - i, default: []].append(i)
            i = end
        }
    }

    /// Index after the backtick run starting at `i`.
    func runEnd(at i: Int) -> Int {
        var k = i
        while k < bytes.count && bytes[k] == 96 { k += 1 }
        return k
    }

    /// Index after the code span opening at `i`, or nil when no run of the same length closes it.
    func codeSpanEnd(at i: Int) -> Int? {
        let end = runEnd(at: i)
        guard let list = starts[end - i] else { return nil }
        var low = 0, high = list.count
        while low < high {
            let mid = (low + high) / 2
            if list[mid] < end { low = mid + 1 } else { high = mid }
        }
        return low < list.count ? list[low] + (end - i) : nil
    }
}
