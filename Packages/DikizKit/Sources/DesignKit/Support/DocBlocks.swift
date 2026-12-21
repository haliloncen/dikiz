import AppKit
import Foundation

/// A run of inline text with simple emphasis (no CSS, no fonts from the file).
public struct DocRun: Equatable {
    public var text: String
    public var bold = false
    public var italic = false
    public var mono = false
    public var link = false
    public var small = false
    /// 1 = superscript, -1 = subscript (drawn small and shifted, so x² does not read as x2).
    public var raised = 0
    public init(_ text: String, bold: Bool = false, italic: Bool = false, mono: Bool = false, link: Bool = false, small: Bool = false, raised: Int = 0) {
        self.raised = raised
        self.text = text; self.bold = bold; self.italic = italic; self.mono = mono; self.link = link; self.small = small
    }
    func hasSameStyle(as o: DocRun) -> Bool {
        bold == o.bold && italic == o.italic && mono == o.mono && link == o.link && small == o.small && raised == o.raised
    }
}

/// A decoded image inside a document (cover, figure). Compared by identity.
public final class DocImage: Equatable {
    public let image: CGImage
    public let alt: String
    public init(_ image: CGImage, alt: String = "") { self.image = image; self.alt = alt }
    public static func == (a: DocImage, b: DocImage) -> Bool { a === b }
}

public enum ParagraphKind: Equatable {
    case body, quote, preformatted, caption
    case listItem(depth: Int, marker: String)
}

/// Format-neutral document blocks shared by ODF, EPUB, IDML, XMind outlines.
public enum DocBlock: Equatable {
    case heading(level: Int, [DocRun])
    case paragraph([DocRun], ParagraphKind)
    case table([[String]], header: Bool)
    case image(DocImage)
    case imagePlaceholder(String)
    case divider(String)
    case notice(String)
}

public enum DocBlocks {
    /// Readers stop at this many blocks: empty pages, rules and one-letter paragraphs hardly count
    /// towards a text budget, but each one costs layout time.
    public static let maxBlocks = 20_000
    /// Deepest list level kept. Indentation is written per item, so it must not follow the input.
    public static let maxListDepth = 31

    static func indent(_ depth: Int) -> String { String(repeating: "  ", count: max(0, min(depth, maxListDepth))) }

    /// First number of a list, as written in the file. Clamped, so counting on from it cannot overflow.
    public static func listStart(_ s: String?) -> Int { max(-1_000_000, min(1_000_000, s.flatMap { Int($0) } ?? 1)) }

    /// The text of `blocks` with nothing added or shortened, each paragraph and cell on its own
    /// line: what the key-material check reads.
    public static func rawText(_ blocks: [DocBlock]) -> String {
        var out = ""
        for b in blocks {
            switch b {
            case .heading(_, let runs), .paragraph(let runs, _): for r in runs { out += r.text }
            case .table(let rows, _): for r in rows { for c in r where !c.isEmpty { out += c; out += "\n" } }
            case .image(let img): out += img.alt
            case .imagePlaceholder(let s), .divider(let s), .notice(let s): out += s
            }
            out += "\n"
        }
        return out
    }

    /// Plain-text rendering (golden tests, thumbnails).
    public static func plainText(_ blocks: [DocBlock]) -> String {
        var out: [String] = []
        for b in blocks {
            switch b {
            case .heading(let level, let runs):
                out.append(String(repeating: "#", count: max(1, min(6, level))) + " " + runs.map(\.text).joined())
            case .paragraph(let runs, let kind):
                let text = runs.map(\.text).joined()
                switch kind {
                case .body, .caption: out.append(text)
                case .quote: out.append("> " + text)
                case .preformatted: out.append("    " + text.replacingOccurrences(of: "\n", with: "\n    "))
                case .listItem(let depth, let marker): out.append(indent(depth) + marker + " " + text)
                }
            case .table(let rows, _):
                out.append(gridText(rows))
            case .image(let img):
                out.append("[image \(img.image.width)x\(img.image.height)\(img.alt.isEmpty ? "" : " " + img.alt)]")
            case .imagePlaceholder(let alt):
                out.append("[image unavailable\(alt.isEmpty ? "" : " " + alt)]")
            case .divider(let label):
                out.append("--- \(label) ---")
            case .notice(let text):
                out.append("! " + text)
            }
        }
        return out.joined(separator: "\n")
    }

