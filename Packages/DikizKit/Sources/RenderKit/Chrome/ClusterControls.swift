import AppKit

// Controls that sit ON a floating cluster. They have no background of their own, only a capsule fill
// under the pointer, so there is never glass on glass. Every one takes a `label`: it is the tooltip and
// the VoiceOver name, so pass a localized string from the module's L10n.

/// Borderless button: an SF Symbol, a short text, or both.
///
///     ClusterButton(symbol: "chevron.left", label: L10n.t("Previous page")) { [weak self] in self?.goBack() }
///
/// `title`, `symbol` and `label` can change at any time (play and pause); the cluster follows the size.
public final class ClusterButton: NSButton, HoverFilled {
    /// Look of `isSelected`. `lens`: no fill of its own, the label in the label colour; whoever holds the
    /// button draws the lens under it (`SegmentRail` in the glass mode).
    enum SelectedStyle { case pressedFill, accentFill, lens }

    public var symbol: String? { didSet { if symbol != oldValue { faceChanged() } } }
    /// Tooltip and VoiceOver name.
    public var label: String { didSet { applyLabel() } }
    /// The chosen one of a group (the visible diagram page).
    public var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true; applyLabel() } } }
    /// Only the symbol, when there is one. `FloatingCluster` sets it in narrow previews.
    public var isCompact = false { didSet { if isCompact != oldValue { faceChanged() } } }

    var selectedStyle = SelectedStyle.pressedFill
    var faceHeight = ClusterFace.height
    @objc dynamic var hoverLevel: CGFloat = 0 { didSet { needsDisplay = true } }
    private lazy var hover = HoverTracker(self)
    private let onPress: (() -> Void)?

    /// Without `onPress`, set `target` and `action` as on any button.
    public init(symbol: String? = nil, title: String = "", label: String, onPress: (() -> Void)? = nil) {
        self.symbol = symbol
        self.label = label
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        focusRingType = .default
        setButtonType(.momentaryChange)
        if onPress != nil {
            target = self
            action = #selector(pressed)
        }
        applyLabel()
        faceChanged()
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func pressed() { onPress?() }

    /// Fills follow Increase Contrast also when the appearance stays the same (a pinned theme).
    @objc private func chromeEnvironmentChanged() { needsDisplay = true }

    private func applyLabel() {
        toolTip = label
        setAccessibilityLabel(label)
        setAccessibilitySelected(isSelected)
    }

    private var face: ClusterFace {
        let titleShown = !title.isEmpty && !(isCompact && symbol != nil)
        return ClusterFace(symbol: symbol, title: titleShown ? title : nil, hasChevron: false, height: faceHeight)
    }

    private func faceChanged() {
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    public override var intrinsicContentSize: NSSize { face.size }
    public override var fittingSize: NSSize { face.size }
    public override func sizeToFit() { setFrameSize(face.size) }
    public override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        setNeedsChromeLayout()
    }

    public override func draw(_ dirtyRect: NSRect) {
        var tint = NSColor.labelColor
        if isSelected {
            switch selectedStyle {
            case .pressedFill: ClusterFace.fill(bounds, DikizStyle.fillPressed)
            case .accentFill:
                let chip = DikizStyle.chip(.accent, for: effectiveAppearance)
                ClusterFace.fill(bounds, chip.fill)
                tint = chip.text
            case .lens:
                break
            }
        } else if selectedStyle != .pressedFill {
            tint = DikizStyle.textSecondary
        }
        drawInteractionFill()
        face.draw(in: bounds, tint: tint, enabled: isEnabled)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover.install()
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Layer-backed, a button draws through `updateLayer` and would skip `draw(_:)`.
    public override var wantsUpdateLayer: Bool { false }
    public override var focusRingMaskBounds: NSRect { bounds }
    public override func drawFocusRingMask() { ClusterFace.capsule(bounds).fill() }
}

/// Borderless pull-down: the current choice and a chevron ("Plate 2 of 4"). The menu is the system's, so
/// it is glass on macOS 26 and later.
///
///     ClusterPullDown(items: plateNames, selection: 1, label: L10n.t("Plate"),
///                     title: { "Plate \($0 + 1) of \(count)" }) { [weak self] i in self?.show(plate: i) }
public final class ClusterPullDown: NSPopUpButton, HoverFilled {
    /// Menu entries. Equal names are allowed.
    public var items: [String] { didSet { rebuildMenu() } }
    /// Index of the current choice. Setting it does not call `onSelect`.
    public var selection: Int { didSet { selectionChanged() } }
    /// Tooltip and VoiceOver name.
    public var label: String { didSet { applyLabel() } }
    /// Shown on the button for a choice; the menu entry itself when nil.
    public var titleForSelection: ((Int) -> String)? { didSet { faceChanged() } }
    /// Shorter text for narrow previews ("2 / 4"); the normal one when nil.
    public var compactTitleForSelection: ((Int) -> String)? { didSet { faceChanged() } }
    public var symbol: String? { didSet { faceChanged() } }
    /// `FloatingCluster` sets it in narrow previews.
    public var isCompact = false { didSet { if isCompact != oldValue { faceChanged() } } }
    /// Called when the user picks another entry.
    public var onSelect: ((Int) -> Void)?

    var faceHeight = ClusterFace.height
    @objc dynamic var hoverLevel: CGFloat = 0 { didSet { needsDisplay = true } }
    private lazy var hover = HoverTracker(self)

    public init(items: [String], selection: Int = 0, label: String, symbol: String? = nil,
                title: ((Int) -> String)? = nil, onSelect: ((Int) -> Void)? = nil) {
        self.items = items
        self.selection = selection
        self.label = label
        self.symbol = symbol
        self.titleForSelection = title
        self.onSelect = onSelect
        super.init(frame: .zero, pullsDown: true)
        isBordered = false
        autoenablesItems = false
        rebuildMenu()
        applyLabel()
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged))
    }

    @objc private func chromeEnvironmentChanged() { needsDisplay = true }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// The text on the button.
    public var shownTitle: String {
        if isCompact, let compactTitleForSelection { return compactTitleForSelection(selection) }
        if let titleForSelection { return titleForSelection(selection) }
        return items.indices.contains(selection) ? items[selection] : ""
    }

    /// What picking the entry in the menu does.
    public func choose(_ index: Int) {
        guard items.indices.contains(index), index != selection else { return }
        selection = index
        onSelect?(index)
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: "")) // a pull-down keeps its first entry for itself
        for (i, name) in items.enumerated() {
            let item = NSMenuItem(title: name, action: #selector(picked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            menu.addItem(item)
        }
        self.menu = menu
        selectionChanged()
    }

    @objc private func picked(_ sender: NSMenuItem) { choose(sender.tag) }

    private func selectionChanged() {
        for item in menu?.items.dropFirst() ?? [] { item.state = item.tag == selection ? .on : .off }
        faceChanged()
    }

    private func applyLabel() {
        toolTip = label
        setAccessibilityLabel(label)
    }

    private func faceChanged() {
        setAccessibilityValue(shownTitle)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private var face: ClusterFace { ClusterFace(symbol: symbol, title: shownTitle, hasChevron: true, height: faceHeight) }

    public override var intrinsicContentSize: NSSize { face.size }
    public override var fittingSize: NSSize { face.size }
    public override func sizeToFit() { setFrameSize(face.size) }
    public override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        setNeedsChromeLayout()
    }

    public override func draw(_ dirtyRect: NSRect) {
        drawInteractionFill()
        face.draw(in: bounds, tint: .labelColor, enabled: isEnabled)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        hover.install()
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Layer-backed, a button draws through `updateLayer` and would skip `draw(_:)`.
    public override var wantsUpdateLayer: Bool { false }
    public override var focusRingMaskBounds: NSRect { bounds }
    public override func drawFocusRingMask() { ClusterFace.capsule(bounds).fill() }
}

