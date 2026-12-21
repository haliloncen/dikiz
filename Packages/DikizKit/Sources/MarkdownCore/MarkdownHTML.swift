import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Options for the Markdown -> HTML walker.
public struct MarkdownOptions {
    public enum Flavor: String { case gfm, mdx, rmarkdown, multimarkdown, docc }
    public var flavor: Flavor = .gfm
    public var frontmatter = true
    public var wikilinks = true
    public var callouts = true
    public var math = true
    public var mermaid = true
    public var codeColoring = true
    public var headingAnchors = true
    /// Notebook cell attachments: file name -> data: URI (`![x](attachment:name.png)`).
    public var attachments: [String: String] = [:]
    /// UI language for placeholder strings ("en"/"tr"); nil = user's language.
    public var language: String?
    public init() {}
}

/// Result of rendering one Markdown document.
public struct MarkdownDocument {
    /// Body fragment (no `<html>`); safe to embed in our page.
    public var html: String
    /// Front matter title, else the first H1.
    public var title: String?
    public var frontmatter: Frontmatter?
    public var hasMath: Bool
    public var hasMermaid: Bool
    /// Some text of the document (language detection).
    public var sample: String
}

/// Markdown -> HTML with cmark-gfm (tables, strikethrough, autolinks, task lists, footnotes)
/// and our own walker (`cmark_iter`, no recursion): front matter table, `[[wikilinks]]` as
/// chips, GitHub/Obsidian callouts, math spans for KaTeX, Mermaid fences, coloured code,
/// sanitized raw HTML, placeholders for images the sandbox cannot load.
public enum MarkdownHTML {
    /// Body HTML only (kept for older callers).
    public static func render(_ markdown: String) -> String {
        document(markdown).html
    }

    /// Normalises line endings (CRLF/CR -> LF), removes NULs and the two private-use characters
    /// that mark math (`MathStore`).
    public static func normalise(_ text: String) -> String {
        var t = text
        // On UTF-8: "\r\n" is one Character, so `contains("\r")` misses CR LF files.
        if contains(&t, byte: 13) { t = t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
        if contains(&t, byte: 0) { t = t.replacingOccurrences(of: "\u{0}", with: "\u{FFFD}") }
        if contains(&t, byte: MathStore.open) {
            for mark in [MathStore.tokenStart, MathStore.tokenEnd] { t = t.replacingOccurrences(of: mark, with: "\u{FFFD}") }
        }
        return t
    }

    private static func contains(_ text: inout String, byte: UInt8) -> Bool {
        text.withUTF8 { b in b.baseAddress.map { memchr($0, Int32(byte), b.count) != nil } ?? false }
    }

    /// Dialect pre-passes between the front matter split and cmark (page and thumbnail).
    static func prepareBody(_ text: String, flavor: MarkdownOptions.Flavor, math: Bool = true, language: String? = nil) -> (String, MathStore) {
        var body = text
        switch flavor {
        case .mdx: body = MarkdownVariants.preprocessMDX(body)
        case .rmarkdown: body = MarkdownVariants.preprocessRMarkdown(body)
        case .docc: body = MarkdownVariants.preprocessDocC(body, language: language)
        default: break
        }
        body = UnclosedHTMLBlocks.escape(body)
        return math ? MathStore.protect(body) : (body, MathStore())
    }

    public static func document(_ markdown: String, options: MarkdownOptions = MarkdownOptions()) -> MarkdownDocument {
        var text = normalise(markdown)
        var fm: Frontmatter?
        if options.frontmatter {
            (fm, text) = Frontmatter.split(text, multimarkdown: options.flavor == .multimarkdown)
        }
        let math: MathStore
        (text, math) = prepareBody(text, flavor: options.flavor, math: options.math, language: options.language)

        guard let parsed = CMarkDocument(text) else {
            return MarkdownDocument(html: "", title: nil, frontmatter: fm, hasMath: false, hasMermaid: false, sample: "")
        }
        var walker = Walker(options: options, math: math)
        if let fm { walker.out += FrontmatterHTML.table(fm, language: options.language) }
        withExtendedLifetime(parsed) { walker.walk(parsed.root) }
        let title = fm?.title ?? walker.firstH1
        return MarkdownDocument(html: walker.out, title: title, frontmatter: fm, hasMath: walker.hasMath,
                                hasMermaid: walker.hasMermaid, sample: String(walker.sample.prefix(4000)))
    }
}

// MARK: - cmark document

/// Owns a cmark-gfm parse (parser + root node); freed on deinit.
final class CMarkDocument {
    private static let registerOnce: Void = { cmark_gfm_core_extensions_ensure_registered() }()
    let parser: UnsafeMutablePointer<cmark_parser>
    let root: CMNode

