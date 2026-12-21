import AppKit
import Core
import CoreText
import RenderKit

enum FontRender {
    static let maxBytes: Int64 = 64 * 1024 * 1024

    struct Loaded {
        let container: WebFont?
        let fonts: [CTFont]
    }

    /// CoreText loads WOFF and WOFF2 from memory (verified on macOS 27.3). Nothing is registered.
    static func load(_ url: URL, size: CGFloat = 48) throws -> Loaded {
        let data = try FileReading.mapped(url, maxBytes: maxBytes)
        let container = try? WebFont.parse(data)
        guard let descs = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor], !descs.isEmpty else {
            if container != nil { throw MediaParseError.invalid(L10n.t("CoreText could not load this font")) }
            throw MediaParseError.badMagic("WOFF")
        }
        return Loaded(container: container, fonts: descs.prefix(16).map { CTFontCreateWithFontDescriptor($0, size, nil) })
    }

    /// Text in `font`; characters the font has no glyph for (drawn by CoreText with a fallback font)
    /// are dimmed so the specimen does not pretend the font covers them.
    static func attributed(_ text: String, font: CTFont, color: CGColor, missing: CGColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for ch in text {
            let units = Array(String(ch).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            let covered = ch == " " || CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
            out.append(NSAttributedString(string: String(ch), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): covered ? color : missing,
            ]))
        }
        return out
    }

    static func name(_ font: CTFont, _ key: CFString) -> String? {
        CTFontCopyName(font, key) as String?
    }

    static func samples() -> [String] {
        [
            "The quick brown fox jumps over the lazy dog",
            // l10n-scan: off (font specimen pangrams (content, not UI))
            "Pijamalı hasta yağız şoföre çabucak güvendi",
            // l10n-scan: on
            "ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz",
            "0123456789 !?&@#%*()[]{}.,;:–—'\"«»",
        ]
    }

    @MainActor
    static func makeView(url: URL, kind: MediaKind) throws -> NSView {
        let loaded = try load(url)
        guard let font = loaded.fonts.first else { throw MediaParseError.invalid("font") }
        let page = MediaPage()
        let family = name(font, kCTFontFamilyNameKey) ?? url.deletingPathExtension().lastPathComponent
        let style = name(font, kCTFontStyleNameKey) ?? ""
        page.header(name(font, kCTFontFullNameKey) ?? family, subtitle: [kind.displayName, loaded.container?.flavor].compactMap { $0 }.joined(separator: " · "))

        let specimen = FontSpecimenView(font: font)
        page.add(specimen, height: specimen.preferredHeight)

        var rows: [(String, String)] = [
            (L10n.t("Family"), family),
            (L10n.t("Style"), style),
            (L10n.t("Glyphs"), "\(CTFontGetGlyphCount(font))"),
            (L10n.t("Units per em"), "\(CTFontGetUnitsPerEm(font))"),
        ]
        if let v = name(font, kCTFontVersionNameKey) { rows.append((L10n.t("Version"), v)) }
        if let d = name(font, kCTFontDesignerNameKey) { rows.append((L10n.t("Designer"), d)) }
        if let m = name(font, kCTFontManufacturerNameKey) { rows.append((L10n.t("Foundry"), m)) }
        if let axes = CTFontCopyVariationAxes(font) as? [[CFString: Any]], !axes.isEmpty {
            let list = axes.map { a -> String in
                let n = a[kCTFontVariationAxisNameKey] as? String ?? "?"
                let lo = a[kCTFontVariationAxisMinimumValueKey] as? Double ?? 0, hi = a[kCTFontVariationAxisMaximumValueKey] as? Double ?? 0
                return String(format: "%@ %g–%g", n, lo, hi)
            }
            rows.append((L10n.t("Variable axes"), list.joined(separator: ", ")))
        }
        let charset = CTFontCopyCharacterSet(font) as CharacterSet
        let scripts = coverage(charset)
        if !scripts.isEmpty { rows.append((L10n.t("Coverage"), scripts.joined(separator: ", "))) }
        if loaded.fonts.count > 1 { rows.append((L10n.t("Fonts in file"), "\(loaded.fonts.count)")) }
        if let c = loaded.container {
            rows.append((L10n.t("Container"), "\(c.format) \(c.version) · \(c.tables.count) " + L10n.t("tables")))
            if let size = FileReading.size(of: url), c.totalSfntSize > 0 {
                rows.append((L10n.t("Compression"), "\(Fmt.bytes(size)) / \(Fmt.bytes(Int64(c.totalSfntSize))) sfnt"))
            }
        }
        if let lic = name(font, kCTFontLicenseNameKey) { rows.append((L10n.t("Licence"), String(lic.prefix(300)))) }
        if let cr = name(font, kCTFontCopyrightNameKey) { rows.append(("©", String(cr.prefix(200)))) }
        page.rows(rows)

        page.section(L10n.t("Glyphs [section]"))
        let grid = GlyphGridView(font: font, limit: 320)
        let gridHeight = page.add(grid, height: grid.preferredHeight(width: 760))
        page.onWidthChange { [weak grid, weak gridHeight] width in
            guard let grid, let gridHeight else { return }
            gridHeight.constant = grid.preferredHeight(width: max(grid.cell, width - 48)) // 24 pt margins
        }
        return page.view
    }

    static func coverage(_ set: CharacterSet) -> [String] {
        // l10n-scan: off (probe letters)
        let probes: [(String, UnicodeScalar)] = [("Latin", "A"), ("Turkish", "ğ"), ("Greek", "Ω"), ("Cyrillic", "Ж"), ("Arabic", "ب"),
                                                 ("Hebrew", "א"), ("Devanagari", "क"), ("Thai", "ก"), ("CJK", "中"), ("Hangul", "한"), ("Kana", "あ")]
        // l10n-scan: on
        return probes.filter { set.contains($0.1) }.map { L10n.t($0.0) }
    }

    static func thumbnail(input: ThumbnailInput, kind: MediaKind) throws -> ThumbnailDrawing? {
        let loaded = try load(input.url, size: 10)
        guard let base = loaded.fonts.first else { return nil }
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        let family = name(base, kCTFontFamilyNameKey) ?? ""
        return ThumbnailDrawing(contextSize: size, badge: kind.displayName) { ctx in
            let theme = Theme.thumbnail
            ThumbnailCanvas.drawPage(in: ctx, size: size, theme: theme)
            let big = CTFontCreateCopyWithAttributes(base, size.width * 0.42, nil, nil)
            let glyphs = "Aa"
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): big,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): theme.foreground.cgColor,
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: glyphs, attributes: attrs))
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: (size.width - bounds.width) / 2 - bounds.minX, y: size.height * 0.52 - bounds.midY + size.height * 0.04)
            CTLineDraw(line, ctx)
            let small = NSFont.systemFont(ofSize: max(4, size.width / 14), weight: .medium) as CTFont
            let w = ThumbDraw.textWidth(family, font: small)
            ThumbDraw.text(family, at: CGPoint(x: max(size.width * 0.06, (size.width - w) / 2), y: size.height * 0.12),
                           font: small, color: theme.secondary.cgColor, in: ctx, maxWidth: size.width * 0.88)
            return true
        }
    }
}