/// Small system slider for a cluster (layer, exposure). Wraps an `NSSlider`: the system's knob stays as it
/// is on every macOS version, and offscreen a drawn twin takes its place.
public final class ClusterSlider: NSView {
    /// The system control, for tick marks or `isContinuous`.
    public let slider: NSSlider
    /// Width it gets when there is room; never below `DikizStyle.Size.sliderMinWidth`.
    public var preferredWidth: CGFloat { didSet { invalidateIntrinsicContentSize() } }
    /// Spoken value ("Layer 42 of 180", "+1.5 EV"); the plain number when nil.
    public var valueDescription: ((Double) -> String)? { didSet { describeValue() } }
    /// Called while the user drags.
    public var onChange: ((Double) -> Void)?
    /// Room at each end. With the cluster's own padding the knob keeps as far from the capsule's edge as a
    /// label's text does at the other end.
    private static let padding: CGFloat = 9

    public init(value: Double, in range: ClosedRange<Double>, label: String, preferredWidth: CGFloat = 200, onChange: ((Double) -> Void)? = nil) {
        slider = FirstClickSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        self.preferredWidth = preferredWidth
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: preferredWidth, height: ClusterFace.height))
        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(moved)
        slider.toolTip = label
        slider.setAccessibilityLabel(label)
        addSubview(slider)
        ChromeEnvironment.observe(self, #selector(chromeChanged))
        chromeChanged()
        describeValue()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// Setting it does not call `onChange`.
    public var value: Double {
        get { slider.doubleValue }
        set { slider.doubleValue = newValue; describeValue(); needsDisplay = true }
    }

    /// What dragging the knob to `value` does.
    public func change(to value: Double) {
        slider.doubleValue = value
        moved()
    }

    @objc private func moved() {
        describeValue()
        needsDisplay = true
        onChange?(slider.doubleValue)
    }

    private func describeValue() {
        slider.setAccessibilityValueDescription(valueDescription?(slider.doubleValue))
    }

    @objc private func chromeChanged() {
        slider.isHidden = ChromeEnvironment.current == .painted
        needsDisplay = true
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: max(preferredWidth, DikizStyle.Size.sliderMinWidth) + 2 * Self.padding, height: ClusterFace.height)
    }
    public override var fittingSize: NSSize { intrinsicContentSize }
    static var minimumWidth: CGFloat { DikizStyle.Size.sliderMinWidth + 2 * padding }
    public override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        setNeedsChromeLayout()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let height = min(slider.intrinsicContentSize.height, bounds.height)
        slider.frame = NSRect(x: Self.padding, y: (bounds.height - height) / 2, width: max(0, bounds.width - 2 * Self.padding), height: height)
        needsDisplay = true
    }

    /// The drawn twin: track, accent part, knob.
    public override func draw(_ dirtyRect: NSRect) {
        guard slider.isHidden else { return }
        let knob = NSSize(width: 20, height: 14)
        let track = NSRect(x: Self.padding, y: bounds.midY - 2, width: max(knob.width, bounds.width - 2 * Self.padding), height: 4)
        let span = slider.maxValue - slider.minValue
        let part = span > 0 ? CGFloat((slider.doubleValue - slider.minValue) / span) : 0
        let x = track.minX + (track.width - knob.width) * min(max(part, 0), 1)
        ClusterFace.fill(track, NSColor.labelColor.withAlphaComponent(0.16))
        ClusterFace.fill(NSRect(x: track.minX, y: track.minY, width: x - track.minX + knob.width / 2, height: track.height), DikizStyle.accent)
        let knobRect = NSRect(x: x, y: bounds.midY - knob.height / 2, width: knob.width, height: knob.height)
        // The system knob's shadow and edge: a white knob on a near-white capsule must still stand out.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.shadowBlurRadius = 1.5
        shadow.set()
        NSColor.white.setFill()
        ClusterFace.capsule(knobRect).fill()
        NSGraphicsContext.restoreGraphicsState()
        let line = ClusterFace.capsule(knobRect.insetBy(dx: 0.25, dy: 0.25))
        line.lineWidth = 0.5
        DikizStyle.Context(effectiveAppearance).label(0.2).setStroke()
        line.stroke()
    }
}

