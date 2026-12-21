import Foundation

/// A small HTML tokenizer + allow-list serializer. Input is untrusted (raw HTML in Markdown,
/// notebook `text/html` outputs, MHTML pages); output is well-formed enough that it cannot
/// break out of our page structure: unknown end tags are dropped, open tags are closed, every
/// attribute value is re-escaped, `on*` handlers and script URLs are removed and script-like
/// elements are dropped with their content. The page CSP (`script-src 'none'`) and
/// `allowsContentJavaScript = false` are the real guards; this is defence in depth.
public struct HTMLSanitizer {
    public struct Policy {
        /// Tags kept (lower case). nil = every tag except `dropWithContent`/`dropTag`.
        public var allowedTags: Set<String>?
        /// Attributes kept on allowed tags. nil = all except event handlers and blocked ones.
        public var allowedAttributes: Set<String>?
        /// Rewrites URL attribute values (src, href, poster, ...). Return nil to drop the attribute.
        public var rewriteURL: ((_ value: String, _ tag: String, _ attribute: String) -> String?)?
        /// Rewrites CSS (style attributes and `<style>` content). nil = drop styles.
        public var rewriteCSS: ((String) -> String)?
        /// Replacement for `<link ...>` (e.g. an inlined stylesheet). nil = drop links.
        public var linkReplacement: ((_ attributes: [(String, String)]) -> String?)?
        /// Called for `<img>` when "img" is not allowed: replacement HTML (placeholder chip).
        public var imagePlaceholder: ((_ alt: String, _ src: String) -> String)?
        /// Keep `<!DOCTYPE …>` (standards mode for full pages).
        public var keepDoctype = false
        /// Markdown: a raw-text tag (`<style>`, `<script>`, `<title>` …) whose partner is not in
        /// the same piece is prose about HTML. It is shown as text and nothing after it is lost.
        /// Off (notebooks, full pages): an unclosed raw-text element swallows the rest, as in a browser.
        public var unpairedRawTextIsText = false
        /// Fragments written by hand: close `<li>`, `<td>`, `<p>` … where HTML implies it and keep
        /// table parts only inside a `<table>` of the same scope.
        public var impliedEndTags = false
        /// Maps attribute values before they are checked (the Markdown walker puts math source back).
        public var mapAttributeValue: ((String) -> String)?
        /// Renders a text run that contains math tokens (U+E000) to HTML; `inCode` inside `<pre>`/`<code>`.
        public var renderMathText: ((_ text: String, _ inCode: Bool) -> String)?
        /// Attributes (plus `data-*`) of `<html>` and `<body>` to collect in `rootAttributes`.
        public var rootAttributeNames: Set<String> = []

        public init(allowedTags: Set<String>?, allowedAttributes: Set<String>?) {
            self.allowedTags = allowedTags
            self.allowedAttributes = allowedAttributes
        }
    }

    /// Elements dropped together with their content.
    static let dropWithContent: Set<String> = [
        "script", "iframe", "frame", "frameset", "object", "embed", "applet", "noembed", "noframes",
        "portal", "template", "xmp", "plaintext", "title", "textarea", "select",
        "math-script", "set", "animate", "animatemotion", "animatetransform", "handler", "listener",
    ]
    /// Elements removed, content kept.
    static let dropTag: Set<String> = ["base", "meta", "html", "head", "body", "noscript", "form", "input", "link", "font"]
    /// Raw-text elements: their content is not markup.
    static let rawText: Set<String> = ["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes", "plaintext"]
    static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
    static let urlAttributes: Set<String> = ["src", "href", "poster", "background", "data", "action", "formaction", "xlink:href", "cite", "longdesc", "lowsrc", "dynsrc", "usemap", "manifest", "codebase", "ping"]
    static let blockedAttributes: Set<String> = ["srcdoc", "srcset", "formaction", "action", "ping", "nonce", "integrity", "http-equiv", "autofocus", "is"]

    static let maxDepth = 512

    public let policy: Policy
    /// Open elements we emitted (for balancing across calls).
    public private(set) var stack: [String] = []
    /// Serialized attributes of the source's `<html>` and `<body>` (see `Policy.rootAttributeNames`).
    public private(set) var rootAttributes: [String: String] = [:]
    /// Stack depths at which the open scopes began. End tags never reach below the innermost one.
    private var scopes: [Int] = []
    private var floor: Int { scopes.last ?? 0 }

    public init(policy: Policy) { self.policy = policy }

    // MARK: Policies

