import AppKit
import Core
import ImageIO
import RenderKit

/// Flipped container so stacks lay out top-down inside a scroll view.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Scroll view that reports its width, so a page can rearrange itself in a narrow preview pane.
final class PageScrollView: NSScrollView {
    var widthHandlers: [(CGFloat) -> Void] = []

    override func setFrameSize(_ newSize: NSSize) {
        let old = frame.width
        super.setFrameSize(newSize)
        if newSize.width != old { widthHandlers.forEach { $0(newSize.width) } }
    }
}

/// A scrollable page: header, key/value grids, notes and arbitrary content views stacked
/// vertically. Every media card is built with it so they share one look (system colours, so
/// light and dark appearance both work).
@MainActor
final class MediaPage {
    /// Longest label and value put on screen; tags and names come from the file and can be megabytes.
    static let maxKeyCharacters = 60, maxValueCharacters = 1000

    let scrollView = PageScrollView()
    let stack = NSStackView()
    private let document = FlippedView()

    init() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
    }

    var view: NSView { scrollView }

    /// Calls `body` with the page width now and after every change.
    func onWidthChange(_ body: @escaping (CGFloat) -> Void) {
        scrollView.widthHandlers.append(body)
        body(scrollView.frame.width)
    }

    func header(_ title: String, subtitle: String? = nil) {
        let t = NSTextField(labelWithString: String(title.prefix(300)))
        t.font = .systemFont(ofSize: 20, weight: .semibold)
        t.lineBreakMode = .byTruncatingMiddle
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(t)
        if let subtitle, !subtitle.isEmpty {
            let s = NSTextField(labelWithString: String(subtitle.prefix(300)))
            s.font = .systemFont(ofSize: 13)
            s.textColor = .secondaryLabelColor
            s.lineBreakMode = .byTruncatingMiddle
            s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(s)
        }
    }

    /// `keeping`: brand names in the title that keep their root upper case ("PostScript").
    func section(_ title: String, keeping names: [String] = []) {
        let t = NSTextField(labelWithString: title.uppercasedHeader(turkish: L10n.isTurkish, keeping: names))
        t.font = .systemFont(ofSize: 11, weight: .semibold)
        t.textColor = .secondaryLabelColor
        stack.addArrangedSubview(t)
        stack.setCustomSpacing(4, after: t)
    }

    func rows(_ rows: [(String, String)]) {
        guard let grid = grid(rows) else { return }
        stack.addArrangedSubview(grid)
    }

    /// Space between the page edges and the content, both sides together.
    private var sideInsets: CGFloat { stack.edgeInsets.left + stack.edgeInsets.right }

    /// Key/value grid: keys right-aligned in a hugging column, values wrapping next to them.
    func grid(_ rows: [(String, String)]) -> NSGridView? {
        guard !rows.isEmpty else { return nil }
        var values: [NSTextField] = []
        var keyWidth: CGFloat = 0
        let grid = NSGridView(views: rows.map { row -> [NSView] in
            let k = NSTextField(labelWithString: String(row.0.prefix(MediaPage.maxKeyCharacters)))
            k.textColor = .secondaryLabelColor
            k.font = .systemFont(ofSize: 12)
            k.setContentHuggingPriority(.required, for: .horizontal)
            k.setContentCompressionResistancePriority(.required, for: .horizontal)
            let v = NSTextField(wrappingLabelWithString: String(row.1.prefix(MediaPage.maxValueCharacters)))
            v.font = .systemFont(ofSize: 12)
            v.isSelectable = true
            v.maximumNumberOfLines = 4
            v.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            values.append(v)
            keyWidth = max(keyWidth, k.intrinsicContentSize.width)
            return [k, v]
        })
        grid.rowSpacing = 4
        grid.columnSpacing = 14
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.setContentHuggingPriority(.required, for: .vertical)
        // A label's height follows this width, not its frame: it must match a narrow page or lines get cut.
        wrap(values, at: 520, minus: sideInsets + keyWidth + grid.columnSpacing)
        return grid
    }

    /// Wraps labels at `limit` or at the page width less `used`, whichever is smaller.
    private func wrap(_ labels: [NSTextField], at limit: CGFloat, minus used: CGFloat) {
        let refs = NSHashTable<NSTextField>.weakObjects()
        labels.forEach { refs.add($0) }
        onWidthChange { width in
            for label in refs.allObjects { label.preferredMaxLayoutWidth = min(limit, max(80, width - used)) }
        }
    }

    func note(_ text: String) {
        let n = NSTextField(wrappingLabelWithString: text)
        n.font = .systemFont(ofSize: 12)
        n.textColor = .secondaryLabelColor
        stack.addArrangedSubview(n)
        wrap([n], at: 640, minus: sideInsets)
    }

    /// Adds a view stretched to the page width with a fixed height; returns the height constraint.
    @discardableResult
    func add(_ view: NSView, height: CGFloat? = nil, fullWidth: Bool = true) -> NSLayoutConstraint? {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        if fullWidth {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -sideInsets).isActive = true
        }
        let constraint = height.map { view.heightAnchor.constraint(equalToConstant: $0) }
        constraint?.isActive = true
        return constraint
    }

    /// Views side by side, or below each other when the page is narrower than `stackBelow`.
    func addSideBySide(_ views: [NSView], spacing: CGFloat = 16, stackBelow: CGFloat = 500) {
        let h = NSStackView(views: views)
        h.spacing = spacing
        stack.addArrangedSubview(h)
        onWidthChange { [weak h] width in
            h?.orientation = width < stackBelow ? .vertical : .horizontal
            h?.alignment = width < stackBelow ? .leading : .top
        }
    }
}