private final class FirstClickSlider: NSSlider {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Text on a cluster ("Layer 42 / 180", "+1.5 EV"). Pass the widest text it will show as `reserving`, so
/// the cluster keeps its width while the number changes.
public final class ClusterLabel: NSTextField {
    public enum Style: Sendable {
        /// What the cluster is about ("Layer 42 / 180"): medium, label colour.
        case title
        /// The reading of a control next to it ("+1.5 EV"): regular, secondary, so it does not pass for a button.
        case value
    }

    private let reserved: CGFloat
    private static let padding: CGFloat = 12

    public init(_ text: String, reserving widest: String? = nil, style: Style = .title) {
        let font = style == .value ? DikizStyle.Font.controlValue : DikizStyle.Font.control
        reserved = widest.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) } ?? 0
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        self.font = font
        textColor = style == .value ? DikizStyle.textSecondary : .labelColor
        alignment = .center
        lineBreakMode = .byTruncatingTail
        maximumNumberOfLines = 1
        stringValue = text
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize {
        let natural = naturalSize
        return NSSize(width: max(natural.width, reserved + 4) + Self.padding, height: natural.height)
    }
    public override var fittingSize: NSSize { intrinsicContentSize }
    public override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        setNeedsChromeLayout()
    }
}

/// A symbol on a cluster that says what the control next to it is for (a sun before an exposure slider).
/// Not a control: no clicks, no focus; VoiceOver hears the control's own label.
public final class ClusterGlyph: NSView {
    public let symbol: String
    private static let padding: CGFloat = 2

