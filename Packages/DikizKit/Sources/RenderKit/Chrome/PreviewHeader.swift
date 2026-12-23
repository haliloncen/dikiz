import AppKit

/// Small capsule in a header: language, encoding, size, a note.
public struct HeaderChip: Equatable, Sendable {
    public var text: String
    public var tone: DikizStyle.Tone
    public var toolTip: String?

    public init(_ text: String, tone: DikizStyle.Tone = .neutral, toolTip: String? = nil) {
        self.text = text
        self.tone = tone
        self.toolTip = toolTip
    }
}

/// Coloured note under a header: partial listing, hidden secrets, damaged file.
public struct HeaderBanner: Equatable, Sendable {
    public var text: String
    public var tone: DikizStyle.Tone

    public init(_ text: String, tone: DikizStyle.Tone = .info) {
        self.text = text
        self.tone = tone
    }
}

/// The information bar at the top of a preview. It is content, not glass: the Quick Look panel's own glass
/// toolbar is right above it.
///
/// One line: icon, title, facts and chips from the left, buttons and switches at the right. Under it, over
/// the full width, an optional `detail` view and any banners; a hairline at the bottom. The content keeps
/// out of the safe area, should the panel ever let previews run under its toolbar.
///
///     let header = PreviewHeader(title: name, facts: "3 pages · 42 shapes", chips: [HeaderChip("UTF-8")])
///     header.accessories = [HeaderSwitch(title: L10n.t("Hidden files")) { … }]
///
/// With Auto Layout, pin top, leading and trailing; the height is intrinsic. With frames, ask
/// `height(forWidth:)` in `layout()`.
public final class PreviewHeader: NSView {
    public enum Density: Sendable {
        /// At least 30 high.
        case regular
        /// 24 high, for one line of facts.
        case compact
    }

    /// For accessibility identifiers and selection; set the texts with `title` and `facts`.
    public let titleField = NSTextField(labelWithString: "")
    public let factsField = NSTextField(labelWithString: "")
    public let density: Density
    /// Small picture before the title (16 × 16).
    public var icon: NSImage? { didSet { iconView.image = icon; iconView.isHidden = icon == nil; contentChanged() } }
    /// After the title; the last ones disappear when the line is too narrow.
    public var chips: [HeaderChip] { didSet { if chips != oldValue { rebuildChips() } } }
    public var banners: [HeaderBanner] { didSet { if banners != oldValue { rebuildBanners() } } }
    /// Controls at the right end, from left to right: `InlineControl`, `HeaderSwitch`. A hidden one takes no room.
    public var accessories: [NSView] { didSet { replaceAccessories(oldValue) } }
    /// Own view between the line and the banners, in its fitting height.
    public var detail: NSView? {
        didSet {
            if oldValue !== detail { oldValue?.removeFromSuperview() }
            if let detail { adopt(detail) }
            contentChanged()
        }
    }
    /// Off when something else draws the line below the header.
    public var showsHairline = true { didSet { needsDisplay = true } }

    private let iconView = NSImageView()
    private(set) var chipViews: [HeaderChipView] = []
    private(set) var bannerViews: [HeaderBannerView] = []
    private static let rowGap: CGFloat = 6
    private static let iconSide: CGFloat = 16
    private static let leastFacts: CGFloat = 60
    /// Share of the line the accessories may take together: a long switch label gives way (it truncates,
    /// or only the switch stays) before the facts the header is for.
    static let accessoryShare: CGFloat = 0.45

