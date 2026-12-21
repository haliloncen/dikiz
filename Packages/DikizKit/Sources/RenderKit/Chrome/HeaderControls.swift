import AppKit

/// One small button inside a header ("Show values"): the system's glass button, the classic small button in
/// the solid mode. The header around it is not glass.
///
///     header.accessories = [InlineControl(title: L10n.showValues) { [weak self] in self?.toggleValues() }]
public final class InlineControl: NSButton {
    public let role: ChromeRole
    private let onPress: (() -> Void)?
    private static let paintedPadding: CGFloat = 10

    /// `label` is the tooltip and VoiceOver name when the title alone does not say enough. Role
    /// `.prominent` gives the one tinted action of a screen.
    public init(title: String, label: String? = nil, role: ChromeRole = .inlineControl, onPress: (() -> Void)? = nil) {
        self.role = role
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        setButtonType(.momentaryPushIn)
        controlSize = role == .prominent ? .regular : .small
        font = .systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
        toolTip = label
        if let label { setAccessibilityLabel(label) }
        if onPress != nil {
            target = self
            action = #selector(pressed)
        }
        ChromeEnvironment.observe(self, #selector(chromeChanged))
        chromeChanged()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func pressed() { onPress?() }

    private var isPainted = false

    @objc private func chromeChanged() {
        isPainted = ChromeEnvironment.current == .painted
        isBordered = !isPainted
        if !isPainted {
            layer?.borderWidth = 0
            layer?.cornerRadius = 0
            layer?.backgroundColor = nil
            contentTintColor = nil
            if ChromeEnvironment.current == .glass {
                bezelStyle = .glass
                tintProminence = role == .prominent ? .primary : .automatic
            } else {
                bezelStyle = .push
                if role == .prominent { keyEquivalent = "\r" }
            }
        }
        invalidateIntrinsicContentSize()
        refreshPaint()
    }

    /// Offscreen the glass bezel draws black text in dark mode, and the prominent one erases everything
    /// drawn before it (macOS 27.3). So the capsule is made of layer properties instead.
    private func refreshPaint() {
        guard isPainted else { return }
        wantsLayer = true
        let appearance = effectiveAppearance, context = DikizStyle.Context(appearance), look = DikizStyle.painted(for: appearance)
        layer?.cornerRadius = bounds.height / 2
        layer?.borderWidth = look.edgeWidth
        layer?.borderColor = look.edge.cgColor
        layer?.backgroundColor = context.resolve(role == .prominent ? DikizStyle.accent : DikizStyle.fillQuiet).cgColor
        contentTintColor = role == .prominent ? .white : context.resolve(.labelColor)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshPaint()
    }

    public override func layout() {
        super.layout()
        refreshPaint()
    }

    public override var intrinsicContentSize: NSSize {
        guard isPainted else { return super.intrinsicContentSize }
        let text = (title as NSString).size(withAttributes: [.font: font ?? DikizStyle.Font.secondary])
        return NSSize(width: ceil(text.width) + 2 * Self.paintedPadding, height: role == .prominent ? 28 : 20)
    }

    public override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        setNeedsChromeLayout()
    }

    public override func viewDidHide() { super.viewDidHide(); setNeedsChromeLayout() }
    public override func viewDidUnhide() { super.viewDidUnhide(); setNeedsChromeLayout() }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Mini switch with its text, for a header ("Show hidden files (3)"). A click on the text switches too.
/// Given less than its natural width, the text truncates; with too little room for a word it goes, and
/// the switch stays alone with the text as its tooltip.
///
///     HeaderSwitch(title: L10n.f("Show hidden files (%d)", n), isOn: false) { [weak self] on in self?.show(hidden: on) }
public final class HeaderSwitch: NSView {
    /// The system control.
    public let control = NSSwitch()
    private let field = NSTextField(labelWithString: "")
    /// Called when the user switches it.
    public var onChange: ((Bool) -> Void)?
    private static let gap: CGFloat = 6
    /// Narrower text than this is no help: only the switch is shown.
    static let leastText: CGFloat = 40
    /// False when the room is too small for the text.
    public var showsTitle: Bool { !field.isHidden }

    public init(title: String, isOn: Bool = false, onChange: ((Bool) -> Void)? = nil) {
        self.onChange = onChange
        super.init(frame: .zero)
        control.controlSize = .mini
        control.state = isOn ? .on : .off
        control.target = self
        control.action = #selector(switched)
        field.font = DikizStyle.Font.secondary
        field.textColor = DikizStyle.textSecondary
        field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityElement(false) // the switch carries the name
        addSubview(field)
        addSubview(control)
        self.title = title
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public var title: String {
        get { field.stringValue }
        set {
            field.stringValue = newValue
            control.setAccessibilityLabel(newValue)
            toolTip = newValue
            invalidateIntrinsicContentSize()
            setNeedsChromeLayout()
            needsLayout = true
        }
    }

    /// Setting it does not call `onChange`.
    public var isOn: Bool {
        get { control.state == .on }
        set { control.state = newValue ? .on : .off }
    }

    /// What a click does.
    public func toggle() {
        isOn.toggle()
        switched()
    }

    @objc private func switched() { onChange?(isOn) }

    public override var intrinsicContentSize: NSSize {
        let text = field.naturalSize, knob = control.intrinsicContentSize
        return NSSize(width: ceil(text.width + Self.gap + knob.width), height: ceil(max(text.height, knob.height)))
    }
    public override var fittingSize: NSSize { intrinsicContentSize }

    public override func layout() {
        super.layout()
        let text = field.naturalSize, knob = control.intrinsicContentSize
        control.frame = NSRect(x: bounds.width - knob.width, y: (bounds.height - knob.height) / 2, width: knob.width, height: knob.height)
        let room = max(0, bounds.width - knob.width - Self.gap)
        field.isHidden = room < min(Self.leastText, ceil(text.width))
        field.frame = NSRect(x: 0, y: (bounds.height - text.height) / 2, width: room, height: text.height)
    }

    public override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }
    public override func viewDidHide() { super.viewDidHide(); setNeedsChromeLayout() }
    public override func viewDidUnhide() { super.viewDidUnhide(); setNeedsChromeLayout() }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func mouseDown(with event: NSEvent) {} // keeps the click, so that mouseUp comes here
    public override func mouseUp(with event: NSEvent) {
        if control.isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) { toggle() }
    }
}

/// Tabs in the flow of the page (sheets, saved views): a quiet track with the chosen tab marked. Live (glass
/// mode) the mark is the settings window's lens, a white glaze capsule with its rim and a soft shadow
/// (`GlassRim.drawLens`); in the solid and painted modes (every golden) an accent capsule. Not glass itself.
/// Drawn by hand, because segmented controls do not draw their labels offscreen on every system. Tabs that do
/// not fit move into a pull-down at the end.
///
///     let rail = SegmentRail(titles: sheetNames, label: L10n.t("Sheets")) { [weak self] i in self?.show(i) }
public final class SegmentRail: NSView {
    public let titles: [String]
    /// Setting it does not call `onSelect`.
    public var selection: Int { didSet { if selection != oldValue { needsLayout = true; applySelection() } } }
    /// Called when the user picks another tab.
    public var onSelect: ((Int) -> Void)?