    /// Notebook HTML outputs (pandas tables and friends).
    public static let notebookTags: Set<String> = [
        "b", "i", "em", "strong", "kbd", "sub", "sup", "br", "mark", "u", "s", "del", "ins", "small",
        "abbr", "cite", "q", "var", "samp", "code", "wbr", "details", "summary", "hr", "dfn", "span",
        "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption", "colgroup", "col", "div", "p",
        "pre", "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "dl", "dt", "dd", "img",
    ]
    /// Raw HTML inside Markdown: the same layout tags plus links; images become placeholders.
    public static let markdownTags: Set<String> = notebookTags.subtracting(["img"]).union(["a"])

    public static func markdownPolicy(safeHref: @escaping (String) -> String?, placeholder: @escaping (_ alt: String, _ src: String) -> String) -> Policy {
        var p = Policy(allowedTags: markdownTags, allowedAttributes: ["href", "align", "valign", "colspan", "rowspan", "open", "title", "start"])
        p.rewriteURL = { value, tag, attr in tag == "a" && attr == "href" ? safeHref(value) : nil }
        p.imagePlaceholder = placeholder
        p.unpairedRawTextIsText = true
        p.impliedEndTags = true
        return p
    }

    public static func notebookPolicy() -> Policy {
        var p = Policy(allowedTags: notebookTags, allowedAttributes: ["colspan", "rowspan", "align", "valign", "title", "alt", "src", "width", "height"])
        p.rewriteURL = { value, tag, attr in
            guard tag == "img", attr == "src" else { return nil }
            let lower = value.lowercased()
            return lower.hasPrefix("data:image/png") || lower.hasPrefix("data:image/jpeg") || lower.hasPrefix("data:image/gif") || lower.hasPrefix("data:image/svg+xml") ? value : nil
        }
        return p
    }

    // MARK: Entry points

    /// Sanitizes a complete fragment and closes everything it opened.
    public static func sanitize(_ html: String, policy: Policy) -> String {
        var s = HTMLSanitizer(policy: policy)
        var out = s.feed(html)
        out += s.closeAll()
        return out
    }

