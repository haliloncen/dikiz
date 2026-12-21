import AppKit

/// The floating group of controls over a canvas: one glass capsule, 36 high, 12 above the bottom edge and
/// centred, or one round button at the bottom left.
///
/// It covers the whole canvas with nothing but the capsule catching clicks, and follows the canvas:
///
///     let cluster = FloatingCluster(label: L10n.t("Layer controls"), items: [
///         .secondary(layerLabel), .primary(layerSlider),
///     ])
///     addSubview(canvas)
///     cluster.install(over: canvas)
///
/// Narrow previews (Finder's column, Spotlight): below 420 wide only the primary items stay, below 260
/// wide or 200 high the cluster is gone. Keep `canvasInset` free at the bottom of a fitted picture.
/// Put one cluster in a view at most, and none over scrolling text or tables.
public final class FloatingCluster: NSView {
    public enum Placement: Sendable { case bottomCentre, bottomLeading }

    public enum Presentation: String, Sendable {
        /// Everything.
        case full
        /// Primary items only, buttons without their text.
        case compact
        case hidden
    }

    /// One control with the widths it is shown in.
    public struct Item {
        enum Kind { case primary, secondary, compactOnly, separator }
        let kind: Kind
        private let slot: Slot

        /// Holds the view, or makes it the first time the cluster shows it.
        private final class Slot {
            var view: NSView?
            let make: (() -> NSView)?
            init(view: NSView?, make: (() -> NSView)?) { self.view = view; self.make = make }
        }

        init(kind: Kind, view: NSView) { self.kind = kind; slot = Slot(view: view, make: nil) }
        init(kind: Kind, make: @escaping () -> NSView) { self.kind = kind; slot = Slot(view: nil, make: make) }

        /// The control; made now if it came from a factory.
        var view: NSView {
            if let view = slot.view { return view }
            let made = slot.make?() ?? NSView()
            slot.view = made
            return made
        }
        /// nil while a factory item was never shown.
        var loadedView: NSView? { slot.view }
        func isSame(_ other: Item) -> Bool { slot === other.slot }

        /// Stays in narrow previews.
        public static func primary(_ view: NSView) -> Item { Item(kind: .primary, view: view) }
        /// Only where there is room (labels, the less important controls).
        public static func secondary(_ view: NSView) -> Item { Item(kind: .secondary, view: view) }
        /// Only in narrow previews, in place of secondary items (a pull-down for several page buttons).
        public static func compactOnly(_ view: NSView) -> Item { Item(kind: .compactOnly, view: view) }
        /// Like `compactOnly(_:)`, but the view is made the first time a narrow preview needs it: a wide
        /// preview never pays for a control it does not show (a pull-down builds a menu).
        public static func compactOnly(_ make: @escaping () -> NSView) -> Item { Item(kind: .compactOnly, make: make) }
        /// Line between two groups; it goes when a group next to it goes.
        public static var separator: Item { Item(kind: .separator, view: SeparatorView()) }

        func isShown(in presentation: Presentation) -> Bool {
            switch presentation {
            case .full: return kind != .compactOnly
            case .compact: return kind != .secondary
            case .hidden: return false
            }
        }
    }

    public static let minimumWidth: CGFloat = 260
    public static let minimumHeight: CGFloat = 200
    public static let compactBelow: CGFloat = 420

    /// The rule for a canvas of `size`. A full cluster that does not fit even so becomes compact.
    public static func presentation(for size: CGSize) -> Presentation {
        if size.width < minimumWidth || size.height < minimumHeight { return .hidden }
        return size.width < compactBelow ? .compact : .full
    }

    /// Height a fitted picture leaves free at the bottom of a canvas of `size` that has a cluster.
    public static func canvasInset(for size: CGSize) -> CGFloat {
        presentation(for: size) == .hidden ? 0 : DikizStyle.Size.clusterHeight + 20
    }

    public let placement: Placement
    public var items: [Item] { didSet { replaceItems(oldValue) } }
    /// What is shown now.
    public private(set) var presentation = Presentation.hidden
    /// Called after `presentation` changed (the canvas may fit its picture again).
    public var onPresentationChange: ((Presentation) -> Void)?
    /// The surface; its `frame` is the capsule in the coordinates of this view.
    public let chrome: FloatingChrome
    private let row = NSView()
    private var isShown = true
    private weak var canvas: NSView?

