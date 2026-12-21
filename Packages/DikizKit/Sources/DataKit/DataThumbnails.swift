import AppKit
import Core
import CoreText
import RenderKit
import SecretSniff
import TextCore

/// Thumbnail hook of the Data family (plan: CSV mini table, localisation language card, SQLite
/// table-list card, HAR/tfstate summary card; torrent and profiles keep the system icon). Property
/// lists: `propertyListText`, drawn as a code page by TextThumbnail.
/// Not wired yet: integration calls it from TextThumbnail (csv-tsv, localisation) and
/// MediaThumbnail (sqlite, har-tfstate) for `entry.family == "data"`.
/// Light theme only, no WebKit, CoreGraphics in points. nil = decline.
public enum DataThumbnails {
    public static let jsonMaxBytes: Int64 = 16 * 1024 * 1024

    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let url = input.url
        guard let kind = DataKind.detect(url: url, catalogEntryID: nil, contentType: input.contentType) else { return nil }
        let deadline = Date().addingTimeInterval(Limits.thumbnailBudget * 0.6)
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        let ext = url.pathExtension.uppercased()
        let badge = ext.isEmpty ? nil : ext
        switch kind {
        case .delimited:
            if SecretSniff.check(url: url).isSecret { return nil }
            guard let table = try? DelimitedParser.load(url, maxRows: 40, maxBytes: Limits.thumbnailTextBytes, deadline: deadline) else { return nil }
            return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
                ThumbnailCanvas.drawPage(in: ctx, size: size)
                ThumbDraw.miniTable(table, in: ctx, size: size)
                return true
            }
        case .localisation(let format):
            if SecretSniff.check(url: url).isSecret { return nil }
            guard let table = try? LocalisationParser.load(url, format: format, deadline: deadline) else { return nil }
            return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
                ThumbnailCanvas.drawPage(in: ctx, size: size)
                ThumbDraw.localisationCard(table, in: ctx, size: size)
                return true
            }
        case .sqlite:
            guard let reader = try? SQLiteReader(url: url),
                  let summary = try? SQLiteSummary.read(reader, countBudget: 0.4, perTable: 0.05) else { return nil }
            return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
                ThumbnailCanvas.drawPage(in: ctx, size: size)
                ThumbDraw.sqliteCard(summary, in: ctx, size: size)
                return true
            }
        case .har:
            let fileSize = FileReading.size(of: url) ?? 0
            var lines: [(String, String)] = []
            var big = ""
            if fileSize <= jsonMaxBytes, let h = try? HARReader.summary(url, deadline: deadline) {
                big = DataFormat.count(h.requests)
                lines = h.hosts.prefix(6).map { ($0.0, String($0.1)) }
                lines.append(((h.complete ? "" : "> ") + DataFormat.bytes(h.totalBytes), DataFormat.duration(milliseconds: h.span)))
            } else if fileSize > jsonMaxBytes {
                big = "~" + DataFormat.count(HARReader.approximateEntryCount(url, maxBytes: 32 * 1024 * 1024))
                lines = [(DataFormat.bytes(fileSize), "")]
            } else {
                return nil
            }
            return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
                ThumbnailCanvas.drawPage(in: ctx, size: size)
                ThumbDraw.summaryCard(kicker: "HAR", big: big, unit: L("requests"), lines: lines, in: ctx, size: size)
                return true
            }
        case .tfstate:
            guard (FileReading.size(of: url) ?? 0) <= jsonMaxBytes, let s = try? TFStateReader.load(url) else { return nil }
            var types: [String: Int] = [:]
            for r in s.resources { types[r.type, default: 0] += 1 }
            var lines = types.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(6).map { ($0.key, String($0.value)) }
            lines.append(("Terraform \(s.terraformVersion)", "#\(s.serial)"))
            return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
                ThumbnailCanvas.drawPage(in: ctx, size: size)
                ThumbDraw.summaryCard(kicker: "TERRAFORM", big: DataFormat.count(s.resources.count), unit: L("resources"), lines: lines, in: ctx, size: size)
                return true
            }
        case .plist, .torrent, .profile, .vpn:
            // Property lists are drawn as text by TextThumbnail (`propertyListText`, coloured by Highlight).
            return nil
        }
    }

    /// Longest line a property list thumbnail keeps (the page shows about 60 characters).
    static let plistLineChars = 160

    /// The text a property list's thumbnail shows: the XML source tab of the preview, so the file's own
    /// XML, or the XML conversion of a binary or OpenStep list, with the same mask (`TextMasking`:
    /// values under secret keys, tokens, URL passwords). Apple's text thumbnail showed a LaunchAgent's
    /// `API_TOKEN` and `DB_PASSWORD` (build 5, 2026-12-19); this is what Dikiz draws instead.
    /// Nil when the file is no property list, is a secret file, or has no source text (lists that only
    /// fit the tree's budget, such as shared-reference bombs, or XML over 2 MB): the thumbnail declines.
    public static func propertyListText(for input: ThumbnailInput) -> String? {
        let url = input.url
        guard DataKind.detect(url: url, contentType: input.contentType) == .plist else { return nil }
        if SecretSniff.check(url: url).isSecret { return nil }
        let deadline = Date().addingTimeInterval(Limits.thumbnailBudget * 0.6)
        guard let doc = try? PlistTreeBuilder.load(url, deadline: deadline), var xml = doc.xmlSource else { return nil }
        // What is drawn goes into Finder's thumbnail cache: a key the mask left in it declines, as for code.
        if SecretSniff.checkShown(text: xml, fileName: url.lastPathComponent).isSecret { return nil }
        let index = LineIndex(xml)
        if ContentSniff.looksMinified(longestLine: index.longestLine, lineCount: index.count, length: index.length) {
            xml = XMLPretty.format(xml)
        }
        let lines = xml.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
            .prefix(Limits.thumbnailTextLines).map { $0.prefix(plistLineChars) }
        return lines.joined(separator: "\n").replacingOccurrences(of: "\t", with: "    ")
    }
}