    init?(_ text: String) {
        _ = CMarkDocument.registerOnce
        let options = CMARK_OPT_DEFAULT | CMARK_OPT_FOOTNOTES | CMARK_OPT_VALIDATE_UTF8
        guard let parser = cmark_parser_new(options) else { return nil }
        for name in ["table", "strikethrough", "autolink", "tasklist"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        text.withCString { ptr in cmark_parser_feed(parser, ptr, strlen(ptr)) }
        guard let root = cmark_parser_finish(parser) else { cmark_parser_free(parser); return nil }
        cmark_consolidate_text_nodes(root)
        self.parser = parser
        self.root = root
    }

    deinit {
        cmark_node_free(root)
        cmark_parser_free(parser)
    }
}

// MARK: - Walker

typealias CMNode = UnsafeMutablePointer<cmark_node>
typealias CMIter = UnsafeMutablePointer<cmark_iter>

struct Walker {
    let options: MarkdownOptions
    let math: MathStore
    var out = ""
    var hasMath = false
    var hasMermaid = false
    var firstH1: String?
    var sample = ""

    // Node bookkeeping.
    var closers: [CMNode: String] = [:]
    var skipped: Set<CMNode> = []
    var noTags: Set<CMNode> = []
    /// Inline tags of the paragraph, heading or cell being written.
    var inlineTags: InlineTags?
    var footnoteIndex: [String: Int] = [:]
    var footnoteRefCount: [Int: Int] = [:]
    var footnotesOpen = false
    var headingIDs: [String: Int] = [:]
    var cellIndex = 0
    var alignments: [UInt8] = []
    /// The user's raw HTML. One stack for the whole document, so `<td>` in one HTML block and
    /// `</td>` in a later one belong together; each block and container is a scope, so neither
    /// can close an element of ours.
    var userHTML: HTMLSanitizer

    init(options: MarkdownOptions, math: MathStore) {
        self.options = options
        self.math = math
        let lang = options.language
        var policy = HTMLSanitizer.markdownPolicy(safeHref: Walker.safeHref, placeholder: { alt, src in
            Walker.imagePlaceholder(alt: alt, url: src, language: lang)
        })
        policy.mapAttributeValue = { math.restore($0) }
        policy.renderMathText = { text, inCode in
            math.segments(text).map { segment in
                guard let m = segment.math else { return HTMLSanitizer.escapeText(Array(segment.text.utf8)) }
                if inCode { return HTMLSanitizer.escapeText(Array(m.source.utf8)) }
                return Walker.mathSpan(tex: HTMLSanitizer.decodeEntities(m.tex), display: m.display)
            }.joined()
        }
        userHTML = HTMLSanitizer(policy: policy)
    }

    var lang: String? { options.language }

    mutating func walk(_ root: CMNode) {
        guard let iter = cmark_iter_new(root) else { return }
        defer { cmark_iter_free(iter) }
        while true {
            let ev = cmark_iter_next(iter)
            if ev == CMARK_EVENT_DONE { break }
            guard let node = cmark_iter_get_node(iter) else { continue }
            let entering = ev == CMARK_EVENT_ENTER
            if skipped.contains(node) {
                if entering && !Walker.isLeaf(node) { cmark_iter_reset(iter, node, CMARK_EVENT_EXIT) }
                continue
            }
            visit(node, entering: entering, iter: iter)
        }
        if footnotesOpen { out += "</ol>\n</section>\n" }
        out += userHTML.closeAll()
    }

