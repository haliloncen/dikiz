import AppKit
import Core
import RenderKit

/// Comic preview: a page grid; clicking a page opens a simple reader (previous/next, back to
/// the grid). Works without interaction (the grid), gains the reader where clicks arrive. The first
/// pages have their thumbnails at once; the others follow in the background as they are needed.
final class ComicView: BackedView {
    let doc: ArchiveDocument
    let pages: [ArchiveItem]
    private var thumbs: [CGImage?]
    private let header = FlowStack()
    private let gridScroll = NSScrollView()
    private let grid = FlippedView()
    private(set) var tiles: [PageTile] = []
    private(set) var reader: ReaderView?
    private var loader: Task<Void, Never>?
    private var requested = Set<Int>()          // pages whose thumbnail was decoded or tried
    static let tileWidth: CGFloat = 150
    static let maxTiles = 400

    /// Thumbnails of the first pages, as many as fit before `deadline` (nil = not yet).
    static func firstThumbnails(_ doc: ArchiveDocument, _ pages: [ArchiveItem], deadline: Date) -> [CGImage?] {
        var out = [CGImage?](repeating: nil, count: pages.count)
        decode(doc, pages, indices: Array(pages.indices.prefix(24)), deadline: deadline) { i, image in out[i] = image; return true }
        return out
    }

    /// Decodes the thumbnails of some pages: one pass over tar, 7z and RAR (reopening a solid archive
    /// for each page starts from the beginning every time). `found` returns false to stop.
    nonisolated static func decode(_ doc: ArchiveDocument, _ pages: [ArchiveItem], indices: [Int], deadline: Date,
                                   found: (Int, CGImage) -> Bool) {
        let position = Dictionary(indices.map { (pages[$0].index, $0) }, uniquingKeysWith: { a, _ in a })
        try? doc.read(indices.map { pages[$0] }, limit: ArchiveLimits.entryImageBytes, deadline: deadline) { item, entry in
            autoreleasepool {
                guard let i = position[item.index], let image = EntryContent.image(from: entry.data, maxPixels: 360) else { return true }
                return found(i, image)
            }
        }
    }

