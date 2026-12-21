import CoreGraphics
import DesignKit
import Foundation

/// XHTML (EPUB chapter) → `DocBlock`s. Scripts are never run (WebKit is not involved at all),
/// styles are ignored, nothing is fetched; images come only from the same container.
struct HTMLBlocks {
    let package: PackageReader?
    let basePath: String
    var textBudget: Int
    var maxImages: Int
    var imageMaxPixel: Int
    let deadline: Deadline

    private(set) var blocks: [DocBlock] = []
    private(set) var title: String?
    private(set) var truncated = false
    private(set) var textCount = 0

    private var runs: [DocRun] = []
    private var lastWasSpace = true
    private var bold = 0, italic = 0, mono = 0, link = 0, small = 0, sup = 0, sub = 0, pre = 0, quote = 0
    private var skip = OpenElements()        // elements whose subtree is skipped
    private var inTitle = false
    private var headingLevel: Int?
    private var lists: [(ordered: Bool, counter: Int)] = []
    private var listMarker: String?
    private var table: [[String]]?
    private var tableHasHeader = false
    private var row: [String]?
    private var cell: String?
    private var tableRowsCapped = false
    private let jump = MarkupSkip()
    private var images = 0, imageTries = 0
    private var svgDepth = 0

    static let maxTableRows = 200
    /// More columns than any line has room for; the renderer states how many it shows.
    static let maxTableColumns = 64
    static let maxCellText = 400
    private static let tableEnd = Array("</table".utf8)

    static let voidElements: Set<String> = ["br", "img", "hr", "meta", "link", "input", "area", "base", "col", "embed", "param", "source", "track", "wbr", "image"]
    static let skipElements: Set<String> = ["head", "script", "style", "template", "rt", "rp", "object", "iframe", "audio", "video", "canvas", "form", "button", "select", "textarea", "input", "noembed", "map"]
    static let blockElements: Set<String> = ["p", "div", "section", "article", "header", "footer", "main", "figure", "figcaption", "blockquote", "li", "dd", "dt", "dl", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "address", "nav", "aside", "ul", "ol", "center", "body", "caption"]

    init(package: PackageReader?, basePath: String, textBudget: Int = 60_000, maxImages: Int = 20, imageMaxPixel: Int = 1400, deadline: Deadline = .never) {
        self.package = package; self.basePath = basePath; self.textBudget = textBudget; self.maxImages = maxImages; self.imageMaxPixel = imageMaxPixel
        self.deadline = deadline
    }

    /// Converts one XHTML document, appending to `blocks`.
    mutating func convert(_ bytes: [UInt8]) {
        let finished = Markup.scan(bytes, skip: jump, deadline: deadline) { ev in
            switch ev {
            case .start(let t): start(t)
            case .end(_, let name): end(name)
            case .text(let s): text(s)
            }
            return textCount < textBudget && blocks.count < DocBlocks.maxBlocks
        }
        truncated = !finished
        flush()
        flushTable()
    }

