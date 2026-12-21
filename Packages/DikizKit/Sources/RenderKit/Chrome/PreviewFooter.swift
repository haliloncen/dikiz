import AppKit
import Core
import UniformTypeIdentifiers

/// The Dikiz bar at the bottom of every preview: the app's icon and name at the left, short facts about the file at the
/// right ("Swift Source · 4 KB"). macOS lets an extension put nothing in the Quick Look panel's own title, so this is how
/// a preview says that Dikiz drew it.
///
/// The bottom counterpart of `PreviewHeader`: plain content, not glass, on its own opaque ground (`DikizStyle.footerFill`)
/// with a hairline on its top edge. It draws everything itself and is one accessibility element ("Previewed by Dikiz,
/// Swift Source, 4 KB"). `PreviewComposition` puts it under the content and hides it in small previews.
///
///     let footer = PreviewFooter(for: input)                    // as every preview has it
///     let footer = PreviewFooter(brand: Brand.displayName, facts: ["Swift Source", "4 KB"], label: "…")
public final class PreviewFooter: NSView {
    /// The whole height, hairline included.
    public static let height = DikizStyle.Size.footerHeight
    /// Between two facts.
    public static let separator = " · "
    /// Least width a first fact keeps before it gives way to the last one.
    static let leastFact: CGFloat = 40

    public let brand: String
    /// From the left. The last one (the size) stays whole; the ones before it are cut first, then they go.
    public let facts: [String]

    public init(brand: String, facts: [String], label: String) {
        self.brand = brand
        self.facts = facts.filter { !$0.isEmpty }
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: Self.height))
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(label)
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// Increase Contrast changes the edge and the text also when the appearance stays the same (a pinned theme).
    @objc private func chromeEnvironmentChanged() { needsDisplay = true }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    public override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }
    public override var isOpaque: Bool { true }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    // MARK: Layout

    /// Where everything goes at a width. `facts` is the text shown, with the first facts cut to fit.
    struct Parts: Equatable {
        var icon: NSRect
        var brand: NSRect
        var facts: NSRect?
        var factsText: String
    }

    static func attributes(_ font: NSFont, _ colour: NSColor) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return [.font: font, .foregroundColor: colour, .paragraphStyle: style]
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Text centred on the bar, below the hairline.
    static func line(_ x: CGFloat, _ width: CGFloat, font: NSFont) -> NSRect {
        let height = ceil(font.ascender - font.descender)
        return NSRect(x: x, y: ((Self.height - height) / 2).rounded(), width: max(0, width), height: height)
    }

    func parts(forWidth width: CGFloat) -> Parts {
        let left = DikizStyle.Spacing.headerPaddingX, right = width - DikizStyle.Spacing.headerPaddingX
        let side = DikizStyle.Size.footerIcon
        let icon = NSRect(x: left, y: ((Self.height - side) / 2).rounded(), width: side, height: side)
        let brandX = icon.maxX + DikizStyle.Spacing.footerIconGap
        let brandWidth = min(Self.width(brand, DikizStyle.Font.footerBrand), max(0, right - brandX))
        let brandRect = Self.line(brandX, brandWidth, font: DikizStyle.Font.footerBrand)

        let font = DikizStyle.Font.secondary
        let room = right - (brandRect.maxX + DikizStyle.Spacing.headerItem)
        guard let last = facts.last, room > Self.leastFact / 2 else { return Parts(icon: icon, brand: brandRect, facts: nil, factsText: "") }
        let all = facts.joined(separator: Self.separator)
        if Self.width(all, font) <= room || facts.count == 1 {
            let w = min(Self.width(all, font), room)
            return Parts(icon: icon, brand: brandRect, facts: Self.line(right - w, w, font: font), factsText: all)
        }
        // The first facts give way: cut them at the tail, keep the last one whole; with too little room only it stays.
        let tail = Self.separator + last, tailWidth = Self.width(tail, font)
        let firstRoom = room - tailWidth
        guard firstRoom >= Self.leastFact else {
            let w = min(Self.width(last, font), room)
            return Parts(icon: icon, brand: brandRect, facts: Self.line(right - w, w, font: font), factsText: last)
        }
        let first = Self.fit(facts.dropLast().joined(separator: Self.separator), into: firstRoom, font: font)
        let text = first + tail, w = min(Self.width(text, font), room)
        return Parts(icon: icon, brand: brandRect, facts: Self.line(right - w, w, font: font), factsText: text)
    }

    /// `text` cut at the tail with an ellipsis so that it is at most `width` wide.
    static func fit(_ text: String, into width: CGFloat, font: NSFont) -> String {
        if Self.width(text, font) <= width { return text }
        var characters = Array(text)
        while !characters.isEmpty {
            characters.removeLast()
            let cut = String(characters).trimmingCharacters(in: .whitespaces) + "…"
            if Self.width(cut, font) <= width { return cut }
        }
        return "…"
    }

    // MARK: Drawing

    public override func draw(_ dirtyRect: NSRect) {
        DikizStyle.footerFill.setFill()
        bounds.fill()
        let line = DikizStyle.edgeWidth(for: effectiveAppearance)
        DikizStyle.edge.setFill()
        NSRect(x: 0, y: bounds.height - line, width: bounds.width, height: line).fill()

        let parts = parts(forWidth: bounds.width)
        if let ctx = NSGraphicsContext.current?.cgContext {
            AppIconArt.drawTile(in: ctx, rect: parts.icon)
        }
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        (brand as NSString).draw(with: parts.brand, options: options, attributes: Self.attributes(DikizStyle.Font.footerBrand, DikizStyle.textSecondary))
        if let rect = parts.facts {
            (parts.factsText as NSString).draw(with: rect, options: options, attributes: Self.attributes(DikizStyle.Font.secondary, DikizStyle.textSecondary))
        }
    }
}

// MARK: - The file's facts

extension PreviewFooter {
    /// The bar of a preview: Dikiz, the kind of the file as Finder names it and its size, in the interface language.
    public convenience init(for input: PreviewInput) {
        let facts = Self.facts(for: input.url, contentType: input.contentType)
        self.init(brand: Brand.displayName, facts: facts, label: Self.label(brand: Brand.displayName, facts: facts))
    }

    /// Kind and size; either may be missing (a folder has no size).
    public static func facts(for url: URL, contentType: String?) -> [String] {
        [kind(of: url, contentType: contentType), size(of: url)].compactMap { $0 }
    }

    /// VoiceOver's text: "Previewed by Dikiz, Swift Source, 4 KB".
    public static func label(brand: String, facts: [String]) -> String {
        ([L10n.f("Previewed by %@", brand)] + facts).joined(separator: ", ")
    }

    /// The system's own description of the file's type, the one Finder shows as its kind, in the user's language
    /// ("Swift Source", "Dossier"); for a type the system does not know (a `dyn.` identifier), "GCODE file". Generic
    /// types ("data") say nothing, so a file without an extension shows only its size.
    public static func kind(of url: URL, contentType: String?) -> String? {
        if let id = contentType, let type = UTType(id), !type.isDynamic, ![UTType.data, .item, .content].contains(type),
           let text = type.localizedDescription?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
            return text.capitalisedFirst(turkish: L10n.language == "tr")
        }
        let ext = url.pathExtension
        return ext.isEmpty ? nil : L10n.f("%@ file", ext.uppercased())
    }

    /// Finder's size of a file; nil for a folder or a package.
    public static func size(of url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]), values.isDirectory != true,
              let bytes = values.fileSize else { return nil }
        return L10n.bytes(Int64(bytes))
    }
}