    /// `label` names the group for VoiceOver, e.g. "Plate controls".
    public init(label: String, items: [Item], placement: Placement = .bottomCentre) {
        self.items = items
        self.placement = placement
        chrome = FloatingChrome(content: row)
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        chrome.setAccessibilityElement(true)
        chrome.setAccessibilityRole(.group)
        chrome.setAccessibilityLabel(label)
        addSubview(chrome)
        replaceItems([])
        ChromeEnvironment.observe(self, #selector(chromeEnvironmentChanged))
    }

    /// Increase Contrast changes fills and lines also when the appearance stays the same (a pinned theme).
    @objc private func chromeEnvironmentChanged() { chrome.markSubtreeNeedsDisplay() }

    /// Round 36 × 36 button at the bottom left: play and pause.
    public convenience init(round button: ClusterButton) {
        self.init(label: button.label, items: [.primary(button)], placement: .bottomLeading)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// Puts the cluster over all of `host`, on top of the subviews it has now.
    public func install(in host: NSView) {
        unfollow()
        translatesAutoresizingMaskIntoConstraints = true
        autoresizingMask = [.width, .height]
        frame = host.bounds
        host.addSubview(self)
    }

    /// Puts the cluster over `canvas`, as its next sibling, and follows its frame. `canvas` must already be
    /// in its superview. Works with frames and with Auto Layout.
    public func install(over canvas: NSView) {
        guard let host = canvas.superview else {
            assertionFailure("add the canvas to its superview first")
            return install(in: canvas)
        }
        unfollow()
        self.canvas = canvas
        translatesAutoresizingMaskIntoConstraints = true
        autoresizingMask = []
        frame = canvas.frame
        host.addSubview(self, positioned: .above, relativeTo: canvas)
        canvas.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(canvasMoved), name: NSView.frameDidChangeNotification, object: canvas)
    }

    private func unfollow() {
        guard let canvas else { return }
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: canvas)
        self.canvas = nil
    }

    @objc private func canvasMoved() {
        if let canvas { frame = canvas.frame }
    }

    /// Free height a fitted picture needs at the bottom now.
    public var canvasInset: CGFloat { isShown ? Self.canvasInset(for: bounds.size) : 0 }

    /// Fades the cluster in or out. Do not call it while the preview opens: the cluster is there from the
    /// first frame. Under Reduce Motion it changes at once.
    public func setShown(_ shown: Bool, animated: Bool = true) {
        guard shown != isShown else { return }
        isShown = shown
        needsLayout = true
        guard animated, window != nil, !ChromeEnvironment.reducesMotion, Self.presentation(for: bounds.size) != .hidden else { return layoutSubtreeIfNeeded() }
        if shown {
            layoutSubtreeIfNeeded()
            chrome.alphaValue = 0
        }
        fade(to: shown ? 1 : 0)
    }

    private var isFading = false