    private mutating func start(_ t: MarkupTag) {
        let name = t.name
        if name == "title" && skip.isOnly("head") { inTitle = true }
        if !skip.isEmpty {
            if !Self.voidElements.contains(name) { skip.open(name) } // its end tag (real or synthetic) pops it
            return
        }
        if shouldSkip(t) {
            if ["object", "iframe", "audio", "video", "canvas"].contains(name) { flush(); blocks.append(.imagePlaceholder(t.attribute("title") ?? name)) }
            if !Self.voidElements.contains(name) { skip.open(name) }
            return
        }
        if name == "svg" { svgDepth += 1 }
        if Self.blockElements.contains(name) || ["table", "tr", "td", "th", "hr", "img", "image"].contains(name) {
            if cell == nil || ["table", "tr", "td", "th"].contains(name) { flush() }
        }
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6": headingLevel = Int(String(name.dropFirst())) ?? 2
        case "blockquote": quote += 1
        case "pre": pre += 1
        case "ul": lists.append((false, 1))
        case "ol": lists.append((true, DocBlocks.listStart(t.attribute("start"))))
        case "li":
            if var last = lists.last {
                listMarker = last.ordered ? "\(last.counter)." : "•"
                last.counter += 1
                lists[lists.count - 1] = last
            } else { listMarker = "•" }
        case "b", "strong": bold += 1
        case "i", "em", "cite", "dfn", "var": italic += 1
        case "code", "tt", "kbd", "samp": mono += 1
        case "a": link += 1
        case "small": small += 1
        case "sup": sup += 1
        case "sub": sub += 1
        case "br":
            if cell != nil { appendCell(" ") } else { appendText("\n", collapse: false) }
        case "hr":
            blocks.append(.paragraph([DocRun("⁂")], .caption))
        case "table": flushTable(); table = []; tableHasHeader = false
        case "tr":
            if let t = table {
                row = []
                if t.count >= Self.maxTableRows { tableRowsCapped = true; jump.target = Self.tableEnd } // the rest is not read
            }
        case "td", "th":
            if row != nil { cell = "" }
            if name == "th" && (table?.isEmpty ?? false) { tableHasHeader = true }
        case "img":
            image(src: t.attribute("src"), alt: t.attribute("alt") ?? "")
        case "image":
            if svgDepth > 0 { image(src: t.attribute("href"), alt: "") }
        default: break
        }
    }

    private mutating func end(_ name: String) {
        if name == "title" { inTitle = false }
        if !skip.isEmpty {
            if !Self.voidElements.contains(name) { skip.close(name) }
            return
        }
        if Self.voidElements.contains(name) { return }
        switch name {
        case "svg": svgDepth = max(0, svgDepth - 1)
        case "h1", "h2", "h3", "h4", "h5", "h6": flush(); headingLevel = nil
        case "blockquote": flush(); quote = max(0, quote - 1)
        case "pre": flush(); pre = max(0, pre - 1)
        case "ul", "ol": flush(); if !lists.isEmpty { lists.removeLast() }
        case "li": flush(); listMarker = nil
        case "b", "strong": bold = max(0, bold - 1)
        case "i", "em", "cite", "dfn", "var": italic = max(0, italic - 1)
        case "code", "tt", "kbd", "samp": mono = max(0, mono - 1)
        case "a": link = max(0, link - 1)
        case "small": small = max(0, small - 1)
        case "sup": sup = max(0, sup - 1)
        case "sub": sub = max(0, sub - 1)
        case "td", "th":
            if let c = cell {
                if !tableRowsCapped, (row?.count ?? 0) < Self.maxTableColumns {
                    let value = Fmt2.collapse(c)
                    row?.append(value)
                    textCount += value.count
                }
                cell = nil
            }
        case "tr":
            if let r = row, table != nil, !tableRowsCapped { table?.append(r) }
            row = nil
        case "table": flushTable()
        default:
            if Self.blockElements.contains(name) && cell == nil { flush() }
        }
    }

    private mutating func text(_ s: String) {
        if inTitle { if (title?.utf8.count ?? 0) < 1000 { title = (title ?? "") + s.prefix(1000) }; return }
        guard skip.isEmpty, svgDepth == 0 else { return }
        if cell != nil { appendCell(s); return }
        appendText(s, collapse: pre == 0)
    }

    private mutating func appendCell(_ s: String) {
        let room = Self.maxCellText - (cell?.count ?? 0)
        if room > 0 { cell? += s.prefix(room) }
    }

    private func shouldSkip(_ t: MarkupTag) -> Bool {
        if Self.skipElements.contains(t.name) { return true }
        if t.attribute("hidden") != nil { return true }
        if let style = t.attribute("style")?.lowercased().replacingOccurrences(of: " ", with: ""), style.contains("display:none") { return true }
        if t.name == "aside", let type = t.attribute("type")?.lowercased(), type.contains("footnote") || type.contains("endnote") || type.contains("rearnote") { return true }
        return false
    }

    private mutating func appendText(_ whole: String, collapse: Bool) {
        let s = whole.utf8.count > 4 * textBudget ? String(whole.prefix(2 * textBudget)) : whole // one text node can be megabytes
        var piece = s
        if collapse {
            var out = ""
            out.reserveCapacity(s.count)
            for ch in s {
                if ch.isWhitespace && ch != "\u{00A0}" {
                    if !lastWasSpace { out.append(" "); lastWasSpace = true }
                } else {
                    out.append(ch); lastWasSpace = false
                }
            }
            piece = out
        } else {
            lastWasSpace = s.last.map { $0.isWhitespace } ?? lastWasSpace
        }
        guard !piece.isEmpty else { return }
        textCount += piece.count
        let run = DocRun(piece, bold: bold > 0, italic: italic > 0, mono: mono > 0 || pre > 0, link: link > 0, small: small > 0,
                         raised: sup > 0 ? 1 : sub > 0 ? -1 : 0)
        DocBlocks.append(run, to: &runs)
    }

    private mutating func flush() {
        defer { runs = []; lastWasSpace = true }
        // Trim the paragraph ends.
        func blank(_ r: DocRun) -> Bool { r.text.allSatisfy(\.isWhitespace) }
        guard let first = runs.firstIndex(where: { !blank($0) }), let last = runs.lastIndex(where: { !blank($0) }) else { return }
        var rs = Array(runs[first...last])
        if pre == 0 {
            rs[0].text = String(rs[0].text.drop { $0 == " " || $0 == "\n" })
            let li = rs.count - 1
            while let c = rs[li].text.last, c == " " || c == "\n" { rs[li].text.removeLast() }
        }
        if let level = headingLevel {
            blocks.append(.heading(level: level, rs))
        } else if pre > 0 {
            blocks.append(.paragraph(rs, .preformatted))
        } else if let marker = listMarker {
            blocks.append(.paragraph(rs, .listItem(depth: max(0, min(DocBlocks.maxListDepth, lists.count - 1)), marker: marker)))
            listMarker = " "
        } else if quote > 0 {
            blocks.append(.paragraph(rs, .quote))
        } else {
            blocks.append(.paragraph(rs, .body))
        }
    }

    private mutating func flushTable() {
        if let t = table, !t.isEmpty {
            blocks.append(.table(t, header: tableHasHeader))
            if tableRowsCapped { blocks.append(.notice(L10n.n(t.count, "Preview shows the first %d rows."))) }
        }
        table = nil; row = nil; cell = nil; tableRowsCapped = false
    }

    private mutating func image(src: String?, alt: String) {
        flush()
        let alt = String(alt.prefix(300))
        guard let img = decodedImage(src) else {
            blocks.append(.imagePlaceholder(alt))
            return
        }
        images += 1
        blocks.append(.image(DocImage(img, alt: alt)))
    }

    private mutating func decodedImage(_ src: String?) -> CGImage? {
        guard images < maxImages, imageTries < 2 * maxImages, !deadline.expired,
              let src, let package, let path = PackageReader.resolve(src, relativeTo: basePath) else { return nil }
        imageTries += 1 // unreadable pictures cost time too
        guard let d = try? package.data(path, maxBytes: 16 * 1024 * 1024) else { return nil }
        return ImageDecode.image(d, maxPixel: imageMaxPixel, maxSourcePixels: ImageDecode.inlineMaxSourcePixels)
    }
}

/// Open elements by name. Counts per name reject an end tag without a start tag at once, so
/// damaged markup (200,000 open elements, then 200,000 unmatched end tags) stays linear.
struct OpenElements {
    private var names: [String] = []
    private var counts: [String: Int] = [:]

    var isEmpty: Bool { names.isEmpty }
    func isOnly(_ name: String) -> Bool { names.count == 1 && names[0] == name }

    mutating func open(_ name: String) { names.append(name); counts[name, default: 0] += 1 }

    /// Closes the innermost `name` and everything still open inside it.
    mutating func close(_ name: String) {
        guard counts[name, default: 0] > 0 else { return }
        while let last = names.popLast() {
            counts[last, default: 1] -= 1
            if last == name { return }
        }
    }
}

enum Fmt2 {
    static func collapse(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
