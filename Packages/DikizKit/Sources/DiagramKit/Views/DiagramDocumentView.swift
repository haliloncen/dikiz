import AppKit
import RenderKit

/// Preview chrome shared by the diagram formats: a `PreviewHeader` (title and details) above the
/// content. Pages of a drawing switch in a cluster floating at the bottom of the drawing; views of one
/// file (Diagram, Source) switch in a segment rail in the header, because a source text scrolls and no
/// glass floats over scrolling text. Tabs are built lazily, so only the visible page is drawn.
public final class DiagramDocumentView: NSView {
    public struct Tab {
        public let title: String
        public let make: () -> NSView
        public init(title: String, make: @escaping () -> NSView) { self.title = title; self.make = make }
    }

    /// This many tabs or fewer get one button each; more get a pull-down.
    static let maxButtons = 4

    let header: PreviewHeader
    /// Holds the visible tab; the cluster floats over it.
    private let stage = NSView()
    private(set) var cluster: FloatingCluster?
    private var buttons: [ClusterButton] = []
    /// For up to four pages it is made only when a narrow preview needs it.
    private(set) var pullDown: ClusterPullDown?
    /// Views of one file (`pages: false`).
    private(set) var rail: SegmentRail?
    private let tabs: [Tab]
    private var built: [Int: NSView] = [:]
    public private(set) var selectedIndex = 0
    public private(set) var contentView: NSView?

    /// `pages`: the tabs are pages of one drawing ("Page 2 of 7"); otherwise views of it (Diagram, Source).
    public init(title: String, info: String, tabs: [Tab], pages: Bool = true, frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600)) {
        self.tabs = tabs
        header = PreviewHeader(title: title, facts: info)
        super.init(frame: frame)
        addSubview(header)
        addSubview(stage)
        if tabs.count > 1 {
            if pages { buildCluster() } else { buildRail() }
        }
        select(0)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }

    static func short(_ s: String) -> String { s.count > 28 ? String(s.prefix(27)) + "…" : s }

    private func buildCluster() {
        let count = tabs.count
        let names = tabs.enumerated().map { "\($0.offset + 1). \(Self.short($0.element.title))" }
        let makePull = { [weak self] () -> NSView in
            let pull = ClusterPullDown(items: names, selection: self?.selectedIndex ?? 0, label: L10n.t("Page"),
                                       onSelect: { [weak self] i in self?.select(i) })
            pull.titleForSelection = { L10n.f("Page %d of %d", $0 + 1, count) }
            pull.compactTitleForSelection = { "\($0 + 1) / \(count)" }
            self?.pullDown = pull
            return pull
        }
        var items: [FloatingCluster.Item]
        if count <= Self.maxButtons {
            buttons = tabs.enumerated().map { i, tab in
                ClusterButton(title: Self.short(tab.title), label: tab.title) { [weak self] in self?.select(i) }
            }
            items = buttons.map { .secondary($0) } + [.compactOnly(makePull)]
        } else {
            items = [.primary(makePull())]
        }
        let c = FloatingCluster(label: L10n.t("Page controls"), items: items)
        c.install(over: stage)
        c.onPresentationChange = { [weak self] _ in self?.needsLayout = true }
        cluster = c
    }

    private func buildRail() {
        let r = SegmentRail(titles: tabs.map { Self.short($0.title) }, label: L10n.t("View")) { [weak self] i in self?.select(i) }
        header.accessories.append(r)
        rail = r
    }

    /// Extra control at the right end of the header.
    public func addAccessory(_ view: NSView) {
        header.accessories.append(view)
        needsLayout = true
    }

    public func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedIndex = index
        contentView?.removeFromSuperview()
        let view = built[index] ?? tabs[index].make()
        built[index] = view
        contentView = view
        stage.addSubview(view)
        for (i, b) in buttons.enumerated() { b.isSelected = i == index }
        pullDown?.selection = index
        rail?.selection = index
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public override func layout() {
        super.layout()
        let h = header.height(forWidth: bounds.width)
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: h)
        stage.frame = NSRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        contentView?.frame = stage.bounds
        if let view = contentView { keepClear(view, of: cluster == nil ? 0 : FloatingCluster.canvasInset(for: stage.bounds.size)) }
    }

    /// The visible tab keeps the bottom free for the cluster: a fitted drawing sits above it, a text
    /// scrolls past it.
    private func keepClear(_ view: NSView, of inset: CGFloat) {
        if let canvas = view as? SceneCanvas {
            canvas.sceneView.bottomInset = inset
        } else if let scroll = view as? NSScrollView {
            scroll.automaticallyAdjustsContentInsets = false
            if scroll.contentInsets.bottom != inset { scroll.contentInsets.bottom = inset }
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

/// A message banner above a fallback view ("Could not render; showing the source").
final class BannerView: NSView {
    private let label = NSTextField(wrappingLabelWithString: "")
    let content: NSView
    var message: String { label.stringValue }

    init(message: String, content: NSView) {
        self.content = content
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        label.stringValue = message
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        addSubview(label)
        addSubview(content)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 24)
        label.preferredMaxLayoutWidth = width
        let h = min(80, label.fittingSize.height)
        label.frame = NSRect(x: 12, y: 8, width: width, height: h)
        content.frame = NSRect(x: 0, y: h + 16, width: bounds.width, height: max(0, bounds.height - h - 16))
    }
}