    /// `label` is the tooltip.
    public init(symbol: String, label: String) {
        self.symbol = symbol
        super.init(frame: .zero)
        toolTip = label
        setAccessibilityElement(false)
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func chromeEnvironmentChanged() { needsDisplay = true }

    private var face: ClusterFace { ClusterFace(symbol: symbol, title: nil, hasChevron: false) }

    public override var intrinsicContentSize: NSSize { NSSize(width: face.symbolWidth + 2 * Self.padding, height: ClusterFace.height) }
    public override var fittingSize: NSSize { intrinsicContentSize }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func draw(_ dirtyRect: NSRect) {
        face.draw(in: bounds, tint: DikizStyle.textSecondary, enabled: true)
    }
}

// MARK: - Shared drawing

/// Symbol, text and chevron of a borderless control, and the capsule fills behind them.
struct ClusterFace {
    static let height: CGFloat = DikizStyle.Size.clusterHeight - 2 * DikizStyle.Spacing.clusterPaddingY
    private static let textPadding: CGFloat = 10
    private static let symbolPadding: CGFloat = 8
    private static let gap: CGFloat = 5

    var symbol: String?
    var title: String?
    var hasChevron: Bool
    var height: CGFloat = ClusterFace.height

    private static func attributes(_ colour: NSColor) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        return [.font: DikizStyle.Font.control, .foregroundColor: colour, .paragraphStyle: style]
    }

    private static let chevronConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
    /// Configured symbols, made once per process: a layout asks for sizes on every frame change.
    private static let images = NSCache<NSString, NSImage>()

    private static func image(_ name: String, _ configuration: NSImage.SymbolConfiguration) -> NSImage? {
        let key = "\(name)|\(ObjectIdentifier(configuration).hashValue)" as NSString
        if let known = images.object(forKey: key) { return known }
        guard let made = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return nil }
        images.setObject(made, forKey: key)
        return made
    }

    private var symbolImage: NSImage? { symbol.flatMap { Self.image($0, DikizStyle.Font.controlSymbol) } }
    /// Width of the symbol alone (0 without one).
    var symbolWidth: CGFloat { ceil(symbolImage?.size.width ?? 0) }
    private var chevronImage: NSImage? { hasChevron ? Self.image("chevron.down", Self.chevronConfiguration) : nil }
    private var titleSize: NSSize {
        guard let title, !title.isEmpty else { return .zero }
        let s = (title as NSString).size(withAttributes: Self.attributes(.labelColor))
        return NSSize(width: ceil(s.width), height: ceil(s.height))
    }

    var size: NSSize {
        var parts: [CGFloat] = []
        if let symbolImage { parts.append(ceil(symbolImage.size.width)) }
        if titleSize.width > 0 { parts.append(titleSize.width) }
        if let chevronImage { parts.append(ceil(chevronImage.size.width)) }
        let padding = titleSize.width > 0 ? Self.textPadding : Self.symbolPadding
        let content = parts.reduce(0, +) + Self.gap * CGFloat(max(0, parts.count - 1))
        return NSSize(width: max(height, content + 2 * padding), height: height)
    }

    /// Centred; the text gives way (middle truncation) when `rect` is narrower than `size`.
    func draw(in rect: NSRect, tint: NSColor, enabled: Bool) {
        let own = tint.usingColorSpace(.sRGB) ?? tint // in the appearance of the view that is drawing
        let colour = enabled ? own : own.withAlphaComponent(0.35)
        let symbolImage = symbolImage, chevronImage = chevronImage, text = titleSize
        let padding = text.width > 0 ? Self.textPadding : 0
        let fixed = (symbolImage.map { $0.size.width } ?? 0) + (chevronImage.map { $0.size.width } ?? 0)
        let count = [symbolImage != nil, text.width > 0, chevronImage != nil].filter { $0 }.count
        let gaps = Self.gap * CGFloat(max(0, count - 1))
        let textWidth = min(text.width, max(0, rect.width - 2 * padding - fixed - gaps))
        var x = rect.midX - (fixed + gaps + textWidth) / 2
        func place(_ image: NSImage) {
            Self.draw(image, in: NSRect(x: x, y: rect.midY - image.size.height / 2, width: image.size.width, height: image.size.height), tint: colour)
            x += image.size.width + Self.gap
        }
        if let symbolImage { place(symbolImage) }
        if let title, text.width > 0 {
            (title as NSString).draw(with: NSRect(x: x, y: rect.midY - text.height / 2, width: textWidth, height: text.height),
                                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: Self.attributes(colour))
            x += textWidth + Self.gap
        }
        if let chevronImage { place(chevronImage) }
    }

    /// Symbols are templates: draw them in one colour.
    private static func draw(_ image: NSImage, in rect: NSRect, tint: NSColor) {
        let tinted = NSImage(size: rect.size, flipped: false) { bounds in
            image.draw(in: bounds)
            tint.withAlphaComponent(1).set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: tint.alphaComponent, respectFlipped: true, hints: nil)
    }

    static func capsule(_ rect: NSRect) -> NSBezierPath { FloatingChrome.Shape.capsule.path(in: rect) }

    static func fill(_ rect: NSRect, _ colour: NSColor) {
        guard rect.width > 0, rect.height > 0 else { return }
        colour.setFill()
        capsule(rect).fill()
    }
}