/// CoreGraphics/CoreText drawing for the Data thumbnails (points, origin bottom-left).
enum ThumbDraw {
    static let theme = Theme.thumbnail

    static func font(_ size: CGFloat, bold: Bool = false, mono: Bool = false) -> CTFont {
        if mono { return CTFontCreateWithName((bold ? "Menlo-Bold" : "Menlo-Regular") as CFString, size, nil) }
        return CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    }

    /// Draws one line of text; `x` is the left edge (or right edge when `alignRight`). Returns its width.
    @discardableResult
    static func text(_ s: String, x: CGFloat, baseline y: CGFloat, font: CTFont, color: CGColor, maxWidth: CGFloat,
                     alignRight: Bool = false, in ctx: CGContext) -> CGFloat {
        guard maxWidth > 2, !s.isEmpty else { return 0 }
        let attr = NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        var line = CTLineCreateWithAttributedString(attr as CFAttributedString)
        var width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if width > maxWidth {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]) as CFAttributedString)
            if let t = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, ellipsis) { line = t }
            width = min(maxWidth, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: alignRight ? x - width : x, y: y)
        CTLineDraw(line, ctx)
        return width
    }

    /// Spreadsheet-like grid: bold header band, alternating rows, numbers right-aligned.
    static func miniTable(_ t: DelimitedTable, in ctx: CGContext, size: CGSize) {
        let margin = size.width * 0.05
        let fontSize = max(3, size.width / 30)
        let rowH = fontSize * 1.7
        let usable = size.width - 2 * margin
        let pad = fontSize * 0.45
        // Column widths from content (characters), clipped to the page.
        let maxCols = max(1, min(t.columnCount, 8))
        var widths: [CGFloat] = (0..<maxCols).map { c in
            let sample = [t.header[c]] + t.rows.prefix(30).map { c < $0.count ? $0[c] : "" }
            let chars = min(18, max(3, sample.map(\.count).max() ?? 3))
            return CGFloat(chars) * fontSize * 0.55 + 2 * pad
        }
        var total = widths.reduce(0, +)
        while total > usable * 1.02 && widths.count > 1 && total - (widths.last ?? 0) >= usable * 0.75 {
            total -= widths.removeLast()
        }
        let scale = usable / max(total, 1)
        widths = widths.map { $0 * scale }
        let cols = widths.count
        var y = size.height - margin
        let regular = font(fontSize), bold = font(fontSize, bold: true)
        // Header band.
        ctx.setFillColor(theme.accent.withAlphaComponent(0.14).cgColor)
        ctx.fill(CGRect(x: margin, y: y - rowH, width: usable, height: rowH))
        var x = margin
        for c in 0..<cols {
            let right = t.columnKinds[c].isNumeric
            text(t.header[c], x: right ? x + widths[c] - pad : x + pad, baseline: y - rowH + fontSize * 0.5, font: bold,
                 color: theme.foreground.cgColor, maxWidth: widths[c] - 2 * pad, alignRight: right, in: ctx)
            x += widths[c]
        }
        y -= rowH
        var row = 0
        while y - rowH > margin && row < t.rows.count {
            if row % 2 == 1 {
                ctx.setFillColor(NSColor(calibratedWhite: 0.955, alpha: 1).cgColor)
                ctx.fill(CGRect(x: margin, y: y - rowH, width: usable, height: rowH))
            }
            x = margin
            for c in 0..<cols {
                let value = c < t.rows[row].count ? DataFormat.cell(SecretGuard.cell(t.rows[row][c]), max: 40) : ""
                let right = t.columnKinds[c].isNumeric
                text(value, x: right ? x + widths[c] - pad : x + pad, baseline: y - rowH + fontSize * 0.5, font: regular,
                     color: theme.foreground.cgColor, maxWidth: widths[c] - 2 * pad, alignRight: right, in: ctx)
                x += widths[c]
            }
            y -= rowH
            row += 1
        }
        // Grid lines.
        ctx.setStrokeColor(theme.border.cgColor)
        ctx.setLineWidth(max(0.5, size.width / 400))
        let top = size.height - margin
        x = margin
        for c in 0...cols {
            ctx.move(to: CGPoint(x: x, y: top))
            ctx.addLine(to: CGPoint(x: x, y: y))
            if c < cols { x += widths[c] }
        }
        var ly = top
        while ly >= y - 0.5 {
            ctx.move(to: CGPoint(x: margin, y: ly))
            ctx.addLine(to: CGPoint(x: margin + usable, y: ly))
            ly -= rowH
        }
        ctx.strokePath()
    }

    /// Kicker, big number, unit, then label/value lines.
    static func summaryCard(kicker: String, big: String, unit: String, lines: [(String, String)], in ctx: CGContext, size: CGSize) {
        let m = size.width * 0.09
        let w = size.width - 2 * m
        var y = size.height - m
        let kickerSize = size.width / 16
        ctx.setFillColor(theme.accent.cgColor)
        ctx.fill(CGRect(x: m, y: y - kickerSize * 0.25, width: w * 0.18, height: max(1, size.width / 90)))
        y -= kickerSize * 1.3
        text(kicker, x: m, baseline: y, font: font(kickerSize, bold: true), color: theme.accent.cgColor, maxWidth: w, in: ctx)
        let bigSize = size.width / 4.6
        y -= bigSize * 1.05
        let bw = text(big, x: m, baseline: y, font: font(bigSize, bold: true), color: theme.foreground.cgColor, maxWidth: w, in: ctx)
        text(unit, x: m + bw + bigSize * 0.15, baseline: y, font: font(bigSize * 0.32), color: theme.secondary.cgColor,
             maxWidth: max(0, w - bw - bigSize * 0.15), in: ctx)
        y -= bigSize * 0.45
        let lineSize = size.width / 17
        let regular = font(lineSize), mono = font(lineSize * 0.95, mono: true)
        for (label, value) in lines {
            y -= lineSize * 1.55
            if y < m { break }
            let vw = value.isEmpty ? 0 : text(value, x: m + w, baseline: y, font: mono, color: theme.secondary.cgColor, maxWidth: w * 0.4, alignRight: true, in: ctx)
            text(label, x: m, baseline: y, font: regular, color: theme.foreground.cgColor, maxWidth: w - vw - lineSize, in: ctx)
        }
    }

    static func sqliteCard(_ s: SQLiteSummary, in ctx: CGContext, size: CGSize) {
        let tables = s.tables.filter { !$0.object.isInternal }
        let lines = tables.prefix(8).map { t -> (String, String) in
            (t.object.name, t.rowCount.map { (t.rowCountEstimated ? "~" : "") + DataFormat.count($0) } ?? "\(t.columns.count) col")
        }
        summaryCard(kicker: "SQLITE", big: DataFormat.count(tables.count), unit: L("tables"), lines: lines, in: ctx, size: size)
    }

    /// Key count and one completion bar per language.
    static func localisationCard(_ t: LocTable, in ctx: CGContext, size: CGSize) {
        let m = size.width * 0.09
        let w = size.width - 2 * m
        var y = size.height - m
        let kickerSize = size.width / 16
        ctx.setFillColor(theme.accent.cgColor)
        ctx.fill(CGRect(x: m, y: y - kickerSize * 0.25, width: w * 0.18, height: max(1, size.width / 90)))
        y -= kickerSize * 1.3
        text(t.format.label.uppercased(), x: m, baseline: y, font: font(kickerSize, bold: true), color: theme.accent.cgColor, maxWidth: w, in: ctx)
        let bigSize = size.width / 4.6
        y -= bigSize * 1.05
        let bw = text(DataFormat.count(t.keyCount), x: m, baseline: y, font: font(bigSize, bold: true), color: theme.foreground.cgColor, maxWidth: w, in: ctx)
        text(L("keys"), x: m + bw + bigSize * 0.15, baseline: y, font: font(bigSize * 0.32), color: theme.secondary.cgColor, maxWidth: max(0, w - bw), in: ctx)
        y -= bigSize * 0.5
        let lineSize = size.width / 17
        let barH = lineSize * 0.55
        let labelW = w * 0.24, pctW = w * 0.24
        let langs = t.rows.isEmpty ? [] : t.languages.filter { $0 != "value" }
        let entries = langs.isEmpty ? [] : langs.prefix(9).map { ($0, t.completion($0)) }
        for (lang, fraction) in entries {
            y -= lineSize * 1.6
            if y < m { break }
            text(lang, x: m, baseline: y, font: font(lineSize, bold: true), color: theme.foreground.cgColor, maxWidth: labelW, in: ctx)
            let barX = m + labelW, barW = w - labelW - pctW
            let barRect = CGRect(x: barX, y: y - barH * 0.05, width: barW, height: barH)
            ctx.setFillColor(NSColor(calibratedWhite: 0.9, alpha: 1).cgColor)
            ctx.fill(barRect)
            let colour: NSColor = fraction >= 0.999 ? .systemGreen : (fraction >= 0.5 ? .systemOrange : .systemRed)
            ctx.setFillColor(colour.usingColorSpace(.sRGB)?.cgColor ?? colour.cgColor)
            ctx.fill(CGRect(x: barX, y: barRect.minY, width: barW * CGFloat(max(0, min(1, fraction))), height: barH))
            text(DataFormat.percent(fraction), x: m + w, baseline: y, font: font(lineSize * 0.95, mono: true), color: theme.secondary.cgColor, maxWidth: pctW, alignRight: true, in: ctx)
        }
        if entries.isEmpty {
            // Single-language file without a known language: show the first keys instead.
            for row in t.rows.prefix(8) {
                y -= lineSize * 1.5
                if y < m { break }
                text(SecretGuard.cell(row.key), x: m, baseline: y, font: font(lineSize * 0.9, mono: true), color: theme.secondary.cgColor, maxWidth: w, in: ctx)
            }
        }
    }
}