    init(doc: ArchiveDocument, pages: [ArchiveItem], thumbnails: [CGImage?]) {
        self.doc = doc
        self.pages = pages
        self.thumbs = thumbnails
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        header.addSubview(FlowStack.title(ArchiveSafety.displayName(ComicBook.title(doc))))
        var parts = [L10n.t("Comic book"), doc.formatName, L10n.n(pages.count, "%d pages")]
        if let s = doc.fileSize { parts.append(L10n.bytes(s)) }
        if let w = doc.summary?.rows.first(where: { $0.key == L10n.t("Writer") })?.value { parts.append(w) }
        header.addSubview(FlowStack.facts(parts.joined(separator: " · ")))
        for w in doc.warnings { header.addSubview(Band.make(ArchiveBrowserView.warningText(w), style: ArchiveBrowserView.style(w))) }
        addSubview(header)
        for (i, _) in pages.enumerated() {
            let iv = PageTile(number: i + 1)
            if i < thumbs.count, let image = thumbs[i] { iv.image = image; requested.insert(i) }
            iv.toolTip = L10n.f("Page %d of %d", i + 1, pages.count)
            let click = NSClickGestureRecognizer(target: self, action: #selector(openPage(_:)))
            iv.addGestureRecognizer(click)
            tiles.append(iv)
            grid.addSubview(iv)
            if tiles.count >= Self.maxTiles { break }
        }
        gridScroll.documentView = grid
        gridScroll.hasVerticalScroller = true
        gridScroll.autohidesScrollers = true
        gridScroll.drawsBackground = false
        addSubview(gridScroll)
        gridScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: gridScroll.contentView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
    deinit { loader?.cancel() }

    @objc private func scrolled() { loadMissing() }

    /// Starts decoding thumbnails that are still missing: around the visible part, or all in one pass
    /// when the archive can only be read from the front.
    private func loadMissing() {
        guard loader == nil, requested.count < tiles.count else { return }
        var wanted = tiles.indices.filter { !requested.contains($0) }
        if !doc.isSequential {
            let near = gridScroll.documentVisibleRect.insetBy(dx: 0, dy: -gridScroll.contentSize.height)
            wanted = wanted.filter { tiles[$0].frame.intersects(near) }
        }
        guard !wanted.isEmpty else { return }
        requested.formUnion(wanted)
        let (doc, pages) = (doc, pages)
        loader = Task { [weak self] in
            let images = AsyncStream<(Int, CGImage)> { out in
                let work = Task.detached(priority: .utility) {
                    ComicView.decode(doc, pages, indices: wanted, deadline: Date().addingTimeInterval(60)) { i, image in
                        out.yield((i, image))
                        return !Task.isCancelled
                    }
                    out.finish()
                }
                out.onTermination = { _ in work.cancel() }
            }
            for await (i, image) in images { self?.tiles[i].image = image }
            guard !Task.isCancelled, let self else { return }
            self.loader = nil
            self.loadMissing()                  // scrolled on meanwhile
        }
    }

    override func layout() {
        super.layout()
        let h = header.height(forWidth: bounds.width)
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        gridScroll.frame = CGRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        // Too small for the reader's controls (no way back, no paging): the grid, the preview's static form.
        if reader != nil, !Self.readerFits(gridScroll.frame.size) { closeReader() }
        reader?.frame = gridScroll.frame
        let gap: CGFloat = 14
        let width = gridScroll.contentSize.width
        let cols = max(1, Int((width - gap) / (Self.tileWidth + gap)))
        let tileH = Self.tileWidth * 1.5
        for (i, t) in tiles.enumerated() {
            let r = i / cols, c = i % cols
            t.frame = CGRect(x: gap + CGFloat(c) * (Self.tileWidth + gap), y: gap + CGFloat(r) * (tileH + gap), width: Self.tileWidth, height: tileH)
        }
        let rows = (tiles.count + cols - 1) / cols
        grid.frame = CGRect(x: 0, y: 0, width: width, height: max(gridScroll.contentSize.height, gap + CGFloat(rows) * (tileH + gap)))
        loadMissing()
    }

    @objc private func openPage(_ g: NSClickGestureRecognizer) {
        guard let tile = g.view as? PageTile else { return }
        showReader(at: tile.number - 1)
    }

    /// The reader needs room for its cluster: in a smaller preview it would have no way back to the grid.
    static func readerFits(_ size: CGSize) -> Bool { FloatingCluster.presentation(for: size) != .hidden }

    /// Opens the reader at a page; in a preview too small for its controls the grid stays.
    func showReader(at index: Int) {
        let h = header.height(forWidth: bounds.width)
        guard Self.readerFits(CGSize(width: bounds.width, height: bounds.height - h)) else { return }
        reader?.removeFromSuperview()
        let r = ReaderView(doc: doc, pages: pages, index: index) { [weak self] in self?.closeReader() }
        reader = r
        gridScroll.isHidden = true
        addSubview(r)
        needsLayout = true
        window?.makeFirstResponder(r) // Escape and the arrow keys
    }

    func closeReader() {
        guard let r = reader else { return }
        let hadFocus = window?.firstResponder === r
        r.removeFromSuperview()
        reader = nil
        gridScroll.isHidden = false
        if hadFocus { window?.makeFirstResponder(self) }
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// One page in the grid: the image aspect-fit on a neutral tile, or the page number.
final class PageTile: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    let number: Int
    init(number: Int) { self.number = number; super.init(frame: .zero) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternaryLabelColor.setFill()
        bounds.fill()
        if let img = image {
            let s = CGSize(width: img.width, height: img.height)
            let k = min(bounds.width / s.width, bounds.height / s.height)
            let r = CGRect(x: (bounds.width - s.width * k) / 2, y: (bounds.height - s.height * k) / 2, width: s.width * k, height: s.height * k)
            NSGraphicsContext.current?.cgContext.interpolationQuality = .high
            NSGraphicsContext.current?.cgContext.draw(img, in: r)
            NSColor.separatorColor.setStroke()
            NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
        } else {
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
            let t = "\(number)" as NSString
            let sz = t.size(withAttributes: a)
            t.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: a)
        }
    }
}

/// One page at a time; pages decode off the main thread. Previous, the page number, next and the way
/// back to the grid float in one cluster at the bottom, and the page keeps clear of it. Narrow previews keep
/// previous, next and the grid button (spec 5.3 says previous and next only; without the grid button the
/// reader would be a dead end). Escape goes back to the grid, the arrow keys turn pages.
final class ReaderView: NSView {
    let doc: ArchiveDocument
    let pages: [ArchiveItem]
    private(set) var index: Int
    let image = NSImageView()
    let counter: ClusterLabel
    let prev: ClusterButton
    let next: ClusterButton
    let back: ClusterButton
    let cluster: FloatingCluster
    private let onClose: () -> Void
    private var task: Task<Void, Never>?
    private static let margin: CGFloat = 8

    init(doc: ArchiveDocument, pages: [ArchiveItem], index: Int, onClose: @escaping () -> Void) {
        self.doc = doc; self.pages = pages; self.index = index; self.onClose = onClose
        counter = ClusterLabel("", reserving: Self.counterText(pages.count, of: pages.count))
        prev = ClusterButton(symbol: "chevron.left", label: L10n.t("Previous page"))
        next = ClusterButton(symbol: "chevron.right", label: L10n.t("Next page"))
        back = ClusterButton(symbol: "square.grid.2x2", label: L10n.t("Back to the page grid"))
        cluster = FloatingCluster(label: L10n.t("Page controls"), items: [
            .primary(prev), .secondary(counter), .primary(next), .separator, .primary(back),
        ])
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        for (button, action) in [(prev, #selector(goPrev)), (next, #selector(goNext)), (back, #selector(close))] {
            button.target = self
            button.action = action
        }
        image.imageScaling = .scaleProportionallyUpOrDown
        addSubview(image)
        cluster.install(in: self)
        cluster.onPresentationChange = { [weak self] _ in self?.needsLayout = true }
        load()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    deinit { task?.cancel() }

    /// "3 / 24".
    static func counterText(_ page: Int, of count: Int) -> String { "\(page) / \(count)" }

    override func layout() {
        super.layout()
        // The page runs to the bottom edge, fitted above the cluster.
        let bottom = max(Self.margin, FloatingCluster.canvasInset(for: bounds.size))
        image.frame = CGRect(x: Self.margin, y: Self.margin, width: max(0, bounds.width - 2 * Self.margin),
                             height: max(0, bounds.height - Self.margin - bottom))
    }

    private func load() {
        counter.stringValue = Self.counterText(index + 1, of: pages.count)
        counter.toolTip = L10n.f("Page %d of %d", index + 1, pages.count)
        counter.setAccessibilityLabel(counter.toolTip)
        prev.isEnabled = index > 0
        next.isEnabled = index + 1 < pages.count
        task?.cancel()
        let doc = self.doc, page = pages[index]
        let px = Int(max(bounds.width, bounds.height, 1200) * 2)
        task = Task { [weak self] in
            let img = await Task.detached(priority: .userInitiated) { ComicBook.pageImage(doc, page, maxPixels: px) }.value
            guard !Task.isCancelled, let self else { return }
            self.image.image = img.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }

    /// The page being decoded (tests wait for it).
    var loading: Task<Void, Never>? { task }

    @objc func goPrev() { if index > 0 { index -= 1; load() } }
    @objc func goNext() { if index + 1 < pages.count { index += 1; load() } }
    @objc private func close() { onClose() }

    override var acceptsFirstResponder: Bool { true }
    /// Escape: back to the grid.
    override func cancelOperation(_ sender: Any?) { close() }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow?, .pageUp?: goPrev()
        case .rightArrow?, .pageDown?: goNext()
        default: super.keyDown(with: event)
        }
    }
}
