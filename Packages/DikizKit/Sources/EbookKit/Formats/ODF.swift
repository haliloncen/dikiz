import CoreGraphics
import DesignKit
import Foundation

/// OpenDocument (.odt/.ods/.odp/.odg): embedded Thumbnails/thumbnail.png, meta.xml facts and
/// a text/table/slide outline from content.xml. Tracked deletions, annotations and notes are
/// left out; nothing is executed (macros are never touched).
public struct OdfDocument {
    public enum Kind: String { case text, spreadsheet, presentation, drawing }

    public var kind: Kind
    public var title: String?
    public var facts: [(String, String)] = []
    public var outline: [InfoText.Item] = []
    public var blocks: [DocBlock] = []
    public var thumbnail: CGImage?
    public var encrypted = false
    /// The text contains key material: everything taken from the file was removed.
    public private(set) var isSecret = false
    public var notices: [String] = []

    public var kindName: String {
        switch kind {
        case .text: return L10n.t("OpenDocument text")
        case .spreadsheet: return L10n.t("OpenDocument spreadsheet")
        case .presentation: return L10n.t("OpenDocument presentation")
        case .drawing: return L10n.t("OpenDocument drawing")
        }
    }

    /// Keeps only the kind when the text of the document contains key material. The thumbnail goes
    /// too: it is a picture of the same page.
    mutating func maskIfSecret(fileName: String) {
        let text = InfoText.plain(title: title ?? "", kind: "", facts: facts, sections: [InfoText.Section(title: "", items: outline)], notices: []) + "\n" + DocBlocks.rawText(blocks)
        guard DocSecret.isSecret(fileName: fileName, text: text) else { return }
        self = OdfDocument(kind: kind)
        isSecret = true
        blocks = [.notice(DocSecret.notice)]
    }

    /// Plain text for golden tests.
    public var summary: String {
        var out = InfoText.plain(title: title ?? "", kind: kindName, facts: facts, sections: [InfoText.Section(title: "Outline", items: outline)], notices: notices)
        if let t = thumbnail { out += "\n[thumbnail \(t.width)x\(t.height)]" }
        return out + "\n---\n" + DocBlocks.plainText(blocks)
    }
}

public enum OdfReader {
    public static let maxSheetRows = 200
    public static let maxSheetColumns = 26
    public static let textBudget = 120_000
    /// Cells shown across all tables or sheets; later sheets are listed by name only.
    public static let cellBudget = 20_000
    static let cellTextBudget = 1_000_000
    /// Characters kept per cell.
    static let maxCellText = 400
    static let maxImages = 12
    static let maxOutline = 5_000

    public static func kind(forExtension ext: String, mimetype: String?) -> OdfDocument.Kind {
        let m = mimetype ?? ""
        if m.hasSuffix("spreadsheet") || m.hasSuffix("spreadsheet-template") { return .spreadsheet }
        if m.hasSuffix("presentation") || m.hasSuffix("presentation-template") { return .presentation }
        if m.hasSuffix("graphics") || m.hasSuffix("graphics-template") { return .drawing }
        if m.hasSuffix("text") || m.hasSuffix("text-template") { return .text }
        switch ext.lowercased() {
        case "ods", "ots": return .spreadsheet
        case "odp", "otp": return .presentation
        case "odg", "otg": return .drawing
        default: return .text
        }
    }

    /// Only the embedded thumbnail (thumbnail fast path).
    public static func thumbnail(_ pkg: PackageReader, maxPixel: Int) -> CGImage? {
        guard let name = pkg.first(of: ["Thumbnails/thumbnail.png", "Thumbnails/thumbnail.jpg"]),
              let d = try? pkg.data(name, maxBytes: 16 * 1024 * 1024) else { return nil }
        return ImageDecode.image(d, maxPixel: maxPixel, maxSourcePixels: ImageDecode.inlineMaxSourcePixels)
    }

    /// `wantImages: false` reads the text only (thumbnail path).
    public static func read(url: URL, wantImages: Bool = true, thumbnailMaxPixel: Int = 1024, deadline: Deadline = .preview()) throws -> OdfDocument {
        var doc = try readUnchecked(url: url, wantImages: wantImages, thumbnailMaxPixel: thumbnailMaxPixel, deadline: deadline)
        doc.maskIfSecret(fileName: url.lastPathComponent)
        return doc
    }