    /// Sanitizes a piece; open tags stay on `stack` for later pieces.
    public mutating func feed(_ html: String) -> String {
        let b = Array(html.utf8)
        var out = ""
        out.reserveCapacity(b.count)
        var i = 0
        var text: [UInt8] = []
        // Raw-text names known to have no end tag further on (keeps repeated tags linear).
        var unclosed: Set<String> = []
        let lastTagEnd = policy.unpairedRawTextIsText ? (b.lastIndex(of: 62) ?? -1) : b.count
        func flushText(_ sanitizer: HTMLSanitizer) {
            guard !text.isEmpty else { return }
            if let render = sanitizer.policy.renderMathText, text.contains(0xEE) {
                out += render(String(decoding: text, as: UTF8.self), sanitizer.inCode)
            } else {
                out += HTMLSanitizer.escapeText(text)
            }
            text.removeAll(keepingCapacity: true)
        }
        while i < b.count {
            let c = b[i]
            guard c == 60 /* < */ else { text.append(c); i += 1; continue }
            // Comment
            if HTMLSanitizer.hasPrefix(b, i, "<!--") {
                flushText(self)
                i = HTMLSanitizer.find(b, from: i + 4, "-->").map { $0 + 3 } ?? b.count
                continue
            }
            // Doctype / declaration / processing instruction
            if i + 1 < b.count, b[i + 1] == 33 /* ! */ || b[i + 1] == 63 /* ? */ {
                flushText(self)
                let end = HTMLSanitizer.find(b, from: i + 2, ">").map { $0 + 1 } ?? b.count
                if policy.keepDoctype, HTMLSanitizer.hasPrefixCI(b, i, "<!doctype html") { out += "<!DOCTYPE html>" }
                i = end
                continue
            }
            // Tag?
            let isEnd = i + 1 < b.count && b[i + 1] == 47 /* / */
            let nameStart = i + (isEnd ? 2 : 1)
            guard nameStart < b.count, HTMLSanitizer.isAlpha(b[nameStart]), i < lastTagEnd else { text.append(c); i += 1; continue }
            flushText(self)
            var j = nameStart
            while j < b.count, HTMLSanitizer.isNameChar(b[j]) { j += 1 }
            let name = String(decoding: b[nameStart..<j], as: UTF8.self).lowercased()
            // Parse attributes up to '>'
            var attributes: [(String, String)] = []
            var selfClosing = false
            while j < b.count {
                while j < b.count, HTMLSanitizer.isSpace(b[j]) { j += 1 }
                guard j < b.count else { break }
                if b[j] == 62 { j += 1; break }
                if b[j] == 47 { selfClosing = true; j += 1; continue }
                let an = j
                while j < b.count, !HTMLSanitizer.isSpace(b[j]), b[j] != 61, b[j] != 62, !(b[j] == 47 && j + 1 < b.count && b[j + 1] == 62) { j += 1 }
                let attrName = String(decoding: b[an..<j], as: UTF8.self).lowercased()
                while j < b.count, HTMLSanitizer.isSpace(b[j]) { j += 1 }
                var value = ""
                if j < b.count, b[j] == 61 /* = */ {
                    j += 1
                    while j < b.count, HTMLSanitizer.isSpace(b[j]) { j += 1 }
                    if j < b.count, b[j] == 34 || b[j] == 39 {
                        let q = b[j]
                        let vs = j + 1
                        j = vs
                        while j < b.count, b[j] != q { j += 1 }
                        value = String(decoding: b[vs..<min(j, b.count)], as: UTF8.self)
                        if j < b.count { j += 1 }
                    } else {
                        let vs = j
                        while j < b.count, !HTMLSanitizer.isSpace(b[j]), b[j] != 62 { j += 1 }
                        value = String(decoding: b[vs..<j], as: UTF8.self)
                    }
                }
                if !attrName.isEmpty, attributes.count < 64 {
                    let decoded = HTMLSanitizer.decodeEntities(value)
                    attributes.append((attrName, policy.mapAttributeValue?(decoded) ?? decoded))
                }
                if an == j { j += 1 } // no progress guard
            }
            let tagStart = i
            i = j
            if isEnd {
                if policy.unpairedRawTextIsText && HTMLSanitizer.rawText.contains(name) {
                    text.append(contentsOf: b[tagStart..<j]) // its start tag would have consumed it
                    continue
                }
                out += endTag(name)
                continue
            }
            // Raw text content (script/style/...): find the matching end tag.
            var rawContent: String?
            if HTMLSanitizer.rawText.contains(name) && !selfClosing {
                let close = unclosed.contains(name) ? nil : HTMLSanitizer.findCI(b, from: i, "</\(name)")
                if close == nil {
                    unclosed.insert(name)
                    if policy.unpairedRawTextIsText { text.append(contentsOf: b[tagStart..<j]); continue }
                }
                let end = close ?? b.count
                rawContent = String(decoding: b[i..<end], as: UTF8.self)
                i = close.map { c in HTMLSanitizer.find(b, from: c, ">").map { $0 + 1 } ?? b.count } ?? b.count
            }
            out += startTag(name, attributes: attributes, selfClosing: selfClosing, rawContent: rawContent)
        }
        flushText(self)
        return out
    }

    /// Closes every element still open.
    public mutating func closeAll() -> String {
        scopes.removeAll()
        return close(downTo: 0)
    }

    /// Closes elements opened after `depth`.
    private mutating func close(downTo depth: Int) -> String {
        var out = ""
        while stack.count > depth { out += "</\(stack.removeLast())>" }
        return out
    }

    // MARK: Scopes (block boundaries in the Markdown walker)

    /// Starts a scope: elements opened from here on are closed by `closeScope()`, and end tags
    /// inside it cannot close anything opened before it.
    public mutating func openScope() { scopes.append(stack.count) }

    /// Closes what the innermost scope left open and ends the scope.
    public mutating func closeScope() -> String {
        guard let depth = scopes.popLast() else { return "" }
        return close(downTo: depth)
    }

    /// Closes a `<p>` the user left open: the block the walker is about to write would end it.
    public mutating func closeOpenParagraph() -> String {
        stack.count > floor && stack.last == "p" ? close(downTo: stack.count - 1) : ""
    }

    /// True inside `<pre>`, `<code>`, `<kbd>` or `<samp>`.
    public var inCode: Bool { stack.contains { $0 == "pre" || $0 == "code" || $0 == "kbd" || $0 == "samp" } }

    // MARK: Elements