    static func mathSpan(tex: String, display: Bool) -> String {
        "<span class=\"math\(display ? " display" : "")\">\(HTMLText.escape(tex))</span>"
    }

    static func isLeaf(_ node: CMNode) -> Bool {
        switch cmark_node_get_type(node) {
        case CMARK_NODE_HTML_BLOCK, CMARK_NODE_THEMATIC_BREAK, CMARK_NODE_CODE_BLOCK, CMARK_NODE_TEXT,
             CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK, CMARK_NODE_CODE, CMARK_NODE_HTML_INLINE:
            return true
        default:
            return false
        }
    }

    static func literal(_ node: CMNode) -> String {
        cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
    }

    static func typeString(_ node: CMNode) -> String {
        cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""
    }

    /// Plain text of a subtree (headings, alt text, callout titles). Iterative.
    func plainText(_ node: CMNode, limit: Int = 4000) -> String {
        guard let it = cmark_iter_new(node) else { return "" }
        defer { cmark_iter_free(it) }
        var s = ""
        var tags = InlineTags(block: node)
        while cmark_iter_next(it) != CMARK_EVENT_DONE {
            guard let n = cmark_iter_get_node(it), cmark_iter_get_event_type(it) == CMARK_EVENT_ENTER else { continue }
            switch tags.action(for: n) {
            case .hide: continue
            case .literal: s += math.restore(Walker.literal(n)); continue
            case .show: break
            }
            switch cmark_node_get_type(n) {
            case CMARK_NODE_TEXT:
                s += math.segments(Walker.literal(n)).map { $0.math?.tex ?? $0.text }.joined()
            case CMARK_NODE_CODE: s += math.restore(Walker.literal(n))
            case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK: s += " "
            default: break
            }
            if s.count > limit { break }
        }
        return s
    }

    // MARK: Visit

