import AppKit
import CoreText
import RenderKit
import TextCore

/// A thumbnail that sums a file up instead of showing its first lines: a heading on a tinted
/// band, then a list. Used for Godot scenes, diffs, source maps and LaTeX/BibTeX.
struct ThumbnailCard {
    struct Part { var text: String; var colour: NSColor }
    struct Row { var text: String; var detail: String?; var indent = 0 }

    var heading: [Part]
    var subtitle: String
    var rows: [Row]
    /// Share of added lines (diffs): a green and red bar under the band.
    var addedShare: Double?
    /// Paths are shortened in the middle, titles at the end.
    var rowsArePaths = false

    static let ink = Theme.thumbnail.foreground
    static let faint = Theme.thumbnail.secondary
    static let green = NSColor(srgbRed: 0.10, green: 0.50, blue: 0.22, alpha: 1)
    static let red = NSColor(srgbRed: 0.81, green: 0.13, blue: 0.18, alpha: 1)
    static let maxRows = 40

    // MARK: Content

    /// nil when the file has no card (other types, or nothing to sum up): draw its lines.
    static func make(for url: URL) throws -> ThumbnailCard? {
        let ext = url.pathExtension.lowercased()
        let kinds: Set<String> = ["tscn", "escn", "diff", "patch", "map", "tex", "ltx", "bib"]
        guard kinds.contains(ext), let d = try CodeThumbnails.read(url, maxBytes: CodeThumbnails.summaryBytes) else { return nil }
        switch ext {
        case "tscn", "escn": return scene(d.text, partial: d.truncated)
        case "diff", "patch": return diff(d.text, partial: d.truncated)
        case "map": return sourceMap(d.text)
        case "bib": return bibliography(d.text, partial: d.truncated)
        default: return latex(d.text, partial: d.truncated)
        }
    }

    static func scene(_ text: String, partial: Bool) -> ThumbnailCard? {
        guard let s = GodotScene.parse(text), let root = s.root else { return nil }
        let kind = root.type ?? (root.instance != nil ? "instance" : nil)
        return ThumbnailCard(heading: [Part(text: root.name, colour: ink)],
                             subtitle: [kind, L10n.nodes(s.nodes.count, partial: partial)].compactMap { $0 }.joined(separator: " · "),
                             rows: s.nodes.dropFirst().prefix(maxRows).map { Row(text: $0.name, detail: $0.type, indent: max(0, $0.depth - 1)) })
    }

    static func diff(_ text: String, partial: Bool) -> ThumbnailCard? {
        let s = DiffStats.parse(text)
        guard s.files > 0 else { return nil }
        let more = partial ? "+" : ""
        return ThumbnailCard(heading: [Part(text: "+\(L10n.fmt(s.additions))\(more)", colour: green), Part(text: "−\(L10n.fmt(s.deletions))\(more)", colour: red)],
                             subtitle: L10n.files(s.files, partial: partial),
                             rows: s.fileNames.prefix(maxRows).map { Row(text: $0) },
                             addedShare: s.additions + s.deletions > 0 ? Double(s.additions) / Double(s.additions + s.deletions) : nil, rowsArePaths: true)
    }