    private static func readUnchecked(url: URL, wantImages: Bool, thumbnailMaxPixel: Int, deadline: Deadline) throws -> OdfDocument {
        let pkg = try PackageReader(url: url)
        let mime = (try? pkg.data("mimetype", maxBytes: 256)).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        var doc = OdfDocument(kind: kind(forExtension: url.pathExtension, mimetype: mime))
        doc.thumbnail = thumbnail(pkg, maxPixel: thumbnailMaxPixel)
        if let manifest = pkg.bytes("META-INF/manifest.xml", maxBytes: 4 * 1024 * 1024),
           manifest.byteIndex(of: Array("encryption-data".utf8)) != nil {
            doc.encrypted = true
            doc.notices.append(L10n.t("Password-protected document: only the file information is shown."))
        }
        if let meta = pkg.bytes("meta.xml", maxBytes: 4 * 1024 * 1024), !doc.encrypted { readMeta(meta, &doc) }
        if !doc.encrypted {
            guard let content = pkg.bytes("content.xml", maxBytes: 64 * 1024 * 1024) else {
                doc.notices.append(L10n.t("This file is damaged or not in the expected format."))
                return doc
            }
            var body = Body(kind: doc.kind, package: pkg, wantImages: wantImages, deadline: deadline)
            if let styles = pkg.bytes("styles.xml", maxBytes: 8 * 1024 * 1024) { body.readStyles(styles) }
            body.parse(content)
            doc.blocks = body.blocks
            doc.outline = body.outline
            if body.truncated { doc.notices.append(body.truncationNotice) }
            switch doc.kind {
            case .spreadsheet: doc.facts.insert((L10n.t("Sheets"), "\(body.sectionCount)"), at: 0)
            case .presentation: doc.facts.insert((L10n.t("Slides"), "\(body.sectionCount)"), at: 0)
            case .drawing: doc.facts.insert((L10n.t("Pages"), "\(body.sectionCount)"), at: 0)
            case .text: break
            }
        }
        return doc
    }

