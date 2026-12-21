import Foundation

/// RSS 2.0 / RSS 1.0 (RDF) / Atom feeds and OPML outlines, read with Foundation's XMLParser
/// (external entities off). Truncated or broken XML keeps everything parsed before the error.
public struct FeedDocument {
    public enum Kind: String { case rss, atom, opml, unknown }

    public struct Item: Equatable {
        public var title = ""
        public var link = ""
        public var date = ""
        public var summary = ""
        public var author = ""
    }

    public final class Outline {
        public var text = ""
        public var xmlURL = ""
        public var htmlURL = ""
        public var children: [Outline] = []
        init() {}
    }

    public var kind: Kind = .unknown
    public var title = ""
    public var link = ""
    public var description = ""
    public var updated = ""
    public var items: [Item] = []
    public var outlines: [Outline] = []
    public var outlineCount = 0
    public var parseError: String?

    static let maxItems = 2_000
    static let maxOutlines = 20_000
    static let maxDepth = 32

    public static func parse(_ data: Data) -> FeedDocument {
        let delegate = FeedParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.delegate = delegate
        let ok = parser.parse()
        var doc = delegate.doc
        if !ok, let e = parser.parserError { doc.parseError = (e as NSError).localizedDescription }
        return doc
    }

    // MARK: HTML

    public func bodyHTML(language: String?) -> String {
        var out = "<h1>\(HTMLText.escape(title.isEmpty ? MDStrings.text(.untitled, language: language) : title))</h1>\n"
        var meta: [String] = [kind.rawValue.uppercased()]
        switch kind {
        case .opml: meta.append(MDStrings.format(.outlineItems, outlineCount, language: language))
        default: meta.append(MDStrings.format(.feedItems, items.count, language: language))
        }
        if !updated.isEmpty { meta.append(updated) }
        if !link.isEmpty { meta.append(link) }
        out += "<div class=\"feed-meta\">\(meta.map { HTMLText.escape($0) }.joined(separator: " · "))</div>\n"
        if !description.isEmpty { out += "<p>\(HTMLText.escape(description))</p>\n" }
        if kind == .opml {
            out += "<ul class=\"outline\">\n"
            var budget = FeedDocument.maxOutlines
            for o in outlines { out += FeedDocument.outlineHTML(o, depth: 0, budget: &budget) }
            out += "</ul>\n"
        } else {
            for item in items {
                out += "<div class=\"feed-item\">"
                let t = item.title.isEmpty ? MDStrings.text(.untitled, language: language) : item.title
                if item.link.isEmpty {
                    out += "<h3>\(HTMLText.escape(t))</h3>"
                } else {
                    out += "<h3><a href=\"\(HTMLText.escape(item.link))\" title=\"\(HTMLText.escape(item.link))\">\(HTMLText.escape(t))</a></h3>"
                }
                let line = [item.date, item.author].filter { !$0.isEmpty }.joined(separator: " · ")
                if !line.isEmpty { out += "<div class=\"date\">\(HTMLText.escape(line))</div>" }
                if !item.summary.isEmpty { out += "<p>\(HTMLText.escape(HTMLText.clip(item.summary, 600)))</p>" }
                out += "</div>\n"
            }
        }
        if let e = parseError, items.isEmpty && outlines.isEmpty { out += "<p class=\"dikiz-notice\">\(HTMLText.escape(e))</p>" }
        return out
    }

    static func outlineHTML(_ o: Outline, depth: Int, budget: inout Int) -> String {
        budget -= 1
        if budget <= 0 { return "" }
        var s = "<li>\(HTMLText.escape(o.text.isEmpty ? o.xmlURL : o.text))"
        if !o.xmlURL.isEmpty { s += "<span class=\"url\">\(HTMLText.escape(o.xmlURL))</span>" }
        if !o.children.isEmpty && depth < maxDepth {
            s += "<ul class=\"outline\">"
            for c in o.children { s += outlineHTML(c, depth: depth + 1, budget: &budget) }
            s += "</ul>"
        }
        return s + "</li>\n"
    }
}

final class FeedParserDelegate: NSObject, XMLParserDelegate {
    var doc = FeedDocument()
    /// Local names of the open elements; a name with a foreign prefix keeps it ("media:title").
    var stack: [String] = []
    var text = ""
    var item: FeedDocument.Item?
    var outlineStack: [FeedDocument.Outline] = []
    /// Prefixes of the feed's own vocabulary: none, the root element's and the usual extensions.
    var ownPrefixes: Set<String> = ["atom", "rdf", "rss", "dc", "dcterms", "content"]

    /// A field whose text is being collected, including the text of elements inside it
    /// (`<title type="xhtml"><div>Hello <b>world</b></div></title>`).
    struct Capture {
        var depth: Int
        var type: String
        var hasElements = false
    }
    var capture: Capture?

    private static let richText: Set<String> = ["title", "description", "summary", "content", "encoded", "subtitle", "tagline"]