    /// Adds text to `runs`, extending the last run when only the text differs.
    public static func append(_ run: DocRun, to runs: inout [DocRun]) {
        let i = runs.count - 1
        if i >= 0, runs[i].hasSameStyle(as: run) { runs[i].text += run.text } else { runs.append(run) } // in place: no copy
    }

    /// Character count of all text in `blocks`.
    public static func textLength(_ blocks: [DocBlock]) -> Int {
        blocks.reduce(0) { sum, b in
            switch b {
            case .heading(_, let r), .paragraph(let r, _): return sum + r.reduce(0) { $0 + $1.text.count }
            case .table(let rows, _): return sum + rows.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } }
            default: return sum
            }
        }
    }

    /// Monospaced grid with " │ " separators; cells are clipped to `maxColumnWidth` characters.
    public static func gridText(_ rows: [[String]], maxColumnWidth: Int = 24) -> String {
        grid(rows, maxColumnWidth: maxColumnWidth).text
    }

    /// The same grid made to fit lines of `maxLineWidth` characters: the widest columns are
    /// narrowed first (cut cells end in "…"), and when even narrow columns do not fit, the last
    /// ones are left out. `columns` is the number of columns shown; the caller states a cut.
    static func grid(_ rows: [[String]], maxColumnWidth: Int = 24, maxLineWidth: Int? = nil) -> (text: String, columns: Int) {
        var cols = rows.map(\.count).max() ?? 0
        guard cols > 0 else { return ("", 0) }
        func flat(_ s: String) -> String {
            guard s.utf8.contains(where: { $0 == 0x0A || $0 == 0x09 || $0 == 0x0D }) else { return s }
            return String(s.map { $0 == "\n" || $0 == "\t" || $0 == "\r" || $0 == "\r\n" ? " " : $0 })
        }
        let cells = rows.map { $0.map(flat) }
        var widths = [Int](repeating: 1, count: cols)
        for r in cells { for (i, c) in r.enumerated() where widths[i] < maxColumnWidth { widths[i] = max(widths[i], min(maxColumnWidth, c.count)) } }
        if let maxLineWidth {
            let narrow = 5, gap = 3
            func total(_ cap: Int) -> Int { widths[..<cols].reduce(0) { $0 + min($1, cap) } + gap * (cols - 1) }
            while cols > 1 && total(narrow) > maxLineWidth { cols -= 1 }
            var cap = maxColumnWidth
            while cap > narrow && total(cap) > maxLineWidth { cap -= 1 }
            widths = widths[..<cols].map { min($0, cap) }
        }
        var lines: [String] = []
        lines.reserveCapacity(cells.count)
        for r in cells {
            var line = ""
            for i in 0..<cols {
                if i > 0 { line += " │ " }
                let cell = i < r.count ? r[i] : ""
                let pad = widths[i] - cell.count
                if pad < 0 { line += cell.prefix(widths[i] - 1); line += "…" } else { line += cell; line += repeatElement(" ", count: pad).joined() }
            }
            while let c = line.last, c.isWhitespace { line.removeLast() }
            lines.append(line)
        }
        return (lines.joined(separator: "\n"), cols)
    }
}

/// Turns blocks into an attributed string with semantic colours (follows light/dark mode).
public enum DocRenderer {
    public struct Style {
        public var baseSize: CGFloat
        public var serif: Bool
        public var maxImageWidth: CGFloat
        /// Width tables are made to fit, for text that wraps. nil = tables keep their natural width
        /// (the view then has to scroll sideways, see `TextPanelView(wraps:)`).
        public var maxTableWidth: CGFloat?
        public init(baseSize: CGFloat = 14, serif: Bool = false, maxImageWidth: CGFloat = 560, maxTableWidth: CGFloat? = 560) {
            self.baseSize = baseSize; self.serif = serif; self.maxImageWidth = maxImageWidth; self.maxTableWidth = maxTableWidth
        }
    }

