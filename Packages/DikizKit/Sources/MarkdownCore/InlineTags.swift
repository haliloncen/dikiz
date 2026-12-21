import Foundation
import cmark_gfm

/// Inline tags that are words of the sentence, not markup.
///
/// - `<style>`, `<script>`, `<title>` … swallow everything up to their end tag in HTML; in notes
///   they are usually a mention ("use the <style> tag"). GitHub shows them as text. So do we,
///   unless the end tag follows in the same block: then the element is dropped with its content.
/// - `<slug>`, `<T>`, `<button>`: a tag we would drop anyway, without attributes or an end tag,
///   is a placeholder or a mention. Dropping it would silently change the sentence.
struct InlineTags {
    enum Action { case show, hide, literal }

    private let block: CMNode
    /// Start tags that have their end tag later in the block; nil until the first one is needed.
    private var paired: Set<CMNode>?
    private var hidingUntil: String?

    init(block: CMNode) { self.block = block }

    /// Tags the sanitizer lets through. `<details>` still needs its end tag here, or it would
    /// fold the rest of the line away.
    private static func isMarkup(_ name: String) -> Bool { name != "details" && HTMLSanitizer.markdownTags.contains(name) }

    /// What to do with an inline node; call it once per node in document order.
    mutating func action(for node: CMNode) -> Action {
        guard cmark_node_get_type(node) == CMARK_NODE_HTML_INLINE else { return hidingUntil == nil ? .show : .hide }
        let literal = Walker.literal(node)
        guard let tag = HTMLSanitizer.tagName(literal), !InlineTags.isMarkup(tag.name) else { return hidingUntil == nil ? .show : .hide }
        if let name = hidingUntil {
            if tag.isEnd && tag.name == name { hidingUntil = nil }
            return .hide
        }
        let isRawText = HTMLSanitizer.rawText.contains(tag.name)
        if tag.isEnd { return isRawText ? .literal : .show } // the sanitizer balances or drops the others
        if !isRawText && (literal.contains("=") || literal.hasSuffix("/>")) { return .show }
        if paired == nil { paired = InlineTags.pairedTags(in: block) }
        guard paired!.contains(node) else { return .literal }
        if isRawText { hidingUntil = tag.name; return .hide }
        return .show
    }

    private static func pairedTags(in block: CMNode) -> Set<CMNode> {
        guard let it = cmark_iter_new(block) else { return [] }
        defer { cmark_iter_free(it) }
        var tags: [(node: CMNode, name: String, isEnd: Bool)] = []
        while cmark_iter_next(it) != CMARK_EVENT_DONE {
            guard cmark_iter_get_event_type(it) == CMARK_EVENT_ENTER, let n = cmark_iter_get_node(it),
                  cmark_node_get_type(n) == CMARK_NODE_HTML_INLINE, let tag = HTMLSanitizer.tagName(Walker.literal(n)) else { continue }
            if !isMarkup(tag.name) { tags.append((n, tag.name, tag.isEnd)) }
        }
        var result: Set<CMNode> = []
        var ends: Set<String> = []
        for tag in tags.reversed() {
            if tag.isEnd { ends.insert(tag.name) } else if ends.contains(tag.name) { result.insert(tag.node) }
        }
        return result
    }
}

/// Tracks fenced code while going through a document line by line.
struct FenceTracker {
    private var open: (char: UInt8, count: Int)?

    /// True when `line` (without its newline) belongs to fenced code, fence lines included.
    mutating func isCode(_ line: ArraySlice<UInt8>) -> Bool {
        // Skip indentation, blockquote markers and one list bullet.
        var i = line.startIndex
        while i < line.endIndex, line[i] == 32 || line[i] == 9 || line[i] == 62 /* > */ { i += 1 }
        if i + 1 < line.endIndex, line[i] == 45 || line[i] == 42 || line[i] == 43, line[i + 1] == 32 {
            i += 2
            while i < line.endIndex, line[i] == 32 { i += 1 }
        }
        var j = i
        while j < line.endIndex, line[j] == 96 || line[j] == 126, line[j] == line[i] { j += 1 }
        let run = j - i
        if let fence = open {
            if run >= fence.count && line[i] == fence.char && line[j...].allSatisfy({ $0 == 32 || $0 == 9 || $0 == 13 }) { open = nil }
            return true
        }
        if run >= 3 { open = (line[i], run); return true }
        return false
    }
}