    mutating func visit(_ node: CMNode, entering: Bool, iter: CMIter) {
        let type = cmark_node_get_type(node)
        if entering { beginBlock(node, type) } else { endBlock(node, type) }
        if !entering, let closer = closers.removeValue(forKey: node) {
            out += closer
            return
        }
        if entering {
            switch inlineTags?.action(for: node) ?? .show {
            case .literal:
                out += HTMLText.escape(math.restore(Walker.literal(node)))
                return
            case .hide:
                // Elements around the hidden text still open and close; everything else is dropped.
                if Walker.isLeaf(node) || type == CMARK_NODE_FOOTNOTE_REFERENCE { return }
                if type == CMARK_NODE_IMAGE { skip(node, iter); return }
            case .show:
                break
            }
        }
        switch type {
        case CMARK_NODE_DOCUMENT:
            break
        case CMARK_NODE_PARAGRAPH:
            if noTags.contains(node) || isTight(node) {
                if !entering && !isTight(node) { out += "\n" }
                return
            }
            if entering { out += "<p>" }
            else {
                if let def = cmark_node_parent(node), cmark_node_get_type(def) == CMARK_NODE_FOOTNOTE_DEFINITION, cmark_node_next(node) == nil {
                    out += footnoteBackref(def)
                }
                out += "</p>\n"
            }
        case CMARK_NODE_HEADING:
            let level = max(1, min(6, Int(cmark_node_get_heading_level(node))))
            if entering {
                let text = plainText(node)
                if level == 1 && firstH1 == nil { firstH1 = HTMLText.collapseWhitespace(text) }
                sample += text + " "
                var idAttr = ""
                if options.headingAnchors {
                    var slug = HTMLText.slug(text)
                    let n = headingIDs[slug, default: 0]
                    headingIDs[slug] = n + 1
                    if n > 0 { slug += "-\(n)" }
                    idAttr = " id=\"\(HTMLText.escape(slug))\""
                }
                out += "<h\(level)\(idAttr)>"
            } else {
                out += "</h\(level)>\n"
            }
        case CMARK_NODE_BLOCK_QUOTE:
            if entering {
                if options.callouts, let callout = calloutOpen(node) {
                    out += callout.open
                    closers[node] = callout.close
                } else {
                    out += "<blockquote>\n"
                    closers[node] = "</blockquote>\n"
                }
            }
        case CMARK_NODE_LIST:
            if entering {
                if cmark_node_get_list_type(node) == CMARK_ORDERED_LIST {
                    let start = cmark_node_get_list_start(node)
                    out += start == 1 ? "<ol>\n" : "<ol start=\"\(start)\">\n"
                    closers[node] = "</ol>\n"
                } else {
                    let hasTasks = Walker.listHasTasks(node)
                    out += hasTasks ? "<ul class=\"tasks\">\n" : "<ul>\n"
                    closers[node] = "</ul>\n"
                }
            }
        case CMARK_NODE_ITEM:
            if entering {
                if Walker.typeString(node) == "tasklist" {
                    let checked = cmark_gfm_extensions_get_tasklist_item_checked(node)
                    out += checked ? "<li class=\"task done\"><span class=\"task-box checked\" aria-checked=\"true\"></span>"
                                   : "<li class=\"task\"><span class=\"task-box\" aria-checked=\"false\"></span>"
                } else {
                    out += "<li>"
                }
            } else {
                out += "</li>\n"
            }
        case CMARK_NODE_CODE_BLOCK:
            codeBlock(node)
        case CMARK_NODE_HTML_BLOCK:
            let html = feedUserHTML(Walker.literal(node))
            out += html
            if !html.isEmpty { out += "\n" }
        case CMARK_NODE_THEMATIC_BREAK:
            out += "<hr>\n"
        case CMARK_NODE_FOOTNOTE_DEFINITION:
            let label = Walker.literal(node)
            let index = footnoteNumber(label)
            if entering {
                if !footnotesOpen {
                    footnotesOpen = true
                    out += "<section class=\"footnotes\">\n<hr>\n<ol>\n"
                }
                out += "<li id=\"fn-\(index)\">"
            } else {
                if backrefDone.remove(node) == nil { out += footnoteBackref(node) }
                out += "</li>\n"
            }
        case CMARK_NODE_TEXT:
            out += textHTML(Walker.literal(node))
            if sample.utf8.count < 4000 { sample += Walker.literal(node) + " " }
        case CMARK_NODE_SOFTBREAK:
            out += "\n"
        case CMARK_NODE_LINEBREAK:
            out += "<br>\n"
        case CMARK_NODE_CODE:
            out += "<code>\(HTMLText.escape(math.restore(Walker.literal(node))))</code>"
        case CMARK_NODE_HTML_INLINE:
            out += feedUserHTML(Walker.literal(node))
        case CMARK_NODE_EMPH:
            out += entering ? "<em>" : "</em>"
        case CMARK_NODE_STRONG:
            out += entering ? "<strong>" : "</strong>"
        case CMARK_NODE_LINK:
            if entering {
                let url = math.restore(cmark_node_get_url(node).map { String(cString: $0) } ?? "")
                let title = math.restore(cmark_node_get_title(node).map { String(cString: $0) } ?? "")
                var attrs = ""
                let safe = Walker.safeHref(url)
                if let safe { attrs += " href=\"\(HTMLText.escape(safe))\"" }
                let tip = title.isEmpty ? (safe ?? "") : title
                if !tip.isEmpty { attrs += " title=\"\(HTMLText.escape(tip))\"" }
                out += "<a\(attrs)>"
            } else {
                out += "</a>"
            }
        case CMARK_NODE_IMAGE:
            if entering {
                let url = math.restore(cmark_node_get_url(node).map { String(cString: $0) } ?? "")
                let alt = plainText(node, limit: 500)
                out += image(url: url, alt: alt, title: math.restore(cmark_node_get_title(node).map { String(cString: $0) } ?? ""))
                skip(node, iter)
            }
        case CMARK_NODE_FOOTNOTE_REFERENCE:
            if entering {
                let def = cmark_node_parent_footnote_def(node)
                let label = def.map(Walker.literal) ?? Walker.literal(node)
                let index = footnoteNumber(label)
                let k = footnoteRefCount[index, default: 0] + 1
                footnoteRefCount[index] = k
                out += "<sup class=\"fn-ref\"><a href=\"#fn-\(index)\" id=\"fnref-\(index)-\(k)\">\(index)</a></sup>"
            }
        default:
            extensionNode(node, entering: entering)
        }
    }