    /// Fonts by size and traits: building one costs more than laying out a short run with it.
    final class Fonts {
        private struct Key: Hashable { var size: CGFloat, serif: Bool, mono: Bool, bold: Bool, italic: Bool }
        private var known: [Key: NSFont] = [:]
        func font(size: CGFloat, serif: Bool, mono: Bool = false, bold: Bool = false, italic: Bool = false) -> NSFont {
            let key = Key(size: size, serif: serif, mono: mono, bold: bold, italic: italic)
            if let f = known[key] { return f }
            var font: NSFont = mono ? .monospacedSystemFont(ofSize: size * 0.92, weight: .regular) : baseFont(size: size, serif: serif)
            if bold { font = font.withTraits(.bold) }
            if italic { font = font.withTraits(.italic) }
            known[key] = font
            return font
        }
    }

    public static func attributed(_ blocks: [DocBlock], style: Style = Style()) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let fonts = Fonts()
        for b in blocks {
            switch b {
            case .heading(let level, let runs):
                let scale: CGFloat = level <= 1 ? 1.6 : level == 2 ? 1.35 : level == 3 ? 1.18 : 1.05
                let p = NSMutableParagraphStyle()
                p.paragraphSpacingBefore = style.baseSize * 0.8
                p.paragraphSpacing = style.baseSize * 0.4
                out.append(runsString(runs, size: style.baseSize * scale, serif: style.serif, forceBold: true, paragraph: p, color: .labelColor, fonts: fonts))
            case .paragraph(let runs, let kind):
                let p = NSMutableParagraphStyle()
                p.paragraphSpacing = style.baseSize * 0.55
                p.lineHeightMultiple = 1.12
                var color = NSColor.labelColor
                var size = style.baseSize
                var serif = style.serif
                var runs = runs
                switch kind {
                case .body: break
                case .caption: color = .secondaryLabelColor; size = style.baseSize * 0.86; p.alignment = .center
                case .quote:
                    p.headIndent = 22; p.firstLineHeadIndent = 22; color = .secondaryLabelColor
                case .preformatted:
                    runs = runs.map { var r = $0; r.mono = true; return r }; serif = false; size = style.baseSize * 0.86
                    p.lineHeightMultiple = 1.0
                case .listItem(let depth, let marker):
                    let indent = CGFloat(max(0, min(depth, 8))) * 18
                    p.firstLineHeadIndent = indent
                    p.headIndent = indent + 18
                    p.tabStops = [NSTextTab(textAlignment: .left, location: indent + 18)]
                    p.paragraphSpacing = style.baseSize * 0.25
                    runs.insert(DocRun(marker + "\t"), at: 0)
                }
                out.append(runsString(runs, size: size, serif: serif, forceBold: false, paragraph: p, color: color, fonts: fonts))
            case .table(let rows, let header):
                let p = NSMutableParagraphStyle()
                p.paragraphSpacing = style.baseSize * 0.7
                // In a narrow window lines that do not fit continue below; nothing is cut unseen.
                p.lineBreakMode = .byCharWrapping
                p.baseWritingDirection = .leftToRight // columns stay in order whatever the cells say
                p.alignment = .left
                let font = NSFont.monospacedSystemFont(ofSize: max(9, style.baseSize * 0.8), weight: .regular)
                let limit = style.maxTableWidth.map { Int($0 / ("0" as NSString).size(withAttributes: [.font: font]).width) }
                let (text, columns) = DocBlocks.grid(rows, maxLineWidth: limit)
                p.lineSpacing = 2
                let s = NSMutableAttributedString(string: lineBreaks(text) + "\n", attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: p])
                if header, let nl = text.firstIndex(of: "\n") {
                    let len = text.distance(from: text.startIndex, to: nl)
                    s.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: max(9, style.baseSize * 0.8), weight: .semibold),
                                     .foregroundColor: NSColor.secondaryLabelColor], range: NSRange(location: 0, length: (text.prefix(len) as Substring).utf16.count))
                }
                out.append(s)
                if columns < rows.map(\.count).max() ?? 0 { out.append(noticeString(L10n.n(columns, "Preview shows the first %d columns."), style)) }
            case .image(let img):
                out.append(imageString(img.image, maxWidth: style.maxImageWidth, maxHeight: style.maxImageWidth * 1.2, center: true))
            case .imagePlaceholder(let alt):
                let p = NSMutableParagraphStyle()
                p.alignment = .center
                p.paragraphSpacing = style.baseSize * 0.5
                let label = "▢ " + L10n.t("Image not available in preview") + (alt.isEmpty ? "" : " — \(alt)")
                out.append(NSAttributedString(string: label + "\n", attributes: [.font: NSFont.systemFont(ofSize: style.baseSize * 0.85), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: p]))
            case .divider(let label):
                let p = NSMutableParagraphStyle()
                p.paragraphSpacingBefore = style.baseSize * 1.2
                p.paragraphSpacing = style.baseSize * 0.4
                out.append(NSAttributedString(string: label + "\n", attributes: [.font: NSFont.systemFont(ofSize: style.baseSize * 0.9, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p]))
            case .notice(let text):
                out.append(noticeString(text, style))
            }
        }
        return out
    }

    private static func noticeString(_ text: String, _ style: Style) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = style.baseSize * 0.6
        p.paragraphSpacing = style.baseSize * 0.6
        return NSAttributedString(string: text + "\n", attributes: [.font: NSFont.systemFont(ofSize: style.baseSize * 0.85).withTraits(.italic), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p])
    }

    static func runsString(_ runs: [DocRun], size: CGFloat, serif: Bool, forceBold: Bool, paragraph: NSParagraphStyle, color: NSColor, fonts: Fonts = Fonts()) -> NSAttributedString {
        let s = NSMutableAttributedString()
        for r in runs where !r.text.isEmpty {
            let sz = r.raised != 0 ? size * 0.72 : r.small ? size * 0.8 : size
            let font = fonts.font(size: sz, serif: serif, mono: r.mono, bold: r.bold || forceBold, italic: r.italic)
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: r.link ? NSColor.linkColor : color, .paragraphStyle: paragraph]
            if r.link { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if r.raised != 0 { attrs[.baselineOffset] = size * (r.raised > 0 ? 0.33 : -0.14) }
            s.append(NSAttributedString(string: lineBreaks(r.text), attributes: attrs))
        }
        s.append(NSAttributedString(string: "\n", attributes: [.font: fonts.font(size: size, serif: serif), .paragraphStyle: paragraph]))
        return s
    }

    /// Line breaks inside one block become line separators, so paragraph spacing (code lines,
    /// table rows, <br/>) applies to the block and not to each line.
    static func lineBreaks(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: "\u{2028}") }

    static func baseFont(size: CGFloat, serif: Bool) -> NSFont {
        let sys = NSFont.systemFont(ofSize: size)
        if serif, let d = sys.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { return f }
        return sys
    }

    /// An image attachment paragraph scaled to fit (points = pixels / 2, like a Retina asset).
    public static func imageString(_ image: CGImage, maxWidth: CGFloat, maxHeight: CGFloat, center: Bool) -> NSAttributedString {
        var w = CGFloat(image.width) / 2, h = CGFloat(image.height) / 2
        if w < 48 && h < 48 { w *= 2; h *= 2 }
        let scale = min(1, maxWidth / max(w, 1), maxHeight / max(h, 1))
        w = max(1, floor(w * scale)); h = max(1, floor(h * scale))
        let attachment = NSTextAttachment()
        attachment.image = NSImage(cgImage: image, size: NSSize(width: w, height: h))
        attachment.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let p = NSMutableParagraphStyle()
        p.alignment = center ? .center : .left
        p.paragraphSpacing = 10
        let s = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
        s.append(NSAttributedString(string: "\n"))
        s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
        return s
    }
}

extension NSFont {
    func withTraits(_ trait: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let d = fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(trait))
        return NSFont(descriptor: d, size: pointSize) ?? self
    }
}
