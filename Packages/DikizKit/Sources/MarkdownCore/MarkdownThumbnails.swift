import AppKit
import Core
import CoreText
import Foundation
import ImageIO
import RenderKit
import SecretSniff
import TextCore

/// Hook the TextThumbnail appex calls for files of catalog family "markdown". Native drawing
/// only (CoreGraphics/CoreText, light theme, no WebKit or JavaScript). Returns nil to decline
/// (the appex then falls back to the plain text thumbnail).
public enum MarkdownThumbnails {
    static let log = DikizLog(appex: .textThumbnail)

    /// Returns nil to let the appex fall back to the plain text thumbnail; THROWS
    /// `DikizError.declined("secret")` when the content holds a secret, so that no fallback
    /// draws the raw file (base64 MIME parts, notebook JSON) instead.
    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let url = input.url
        if SecretSniff.check(url: url).isSecret { throw DikizError.declined("secret") }
        let kind = DocumentKind.detect(url: url)
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        let ext = url.pathExtension.uppercased()
        let badge = ext.isEmpty ? nil : ext
        guard let blocks = try blocks(for: url, kind: kind) else { return nil }
        let layout = ThumbLayout(size: size, blocks: blocks)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            layout.draw(in: ctx)
            return true
        }
    }

    /// Thumbnail content for a file, or nil to decline.
    public static func blocks(for url: URL, kind: DocumentKind) throws -> [ThumbBlock]? {
        let name = url.lastPathComponent
        switch kind {
        case .notebook:
            let total = FileReading.size(of: url) ?? 0
            guard total <= 32 * 1024 * 1024 else { return [.title([ThumbBlock.Run(url.deletingPathExtension().lastPathComponent, .bold)]), .meta("Jupyter")] }
            let data = try FileReading.prefix(of: url, maxBytes: Int(total))
            // The caller's check(url:) saw only the head: scan everything that is read.
            if DocumentSecrets.isSecret(data, fileName: name) { throw DikizError.declined("secret") }
            return notebookBlocks(data)
        case .mhtml:
            let total = FileReading.size(of: url) ?? 0
            guard total <= 32 * 1024 * 1024 else { return [.title([ThumbBlock.Run(url.lastPathComponent, .bold)]), .meta("MHTML")] }
            let data = try FileReading.prefix(of: url, maxBytes: Int(total))
            if DocumentSecrets.isSecret(data, fileName: name) { throw DikizError.declined("secret") }
            guard let archive = MHTMLArchive.parse(data) else { return nil }
            if DocumentSecrets.isSecret(archive, fileName: name) { throw DikizError.declined("secret") }
            return mhtmlBlocks(archive)
        case .feed:
            let data = try FileReading.prefix(of: url, maxBytes: 4 * 1024 * 1024)
            if DocumentSecrets.isSecret(data, fileName: name) { throw DikizError.declined("secret") }
            return feedBlocks(data)
        default:
            break
        }
        guard let decoded = try TextDecoding.read(url, maxBytes: Limits.thumbnailTextBytes) else { return nil }
        return textBlocks(decoded.text, kind: kind)
    }

    public static func textBlocks(_ text: String, kind: DocumentKind) -> [ThumbBlock]? {
        let text = DocumentSecrets.mask(text, fileName: "")
        switch kind {
        case .man:
            guard ManPage.isRoff(text) else { return nil }
            return manBlocks(ManPage.render(text))
        case .mermaidFile:
            if let type = MarkdownVariants.mermaidType(text) {
                return [.meta("Mermaid · \(type)"), .code(text: String(text.prefix(3000)), label: "mermaid")]
            }
            return ThumbBlocks.markdown(text, flavor: .multimarkdown)
        case .mdx: return ThumbBlocks.markdown(text, flavor: .mdx)
        case .rmarkdown: return ThumbBlocks.markdown(text, flavor: .rmarkdown)
        case .docc: return ThumbBlocks.markdown(text, flavor: .docc)
        default: return ThumbBlocks.markdown(text)
        }
    }

    // MARK: Per format

    public static func notebookBlocks(_ data: Data) -> [ThumbBlock]? {
        guard let nb = (try? Notebook.parse(data))?.masked() else { return nil }
        var blocks: [ThumbBlock] = []
        if let image = nb.firstImage, let cg = decodeImage(base64: image.base64) {
            if let t = nb.title { blocks.append(.title([ThumbBlock.Run(t, .bold)])) }
            blocks.append(.image(cg))
            return blocks
        }
        for cell in nb.cells.prefix(12) {
            switch cell.type {
            case .markdown: blocks += ThumbBlocks.markdown(cell.source).prefix(8)
            case .code: blocks.append(.code(text: String(cell.source.prefix(1500)), label: CodeColoring.label(fromInfo: nb.language)))
            case .raw: blocks.append(.paragraph([ThumbBlock.Run(String(cell.source.prefix(300)))]))
            }
            if blocks.count > 30 { break }
        }
        return blocks
    }

    public static func mhtmlBlocks(_ data: Data, fileName: String = "") -> [ThumbBlock]? {
        guard let archive = MHTMLArchive.parse(data) else { return nil }
        // base64 / quoted-printable parts: scan them decoded.
        if DocumentSecrets.isSecret(archive, fileName: fileName) { return nil }
        return mhtmlBlocks(archive)
    }

    static func mhtmlBlocks(_ archive: MHTMLArchive) -> [ThumbBlock]? {
        guard let root = archive.root else { return nil }
        let title = MHTMLArchive.extractTitle(root.text) ?? archive.subject ?? ""
        var blocks: [ThumbBlock] = []
        if !title.isEmpty { blocks.append(.title([ThumbBlock.Run(title, .bold)])) }
        if let loc = archive.snapshotLocation, let host = URL(string: loc)?.host { blocks.append(.meta(host)) }
        for para in archive.firstText(maxCharacters: 900).split(separator: "\n").prefix(10) where para != Substring(title) {
            blocks.append(.paragraph([ThumbBlock.Run(String(para))]))
        }
        return blocks
    }

    public static func feedBlocks(_ data: Data) -> [ThumbBlock]? {
        let feed = FeedDocument.parse(data)
        guard feed.kind != .unknown else { return nil }
        var blocks: [ThumbBlock] = [.title([ThumbBlock.Run(feed.title.isEmpty ? feed.kind.rawValue.uppercased() : feed.title, .bold)])]
        if feed.kind == .opml {
            blocks.append(.meta("OPML · " + MDStrings.format(.outlineItems, feed.outlineCount)))
            func walk(_ outlines: [FeedDocument.Outline], depth: Int) {
                for o in outlines where blocks.count < 24 {
                    blocks.append(.bullet(depth: depth, marker: "•", runs: [ThumbBlock.Run(o.text.isEmpty ? o.xmlURL : o.text)], task: nil))
                    if depth < 2 { walk(o.children, depth: depth + 1) }
                }
            }
            walk(feed.outlines, depth: 0)
        } else {
            blocks.append(.meta(feed.kind.rawValue.uppercased() + " · " + MDStrings.format(.feedItems, feed.items.count)))
            for item in feed.items.prefix(10) {
                blocks.append(.bullet(depth: 0, marker: "•", runs: [ThumbBlock.Run(item.title, .bold)], task: nil))
                if !item.date.isEmpty { blocks.append(.caption(item.date)) }
            }
        }
        return blocks
    }

    public static func manBlocks(_ man: ManPage) -> [ThumbBlock] {
        var blocks: [ThumbBlock] = []
        let head = man.title.isEmpty ? "man" : "\(man.title)(\(man.section))"
        blocks.append(.meta(head + (man.manual.isEmpty ? "" : " · \(man.manual)")))
        blocks.append(.heading(level: 6, runs: [ThumbBlock.Run("NAME")]))
        blocks.append(.paragraph([ThumbBlock.Run(man.nameLine ?? man.title, .bold)]))
        if !man.synopsis.isEmpty {
            blocks.append(.heading(level: 6, runs: [ThumbBlock.Run("SYNOPSIS")]))
            blocks.append(.code(text: man.synopsis.joined(separator: "\n"), label: ""))
        }
        return blocks
    }

    static func decodeImage(base64: String) -> CGImage? {
        guard base64.utf8.count < 24 * 1024 * 1024, let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1024,
                                        kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

// MARK: - Layout

/// Top-down CoreText layout of thumbnail blocks on a light page. Thread-safe (no AppKit views).
struct ThumbLayout {
    let size: CGSize
    let blocks: [ThumbBlock]
    let theme = Theme.thumbnail

    var base: CGFloat { max(3, size.width / 30) }
    var margin: CGFloat { size.width * 0.075 }

    static let accent = CGColor(srgbRed: 0.04, green: 0.41, blue: 0.85, alpha: 1)
    static let chipBG = CGColor(srgbRed: 0.87, green: 0.95, blue: 1.0, alpha: 1)
    static let codeBG = CGColor(srgbRed: 0.965, green: 0.973, blue: 0.98, alpha: 1)
    static let quoteBar = CGColor(srgbRed: 0.82, green: 0.85, blue: 0.88, alpha: 1)
    static let muted = CGColor(srgbRed: 0.35, green: 0.39, blue: 0.43, alpha: 1)
    static let calloutColors: [String: CGColor] = [
        "warning": CGColor(srgbRed: 0.6, green: 0.4, blue: 0.0, alpha: 1), "caution": CGColor(srgbRed: 0.82, green: 0.14, blue: 0.18, alpha: 1),
        "danger": CGColor(srgbRed: 0.82, green: 0.14, blue: 0.18, alpha: 1), "tip": CGColor(srgbRed: 0.1, green: 0.5, blue: 0.22, alpha: 1),
        "important": CGColor(srgbRed: 0.51, green: 0.31, blue: 0.87, alpha: 1), "success": CGColor(srgbRed: 0.1, green: 0.5, blue: 0.22, alpha: 1),
    ]

    func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false, mono: Bool = false) -> CTFont {
        if mono {
            let f = CTFontCreateWithName("Menlo-Regular" as CFString, size, nil)
            return bold ? (CTFontCreateCopyWithSymbolicTraits(f, size, nil, .traitBold, .traitBold) ?? f) : f
        }
        let f = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        var traits: CTFontSymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if traits.isEmpty { return f }
        return CTFontCreateCopyWithSymbolicTraits(f, size, nil, traits, traits) ?? f
    }

    func attributed(_ runs: [ThumbBlock.Run], size fs: CGFloat, color: CGColor? = nil, boldAll: Bool = false) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let fg = color ?? theme.foreground.cgColor
        for run in runs {
            var attrs: [NSAttributedString.Key: Any] = [:]
            var f: CTFont
            var c = fg
            switch run.style {
            case .plain: f = font(fs, bold: boldAll)
            case .bold: f = font(fs, bold: true)
            case .italic: f = font(fs, bold: boldAll, italic: true)
            case .boldItalic: f = font(fs, bold: true, italic: true)
            case .code, .math: f = font(fs * 0.9, mono: true); c = run.style == .math ? ThumbLayout.muted : fg
            case .link: f = font(fs, bold: boldAll); c = ThumbLayout.accent
            case .chip:
                f = font(fs * 0.95, bold: boldAll); c = ThumbLayout.accent
                attrs[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = 0
            case .strike:
                f = font(fs, bold: boldAll); c = ThumbLayout.muted
            }
            attrs[NSAttributedString.Key(kCTFontAttributeName as String)] = f
            attrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = c
            var text = run.text
            if run.style == .chip { text = "\u{2009}\(text)\u{2009}" }
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        return out
    }

    /// Draws `text` wrapped in `width` with its top at `top`; returns the height used (clipped at the bottom margin).
    @discardableResult
    func drawText(_ text: NSAttributedString, in ctx: CGContext, x: CGFloat, top: CGFloat, width: CGFloat, maxLines: Int = 0,
                  measureOnly: Bool = false) -> CGFloat {
        guard text.length > 0, top > margin, width > 4 else { return 0 }
        let setter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let available = top - margin
        var fit = CFRange()
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil,
                                                                     CGSize(width: width, height: .greatestFiniteMagnitude), &fit)
        var height = min(ceil(suggested.height) + 1, available)
        if maxLines > 0 {
            let lineHeight = (CTFontGetAscent(font(base)) + CTFontGetDescent(font(base))) * 1.25
            height = min(height, lineHeight * CGFloat(maxLines) + 2)
        }
        let rect = CGRect(x: x, y: top - height, width: width, height: height)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
        if !measureOnly {
            ctx.saveGState()
            ctx.textMatrix = .identity
            CTFrameDraw(frame, ctx)
            ctx.restoreGState()
        }
        // Height actually used by the drawn lines.
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return 0 }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(lines[lines.count - 1], nil, &descent, nil)
        return rect.maxY - (rect.minY + origins[lines.count - 1].y - descent)
    }

    func draw(in ctx: CGContext) {
        ThumbnailCanvas.drawPage(in: ctx, size: size, theme: theme)
        let width = size.width - 2 * margin
        var y = size.height - margin * 0.9
        let gap = base * 0.55
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: margin * 0.5, width: size.width, height: size.height - margin * 0.5))
        defer { ctx.restoreGState() }
        if blocks.isEmpty {
            ThumbnailCanvas.drawCentredLabel("MD", in: ctx, size: size, theme: theme)
            return
        }
        for block in blocks {
            if y <= margin { break }
            switch block {
            case .title(let runs):
                y -= drawText(attributed(runs, size: base * 1.75, boldAll: true), in: ctx, x: margin, top: y, width: width, maxLines: 3) + gap
            case .meta(let text):
                let a = attributed([ThumbBlock.Run(text)], size: base * 0.78, color: ThumbLayout.muted)
                y -= drawText(a, in: ctx, x: margin, top: y, width: width, maxLines: 2) + gap * 0.6
                ctx.setFillColor(theme.border.cgColor)
                ctx.fill(CGRect(x: margin, y: y, width: width, height: max(0.5, base * 0.07)))
                y -= gap
            case .heading(let level, let runs):
                let scale: CGFloat = [1.6, 1.35, 1.15, 1.0, 0.9, 0.8][max(0, min(5, level - 1))]
                let color = level >= 6 ? ThumbLayout.muted : nil
                y -= gap * 0.4
                y -= drawText(attributed(runs, size: base * scale, color: color, boldAll: true), in: ctx, x: margin, top: y, width: width, maxLines: 2)
                if level <= 2 {
                    y -= base * 0.2
                    ctx.setFillColor(theme.border.cgColor)
                    ctx.fill(CGRect(x: margin, y: y, width: width, height: max(0.5, base * 0.06)))
                }
                y -= gap
            case .paragraph(let runs):
                y -= drawText(attributed(runs, size: base), in: ctx, x: margin, top: y, width: width) + gap
            case .caption(let text):
                y -= drawText(attributed([ThumbBlock.Run(text)], size: base * 0.75, color: ThumbLayout.muted), in: ctx, x: margin + base * 1.4, top: y, width: width - base * 1.4, maxLines: 1) + gap * 0.5
            case .bullet(let depth, let marker, let runs, let task):
                let indent = margin + CGFloat(depth) * base * 1.3
                let textX = indent + base * 1.3
                if let task {
                    let box = CGRect(x: indent + base * 0.1, y: y - base * 0.95, width: base * 0.8, height: base * 0.8)
                    if task {
                        ctx.setFillColor(ThumbLayout.accent)
                        ctx.fill(box)
                    } else {
                        ctx.setStrokeColor(ThumbLayout.muted)
                        ctx.setLineWidth(max(0.4, base * 0.08))
                        ctx.stroke(box)
                    }
                } else {
                    drawText(attributed([ThumbBlock.Run(marker)], size: base, color: ThumbLayout.muted), in: ctx, x: indent, top: y, width: base * 1.3, maxLines: 1)
                }
                let color: CGColor? = task == true ? ThumbLayout.muted : nil
                y -= drawText(attributed(runs, size: base, color: color), in: ctx, x: textX, top: y, width: max(4, size.width - margin - textX), maxLines: 3) + gap * 0.45
            case .code(let text, let label):
                let fs = base * 0.82
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(16).joined(separator: "\n")
                let body = codeAttributed(lines, label: label, size: fs)
                let pad = base * 0.5
                let top = y
                // Measure, draw background, then text.
                let setter = CTFramesetterCreateWithAttributedString(body as CFAttributedString)
                let h = min(CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: width - 2 * pad, height: .greatestFiniteMagnitude), nil).height + 2 * pad,
                            max(0, top - margin))
                ctx.setFillColor(ThumbLayout.codeBG)
                ctx.addPath(CGPath(roundedRect: CGRect(x: margin, y: top - h, width: width, height: h), cornerWidth: base * 0.35, cornerHeight: base * 0.35, transform: nil))
                ctx.fillPath()
                drawText(body, in: ctx, x: margin + pad, top: top - pad, width: width - 2 * pad)
                y -= h + gap
            case .quote(let runs, let callout):
                let barColor = callout.map { ThumbLayout.calloutColors[$0] ?? ThumbLayout.accent } ?? ThumbLayout.quoteBar
                let top = y
                let textColor: CGColor? = callout == nil ? ThumbLayout.muted : nil
                let text = attributed(runs, size: base, color: textColor)
                let x = margin + base * 0.9, w = width - base * 1.2, textTop = top - base * 0.2
                let used = drawText(text, in: ctx, x: x, top: textTop, width: w, maxLines: 4, measureOnly: true) + base * 0.4
                if callout != nil {
                    ctx.setFillColor(barColor.copy(alpha: 0.08) ?? barColor)
                    ctx.fill(CGRect(x: margin, y: top - used, width: width, height: used))
                }
                drawText(text, in: ctx, x: x, top: textTop, width: w, maxLines: 4)
                ctx.setFillColor(barColor)
                ctx.fill(CGRect(x: margin, y: top - used, width: max(0.8, base * 0.25), height: used))
                y -= used + gap
            case .table(let rows, let header):
                y -= drawTable(rows, header: header, in: ctx, top: y, width: width) + gap
            case .rule:
                ctx.setFillColor(theme.border.cgColor)
                ctx.fill(CGRect(x: margin, y: y - base * 0.4, width: width, height: max(0.5, base * 0.12)))
                y -= base * 0.8 + gap
            case .image(let image):
                let maxH = max(0, y - margin)
                let w = CGFloat(image.width), h = CGFloat(image.height)
                guard w > 0, h > 0, maxH > 4 else { break }
                let scale = min(width / w, maxH / h)
                let dw = w * scale, dh = h * scale
                let rect = CGRect(x: margin + (width - dw) / 2, y: y - dh, width: dw, height: dh)
                ctx.interpolationQuality = .high
                ctx.draw(image, in: rect)
                y -= dh + gap
            }
        }
    }

    func codeAttributed(_ code: String, label: String, size fs: CGFloat) -> NSAttributedString {
        let mono = font(fs, mono: true)
        if !label.isEmpty, let coloured = CodeColoring.attributed(code: code, label: label, fontSize: fs) {
            // Convert AppKit attributes to CoreText ones (thread-safe drawing).
            let out = NSMutableAttributedString(string: coloured.string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): mono,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): theme.foreground.cgColor,
            ])
            coloured.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: coloured.length)) { value, range, _ in
                if let c = value as? NSColor, let cg = c.usingColorSpace(.sRGB)?.cgColor {
                    out.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: cg, range: range)
                }
            }
            return out
        }
        return NSAttributedString(string: code, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): mono,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): theme.foreground.cgColor,
        ])
    }

    func drawTable(_ rows: [[String]], header: Bool, in ctx: CGContext, top: CGFloat, width: CGFloat) -> CGFloat {
        let columns = min(6, rows.map(\.count).max() ?? 0)
        guard columns > 0 else { return 0 }
        let fs = base * 0.8
        let rowH = fs * 1.7
        let colW = width / CGFloat(columns)
        var y = top
        ctx.setLineWidth(max(0.4, base * 0.06))
        for (i, row) in rows.enumerated() {
            if y - rowH < margin { break }
            if header && i == 0 {
                ctx.setFillColor(ThumbLayout.codeBG)
                ctx.fill(CGRect(x: margin, y: y - rowH, width: width, height: rowH))
            }
            for c in 0..<columns {
                let cell = c < row.count ? row[c] : ""
                let a = attributed([ThumbBlock.Run(cell, header && i == 0 ? .bold : .plain)], size: fs)
                let line = CTLineCreateWithAttributedString(a)
                let truncated = CTLineCreateTruncatedLine(line, Double(colW - fs * 0.8), .end,
                                                          CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(fs)]))) ?? line
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: margin + CGFloat(c) * colW + fs * 0.4, y: y - rowH + fs * 0.55)
                CTLineDraw(truncated, ctx)
            }
            ctx.setStrokeColor(theme.border.cgColor)
            ctx.stroke(CGRect(x: margin, y: y - rowH, width: width, height: rowH))
            y -= rowH
        }
        for c in 1..<max(1, columns) {
            ctx.move(to: CGPoint(x: margin + CGFloat(c) * colW, y: top))
            ctx.addLine(to: CGPoint(x: margin + CGFloat(c) * colW, y: y))
        }
        ctx.strokePath()
        return top - y
    }
}