    mutating func extensionNode(_ node: CMNode, entering: Bool) {
        switch Walker.typeString(node) {
        case "table":
            if entering {
                let columns = Int(cmark_gfm_extensions_get_table_columns(node))
                alignments = []
                if columns > 0, let a = cmark_gfm_extensions_get_table_alignments(node) {
                    alignments = (0..<min(columns, 512)).map { a[$0] }
                }
                out += "<div class=\"table-wrap\"><table>\n"
            } else {
                out += "</tbody></table></div>\n"
            }
        case "table_header":
            cellIndex = 0
            out += entering ? "<thead><tr>" : "</tr></thead>\n<tbody>\n"
        case "table_row":
            cellIndex = 0
            out += entering ? "<tr>" : "</tr>\n"
        case "table_cell":
            let header = cmark_node_parent(node).map { Walker.typeString($0) == "table_header" } ?? false
            let tag = header ? "th" : "td"
            if entering {
                var align = ""
                if cellIndex < alignments.count {
                    switch alignments[cellIndex] {
                    case UInt8(ascii: "l"): align = " style=\"text-align:left\""
                    case UInt8(ascii: "c"): align = " style=\"text-align:center\""
                    case UInt8(ascii: "r"): align = " style=\"text-align:right\""
                    default: break
                    }
                }
                cellIndex += 1
                out += "<\(tag)\(align)>"
            } else {
                out += "</\(tag)>"
            }
        case "strikethrough":
            out += entering ? "<del>" : "</del>"
        default:
            break
        }
    }

    // MARK: Scopes

    /// Blocks whose end also ends the raw HTML the user opened in them.
    private static func isScope(_ node: CMNode, _ type: cmark_node_type) -> Bool {
        switch type {
        case CMARK_NODE_PARAGRAPH, CMARK_NODE_HEADING, CMARK_NODE_BLOCK_QUOTE, CMARK_NODE_ITEM, CMARK_NODE_FOOTNOTE_DEFINITION: return true
        default: return typeString(node) == "table_cell"
        }
    }

    private static func isBlock(_ node: CMNode) -> Bool {
        cmark_node_get_type(node).rawValue & UInt32(CMARK_NODE_TYPE_MASK) == UInt32(CMARK_NODE_TYPE_BLOCK)
    }

    private mutating func beginBlock(_ node: CMNode, _ type: cmark_node_type) {
        guard Walker.isBlock(node) else { return }
        if type != CMARK_NODE_HTML_BLOCK { out += userHTML.closeOpenParagraph() }
        if Walker.isScope(node, type) {
            userHTML.openScope()
            inlineTags = InlineTags(block: node)
        }
    }

    private mutating func endBlock(_ node: CMNode, _ type: cmark_node_type) {
        guard Walker.isBlock(node), Walker.isScope(node, type) else { return }
        inlineTags = nil
        out += userHTML.closeScope()
    }

    /// Leaves out the children of a container node; its EXIT event is ignored.
    private mutating func skip(_ node: CMNode, _ iter: CMIter) {
        cmark_iter_reset(iter, node, CMARK_EVENT_EXIT)
        skipped.insert(node)
    }

    mutating func feedUserHTML(_ literal: String) -> String {
        let html = userHTML.feed(literal)
        if !hasMath && html.contains("<span class=\"math") { hasMath = true } // users cannot write a class
        return html
    }

