import Foundation

/// `[[target]]`, `[[target|alias]]`, `[[target#heading]]` and `![[embed]]`, shared by the page
/// and the thumbnail. The search for `]]` stays inside a short window, so text full of `[[`
/// costs linear time.
enum WikiLinks {
    struct Link: Equatable {
        var target: String
        var label: String
        var embed: Bool
    }

    enum Piece: Equatable {
        case text(String)
        case link(Link)
    }

    /// Longest `target|alias` in characters, and the byte window searched for it.
    static let maxCharacters = 300
    static let maxBytes = 4 * maxCharacters

    static func pieces(_ text: String) -> [Piece] {
        guard text.contains("[[") else { return [.text(text)] }
        let b = Array(text.utf8)
        var out: [Piece] = []
        var plainStart = 0
        var i = 0
        func flush(upTo end: Int) {
            if end > plainStart { out.append(.text(String(decoding: b[plainStart..<end], as: UTF8.self))) }
        }
        while i + 1 < b.count {
            guard b[i] == 91, b[i + 1] == 91 else { i += 1; continue }
            guard let close = closing(b, from: i + 2), let link = link(b[(i + 2)..<close], embed: i > plainStart && b[i - 1] == 33) else {
                i += 1
                continue
            }
            flush(upTo: link.embed ? i - 1 : i)
            out.append(.link(link))
            i = close + 2
            plainStart = i
        }
        flush(upTo: b.count)
        return out
    }

    /// Offset of the `]]` that ends a link starting at `start`; a newline or `[` ends the search.
    private static func closing(_ b: [UInt8], from start: Int) -> Int? {
        var j = start
        let end = min(b.count - 1, start + maxBytes)
        while j < end {
            if b[j] == 93 && b[j + 1] == 93 { return j > start ? j : nil }
            if b[j] == 10 || b[j] == 91 { return nil }
            j += 1
        }
        return nil
    }

    private static func link(_ bytes: ArraySlice<UInt8>, embed: Bool) -> Link? {
        let inner = String(decoding: bytes, as: UTF8.self)
        guard inner.count <= maxCharacters else { return nil }
        let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let target = parts[0].trimmingCharacters(in: .whitespaces)
        let alias = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        var label = alias.isEmpty ? target : alias
        if alias.isEmpty, let hash = target.firstIndex(of: "#") {
            let page = target[..<hash], heading = target[target.index(after: hash)...]
            label = page.isEmpty ? String(heading) : "\(page) › \(heading)"
        }
        return Link(target: target, label: label, embed: embed)
    }
}
