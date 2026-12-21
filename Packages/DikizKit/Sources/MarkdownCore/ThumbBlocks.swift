import CoreGraphics
import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Content model for native (CoreText) thumbnails: a few blocks from the top of a document.
public enum ThumbBlock {
    public struct Run: Equatable {
        public enum Style: Equatable { case plain, bold, italic, boldItalic, code, link, chip, strike, math }
        public var text: String
        public var style: Style
        public init(_ text: String, _ style: Style = .plain) { self.text = text; self.style = style }
    }

    case title([Run])
    case meta(String)
    case heading(level: Int, runs: [Run])
    case paragraph([Run])
    case bullet(depth: Int, marker: String, runs: [Run], task: Bool?)
    case code(text: String, label: String)
    case quote(runs: [Run], callout: String?)
    case table(rows: [[String]], header: Bool)
    case rule
    case image(CGImage)
    case caption(String)

    /// Plain text (tests, accessibility).
    public var plainText: String {
        switch self {
        case .title(let r), .heading(_, let r), .paragraph(let r), .bullet(_, _, let r, _), .quote(let r, _):
            return r.map(\.text).joined()
        case .meta(let s), .caption(let s): return s
        case .code(let t, _): return t
        case .table(let rows, _): return rows.map { $0.joined(separator: " | ") }.joined(separator: "\n")
        case .rule: return "---"
        case .image: return "[image]"
        }
    }
}

/// Extracts thumbnail blocks from Markdown (same cmark parse as the preview, top blocks only).
public enum ThumbBlocks {
    static let maxBlocks = 40

    public static func markdown(_ source: String, flavor: MarkdownOptions.Flavor = .gfm) -> [ThumbBlock] {
        var text = MarkdownHTML.normalise(source)
        var blocks: [ThumbBlock] = []
        let (fm, body) = Frontmatter.split(text, multimarkdown: flavor == .multimarkdown)
        text = body
        if let fm {
            let title = fm.title ?? fm.value("name").map(\.flatText).flatMap { $0.isEmpty ? nil : $0 }
            if let title { blocks.append(.title([ThumbBlock.Run(title, .bold)])) }
            let meta = metaLine(fm)
            if !meta.isEmpty { blocks.append(.meta(meta)) }
        }
        let (protected, math) = MarkdownHTML.prepareBody(text, flavor: flavor)
        guard let doc = CMarkDocument(protected) else { return blocks }
        withExtendedLifetime(doc) {
            var node = cmark_node_first_child(doc.root)
            while let n = node, blocks.count < maxBlocks {
                append(n, to: &blocks, depth: 0, math: math)
                node = cmark_node_next(n)
            }
        }
        return blocks
    }

    /// "type · scope · #tag #tag · 2026-12-19" from front matter (owner's note style).
    static func metaLine(_ fm: Frontmatter) -> String {
        guard let entries = fm.entries else { return "" }
        var parts: [String] = []
        for (key, value) in entries {
            let k = key.lowercased()
            if ["title", "name", "related"].contains(k) { continue }
            switch value {
            case .list(let items) where k == "tags" || k == "tag" || k == "aliases":
                parts.append(items.map { "#" + $0.flatText }.joined(separator: " "))
            case .scalar(let s) where !s.isEmpty && s.count <= 80:
                parts.append(k == "description" ? s : s)
            default:
                continue
            }
            if parts.count >= 5 { break }
        }
        return parts.joined(separator: " · ")
    }

    static func append(_ node: CMNode, to blocks: inout [ThumbBlock], depth: Int, math: MathStore) {
        guard blocks.count < maxBlocks else { return }
        switch cmark_node_get_type(node) {
        case CMARK_NODE_HEADING:
            blocks.append(.heading(level: Int(cmark_node_get_heading_level(node)), runs: runs(node, math: math)))
        case CMARK_NODE_PARAGRAPH:
            let r = runs(node, math: math)
            if !r.isEmpty { blocks.append(.paragraph(r)) }
        case CMARK_NODE_CODE_BLOCK:
            let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
            let code = math.restore(Walker.literal(node))
            blocks.append(.code(text: String(code.prefix(4000)), label: CodeColoring.label(fromInfo: info)))
        case CMARK_NODE_THEMATIC_BREAK:
            blocks.append(.rule)
        case CMARK_NODE_BLOCK_QUOTE:
            var r: [ThumbBlock.Run] = []
            var callout: String?
            var child = cmark_node_first_child(node)
            var first = true
            while let c = child, r.count < 200 {
                var cr = runs(c, math: math, softbreak: lineMark)
                if first, let f = cr.first, f.text.hasPrefix("[!"), let close = f.text.firstIndex(of: "]") {
                    let type = String(f.text[f.text.index(f.text.startIndex, offsetBy: 2)..<close]).lowercased()
                    callout = type
                    var rest = f.text[f.text.index(after: close)...]
                    if rest.hasPrefix("+") || rest.hasPrefix("-") { rest = rest.dropFirst() }
                    cr[0].text = String(rest.drop(while: { $0 == " " }))
                    cr = calloutRuns(cr, type: type)
                }
                if !r.isEmpty { r.append(ThumbBlock.Run(" ")) }
                r += cr.map { ThumbBlock.Run($0.text.replacingOccurrences(of: lineMark, with: " "), $0.style) }
                first = false
                child = cmark_node_next(c)
            }
            blocks.append(.quote(runs: r, callout: callout))
        case CMARK_NODE_LIST:
            let ordered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
            var number = Int(cmark_node_get_list_start(node))
            var item = cmark_node_first_child(node)
            while let it = item, blocks.count < maxBlocks {
                var task: Bool?
                if Walker.typeString(it) == "tasklist" { task = cmark_gfm_extensions_get_tasklist_item_checked(it) }
                var child = cmark_node_first_child(it)
                var firstLine = true
                while let c = child, blocks.count < maxBlocks {
                    if cmark_node_get_type(c) == CMARK_NODE_LIST {
                        if depth < 3 { append(c, to: &blocks, depth: depth + 1, math: math) }
                    } else if firstLine {
                        blocks.append(.bullet(depth: depth, marker: ordered ? "\(number)." : "•", runs: runs(c, math: math), task: task))
                        firstLine = false
                    }
                    child = cmark_node_next(c)
                }
                if firstLine { blocks.append(.bullet(depth: depth, marker: ordered ? "\(number)." : "•", runs: [], task: task)) }
                number += 1
                item = cmark_node_next(it)
            }
        case CMARK_NODE_HTML_BLOCK, CMARK_NODE_FOOTNOTE_DEFINITION:
            break
        default:
            if Walker.typeString(node) == "table" {
                var rows: [[String]] = []
                var row = cmark_node_first_child(node)
                while let r = row, rows.count < 8 {
                    var cells: [String] = []
                    var cell = cmark_node_first_child(r)
                    while let c = cell, cells.count < 8 {
                        cells.append(runs(c, math: math).map(\.text).joined())
                        cell = cmark_node_next(c)
                    }
                    rows.append(cells)
                    row = cmark_node_next(r)
                }
                blocks.append(.table(rows: rows, header: true))
            }
        }
    }