/// Source pass before cmark. CommonMark lets a line that starts with `<style>`, `<script>`,
/// `<pre>`, `<textarea>` or `<!--` begin an HTML block that runs to the end of the document
/// when its end is missing. Such a line is a sentence about HTML: its `<` becomes `&lt;`, so
/// the rest of the document stays Markdown.
enum UnclosedHTMLBlocks {
    static func escape(_ text: String) -> String {
        let b = Array(text.utf8)
        guard hasCandidate(b) else { return text }
        var lastRawEnd: Int?    // none yet = not searched; -1 = there is none
        var lastCommentEnd: Int?
        var out: [UInt8] = []
        var copied = 0
        var fence = FenceTracker()
        var lineStart = 0
        while lineStart < b.count {
            var end = lineStart
            while end < b.count && b[end] != 10 { end += 1 }
            defer { lineStart = end + 1 }
            if fence.isCode(b[lineStart..<end]) { continue }
            var i = lineStart
            while i < end && i - lineStart < 4 && b[i] == 32 { i += 1 }
            guard i < end, i - lineStart < 4, b[i] == 60 else { continue }
            let unclosed: Bool
            if HTMLSanitizer.hasPrefix(b, i, "<!--") {
                if lastCommentEnd == nil { lastCommentEnd = last(["-->"], in: b) }
                unclosed = lastCommentEnd! < i
            } else if startsRawBlock(b, at: i, lineEnd: end) {
                if lastRawEnd == nil { lastRawEnd = last(["</script>", "</style>", "</textarea>", "</pre>"], in: b) }
                unclosed = lastRawEnd! < i
            } else {
                continue
            }
            if unclosed {
                out.append(contentsOf: b[copied..<i])
                out.append(contentsOf: Array("&lt;".utf8))
                copied = i + 1
            }
        }
        if copied == 0 { return text }
        out.append(contentsOf: b[copied...])
        return String(decoding: out, as: UTF8.self)
    }

    /// Quick check that almost every document fails: a line that starts with one of the tags.
    private static func hasCandidate(_ b: [UInt8]) -> Bool {
        b.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var from = 0
            while from < raw.count, let hit = memchr(base + from, 60, raw.count - from) {
                let at = base.distance(to: UnsafeRawPointer(hit))
                from = at + 1
                var i = at
                while i > 0 && at - i < 3 && raw[i - 1] == 32 { i -= 1 }
                guard i == 0 || raw[i - 1] == 10, at + 1 < raw.count else { continue }
                if [33, 112, 80, 115, 83, 116, 84].contains(raw[at + 1]) { return true } // ! p s t
            }
            return false
        }
    }

    private static func startsRawBlock(_ b: [UInt8], at i: Int, lineEnd: Int) -> Bool {
        for name in ["script", "style", "textarea", "pre"] where HTMLSanitizer.hasPrefixCI(b, i + 1, name) {
            let after = i + 1 + name.utf8.count
            return after >= lineEnd || b[after] == 62 || b[after] == 32 || b[after] == 9
        }
        return false
    }

    /// Offset of the last occurrence of any of `needles` (ASCII case ignored), -1 when there is none.
    private static func last(_ needles: [String], in b: [UInt8]) -> Int {
        var i = b.count - 1
        while i >= 0 {
            if b[i] == 60 || b[i] == 45, needles.contains(where: { HTMLSanitizer.hasPrefixCI(b, i, $0) }) { return i }
            i -= 1
        }
        return -1
    }
}