/// Specimen: big "Aa", then sample lines at several sizes, all drawn with CoreText.
final class FontSpecimenView: NSView {
    let font: CTFont
    let sizes: [CGFloat] = [72, 36, 24, 16, 12]

    init(font: CTFont) {
        self.font = font
        super.init(frame: NSRect(x: 0, y: 0, width: 760, height: 300))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Baselines of the sample lines and the height they need, from the font's own ascent and descent.
    /// (A fixed 1.35 em per line was too short for tall fonts: the digit line overlapped the rows below.)
    var layout: (baselines: [CGFloat], height: CGFloat) {
        var y: CGFloat = 4
        var baselines: [CGFloat] = []
        for size in sizes {
            let f = CTFontCreateCopyWithAttributes(font, size, nil, nil)
            y += CTFontGetAscent(f)
            baselines.append(y)
            y += CTFontGetDescent(f) + size * 0.3
        }
        return (baselines, ceil(y))
    }

    var preferredHeight: CGFloat { layout.height }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let color = NSColor.labelColor.cgColor, missing = NSColor.tertiaryLabelColor.cgColor
        let samples = FontRender.samples()
        for (i, (size, baseline)) in zip(sizes, layout.baselines).enumerated() {
            let f = CTFontCreateCopyWithAttributes(font, size, nil, nil)
            // l10n-scan: off (specimen letters)
            let text = i == 0 ? "Aa Ğğ Şş İı 123" : samples[(i - 1) % samples.count]
            // l10n-scan: on
            let line = CTLineCreateWithAttributedString(FontRender.attributed(text, font: f, color: color, missing: missing))
            ctx.saveGState()
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: 0, y: baseline)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }
}

/// Grid of the font's first glyphs (by glyph id).
final class GlyphGridView: NSView {
    let font: CTFont
    let count: Int
    let cell: CGFloat = 44

    init(font: CTFont, limit: Int) {
        self.font = CTFontCreateCopyWithAttributes(font, 26, nil, nil)
        self.count = min(limit, max(0, CTFontGetGlyphCount(font) - 1))
        super.init(frame: NSRect(x: 0, y: 0, width: 760, height: 200))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func preferredHeight(width: CGFloat) -> CGFloat {
        let cols = max(1, Int(width / cell))
        return CGFloat((count + cols - 1) / cols) * cell + 2
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, count > 0 else { return }
        let cols = max(1, Int(bounds.width / cell))
        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.setLineWidth(0.5)
        ctx.setFillColor(NSColor.labelColor.cgColor)
        for i in 0..<count {
            let col = i % cols, row = i / cols
            let r = CGRect(x: CGFloat(col) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
            guard r.intersects(dirtyRect) else { continue }
            ctx.stroke(r.insetBy(dx: 0.25, dy: 0.25))
            var glyph = CGGlyph(i + 1)
            var adv = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &adv, 1)
            ctx.saveGState()
            ctx.translateBy(x: r.midX - adv.width / 2, y: r.minY + cell * 0.7)
            ctx.scaleBy(x: 1, y: -1)
            var pos = CGPoint.zero
            CTFontDrawGlyphs(font, &glyph, &pos, 1, ctx)
            ctx.restoreGState()
        }
    }
}