    private func name(_ qualified: String) -> String {
        let parts = qualified.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return qualified.lowercased() }
        if stack.isEmpty { ownPrefixes.insert(parts[0].lowercased()) }
        return (ownPrefixes.contains(parts[0].lowercased()) ? String(parts[1]) : qualified).lowercased()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = name(elementName)
        if stack.count > 256 { parser.abortParsing(); return }
        let parent = stack.last ?? ""
        stack.append(name)
        if capture != nil {
            capture!.hasElements = true
            if HTMLPlainText.blockTags.contains(name), !text.isEmpty { text += " " }
            return
        }
        text = ""
        if FeedParserDelegate.richText.contains(name) {
            capture = Capture(depth: stack.count, type: attributes["type"]?.lowercased() ?? "")
        }
        switch name {
        case "rss", "rdf": if doc.kind == .unknown { doc.kind = .rss }
        case "feed": if doc.kind == .unknown { doc.kind = .atom }
        case "opml": doc.kind = .opml
        case "item", "entry":
            if doc.items.count < FeedDocument.maxItems { item = FeedDocument.Item() }
        case "link":
            // Atom: <link href="..." rel="alternate"/>
            if let href = attributes["href"], attributes["rel"] == nil || attributes["rel"] == "alternate" {
                if item != nil { if item!.link.isEmpty && isItem(parent) { item!.link = href } }
                else if doc.link.isEmpty { doc.link = href }
            }
        case "outline":
            guard doc.outlineCount < FeedDocument.maxOutlines, outlineStack.count < FeedDocument.maxDepth else {
                outlineStack.append(FeedDocument.Outline()) // placeholder, not attached
                return
            }
            let o = FeedDocument.Outline()
            o.text = attributes["text"] ?? attributes["title"] ?? ""
            o.xmlURL = attributes["xmlUrl"] ?? attributes["xmlurl"] ?? attributes["url"] ?? ""
            o.htmlURL = attributes["htmlUrl"] ?? attributes["htmlurl"] ?? ""
            doc.outlineCount += 1
            if let parent = outlineStack.last { parent.children.append(o) } else { doc.outlines.append(o) }
            outlineStack.append(o)
        default:
            break
        }
    }

    private func isItem(_ name: String) -> Bool { name == "item" || name == "entry" }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if text.utf8.count < 64 * 1024 { text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if text.utf8.count < 64 * 1024 { text += String(decoding: CDATABlock, as: UTF8.self) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = name(elementName)
        let depth = stack.count
        let parent = depth >= 2 ? stack[depth - 2] : ""
        let grandparent = depth >= 3 ? stack[depth - 3] : ""
        if !stack.isEmpty { stack.removeLast() }
        var isHTML = true // escaped markup, the RSS convention
        if let open = capture {
            guard depth <= open.depth else {
                if HTMLPlainText.blockTags.contains(name) { text += " " }
                return
            }
            isHTML = !open.hasElements && open.type != "text" && open.type != "xhtml"
            capture = nil
        }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { text = "" }
        func plain(_ limit: Int) -> String {
            HTMLText.collapseWhitespace(isHTML ? HTMLPlainText.extract(value, maxCharacters: limit) : HTMLText.clip(value, limit))
        }
        if name == "outline" { if !outlineStack.isEmpty { outlineStack.removeLast() }; return }
        if isItem(name) {
            if let it = item { doc.items.append(it) }
            item = nil
            return
        }
        if item != nil {
            // Only the item's own fields: not <media:title>, <source><title> or <image><title>.
            if name == "name" && parent == "author" && isItem(grandparent) {
                if item!.author.isEmpty { item!.author = HTMLText.collapseWhitespace(value) }
                return
            }
            guard isItem(parent) else { return }
            switch name {
            case "title": if item!.title.isEmpty { item!.title = titleText(value, plain: plain) }
            case "link": if !value.isEmpty { item!.link = value }
            case "pubdate", "date", "updated", "published", "issued": if item!.date.isEmpty { item!.date = value }
            case "description", "summary", "content", "encoded":
                if item!.summary.isEmpty || name == "summary" { item!.summary = plain(800) }
            case "author", "creator":
                if item!.author.isEmpty { item!.author = HTMLText.collapseWhitespace(value) }
            default: break
            }
            return
        }
        switch name {
        case "title":
            if doc.title.isEmpty && (parent == "channel" || parent == "feed" || parent == "head") { doc.title = titleText(value, plain: plain) }
        case "link":
            if doc.link.isEmpty && parent == "channel" { doc.link = value }
        case "description", "subtitle", "tagline":
            if doc.description.isEmpty && (parent == "channel" || parent == "feed") { doc.description = plain(600) }
        case "updated", "lastbuilddate", "pubdate", "datemodified", "datecreated":
            if doc.updated.isEmpty { doc.updated = value }
        default:
            break
        }
    }

    /// Titles are plain text unless they carry complete tags ("a < b" stays).
    private func titleText(_ value: String, plain: (Int) -> String) -> String {
        let hasTags = value.range(of: "</[A-Za-z]|<br ?/?>|&[a-z#0-9]+;", options: .regularExpression) != nil
        return hasTags ? plain(400) : HTMLText.collapseWhitespace(value)
    }
}