    public init(title: String = "", facts: String = "", chips: [HeaderChip] = [], banners: [HeaderBanner] = [],
                accessories: [NSView] = [], density: Density = .regular) {
        self.chips = chips
        self.banners = banners
        self.accessories = accessories
        self.density = density
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: density == .compact ? DikizStyle.Size.compactHeaderHeight : DikizStyle.Size.headerHeight))
        for field in [titleField, factsField] {
            field.maximumNumberOfLines = 1
            field.allowsDefaultTighteningForTruncation = true
            addSubview(field)
        }
        titleField.font = DikizStyle.Font.headerTitle
        titleField.lineBreakMode = .byTruncatingMiddle
        factsField.font = DikizStyle.Font.secondary
        factsField.textColor = DikizStyle.textSecondary
        factsField.lineBreakMode = .byTruncatingTail
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.setAccessibilityElement(false)
        iconView.isHidden = true
        addSubview(iconView)
        self.title = title
        self.facts = facts
        rebuildChips()
        rebuildBanners()
        replaceAccessories([])
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged))
    }

    /// Chips, banners and the hairline follow Increase Contrast also when the appearance stays the same
    /// (a pinned theme sets a fixed one).
    @objc private func chromeEnvironmentChanged() { markSubtreeNeedsDisplay() }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public var title: String {
        get { titleField.stringValue }
        set { titleField.stringValue = newValue; titleField.toolTip = newValue.isEmpty ? nil : newValue; contentChanged() }
    }

    /// One line of details, e.g. "12 items · 4.5 MB".
    public var facts: String {
        get { factsField.stringValue }
        set { factsField.stringValue = newValue; factsField.toolTip = newValue.isEmpty ? nil : newValue; contentChanged() }
    }

    public override var isFlipped: Bool { true }

    // MARK: Content

    private func adopt(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = true
        addSubview(view)
    }

    private func rebuildChips() {
        chipViews.forEach { $0.removeFromSuperview() }
        chipViews = chips.map(HeaderChipView.init)
        chipViews.forEach(addSubview)
        contentChanged()
    }

    private func rebuildBanners() {
        bannerViews.forEach { $0.removeFromSuperview() }
        bannerViews = banners.map(HeaderBannerView.init)
        bannerViews.forEach(addSubview)
        contentChanged()
    }

    private func replaceAccessories(_ old: [NSView]) {
        for view in old where !accessories.contains(where: { $0 === view }) { view.removeFromSuperview() }
        for view in accessories where view.superview !== self { adopt(view) }
        contentChanged()
    }

    func contentChanged() {
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    // MARK: Layout

    private static func size(of view: NSView) -> NSSize {
        let own = view.intrinsicContentSize
        return own.width > 0 && own.height > 0 ? own : view.fittingSize
    }

    private var lineHeight: CGFloat {
        let least = density == .compact ? DikizStyle.Size.compactHeaderHeight : DikizStyle.Size.headerHeight
        let controls = accessories.filter { !$0.isHidden }.map { Self.size(of: $0).height }.max() ?? 0
        return max(least, ceil(controls) + 6) // system controls are taller on macOS 26
    }

    private var insets: NSEdgeInsets { safeAreaInsets }

    /// Whole height for a width, hairline and safe area included.
    public func height(forWidth width: CGFloat) -> CGFloat {
        let inner = max(40, width - insets.left - insets.right - 2 * DikizStyle.Spacing.headerPaddingX)
        var height = insets.top + lineHeight
        if let detail, !detail.isHidden { height += Self.size(of: detail).height + Self.rowGap }
        for banner in bannerViews { height += banner.height(forWidth: inner) + Self.rowGap }
        return ceil(height)
    }

    private var lastHeight: CGFloat = 0

    public override var intrinsicContentSize: NSSize {
        // Before the first layout this is a guess for wrapping banners; `layout` corrects it.
        NSSize(width: NSView.noIntrinsicMetric, height: height(forWidth: bounds.width))
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - bounds.width) > 0.5
        super.setFrameSize(newSize)
        needsLayout = true
        needsDisplay = true
        if widthChanged, !bannerViews.isEmpty { invalidateIntrinsicContentSize() } // banners wrap differently
    }

    public override func layout() {
        super.layout()
        let wanted = height(forWidth: bounds.width)
        if wanted != lastHeight { // also the safe area may have changed
            if lastHeight != 0 { superview?.needsLayout = true } // for superviews that lay out with frames
            lastHeight = wanted
            invalidateIntrinsicContentSize()
        }
        let left = insets.left + DikizStyle.Spacing.headerPaddingX
        var right = bounds.width - insets.right - DikizStyle.Spacing.headerPaddingX
        let top = insets.top, line = lineHeight
        func centred(_ h: CGFloat) -> CGFloat { top + ((line - h) / 2).rounded() }

        var budget = ((right - left) * Self.accessoryShare).rounded(.down)
        for view in accessories.reversed() where !view.isHidden {
            let s = Self.size(of: view)
            var w = min(s.width, max(0, budget), max(0, right - left))
            // Half a button says nothing, so only the last one may be cut.
            if view is InlineControl, view !== accessories.last {
                if w < s.width - 1 { w = 0 }
                view.alphaValue = w > 0 ? 1 : 0 // the capsule still draws its corners at width 0
            }
            view.frame = NSRect(x: right - w, y: centred(s.height), width: w, height: s.height)
            right -= w + DikizStyle.Spacing.headerItem
            budget -= w + DikizStyle.Spacing.headerItem
        }
        var x = left
        if icon != nil {
            iconView.frame = NSRect(x: x, y: centred(Self.iconSide), width: Self.iconSide, height: Self.iconSide)
            x += Self.iconSide + 6
        }
        layoutTexts(from: x, to: right, centred: centred)

        var y = top + line
        if let detail, !detail.isHidden {
            let h = Self.size(of: detail).height
            detail.frame = NSRect(x: left, y: y, width: max(0, bounds.width - insets.right - DikizStyle.Spacing.headerPaddingX - left), height: h)
            y += h + Self.rowGap
        }
        let inner = max(40, bounds.width - insets.left - insets.right - 2 * DikizStyle.Spacing.headerPaddingX)
        for banner in bannerViews {
            let h = banner.height(forWidth: inner)
            banner.frame = NSRect(x: left, y: y, width: inner, height: h)
            y += h + Self.rowGap
        }
    }

    /// Title, facts and chips. When they do not fit: the facts give way first, then the last chips, then the title.
    private func layoutTexts(from start: CGFloat, to end: CGFloat, centred: (CGFloat) -> CGFloat) {
        let gap = DikizStyle.Spacing.headerItem
        let titleSize = titleField.naturalSize, factsSize = factsField.naturalSize
        let hasTitle = !title.isEmpty, hasFacts = !facts.isEmpty
        let room = max(0, end - start)
        var titleWidth = hasTitle ? ceil(titleSize.width) : 0
        let leastFacts = hasFacts ? min(ceil(factsSize.width), Self.leastFacts) : 0
        let texts = titleWidth + leastFacts + (hasTitle && hasFacts ? gap : 0)

        let chipWidths = chipViews.map { $0.intrinsicContentSize.width }
        var shownChips = chipViews.count
        func chipsWidth(_ n: Int) -> CGFloat { chipWidths.prefix(n).reduce(0, +) + DikizStyle.Spacing.chip * CGFloat(max(0, n - 1)) }
        while shownChips > 0, texts + (texts > 0 ? gap : 0) + chipsWidth(shownChips) > room { shownChips -= 1 }
        if shownChips == 0, texts == 0, !chipViews.isEmpty { shownChips = 1 } // a chip alone is cut, not dropped

        let chips = shownChips > 0 ? chipsWidth(shownChips) + (texts > 0 ? gap : 0) : 0
        titleWidth = min(titleWidth, max(0, room - chips - (hasFacts ? leastFacts + gap : 0)))
        let factsWidth = hasFacts ? min(ceil(factsSize.width), max(0, room - chips - titleWidth - (hasTitle ? gap : 0))) : 0

        var x = start
        titleField.isHidden = !hasTitle
        if hasTitle {
            titleField.frame = NSRect(x: x, y: centred(titleSize.height), width: titleWidth, height: titleSize.height)
            x += titleWidth + gap
        }
        factsField.isHidden = !hasFacts
        if hasFacts {
            factsField.frame = NSRect(x: x, y: centred(factsSize.height), width: factsWidth, height: factsSize.height)
            x += factsWidth + gap
        }
        for (i, view) in chipViews.enumerated() {
            view.isHidden = i >= shownChips
            guard i < shownChips else { continue }
            view.frame = NSRect(x: x, y: centred(DikizStyle.Size.chipHeight), width: min(chipWidths[i], max(0, end - x)), height: DikizStyle.Size.chipHeight)
            x += chipWidths[i] + DikizStyle.Spacing.chip
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard showsHairline else { return }
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}

/// A chip on its own, for headers that keep their own layout (archives).
public final class HeaderChipView: NSView {
    public let chip: HeaderChip
    private static let maxWidth: CGFloat = 280

    public init(_ chip: HeaderChip) {
        self.chip = chip
        super.init(frame: .zero)
        setFrameSize(intrinsicContentSize)
        toolTip = chip.toolTip
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(chip.text)
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged)) // also outside a header (archives)
    }

    @objc private func chromeEnvironmentChanged() { needsDisplay = true }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private func attributes(_ colour: NSColor) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        style.alignment = .center
        return [.font: DikizStyle.Font.chip, .foregroundColor: colour, .paragraphStyle: style]
    }

    public override var intrinsicContentSize: NSSize {
        let text = (chip.text as NSString).size(withAttributes: attributes(.labelColor)).width
        return NSSize(width: min(Self.maxWidth, ceil(text) + 2 * DikizStyle.Size.chipPaddingX), height: DikizStyle.Size.chipHeight)
    }
    public override var fittingSize: NSSize { intrinsicContentSize }

    public override func draw(_ dirtyRect: NSRect) {
        let tint = DikizStyle.chip(chip.tone, for: effectiveAppearance)
        ClusterFace.fill(bounds, tint.fill)
        if let edge = tint.edge {
            let line = ClusterFace.capsule(bounds.insetBy(dx: tint.edgeWidth / 2, dy: tint.edgeWidth / 2))
            line.lineWidth = tint.edgeWidth
            edge.setStroke()
            line.stroke()
        }
        let text = attributes(tint.text)
        let height = ceil((chip.text as NSString).size(withAttributes: text).height)
        let rect = NSRect(x: DikizStyle.Size.chipPaddingX, y: (bounds.height - height) / 2, width: max(0, bounds.width - 2 * DikizStyle.Size.chipPaddingX), height: height)
        (chip.text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: text)
    }
}