    /// Stands for a soft line break while a callout's title line is split off.
    static let lineMark = "\u{2028}"

    /// Title line (or the type name) in bold, then the body on a new line.
    static func calloutRuns(_ runs: [ThumbBlock.Run], type: String) -> [ThumbBlock.Run] {
        var title = "", body: [ThumbBlock.Run] = []
        var inBody = false
        for run in runs {
            if inBody { body.append(run); continue }
            if let mark = run.text.range(of: lineMark) {
                title += run.text[..<mark.lowerBound]
                let rest = String(run.text[mark.upperBound...])
                if !rest.isEmpty { body.append(ThumbBlock.Run(rest, run.style)) }
                inBody = true
            } else {
                title += run.text
            }
        }
        if title.trimmingCharacters(in: .whitespaces).isEmpty { title = type.prefix(1).uppercased() + type.dropFirst() }
        return [ThumbBlock.Run(title + (body.isEmpty ? "" : "\n"), .bold)] + body
    }

    /// Inline runs of a block (iterative; wikilinks become chips, math shows its TeX).
    static func runs(_ block: CMNode, math: MathStore, softbreak: String = " ") -> [ThumbBlock.Run] {
        guard let it = cmark_iter_new(block) else { return [] }
        defer { cmark_iter_free(it) }
        var out: [ThumbBlock.Run] = []
        var bold = 0, italic = 0, strike = 0, link = 0
        var length = 0
        var tags = InlineTags(block: block)
        func style() -> ThumbBlock.Run.Style {
            if link > 0 { return .link }
            if strike > 0 { return .strike }
            if bold > 0 && italic > 0 { return .boldItalic }
            if bold > 0 { return .bold }
            if italic > 0 { return .italic }
            return .plain
        }
        func add(_ text: String, _ s: ThumbBlock.Run.Style) {
            guard !text.isEmpty else { return }
            if let last = out.last, last.style == s { out[out.count - 1].text += text } else { out.append(ThumbBlock.Run(text, s)) }
            length += text.count
        }
        while cmark_iter_next(it) != CMARK_EVENT_DONE && length < 1200 {
            guard let n = cmark_iter_get_node(it) else { continue }
            let entering = cmark_iter_get_event_type(it) == CMARK_EVENT_ENTER
            if entering {
                switch tags.action(for: n) {
                case .literal: add(math.restore(Walker.literal(n)), style()); continue
                case .hide where Walker.isLeaf(n): continue
                default: break
                }
            }
            switch cmark_node_get_type(n) {
            case CMARK_NODE_TEXT:
                for seg in math.segments(Walker.literal(n)) {
                    if let m = seg.math { add(m.tex, .math); continue }
                    addWikilinks(seg.text, style(), add)
                }
            case CMARK_NODE_CODE: add(math.restore(Walker.literal(n)), .code)
            case CMARK_NODE_SOFTBREAK: add(softbreak, style())
            case CMARK_NODE_LINEBREAK: add("\n", style())
            case CMARK_NODE_STRONG: bold += entering ? 1 : -1
            case CMARK_NODE_EMPH: italic += entering ? 1 : -1
            case CMARK_NODE_LINK: link += entering ? 1 : -1
            case CMARK_NODE_IMAGE:
                if entering { add("\u{1F5BC}\u{FE0E} ", .chip) }
            case CMARK_NODE_FOOTNOTE_REFERENCE:
                if entering { add("*", .plain) }
            default:
                if Walker.typeString(n) == "strikethrough" { strike += entering ? 1 : -1 }
                if Walker.typeString(n) == "table_cell" && !entering && n != block { add("  ", style()) }
            }
        }
        return out
    }

    static func addWikilinks(_ text: String, _ base: ThumbBlock.Run.Style, _ add: (String, ThumbBlock.Run.Style) -> Void) {
        for piece in WikiLinks.pieces(text) {
            switch piece {
            case .text(let s): add(s, base)
            case .link(let link): add(link.label, .chip)
            }
        }
    }
}