    static func readMeta(_ xml: [UInt8], _ doc: inout OdfDocument) {
        var current: String?
        var text = ""
        var values: [String: String] = [:]
        var stats: [String: String] = [:]
        Markup.scan(xml) { ev in
            switch ev {
            case .start(let t):
                if t.name == "document-statistic" { for (q, v) in t.attributes { stats[q.split(separator: ":").last.map(String.init) ?? q] = v } }
                current = t.qname; text = ""
            case .text(let s): text += s
            case .end(let q, _):
                if q == current, values[q] == nil { values[q] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                current = nil
            }
            return true
        }
        if let t = values["dc:title"], !t.isEmpty { doc.title = t }
        if let a = values["dc:creator"] ?? values["meta:initial-creator"], !a.isEmpty { doc.facts.append((L10n.t("Author"), a)) }
        if let p = stats["page-count"] { doc.facts.append((L10n.t("Pages"), p)) }
        if let w = stats["word-count"] { doc.facts.append((L10n.t("Words"), w)) }
        if let t = stats["table-count"], t != "0", doc.kind == .text { doc.facts.append((L10n.t("Tables"), t)) }
        if let i = stats["image-count"], i != "0" { doc.facts.append((L10n.t("Images"), i)) }
        if let c = stats["cell-count"], doc.kind == .spreadsheet { doc.facts.append((L10n.t("Cells"), c)) }
        if let d = values["meta:creation-date"], !d.isEmpty { doc.facts.append((L10n.t("Created"), short(d))) }
        if let d = values["dc:date"], !d.isEmpty { doc.facts.append((L10n.t("Modified"), short(d))) }
        if let g = values["meta:generator"], let name = generatorName(g) { doc.facts.append((L10n.t("Generator"), name)) }
    }

    /// "LibreOffice/24.8.4.2$MacOSX_AARCH64 LibreOffice_project/…" → "LibreOffice 24.8.4.2".
    static func generatorName(_ s: String) -> String? {
        let name = s.prefix { $0 != "$" }.replacingOccurrences(of: "/", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name.count > 60 ? String(name.prefix(59)) + "…" : name
    }

    static func short(_ date: String) -> String {
        L10n.shortDate(date)
    }

    /// Single-pass walker over content.xml.
    struct Body {
        let kind: OdfDocument.Kind
        let package: PackageReader
        let wantImages: Bool
        let deadline: Deadline
        var blocks: [DocBlock] = []
        var outline: [InfoText.Item] = []
        var sectionCount = 0
        var truncated = false
        var truncationNotice = L10n.t("Text continues in the document.")

        /// Text attributes; nil = inherited.
        struct TextStyle {
            var parent: String?
            var bold: Bool?, italic: Bool?, mono: Bool?
            var raised: Int?
        }
        struct Flags { var bold = false, italic = false, mono = false, raised = 0 }

        // Named styles (styles.xml) and automatic styles (content.xml), by name.
        var styles: [String: TextStyle] = [:]
        var currentStyle: String?
        /// List style → level → number format ("1", "a", "I"…) and suffix; bullet levels are absent.
        var listStyles: [String: [Int: (format: String, suffix: String, start: Int)]] = [:]
        var currentListStyle: String?

        var skipDepth = 0
        var inBody = false
        var paragraphDepth = 0
        var runs: [DocRun] = []
        var styleStack: [Flags] = []
        var heading: Int?
        var paragraphStyle = ""
        var lastWasSpace = true
        var lists: [(style: String, counter: Int?)] = []
        var inListItem = false
        var listMarkerUsed = false
        var textCount = 0
        var images = 0, imageTries = 0

        /// A paragraph interrupted by a text box or shape anchored in it. It goes on after the box.
        struct OpenParagraph {
            var runs: [DocRun]
            var styleStack: [Flags]
            var heading: Int?
            var headingAt: Int?
            var style: String
            var lists: [(style: String, counter: Int?)]
            var inListItem: Bool, listMarkerUsed: Bool
        }
        /// Open text boxes and shapes, each with the paragraph its text interrupted (if any).
        var boxes: [OpenParagraph?] = []
        var boxOverflow = 0
        static let maxBoxes = 32
        /// Block index where an interrupted heading belongs: headings stay in one piece.
        var headingAt: Int?

        // Tables.
        var tableDepth = 0
        var rows: [[String]] = []
        var row: [String] = []
        var cellText: String?
        var rowRepeat = 1
        var cellRepeat = 1
        var pendingEmptyRows = 0
        var sheetName = ""
        var sheetRowsSeen = 0
        var sheetColsSeen = 0
        var rowsCapped = false
        var columnsCapped = false
        var rowColumns = 0
        var cellsShown = 0
        var cellCharacters = 0
        var cellBudgetSpent: Bool { cellsShown >= OdfReader.cellBudget || cellCharacters >= OdfReader.cellTextBudget }
        private let skip = MarkupSkip()
        private var sheetsWithoutCells = false
        private static let tableEnd = Array("</table:table>".utf8)

        // Slides/pages.
        var frameClass: String?

        init(kind: OdfDocument.Kind, package: PackageReader, wantImages: Bool, deadline: Deadline) {
            self.kind = kind; self.package = package; self.wantImages = wantImages; self.deadline = deadline
        }

        mutating func parse(_ bytes: [UInt8]) {
            let finished = Markup.scan(bytes, skip: skip, deadline: deadline) { ev in
                switch ev {
                case .start(let t): start(t)
                case .end(let q, _): end(q)
                case .text(let s): text(s)
                }
                return textCount <= OdfReader.textBudget && blocks.count < DocBlocks.maxBlocks && (kind == .spreadsheet || !cellBudgetSpent)
            }
            truncated = !finished
            while !boxes.isEmpty { closeBox() }
            flushParagraph()
            if !rows.isEmpty { flushTable() } // the scan ended inside a table
            if kind == .spreadsheet && sheetsWithoutCells { blocks.append(.notice(L10n.t("More sheets are in the document."))) }
        }

        static let skipped: Set<String> = ["text:tracked-changes", "office:annotation", "text:note-body", "presentation:notes",
                                           "text:sequence-decls", "office:forms", "office:scripts", "office:event-listeners",
                                           "table:shapes", "draw:object", "draw:object-ole", "text:index-title",
                                           // Alternative text and embedded files are not document text.
                                           "svg:title", "svg:desc", "office:binary-data"]

        /// Drawing elements that can hold paragraphs of their own inside a paragraph.
        static let boxElements: Set<String> = ["draw:text-box", "draw:custom-shape", "draw:rect", "draw:ellipse", "draw:circle", "draw:line",
                                               "draw:polyline", "draw:polygon", "draw:regular-polygon", "draw:path", "draw:connector",
                                               "draw:caption", "draw:measure"]

        /// Style definitions of styles.xml; its headers and footers are not document text.
        mutating func readStyles(_ bytes: [UInt8]) {
            Markup.scan(bytes, deadline: deadline) { ev in
                switch ev {
                case .start(let t): _ = styleStart(t)
                case .end(let q, _): styleEnd(q)
                case .text: break
                }
                return true
            }
        }

        /// Handles a style definition element; false when `t` is something else.
        mutating func styleStart(_ t: MarkupTag) -> Bool {
            switch t.qname {
            case "style:style":
                currentStyle = t.attribute(qualified: "style:name")
                if let s = currentStyle { styles[s] = TextStyle(parent: t.attribute(qualified: "style:parent-style-name")) }
            case "style:text-properties":
                guard let s = currentStyle, styles[s] != nil else { return true }
                if let w = t.attribute(qualified: "fo:font-weight") { styles[s]?.bold = w == "bold" || (Int(w) ?? 0) >= 600 }
                if let i = t.attribute(qualified: "fo:font-style") { styles[s]?.italic = i == "italic" || i == "oblique" }
                if let p = t.attribute(qualified: "style:font-pitch") { styles[s]?.mono = p == "fixed" }
                if let p = t.attribute(qualified: "style:text-position") {
                    let first = p.split(separator: " ").first.map(String.init) ?? ""
                    let shift = first == "super" ? 1 : first == "sub" ? -1 : (Double(first.replacingOccurrences(of: "%", with: "")) ?? 0)
                    styles[s]?.raised = shift > 0 ? 1 : shift < 0 ? -1 : 0
                }
            case "text:list-style":
                currentListStyle = t.attribute(qualified: "style:name")
                if let s = currentListStyle { listStyles[s] = [:] }
            case "text:list-level-style-number":
                guard let s = currentListStyle, let level = Int(t.attribute(qualified: "text:level") ?? ""),
                      let format = t.attribute(qualified: "style:num-format"), !format.isEmpty else { return true }
                listStyles[s]?[level] = (format, t.attribute(qualified: "style:num-suffix") ?? "", DocBlocks.listStart(t.attribute(qualified: "text:start-value")))
            default: return false
            }
            return true
        }

        mutating func styleEnd(_ q: String) {
            if q == "style:style" { currentStyle = nil } else if q == "text:list-style" { currentListStyle = nil }
        }

        /// `name` and its parents, nearest first (bounded: a file may contain a cycle).
        func chain(_ name: String) -> [String] {
            var out: [String] = []
            var next: String? = name
            while let n = next, !n.isEmpty, out.count < 8 { out.append(n); next = styles[n]?.parent }
            return out
        }

        func flags(_ name: String?, over base: Flags) -> Flags {
            guard let name, !name.isEmpty else { return base }
            var f = base
            for n in chain(name).reversed() {
                if n == "Source_20_Text" || n == "Preformatted_20_Text" { f.mono = true }
                guard let s = styles[n] else { continue }
                f.bold = s.bold ?? f.bold; f.italic = s.italic ?? f.italic; f.mono = s.mono ?? f.mono; f.raised = s.raised ?? f.raised
            }
            return f
        }

        /// Marker of the next item in the innermost list.
        mutating func nextMarker() -> String {
            guard let list = lists.last, let level = listStyles[list.style]?[lists.count] else { return "•" }
            let n = (list.counter ?? level.start - 1) + 1
            lists[lists.count - 1].counter = n
            return Self.number(n, level.format) + (level.suffix.isEmpty ? "." : level.suffix)
        }

        static func number(_ n: Int, _ format: String) -> String {
            guard (1...3999).contains(n) else { return "\(n)" }
            switch format {
            case "a": return columnName(n - 1).lowercased()
            case "A": return columnName(n - 1)
            case "i", "I":
                var left = n, out = ""
                for (v, s) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] {
                    while left >= v { out += s; left -= v }
                }
                return format == "i" ? out.lowercased() : out
            default: return "\(n)"
            }
        }

        mutating func start(_ t: MarkupTag) {
            let q = t.qname
            if skipDepth > 0 { skipDepth += 1; return }
            if Self.skipped.contains(q) { skipDepth = 1; return }
            if !inBody, styleStart(t) { return }
            if q.hasPrefix("draw:"), Self.boxElements.contains(q) { openBox(); return }
            switch q {
            case "office:body": inBody = true
            case "text:h", "text:p":
                if cellText != nil { if !(cellText ?? "").isEmpty { cellText? += "\n" }; return }
                endOrInterruptParagraph()
                if q == "text:h" { heading = max(1, min(10, Int(t.attribute(qualified: "text:outline-level") ?? "") ?? 1)) }
                beginParagraph(t)
            case "text:span":
                styleStack.append(flags(t.attribute(qualified: "text:style-name"), over: currentFlags))
            case "text:s":
                let n = min(100, Int(t.attribute(qualified: "text:c") ?? "") ?? 1)
                literal(String(repeating: " ", count: max(1, n)))
            case "text:note-citation": literal("[") // "100" with footnote 1 must not read as "1001"
            case "text:tab": literal("\t")
            case "text:line-break": literal("\n"); lastWasSpace = true
            case "text:list":
                endOrInterruptParagraph()
                lists.append((t.attribute(qualified: "text:style-name") ?? lists.last?.style ?? "", nil))
            case "text:list-item", "text:list-header": inListItem = true; listMarkerUsed = false
            case "table:table":
                endOrInterruptParagraph()
                tableDepth += 1
                if tableDepth == 1 {
                    rows = []; pendingEmptyRows = 0; sheetRowsSeen = 0; sheetColsSeen = 0; rowsCapped = false; columnsCapped = false
                    sheetName = t.attribute(qualified: "table:name") ?? ""
                    if kind == .spreadsheet {
                        sectionCount += 1
                        let name = sheetName.isEmpty ? "\(sectionCount)" : sheetName
                        addOutline(InfoText.Item(name))
                        if cellBudgetSpent {
                            sheetsWithoutCells = true
                            skip.target = Self.tableEnd
                        } else {
                            blocks.append(.divider(L10n.f("Sheet %@", name)))
                        }
                    }
                }
            case "table:table-row":
                if tableDepth == 1 { row = []; rowColumns = 0; rowRepeat = min(1_048_576, max(1, Int(t.attribute(qualified: "table:number-rows-repeated") ?? "") ?? 1)) }
            case "table:table-cell", "table:covered-table-cell":
                if tableDepth == 1 {
                    cellText = ""; lastWasSpace = true
                    cellRepeat = min(16_384, max(1, Int(t.attribute(qualified: "table:number-columns-repeated") ?? "") ?? 1))
                }
            case "draw:page":
                flushParagraph()
                sectionCount += 1
                let name = t.attribute(qualified: "draw:name") ?? ""
                let label = kind == .presentation ? L10n.f("Slide %d", sectionCount) : L10n.f("Page %d", sectionCount)
                blocks.append(.divider(name.isEmpty || name.hasPrefix("page") ? label : "\(label) · \(name)"))
            case "draw:frame":
                frameClass = t.attribute(qualified: "presentation:class")
            case "draw:image":
                if let img = image(t) {
                    if paragraphDepth > 0 { splitParagraph() }
                    images += 1
                    blocks.append(.image(DocImage(img)))
                }
            default: break
            }
        }

        private mutating func image(_ t: MarkupTag) -> CGImage? {
            guard kind == .text, wantImages, images < OdfReader.maxImages, imageTries < 2 * OdfReader.maxImages, !deadline.expired,
                  let href = t.attribute(qualified: "xlink:href"), let path = PackageReader.resolve(href, relativeTo: "") else { return nil }
            imageTries += 1 // unreadable pictures cost time too
            guard let d = try? package.data(path, maxBytes: 16 * 1024 * 1024) else { return nil }
            return ImageDecode.image(d, maxPixel: 1400, maxSourcePixels: ImageDecode.inlineMaxSourcePixels)
        }

        private mutating func addOutline(_ item: InfoText.Item) { if outline.count < OdfReader.maxOutline { outline.append(item) } }

        mutating func end(_ q: String) {
            if skipDepth > 0 { skipDepth -= 1; return }
            if !inBody { styleEnd(q); return }
            if q.hasPrefix("draw:"), Self.boxElements.contains(q) { closeBox(); return }
            switch q {
            case "text:note-citation": literal("]")
            case "text:h", "text:p":
                if cellText != nil { return }
                flushParagraph()
            case "text:span": if !styleStack.isEmpty { styleStack.removeLast() }
            case "text:list": if !lists.isEmpty { lists.removeLast() }
            case "text:list-item", "text:list-header": flushParagraph(); inListItem = false
            case "draw:frame": frameClass = nil
            case "table:table-cell", "table:covered-table-cell":
                if tableDepth == 1, let c = cellText {
                    let value = c.trimmingCharacters(in: .whitespacesAndNewlines)
                    let room = max(0, OdfReader.maxSheetColumns - row.count)
                    let n = min(cellRepeat, room)
                    if n > 0 { row += [String](repeating: value, count: n) }
                    cellCharacters += value.utf8.count * n
                    rowColumns += cellRepeat
                    if !value.isEmpty, rowColumns > OdfReader.maxSheetColumns { columnsCapped = true }
                    cellText = nil
                }
            case "table:table-row":
                if tableDepth == 1 {
                    while let last = row.last, last.isEmpty { row.removeLast() }
                    if row.isEmpty {
                        pendingEmptyRows += rowRepeat
                    } else {
                        sheetColsSeen = max(sheetColsSeen, row.count)
                        for _ in 0..<min(rowRepeat, OdfReader.maxSheetRows + 1) {
                            if rows.count + pendingEmptyRows >= OdfReader.maxSheetRows { rowsCapped = true; break }
                            for _ in 0..<pendingEmptyRows { rows.append([]) }
                            pendingEmptyRows = 0
                            rows.append(row)
                        }
                        sheetRowsSeen += rowRepeat
                        if rowsCapped { skip.target = Self.tableEnd } // the rest of a long sheet is not read
                    }
                }
            case "table:table":
                if tableDepth == 1 { flushTable() }
                tableDepth = max(0, tableDepth - 1)
            default: break
            }
        }

        /// Text from the XML: white space collapses like in HTML (ODF 1.3 part 3, 6.1.2);
        /// real spaces, tabs and breaks arrive as elements (`literal`).
        mutating func text(_ whole: String) {
            guard skipDepth == 0, inBody, cellText != nil || paragraphDepth > 0 else { return }
            let s = whole.utf8.count > 4 * OdfReader.textBudget ? whole.prefix(2 * OdfReader.textBudget) : whole[...]
            var out = ""
            out.reserveCapacity(s.utf8.count)
            for ch in s {
                if ch == " " || ch == "\n" || ch == "\t" || ch == "\r" || ch == "\r\n" {
                    if !lastWasSpace { out.append(" "); lastWasSpace = true }
                } else {
                    out.append(ch); lastWasSpace = false
                }
            }
            if !out.isEmpty { append(out) }
        }

        mutating func literal(_ s: String) { append(s); lastWasSpace = false }

        private mutating func append(_ s: String) {
            guard skipDepth == 0, inBody else { return }
            if tableDepth > 0 && cellText != nil {
                let room = OdfReader.maxCellText - (cellText?.count ?? 0)
                if room > 0 { cellText? += s.prefix(room) }
                return
            }
            guard paragraphDepth > 0 else { return }
            textCount += s.count
            let f = currentFlags
            DocBlocks.append(DocRun(s, bold: f.bold, italic: f.italic, mono: f.mono, raised: f.raised), to: &runs)
        }

        var currentFlags: Flags { styleStack.last ?? Flags() }

        mutating func beginParagraph(_ t: MarkupTag) {
            paragraphDepth = 1
            runs = []
            lastWasSpace = true
            paragraphStyle = t.attribute(qualified: "text:style-name") ?? ""
            styleStack = [flags(paragraphStyle, over: Flags())]
        }

        mutating func flushParagraph() {
            if paragraphDepth > 0 { emitParagraph() }
            runs = []; heading = nil; headingAt = nil; paragraphDepth = 0; styleStack = []
        }

        // MARK: Content anchored inside a paragraph

        mutating func openBox() {
            if boxes.count < Self.maxBoxes { boxes.append(nil) } else { boxOverflow += 1 }
        }

        /// Ends the box; the paragraph it interrupted goes on with its own style and list position.
        mutating func closeBox() {
            if boxOverflow > 0 { boxOverflow -= 1; return }
            guard let entry = boxes.popLast(), let p = entry else { return }
            flushParagraph()
            runs = p.runs; styleStack = p.styleStack; heading = p.heading; headingAt = p.headingAt; paragraphStyle = p.style
            lists = p.lists; inListItem = p.inListItem; listMarkerUsed = p.listMarkerUsed
            paragraphDepth = 1
            lastWasSpace = runs.isEmpty
        }

        /// Before a nested block (paragraph, list, table). Inside a box it interrupts the paragraph
        /// the box is anchored in; anywhere else it ends the open paragraph.
        mutating func endOrInterruptParagraph() {
            guard paragraphDepth > 0, boxOverflow == 0, let i = boxes.indices.last, boxes[i] == nil else { flushParagraph(); return }
            splitParagraph()
            boxes[i] = OpenParagraph(runs: runs, styleStack: styleStack, heading: heading, headingAt: headingAt, style: paragraphStyle,
                                     lists: lists, inListItem: inListItem, listMarkerUsed: listMarkerUsed)
            runs = []; styleStack = []; heading = nil; headingAt = nil; paragraphDepth = 0
            lists = []; inListItem = false; listMarkerUsed = false
        }

        /// Emits the text before an image or box, so that blocks keep the document's order. A
        /// heading stays whole: it keeps its place and the anchored content follows it.
        mutating func splitParagraph() {
            guard runs.contains(where: { !$0.text.allSatisfy(\.isWhitespace) }) else { return }
            if heading != nil || isSlideTitle || chain(paragraphStyle).contains("Title") {
                if headingAt == nil { headingAt = blocks.count }
            } else {
                emitParagraph()
                runs = []
                lastWasSpace = true
            }
        }

        var isSlideTitle: Bool { kind == .presentation && frameClass == "title" }

        private mutating func addHeading(level: Int) {
            blocks.insert(.heading(level: level, runs), at: min(headingAt ?? blocks.count, blocks.count))
        }

        private mutating func emitParagraph() {
            let text = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let names = chain(paragraphStyle)
            if let h = heading {
                addHeading(level: h)
                if kind == .text { addOutline(InfoText.Item(text, depth: h - 1)) }
            } else if isSlideTitle {
                addHeading(level: 2)
                addOutline(InfoText.Item(text))
            } else if inListItem {
                let marker = listMarkerUsed ? " " : nextMarker()
                blocks.append(.paragraph(runs, .listItem(depth: max(0, min(DocBlocks.maxListDepth, lists.count - 1)), marker: marker)))
                listMarkerUsed = true
            } else if names.contains("Title") {
                addHeading(level: 1)
            } else if names.contains("Preformatted_20_Text") {
                // One paragraph per code line: keep them in one block.
                if case .paragraph(var lines, .preformatted)? = blocks.last {
                    blocks[blocks.count - 1] = .divider("") // releases the array, so it grows in place
                    DocBlocks.append(DocRun("\n", mono: true), to: &lines)
                    for r in runs { DocBlocks.append(r, to: &lines) }
                    blocks[blocks.count - 1] = .paragraph(lines, .preformatted)
                } else {
                    blocks.append(.paragraph(runs, .preformatted))
                }
            } else if names.contains("Quotations") {
                blocks.append(.paragraph(runs, .quote))
            } else {
                blocks.append(.paragraph(runs, .body))
            }
        }

        mutating func flushTable() {
            cellsShown += 1 + rows.reduce(0) { $0 + max(1, $1.count) } // empty rows and sheets cost layout time too
            if kind == .spreadsheet {
                guard !rows.isEmpty else { return }
                let cols = min(OdfReader.maxSheetColumns, rows.map(\.count).max() ?? 0)
                var grid: [[String]] = [[""] + (0..<cols).map { Self.columnName($0) }]
                for (i, r) in rows.enumerated() { grid.append(["\(i + 1)"] + r) }
                blocks.append(.table(grid, header: true))
            } else if !rows.isEmpty {
                blocks.append(.table(rows, header: false))
            }
            if rowsCapped { blocks.append(.notice(L10n.n(rows.count, "Preview shows the first %d rows."))) }
            // In text documents the renderer fits the table to the page and states its own cut.
            if columnsCapped && kind == .spreadsheet { blocks.append(.notice(L10n.n(OdfReader.maxSheetColumns, "Preview shows the first %d columns."))) }
            rows = []
        }

        static func columnName(_ i: Int) -> String {
            var n = i, s = ""
            repeat { s = String(UnicodeScalar(UInt8(65 + n % 26))) + s; n = n / 26 - 1 } while n >= 0
            return s
        }
    }
}