/// Draws a CGImage scaled to fit (never upscaled beyond 8x; pixel art stays crisp) over a
/// checkerboard where the image is transparent. Optional animation via ImageIO
/// (`CGAnimateImageDataWithBlock`, APNG/GIF) that stops when the view leaves its window.
final class ImageCanvasView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    var checkerboard = true
    var allowUpscale = true
    /// Fit the image above the room a floating cluster needs at the bottom of a canvas this size.
    var keepsClearOfCluster = false { didSet { needsDisplay = true } }
    private var animationStopped = false
    private var hadWindow = false

    init(image: CGImage?) {
        self.image = image
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Plays the file's frames with the file's own loop count (0 in the file = forever). Passing
    /// kCGImageAnimationLoopCount: 0 here would NOT mean "forever": it stops after one pass.
    func animate(data: Data) {
        CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, image, stop in
            guard let self, !self.animationStopped else { stop.pointee = true; return }
            self.image = image
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { hadWindow = true } else if hadWindow { animationStopped = true }
    }

    func imageRect() -> CGRect {
        guard let image else { return .zero }
        let iw = CGFloat(image.width), ih = CGFloat(image.height)
        guard iw > 0, ih > 0 else { return .zero }
        let bottom = keepsClearOfCluster ? FloatingCluster.canvasInset(for: bounds.size) : 0
        let room = CGRect(x: 0, y: bottom, width: bounds.width, height: max(0, bounds.height - bottom))
        var scale = min(room.width / iw, room.height / ih)
        if !allowUpscale { scale = min(scale, 1) }
        scale = min(scale, 8)
        if scale > 1 { scale = floor(scale) }
        let w = iw * scale, h = ih * scale
        return CGRect(x: room.midX - w / 2, y: room.midY - h / 2, width: w, height: h).integral
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if keepsClearOfCluster { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let image else { return }
        let r = imageRect()
        if checkerboard && image.alphaInfo != .none && image.alphaInfo != .noneSkipLast && image.alphaInfo != .noneSkipFirst {
            Checkerboard.fill(ctx, rect: r)
        }
        ctx.interpolationQuality = CGFloat(image.width) < r.width ? .none : .high
        ctx.draw(image, in: r)
    }
}

enum Checkerboard {
    static func fill(_ ctx: CGContext, rect: CGRect, cell: CGFloat = 8) {
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setFillColor(CGColor(gray: 0.94, alpha: 1))
        ctx.fill(rect)
        ctx.setFillColor(CGColor(gray: 0.82, alpha: 1))
        var y = rect.minY, row = 0
        while y < rect.maxY {
            var x = rect.minX + (row % 2 == 0 ? 0 : cell)
            while x < rect.maxX { ctx.fill(CGRect(x: x, y: y, width: cell, height: cell)); x += cell * 2 }
            y += cell; row += 1
        }
        ctx.restoreGState()
    }
}

/// Keeps helper objects (table data sources, players) alive as long as their view.
enum Retain {
    nonisolated(unsafe) private static var key: UInt8 = 0
    static func attach(_ object: AnyObject, to view: NSView) {
        var list = objc_getAssociatedObject(view, &key) as? [AnyObject] ?? []
        list.append(object)
        objc_setAssociatedObject(view, &key, list, .OBJC_ASSOCIATION_RETAIN)
    }
}