    static func sourceMap(_ text: String) -> ThumbnailCard? {
        guard let s = SourceMapSummary.parse(text), !s.sources.isEmpty else { return nil }
        return ThumbnailCard(heading: [Part(text: L10n.sources(s.sources.count, partial: s.sourcesCut), colour: ink)],
                             subtitle: [s.file, s.version.map { "v\($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                             rows: s.sources.prefix(maxRows).map { Row(text: $0) }, rowsArePaths: true)
    }

    static func latex(_ text: String, partial: Bool) -> ThumbnailCard? {
        let o = LaTeXOutline.parse(text)
        guard let title = o.title ?? o.headings.first?.title, !title.isEmpty else { return nil }
        let top = o.headings.map(\.level).min() ?? 0
        let count = o.headings.filter { $0.level == top }.count
        return ThumbnailCard(heading: [Part(text: title, colour: ink)],
                             subtitle: [o.author ?? o.documentClass, count > 0 ? L10n.sections(count, partial: partial) : nil]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                             rows: o.headings.prefix(maxRows).map { Row(text: $0.title, indent: $0.level - top) })
    }

    static func bibliography(_ text: String, partial: Bool) -> ThumbnailCard? {
        let entries = BibTeXEntry.parse(text, limit: 2_000)
        guard !entries.isEmpty else { return nil }
        return ThumbnailCard(heading: [Part(text: L10n.entries(entries.count, partial: partial || entries.count == 2_000), colour: ink)], subtitle: "BibTeX",
                             rows: entries.prefix(maxRows).map { Row(text: $0.fields["title"] ?? $0.key, detail: $0.fields["year"]) })
    }

    // MARK: Drawing

    func draw(in ctx: CGContext, size: CGSize) {
        let w = size.width, margin = w * 0.08, width = w - 2 * margin
        ThumbnailCanvas.drawPage(in: ctx, size: size)
        ctx.textMatrix = .identity
        let band = w * 0.36
        ctx.setFillColor(NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 1, y: size.height - band, width: w - 2, height: band - 1))

        // The heading shrinks to fit, down to two thirds; then it is cut.
        let text = NSMutableAttributedString()
        for (i, part) in heading.enumerated() {
            text.append(Self.string((i > 0 ? "  " : "") + part.text, size: w * 0.115, bold: true, colour: part.colour))
        }
        let natural = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)
        if natural > width {
            let smaller = w * 0.115 * max(0.66, width / natural)
            text.addAttribute(NSAttributedString.Key(kCTFontAttributeName as String), value: Self.font(smaller, bold: true), range: NSRange(location: 0, length: text.length))
        }
        Self.draw(text, at: CGPoint(x: margin, y: size.height - w * 0.185), width: width, in: ctx)
        Self.draw(Self.string(subtitle, size: w * 0.062, bold: false, colour: Self.faint), at: CGPoint(x: margin, y: size.height - w * 0.285), width: width, in: ctx)

        var y = size.height - band
        if let share = addedShare {
            let height = w * 0.022
            ctx.setFillColor(Self.green.cgColor)
            ctx.fill(CGRect(x: 1, y: y - height, width: (w - 2) * share, height: height))
            ctx.setFillColor(Self.red.cgColor)
            ctx.fill(CGRect(x: 1 + (w - 2) * share, y: y - height, width: (w - 2) * (1 - share), height: height))
            y -= height
        }
        let rowSize = w * 0.056, lineHeight = rowSize * 1.45
        y -= rowSize * 1.9
        for row in rows {
            if y < margin * 0.6 { break }
            let x = margin + CGFloat(min(row.indent, 6)) * rowSize * 1.1
            let line = NSMutableAttributedString(attributedString: Self.string(row.text, size: rowSize, bold: false, colour: Self.ink))
            if let detail = row.detail { line.append(Self.string("  \(detail)", size: rowSize * 0.86, bold: false, colour: Self.faint)) }
            Self.draw(line, at: CGPoint(x: x, y: y), width: w - margin - x, truncation: rowsArePaths ? .middle : .end, in: ctx)
            y -= lineHeight
        }
    }

    /// A small filled label in the top right corner (the system's extension badge is at the bottom).
    static func drawLabel(_ text: String, in ctx: CGContext, size: CGSize) {
        let w = size.width, fontSize = w * 0.07
        let line = truncated(string(text, size: fontSize, bold: true, colour: .white), width: w * 0.72, .end)
        ctx.textMatrix = .identity
        let textWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        let height = fontSize * 1.6, inset = w * 0.04
        let box = CGRect(x: w - inset - textWidth - fontSize, y: size.height - inset - height, width: textWidth + fontSize, height: height)
        // A white rim keeps the label apart from the code under it.
        ctx.setFillColor(Theme.thumbnail.background.cgColor)
        ctx.addPath(CGPath(roundedRect: box.insetBy(dx: -w * 0.015, dy: -w * 0.015), cornerWidth: height * 0.3, cornerHeight: height * 0.3, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(NSColor(srgbRed: 0.30, green: 0.35, blue: 0.42, alpha: 1).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: height * 0.25, cornerHeight: height * 0.25, transform: nil))
        ctx.fillPath()
        ctx.textPosition = CGPoint(x: box.minX + fontSize / 2, y: box.minY + fontSize * 0.46)
        CTLineDraw(line, ctx)
    }

    private static func font(_ size: CGFloat, bold: Bool) -> NSFont { .systemFont(ofSize: max(1, size), weight: bold ? .bold : .regular) }

    private static func string(_ s: String, size: CGFloat, bold: Bool, colour: NSColor) -> NSAttributedString {
        // One line, and no longer than a row can ever show.
        let flat = String(s.prefix(400)).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        return NSAttributedString(string: flat, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size, bold: bold),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour.cgColor,
        ])
    }

    private static func truncated(_ s: NSAttributedString, width: CGFloat, _ type: CTLineTruncationType) -> CTLine {
        let line = CTLineCreateWithAttributedString(s)
        guard s.length > 0, CTLineGetTypographicBounds(line, nil, nil, nil) > width else { return line }
        let dots = NSAttributedString(string: "…", attributes: s.attributes(at: 0, effectiveRange: nil))
        return CTLineCreateTruncatedLine(line, width, type, CTLineCreateWithAttributedString(dots)) ?? line
    }

    private static func draw(_ s: NSAttributedString, at point: CGPoint, width: CGFloat, truncation: CTLineTruncationType = .end, in ctx: CGContext) {
        guard s.length > 0, width > 0 else { return }
        ctx.textPosition = point
        CTLineDraw(truncated(s, width: width, truncation), ctx)
    }
}