    // MARK: Pieces

    func isTight(_ paragraph: CMNode) -> Bool {
        guard let item = cmark_node_parent(paragraph), cmark_node_get_type(item) == CMARK_NODE_ITEM,
              let list = cmark_node_parent(item) else { return false }
        return cmark_node_get_list_tight(list) != 0
    }

    static func listHasTasks(_ list: CMNode) -> Bool {
        var child = cmark_node_first_child(list)
        var n = 0
        while let c = child, n < 64 {
            if typeString(c) == "tasklist" { return true }
            child = cmark_node_next(c)
            n += 1
        }
        return false
    }

    var backrefDone: Set<CMNode> = []

    mutating func footnoteBackref(_ def: CMNode) -> String {
        backrefDone.insert(def)
        let index = footnoteNumber(Walker.literal(def))
        return " <a class=\"fn-back\" href=\"#fnref-\(index)-1\" aria-label=\"back\">\u{21A9}\u{FE0E}</a>"
    }

    mutating func footnoteNumber(_ label: String) -> Int {
        if let i = footnoteIndex[label] { return i }
        let i = footnoteIndex.count + 1
        footnoteIndex[label] = i
        return i
    }

    var colouredBlocks = 0
    var colouredBytes = 0

    mutating func codeBlock(_ node: CMNode) {
        let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
        let label = CodeColoring.label(fromInfo: info)
        let code = math.restore(Walker.literal(node))
        if label == "mermaid" && options.mermaid {
            hasMermaid = true
            out += MermaidHTML.block(source: code, language: lang)
            return
        }
        if label == "math" && options.math {
            hasMath = true
            out += "<div class=\"math-block\"><span class=\"math display\">\(HTMLText.escape(code))</span></div>\n"
            return
        }
        // Later blocks of very code-heavy documents stay plain so the first content is quick.
        let colour = options.codeColoring && colouredBlocks < CodeColoring.maxBlocksPerDocument
            && colouredBytes + code.utf8.count <= CodeColoring.maxBytesPerDocument
        if colour { colouredBlocks += 1; colouredBytes += code.utf8.count }
        let body = colour ? CodeColoring.html(code: code, label: label) : HTMLText.escape(code)
        let langAttr = label.isEmpty ? "" : " data-lang=\"\(HTMLText.escape(label))\""
        out += "<pre class=\"code\"\(langAttr)><code>\(body)</code></pre>\n"
    }

    mutating func textHTML(_ literal: String) -> String {
        var html = ""
        for seg in math.segments(literal) {
            if let m = seg.math {
                if userHTML.inCode { html += HTMLText.escape(m.source); continue }
                hasMath = true
                html += Walker.mathSpan(tex: m.tex, display: m.display)
            } else {
                html += options.wikilinks ? Walker.wikilinks(seg.text, language: lang) : HTMLText.escape(seg.text)
            }
        }
        return html
    }

    /// `[[target]]`, `[[target|alias]]`, `[[target#heading]]`, `![[embed]]` -> chips.
    static func wikilinks(_ text: String, language: String?) -> String {
        WikiLinks.pieces(text).map { piece in
            switch piece {
            case .text(let s):
                return HTMLText.escape(s)
            case .link(let link) where link.embed:
                if ["png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "bmp", "tiff"].contains((link.target as NSString).pathExtension.lowercased()) {
                    return imagePlaceholder(alt: link.label, url: link.target, language: language)
                }
                return "<span class=\"wikilink embed\" title=\"\(HTMLText.escape(MDStrings.text(.embed, language: language))): \(HTMLText.escape(link.target))\">\u{2398} \(HTMLText.escape(link.label))</span>"
            case .link(let link):
                return "<span class=\"wikilink\" title=\"\(HTMLText.escape(link.target))\">\(HTMLText.escape(link.label))</span>"
            }
        }.joined()
    }

    static func safeHref(_ url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || HTMLSanitizer.isScriptURL(trimmed) { return nil }
        if trimmed.lowercased().hasPrefix("data:") { return nil }
        return trimmed
    }