    mutating func startTag(_ name: String, attributes: [(String, String)], selfClosing: Bool, rawContent: String?) -> String {
        if HTMLSanitizer.dropWithContent.contains(name) { return "" }
        if name == "style" {
            guard let css = policy.rewriteCSS, let content = rawContent else { return "" }
            return "<style>\(HTMLSanitizer.escapeStyleContent(css(content)))</style>"
        }
        if name == "link" {
            return policy.linkReplacement?(attributes) ?? ""
        }
        if name == "img", let allowed = policy.allowedTags, !allowed.contains("img") {
            func value(_ attribute: String) -> String { attributes.first { $0.0 == attribute }?.1 ?? "" }
            return policy.imagePlaceholder?(value("alt"), value("src")) ?? ""
        }
        if name == "html" || name == "body", !policy.rootAttributeNames.isEmpty, rootAttributes[name] == nil {
            let kept = attributes.filter { policy.rootAttributeNames.contains($0.0) || $0.0.hasPrefix("data-") }
            rootAttributes[name] = attributeHTML(kept, tag: name)
        }
        if HTMLSanitizer.dropTag.contains(name) { return "" }
        if let allowed = policy.allowedTags, !allowed.contains(name) { return "" }
        let isVoid = HTMLSanitizer.voidTags.contains(name)
        if !isVoid && stack.count >= HTMLSanitizer.maxDepth { return "" } // pathological nesting: stop opening new elements
        var out = ""
        if policy.impliedEndTags {
            if HTMLSanitizer.tableParts.contains(name), !stack[floor...].contains("table") { return "" }
            out += impliedEndTags(before: name)
        }
        out += "<\(name)\(attributeHTML(attributes, tag: name))"
        if isVoid { return out + ">" }
        if let content = rawContent {
            // Raw-text elements we keep (none by default) are emitted escaped and closed.
            return out + ">" + HTMLText.escape(content) + "</\(name)>"
        }
        if selfClosing && HTMLSanitizer.svgLike(name) { return out + "/>" }
        // HTML ignores the slash of `<details/>`, but hand-written fragments mean an empty element.
        if selfClosing { return out + "></\(name)>" }
        stack.append(name)
        return out + ">"
    }

    mutating func endTag(_ name: String) -> String {
        guard let index = stack[floor...].lastIndex(of: name) else { return "" }
        return close(downTo: index)
    }