/// A banner on its own: wrapping text on a tinted box. `height(forWidth:)` for layouts with frames.
public final class HeaderBannerView: NSView {
    public let banner: HeaderBanner
    private let field: NSTextField
    private static let padding = NSSize(width: 10, height: 5)

    public init(_ banner: HeaderBanner) {
        self.banner = banner
        field = NSTextField(wrappingLabelWithString: banner.text)
        super.init(frame: .zero)
        field.font = DikizStyle.Font.banner
        field.textColor = .labelColor
        field.isSelectable = false
        addSubview(field)
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged)) // also outside a header (archives)
    }

    @objc private func chromeEnvironmentChanged() { needsDisplay = true }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public func height(forWidth width: CGFloat) -> CGFloat {
        let bounds = NSRect(x: 0, y: 0, width: max(20, width - 2 * Self.padding.width), height: 10_000)
        return ceil(field.cell?.cellSize(forBounds: bounds).height ?? 16) + 2 * Self.padding.height
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height(forWidth: bounds.width > 40 ? bounds.width : 600))
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != bounds.width
        super.setFrameSize(newSize)
        field.frame = bounds.insetBy(dx: Self.padding.width, dy: Self.padding.height)
        needsDisplay = true
        if widthChanged { invalidateIntrinsicContentSize() }
    }

    public override func draw(_ dirtyRect: NSRect) {
        let tint = DikizStyle.banner(banner.tone, for: effectiveAppearance)
        tint.fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: DikizStyle.Radius.banner, yRadius: DikizStyle.Radius.banner).fill()
        guard let edge = tint.edge else { return }
        let half = tint.edgeWidth / 2
        let line = NSBezierPath(roundedRect: bounds.insetBy(dx: half, dy: half), xRadius: DikizStyle.Radius.banner - half, yRadius: DikizStyle.Radius.banner - half)
        line.lineWidth = tint.edgeWidth
        edge.setStroke()
        line.stroke()
    }
}