    func image(url: String, alt: String, title: String) -> String {
        let lower = url.lowercased()
        if lower.hasPrefix("data:image/png") || lower.hasPrefix("data:image/jpeg") || lower.hasPrefix("data:image/gif")
            || lower.hasPrefix("data:image/webp") || lower.hasPrefix("data:image/svg+xml") {
            return "<img src=\"\(HTMLText.escape(url))\" alt=\"\(HTMLText.escape(alt))\">"
        }
        if lower.hasPrefix("attachment:") {
            let name = String(url.dropFirst("attachment:".count)).removingPercentEncoding ?? String(url.dropFirst("attachment:".count))
            if let data = options.attachments[name] {
                return "<img src=\"\(HTMLText.escape(data))\" alt=\"\(HTMLText.escape(alt))\">"
            }
        }
        return Walker.imagePlaceholder(alt: alt.isEmpty ? title : alt, url: url, language: lang)
    }

    static func imagePlaceholder(alt: String, url: String, language: String?) -> String {
        let remote = url.lowercased().hasPrefix("http:") || url.lowercased().hasPrefix("https:")
        let note = MDStrings.text(remote ? .remoteImageBlocked : .imageUnavailable, language: language)
        let name = alt.isEmpty ? ((url as NSString).lastPathComponent) : alt
        let tip = url.isEmpty ? note : "\(note): \(url)"
        return "<span class=\"img-ph\" title=\"\(HTMLText.escape(tip))\"><span class=\"img-ph-icon\">\u{1F5BC}\u{FE0E}</span> \(HTMLText.escape(HTMLText.clip(name, 120)))</span>"
    }

    // MARK: Callouts

    struct CalloutKind { let cls: String; let icon: String }

    static let calloutKinds: [String: CalloutKind] = {
        var m: [String: CalloutKind] = [:]
        func add(_ names: [String], _ cls: String, _ icon: String) { for n in names { m[n] = CalloutKind(cls: cls, icon: icon) } }
        add(["note"], "note", "\u{24D8}")
        add(["info", "todo"], "info", "\u{24D8}")
        add(["tip", "hint", "important"], "tip", "\u{2605}")
        add(["abstract", "summary", "tldr"], "abstract", "\u{2261}")
        add(["success", "check", "done"], "success", "\u{2713}")
        add(["question", "help", "faq"], "question", "?")
        add(["warning", "caution", "attention"], "warning", "\u{26A0}\u{FE0E}")
        add(["failure", "fail", "missing", "danger", "error", "bug"], "danger", "\u{2716}\u{FE0E}")
        add(["example"], "example", "\u{2630}")
        add(["quote", "cite"], "quote", "\u{201D}")
        return m
    }()

    /// Detects `> [!TYPE]± Title` and returns the wrapper HTML; marks the marker/title nodes skipped.
    mutating func calloutOpen(_ quote: CMNode) -> (open: String, close: String)? {
        guard let para = cmark_node_first_child(quote), cmark_node_get_type(para) == CMARK_NODE_PARAGRAPH,
              let first = cmark_node_first_child(para), cmark_node_get_type(first) == CMARK_NODE_TEXT else { return nil }
        let lit = Walker.literal(first)
        guard lit.hasPrefix("[!"), let close = lit.firstIndex(of: "]") else { return nil }
        let rawType = lit[lit.index(lit.startIndex, offsetBy: 2)..<close]
        guard !rawType.isEmpty, rawType.count <= 24, rawType.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "_" }) else { return nil }
        var rest = lit[lit.index(after: close)...]
        var fold: Character?
        if let f = rest.first, f == "+" || f == "-" { fold = f; rest = rest.dropFirst() }
        let type = rawType.lowercased()
        let kind = Walker.calloutKinds[type] ?? CalloutKind(cls: "note", icon: "\u{24D8}")