    func attributeHTML(_ attributes: [(String, String)], tag: String) -> String {
        var out = ""
        for (attr, rawValue) in attributes {
            if attr.hasPrefix("on") || HTMLSanitizer.blockedAttributes.contains(attr) { continue }
            if !attr.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == ":" || $0 == "_" }) { continue }
            if let allowedAttrs = policy.allowedAttributes, !allowedAttrs.contains(attr) { continue }
            var value = rawValue
            if attr == "style" {
                guard let css = policy.rewriteCSS else { continue }
                value = css(value)
            } else if HTMLSanitizer.urlAttributes.contains(attr) {
                if HTMLSanitizer.isScriptURL(value) { continue }
                if let rewrite = policy.rewriteURL {
                    guard let v = rewrite(value, tag, attr) else { continue }
                    value = v
                } else if !(attr == "href" && value.hasPrefix("#")) {
                    continue
                }
            }
            out += " \(attr)=\"\(HTMLText.escape(value))\""
        }
        return out
    }

    static let tableParts: Set<String> = ["thead", "tbody", "tfoot", "tr", "th", "td", "caption", "colgroup", "col"]
    /// Elements that end an open `<p>`.
    static let endsParagraph: Set<String> = [
        "p", "div", "table", "ul", "ol", "dl", "pre", "blockquote", "details", "hr", "h1", "h2", "h3", "h4", "h5", "h6",
    ]
    /// Innermost open elements that a start tag closes, outermost last.
    static let impliedEnds: [String: [Set<String>]] = [
        "li": [["li"]], "dt": [["dt", "dd"]], "dd": [["dt", "dd"]],
        "td": [["td", "th"]], "th": [["td", "th"]],
        "tr": [["td", "th"], ["tr"], ["caption", "colgroup"]],
        "thead": [["td", "th"], ["tr"], ["thead", "tbody", "tfoot", "caption", "colgroup"]],
        "tbody": [["td", "th"], ["tr"], ["thead", "tbody", "tfoot", "caption", "colgroup"]],
        "tfoot": [["td", "th"], ["tr"], ["thead", "tbody", "tfoot", "caption", "colgroup"]],
    ]

    /// End tags HTML implies before `<name>` (only for the innermost elements of this scope).
    mutating func impliedEndTags(before name: String) -> String {
        var out = ""
        if HTMLSanitizer.endsParagraph.contains(name) || HTMLSanitizer.impliedEnds[name] != nil { out += closeOpenParagraph() }
        for group in HTMLSanitizer.impliedEnds[name] ?? [] where stack.count > floor && group.contains(stack[stack.count - 1]) {
            out += close(downTo: stack.count - 1)
        }
        return out
    }

    /// Name of the single tag in `html` ("<style>", "</Title >"), lower case; nil for comments and text.
    static func tagName(_ html: String) -> (name: String, isEnd: Bool)? {
        let b = html.utf8.prefix(64)
        guard b.first == 60 else { return nil }
        var i = b.index(after: b.startIndex)
        let isEnd = i < b.endIndex && b[i] == 47
        if isEnd { i = b.index(after: i) }
        guard i < b.endIndex, isAlpha(b[i]) else { return nil }
        let name = b[i...].prefix { isNameChar($0) }
        return (String(decoding: name, as: UTF8.self).lowercased(), isEnd)
    }

    // MARK: Helpers

    static func svgLike(_ name: String) -> Bool {
        ["path", "circle", "rect", "line", "polyline", "polygon", "ellipse", "use", "stop", "image", "g", "svg", "text", "tspan"].contains(name)
    }

    static func isScriptURL(_ value: String) -> Bool {
        let cleaned = value.unicodeScalars.filter { $0.value > 32 && $0.value != 0x7F }.map(String.init).joined().lowercased()
        return cleaned.hasPrefix("javascript:") || cleaned.hasPrefix("vbscript:") || cleaned.hasPrefix("livescript:")
            || cleaned.hasPrefix("data:text/html") || cleaned.hasPrefix("data:application/xhtml") || cleaned.hasPrefix("file:")
    }

    static func escapeText(_ bytes: [UInt8]) -> String {
        var out = ""
        out.reserveCapacity(bytes.count)
        let s = String(decoding: bytes, as: UTF8.self)
        for ch in s.unicodeScalars {
            switch ch {
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\u{0}": break
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    /// `</style` inside CSS would end our element early: break it.
    static func escapeStyleContent(_ css: String) -> String {
        css.replacingOccurrences(of: "</", with: "<\\/").replacingOccurrences(of: "<!--", with: "")
    }

    static func isAlpha(_ c: UInt8) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
    static func isNameChar(_ c: UInt8) -> Bool { isAlpha(c) || (c >= 48 && c <= 57) || c == 45 || c == 58 || c == 95 }
    static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 || c == 12 }

    static func hasPrefix(_ b: [UInt8], _ i: Int, _ s: String) -> Bool {
        let p = Array(s.utf8)
        guard i + p.count <= b.count else { return false }
        for k in 0..<p.count where b[i + k] != p[k] { return false }
        return true
    }

    static func hasPrefixCI(_ b: [UInt8], _ i: Int, _ s: String) -> Bool {
        let p = Array(s.lowercased().utf8)
        guard i + p.count <= b.count else { return false }
        for k in 0..<p.count where lower(b[i + k]) != p[k] { return false }
        return true
    }

    static func lower(_ c: UInt8) -> UInt8 { (c >= 65 && c <= 90) ? c + 32 : c }

    static func find(_ b: [UInt8], from: Int, _ s: String) -> Int? {
        let p = Array(s.utf8)
        guard let first = p.first, from <= b.count else { return nil }
        var i = from
        while i + p.count <= b.count {
            if b[i] == first {
                var ok = true
                for k in 1..<max(1, p.count) where b[i + k] != p[k] { ok = false; break }
                if ok { return i }
            }
            i += 1
        }
        return nil
    }

    static func findCI(_ b: [UInt8], from: Int, _ s: String) -> Int? {
        let p = Array(s.lowercased().utf8)
        guard from <= b.count else { return nil }
        var i = from
        while i + p.count <= b.count {
            var ok = true
            for k in 0..<p.count where lower(b[i + k]) != p[k] { ok = false; break }
            if ok { return i }
            i += 1
        }
        return nil
    }

    static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "colon": ":",
        "tab": "\t", "newline": "\n", "sol": "/", "lpar": "(", "rpar": ")", "period": ".", "comma": ",",
    ]

    /// Decodes numeric and a few named character references (attribute values).
    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            guard c == "&" else { out.append(c); i = s.index(after: i); continue }
            var j = s.index(after: i)
            var name = ""
            while j < s.endIndex, name.count < 32, s[j] != ";", s[j] != "&", !s[j].isWhitespace {
                name.append(s[j]); j = s.index(after: j)
            }
            let terminated = j < s.endIndex && s[j] == ";"
            var replacement: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                if let v = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(v), v != 0 { replacement = String(u) }
            } else if name.hasPrefix("#") {
                if let v = UInt32(name.dropFirst()), let u = Unicode.Scalar(v), v != 0 { replacement = String(u) }
            } else if let r = namedEntities[name.lowercased()] {
                replacement = r
            }
            if let r = replacement {
                out += r
                i = terminated ? s.index(after: j) : j
            } else {
                out.append("&")
                i = s.index(after: i)
            }
        }
        return out
    }
}