    private func fade(to alpha: CGFloat) {
        isFading = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = DikizStyle.Motion.clusterFade
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            chrome.animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isFading = false
                self.chrome.alphaValue = 1
                self.needsLayout = true
            }
        }
    }

    // MARK: Layout

    private func replaceItems(_ old: [Item]) {
        for item in old where !items.contains(where: { $0.isSame(item) }) { item.loadedView?.removeFromSuperview() }
        for item in items where item.loadedView != nil { adopt(item) }
        needsLayout = true
    }

    /// Makes the item's view if needed and puts it on the row.
    private func adopt(_ item: Item) {
        let view = item.view
        guard view.superview !== row else { return }
        view.translatesAutoresizingMaskIntoConstraints = true
        row.addSubview(view)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        arrange()
    }

    public override func layout() {
        super.layout()
        arrange()
    }

    /// Least width of an item when the capsule would get too wide.
    private static func widths(of view: NSView) -> (ideal: CGFloat, least: CGFloat) {
        let ideal = ceil(view.intrinsicContentSize.width > 0 ? view.intrinsicContentSize.width : view.fittingSize.width)
        switch view {
        case is ClusterSlider: return (ideal, min(ideal, ClusterSlider.minimumWidth))
        case is ClusterPullDown: return (ideal, min(ideal, 88))
        case is ClusterLabel: return (ideal, min(ideal, 60))
        default: return (ideal, ideal)
        }
    }

    /// The items of a presentation without separators that separate nothing.
    private func shownItems(in presentation: Presentation) -> [Item] {
        var out: [Item] = []
        for item in items where item.isShown(in: presentation) {
            if item.kind == .separator, out.isEmpty || out.last?.kind == .separator { continue }
            out.append(item)
        }
        if out.last?.kind == .separator { out.removeLast() }
        return out
    }

    private func setCompact(_ compact: Bool) {
        for item in items {
            (item.loadedView as? ClusterButton)?.isCompact = compact
            (item.loadedView as? ClusterPullDown)?.isCompact = compact
        }
    }

    /// An item wants another width. Ignored while `arrange` itself switches items to their compact form.
    func itemChanged() {
        if !isArranging { needsLayout = true }
    }

    private var isArranging = false

    private func arrange() {
        guard !isArranging else { return }
        isArranging = true
        let size = bounds.size
        let free = safeAreaInsets
        let room = min(size.width - 2 * DikizStyle.Spacing.clusterInset, DikizStyle.Size.clusterMaxWidth) - 2 * DikizStyle.Spacing.clusterPaddingX
        var wanted = isShown || isFading ? Self.presentation(for: size) : .hidden
        var shown: [Item] = [], widths: [CGFloat] = []
        while wanted != .hidden {
            shown = shownItems(in: wanted)
            shown.forEach(adopt)
            setCompact(wanted == .compact)
            let gaps = DikizStyle.Spacing.clusterItem * CGFloat(max(0, shown.count - 1))
            let measured = shown.map { Self.widths(of: $0.view) }
            widths = Self.fit(measured, into: room - gaps)
            if wanted == .full, widths.reduce(0, +) + gaps > room + 0.5 { wanted = .compact; continue }
            break
        }
        if shown.isEmpty { wanted = .hidden }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chrome.isHidden = wanted == .hidden
        if wanted != .hidden {
            let height = DikizStyle.Size.clusterHeight
            for item in items { item.loadedView?.isHidden = !shown.contains { $0.isSame(item) } }
            var width = widths.reduce(0, +) + DikizStyle.Spacing.clusterItem * CGFloat(max(0, shown.count - 1)) + 2 * DikizStyle.Spacing.clusterPaddingX
            var x = DikizStyle.Spacing.clusterPaddingX
            if placement == .bottomLeading, shown.count == 1 { // round: the button fills the circle
                width = height
                x = DikizStyle.Spacing.clusterPaddingY
                widths = [height - 2 * x]
            }
            let y = DikizStyle.Spacing.clusterInset + free.bottom
            let left = placement == .bottomCentre ? ((size.width - width) / 2).rounded() : DikizStyle.Spacing.clusterInset + free.left
            chrome.frame = NSRect(x: left, y: y, width: width, height: height)
            for (item, w) in zip(shown, widths) {
                let natural = item.view.intrinsicContentSize.height > 0 ? item.view.intrinsicContentSize.height : item.view.fittingSize.height
                let h = min(natural, height - 2 * DikizStyle.Spacing.clusterPaddingY)
                item.view.frame = NSRect(x: x, y: ((height - h) / 2).rounded(), width: w, height: h)
                x += w + DikizStyle.Spacing.clusterItem
            }
        }
        CATransaction.commit()
        isArranging = false

        if wanted != presentation {
            presentation = wanted
            onPresentationChange?(wanted)
        }
    }

    /// Takes the missing width from the items that can give some, in proportion.
    private static func fit(_ items: [(ideal: CGFloat, least: CGFloat)], into room: CGFloat) -> [CGFloat] {
        let ideal = items.reduce(0) { $0 + $1.ideal }, spare = items.reduce(0) { $0 + $1.ideal - $1.least }
        guard ideal > room, spare > 0 else { return items.map(\.ideal) }
        let part = min(1, (ideal - room) / spare)
        return items.map { ($0.ideal - ($0.ideal - $0.least) * part).rounded(.down) }
    }

    /// Only the capsule takes clicks; everything else goes to the canvas.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

private final class SeparatorView: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 1, height: 16) }
    override func draw(_ dirtyRect: NSRect) {
        DikizStyle.groupSeparator.setFill()
        bounds.fill()
    }
}