        // Title = rest of the first text node + the following inline nodes up to the first break.
        var titleHTML = textHTML(String(rest.drop(while: { $0 == " " || $0 == "\t" })))
        skipped.insert(first)
        var node = cmark_node_next(first)
        var count = 0
        while let n = node, count < 64 {
            let t = cmark_node_get_type(n)
            skipped.insert(n)
            if t == CMARK_NODE_SOFTBREAK || t == CMARK_NODE_LINEBREAK { break }
            if t == CMARK_NODE_TEXT { titleHTML += textHTML(Walker.literal(n)) }
            else { titleHTML += HTMLText.escape(plainText(n, limit: 300)) }
            node = cmark_node_next(n)
            count += 1
        }
        if node == nil { noTags.insert(para) } // title-only first paragraph
        if titleHTML.trimmingCharacters(in: .whitespaces).isEmpty {
            titleHTML = HTMLText.escape(type.prefix(1).uppercased() + type.dropFirst())
        }
        let icon = "<span class=\"callout-icon\">\(kind.icon)</span>"
        if let fold {
            return ("<details class=\"callout callout-\(kind.cls)\"\(fold == "+" ? " open" : "")><summary class=\"callout-title\">\(icon)\(titleHTML)</summary><div class=\"callout-body\">\n",
                    "</div></details>\n")
        }
        return ("<div class=\"callout callout-\(kind.cls)\"><div class=\"callout-title\">\(icon)\(titleHTML)</div><div class=\"callout-body\">\n",
                "</div></div>\n")
    }
}

// MARK: - Front matter table

enum FrontmatterHTML {
    static func table(_ fm: Frontmatter, language: String?) -> String {
        guard let entries = fm.entries else {
            let label = fm.format == .toml ? "toml" : "yaml"
            return "<details class=\"frontmatter\" open><summary>\(HTMLText.escape(MDStrings.text(.frontmatter, language: language)))</summary>"
                + "<pre class=\"code\" data-lang=\"\(label)\"><code>\(CodeColoring.html(code: fm.raw, label: label))</code></pre></details>\n"
        }
        if entries.isEmpty { return "" }
        var out = "<table class=\"frontmatter\">\n<tbody>\n"
        for (key, value) in entries {
            out += "<tr><th>\(HTMLText.escape(key))</th><td>\(valueHTML(value, key: key.lowercased(), language: language, depth: 0))</td></tr>\n"
        }
        return out + "</tbody></table>\n"
    }

    static func valueHTML(_ v: Frontmatter.Value, key: String, language: String?, depth: Int) -> String {
        switch v {
        case .null:
            return "<span class=\"fm-null\">—</span>"
        case .scalar(let s):
            if s.contains("[[") { return Walker.wikilinks(s, language: language) }
            if key == "tags" || key == "tag" { return chip(s, tag: true) }
            return HTMLText.escape(s).replacingOccurrences(of: "\n", with: "<br>")
        case .list(let items):
            if items.isEmpty { return "<span class=\"fm-null\">[ ]</span>" }
            return items.map { item -> String in
                if case .scalar(let s) = item {
                    if s.hasPrefix("[[") && s.hasSuffix("]]") { return Walker.wikilinks(s, language: language) }
                    return chip(s, tag: key == "tags" || key == "tag" || key == "aliases")
                }
                return "<div class=\"fm-nested\">\(valueHTML(item, key: key, language: language, depth: depth + 1))</div>"
            }.joined(separator: " ")
        case .map(let pairs):
            if depth > 4 { return HTMLText.escape(v.flatText) }
            return "<table class=\"fm-map\">" + pairs.map {
                "<tr><th>\(HTMLText.escape($0.0))</th><td>\(valueHTML($0.1, key: $0.0.lowercased(), language: language, depth: depth + 1))</td></tr>"
            }.joined() + "</table>"
        }
    }

    static func chip(_ s: String, tag: Bool) -> String {
        let text = tag && !s.hasPrefix("#") ? "#\(s)" : s
        return "<span class=\"chip\(tag ? " tag" : "")\">\(HTMLText.escape(text))</span>"
    }
}