    private let buttons: [ClusterButton]
    private let overflow: ClusterPullDown
    private var track = NSRect.zero
    /// The glass mode's lens instead of the accent capsule; follows `ChromeEnvironment.didChange`.
    private(set) var marksWithLens = false
    private static let segmentHeight: CGFloat = 20
    private static let padding: CGFloat = 2
    private static let maxSegment: CGFloat = 220
    /// Height of the rail without any margin around it.
    public static let height = segmentHeight + 2 * padding

    /// `label` names the tabs for VoiceOver and the overflow menu.
    public init(titles: [String], selection: Int = 0, label: String, onSelect: ((Int) -> Void)? = nil) {
        self.titles = titles
        self.selection = selection
        self.onSelect = onSelect
        buttons = titles.map { ClusterButton(title: $0, label: $0) }
        overflow = ClusterPullDown(items: titles, selection: selection, label: label)
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: Self.height))
        for (i, button) in buttons.enumerated() {
            button.tag = i
            button.target = self
            button.action = #selector(pressed(_:))
            button.faceHeight = Self.segmentHeight
            button.selectedStyle = .accentFill
            button.setAccessibilityRole(.radioButton)
            addSubview(button)
        }
        overflow.faceHeight = Self.segmentHeight
        overflow.onSelect = { [weak self] in self?.choose($0) }
        addSubview(overflow)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(label)
        applySelection()
        applyLook()
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged))
    }

    /// The track and the lens follow Increase Contrast also when the appearance stays the same, and the mark
    /// follows the mode (offscreen pictures switch to the accent capsule).
    @objc private func chromeEnvironmentChanged() {
        applyLook()
        markSubtreeNeedsDisplay()
    }

    private func applyLook() {
        marksWithLens = ChromeEnvironment.current == .glass
        for button in buttons { button.selectedStyle = marksWithLens ? .lens : .accentFill }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// What a click on a tab does.
    public func choose(_ index: Int) {
        guard titles.indices.contains(index), index != selection else { return }
        selection = index
        onSelect?(index)
    }

    @objc private func pressed(_ sender: NSButton) { choose(sender.tag) }

    private func applySelection() {
        for (i, button) in buttons.enumerated() {
            button.isSelected = i == selection
            button.setAccessibilityValue(i == selection ? 1 : 0)
        }
        if overflow.selection != selection { overflow.selection = selection }
        needsDisplay = true
    }

    /// Every tab side by side: the width it wants in a header's accessory slot.
    public var naturalWidth: CGFloat {
        buttons.reduce(Self.padding) { $0 + min($1.intrinsicContentSize.width, Self.maxSegment) + Self.padding }
    }

    public override var intrinsicContentSize: NSSize { NSSize(width: naturalWidth, height: Self.height) }
    public override var isFlipped: Bool { true }

    public override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }

    public override func layout() {
        super.layout()
        let room = bounds.width - 2 * Self.padding
        let widths = buttons.map { min($0.intrinsicContentSize.width, Self.maxSegment) }
        let visible = Self.visibleTabs(widths: widths, gap: Self.padding, room: room, selection: selection,
                                       overflowWidth: Self.overflowWidth(hidden: buttons.count))
        let hidden = buttons.count - visible.count
        if hidden != hiddenCount {
            hiddenCount = hidden
            overflow.titleForSelection = { _ in Self.overflowTitle(hidden: hidden) }
        }
        var x = Self.padding
        let y = ((bounds.height - Self.height) / 2).rounded() + Self.padding
        for (i, button) in buttons.enumerated() {
            button.isHidden = !visible.contains(i)
            guard visible.contains(i) else { continue }
            let w = min(widths[i], max(0, room - (x - Self.padding)))
            button.frame = NSRect(x: x, y: y, width: w, height: Self.segmentHeight)
            x += w + Self.padding
        }
        overflow.isHidden = hidden == 0
        if hidden > 0 {
            let w = overflow.intrinsicContentSize.width
            overflow.frame = NSRect(x: x, y: y, width: w, height: Self.segmentHeight)
            x += w + Self.padding
        }
        track = NSRect(x: 0, y: y - Self.padding, width: min(x, bounds.width), height: Self.height)
        needsDisplay = true
    }

    /// The tabs that fit: from the first on, moved along so far that the chosen one is among them.
    static func visibleTabs(widths: [CGFloat], gap: CGFloat, room: CGFloat, selection: Int, overflowWidth: CGFloat) -> Range<Int> {
        let count = widths.count
        func width(_ r: Range<Int>) -> CGFloat { widths[r].reduce(0) { $0 + $1 + gap } }
        if width(0..<count) - gap <= room { return 0..<count }
        let left = room - overflowWidth
        var end = min(1, count)
        while end < count, width(0..<end + 1) <= left { end += 1 }
        guard selection >= end, selection < count else { return 0..<end }
        var start = selection
        while start > 0, width(start - 1..<selection + 1) <= left { start -= 1 }
        return start..<selection + 1
    }

    private var hiddenCount = 0
    private static func overflowTitle(hidden: Int) -> String { "+\(hidden)" }
    private static func overflowWidth(hidden: Int) -> CGFloat {
        ClusterFace(symbol: nil, title: overflowTitle(hidden: hidden), hasChevron: true, height: segmentHeight).size.width
    }

    public override func draw(_ dirtyRect: NSRect) {
        ClusterFace.fill(track, DikizStyle.fillQuiet)
        guard marksWithLens, buttons.indices.contains(selection), !buttons[selection].isHidden else { return }
        let context = DikizStyle.Context(effectiveAppearance)
        GlassRim.drawLens(in: buttons[selection].frame, dark: context.dark, contrast: context.contrast, flipped: isFlipped)
    }
}