/// A borderless button whose capsule fill fades in under the pointer.
protocol HoverFilled: NSButton {
    var hoverLevel: CGFloat { get set }
}

extension HoverFilled {
    func drawInteractionFill() {
        guard isEnabled else { return }
        if isHighlighted {
            ClusterFace.fill(bounds, DikizStyle.fillPressed)
        } else if hoverLevel > 0 {
            let colour = DikizStyle.Context(effectiveAppearance).resolve(DikizStyle.fillHover)
            ClusterFace.fill(bounds, colour.withAlphaComponent(colour.alphaComponent * hoverLevel))
        }
    }
}

/// Follows the pointer for one `HoverFilled` control and animates its level.
@MainActor final class HoverTracker: NSObject {
    private weak var control: (any HoverFilled)?
    private var area: NSTrackingArea?
    private var timer: Timer?
    private var start: (time: CFTimeInterval, level: CGFloat) = (0, 0)
    private var target: CGFloat = 0

    init(_ control: any HoverFilled) { self.control = control }

    func install() {
        guard let control, area == nil else { return }
        // Always, not only in the key window: the Quick Look panel does not make the extension active.
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        control.addTrackingArea(a)
        area = a
    }

    // The tracking area calls the NSResponder selectors; Swift would name them differently.
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { go(to: 1) }
    @objc(mouseExited:) func mouseExited(with event: NSEvent) { go(to: 0) }

    private func go(to level: CGFloat) {
        guard let control else { return }
        target = level
        timer?.invalidate()
        guard !ChromeEnvironment.reducesMotion, control.window != nil else { control.hoverLevel = level; return }
        start = (CACurrentMediaTime(), control.hoverLevel)
        // A timer, not a display link: it ends by itself when the control goes away halfway.
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated { if self?.step() != true { timer.invalidate() } }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// False when the animation is over.
    private func step() -> Bool {
        let part = min(1, (CACurrentMediaTime() - start.time) / DikizStyle.Motion.hover)
        control?.hoverLevel = start.level + (target - start.level) * part
        return part < 1 && control != nil
    }
}

extension NSTextField {
    /// Width the text needs without being cut. `intrinsicContentSize` leaves out the cell's own 2 pt on each
    /// side (macOS 27.3), so a field that is exactly that wide truncates its text.
    var naturalSize: NSSize {
        guard let size = cell?.cellSize else { return intrinsicContentSize }
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }
}

extension NSView {
    /// Draws this view and everything inside it again (chrome colours resolve when they draw).
    func markSubtreeNeedsDisplay() {
        needsDisplay = true
        for view in subviews { view.markSubtreeNeedsDisplay() }
    }

    /// A control on chrome changed its size: lay out the cluster or header it is on.
    func setNeedsChromeLayout() {
        var view = superview
        while let v = view, !(v is FloatingCluster || v is PreviewHeader || v is SegmentRail) { view = v.superview }
        switch view {
        case let cluster as FloatingCluster: cluster.itemChanged()
        case let header as PreviewHeader: header.contentChanged()
        case let rail as SegmentRail: rail.needsLayout = true
        default: superview?.needsLayout = true
        }
    }
}
