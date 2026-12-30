import AppKit
import Core
import RenderKit
import TextCore

/// Text view for code: TextKit 2, read-only, no wrapping; draws full-width line tints (diff) and
/// the squares of colour literals (CSS). Both are drawn behind the text, which stays the file's own.
final class CodeTextView: NSTextView {
    var lineIndex: LineIndex?
    var lineTint: ((Int) -> NSColor?)?
    /// Colour literals, ascending. The character before each carries `swatchKern` as extra space.
    var swatches: [CodeDocument.Swatch] = []
    var swatchKern: CGFloat = 0
    var charWidth: CGFloat = 0
    /// Closed blocks; nil when the file has none.
    weak var folding: CodeFolding?
    /// Called when the user moves in the text with the keyboard, the mouse or the find bar.
    var userMoved: (() -> Void)?

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let folding = folding?.hasClosed == true ? folding : nil
        guard lineTint != nil || !swatches.isEmpty || folding != nil, let index = lineIndex else { return }
        CodeTextLayout.enumerateLines(of: self, in: rect, index: index) { line, frame, height, fragment in
            if let c = lineTint?(line) ?? folding?.tint(line: line) {
                c.setFill()
                NSRect(x: rect.minX, y: frame.minY, width: rect.width, height: height).fill()
            }
            if !swatches.isEmpty { drawSwatches(line: line, frame: frame, height: height, fragment: fragment, index: index) }
        }
    }

    private func drawSwatches(line: Int, frame: NSRect, height: CGFloat, fragment: NSTextLayoutFragment, index: LineIndex) {
        let range = index.rangeWithTerminator(of: line)
        var lo = 0, hi = swatches.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if swatches[mid].range.location < range.location { lo = mid + 1 } else { hi = mid }
        }
        while lo < swatches.count, swatches[lo].range.location < NSMaxRange(range) {
            if let box = swatchBox(at: swatches[lo].range.location - range.location, frame: frame, height: height, fragment: fragment) {
                let (r, g, b, a) = swatches[lo].rgba
                let path = NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2)
                NSColor(srgbRed: r, green: g, blue: b, alpha: a).setFill()
                path.fill()
                NSColor.labelColor.withAlphaComponent(0.35).setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }
            lo += 1
        }
    }

    /// The square left of the character at `offset` in its line; nil at the line start (no room).
    private func swatchBox(at offset: Int, frame: NSRect, height: CGFloat, fragment: NSTextLayoutFragment) -> NSRect? {
        guard offset > 0, let text = fragment.textLineFragments.first(where: { NSLocationInRange(offset, $0.characterRange) }) else { return nil }
        // Measured from the end of the literal's first character: the position of the character
        // itself is a caret position, in the middle of the extra space.
        let x = frame.minX + text.typographicBounds.minX + text.locationForCharacter(at: offset + 1).x - charWidth
        let side = min(height, swatchKern) - 3
        return NSRect(x: x - side - 2, y: frame.minY + (height - side) / 2, width: side, height: side)
    }

    override func keyDown(with event: NSEvent) { userMoved?(); super.keyDown(with: event) }
    override func mouseDown(with event: NSEvent) {
        userMoved?()
        if event.clickCount == 1, let folding, let line = folding.markedLine(at: convert(event.locationInWindow, from: nil)) {
            folding.toggle(line: line, nested: event.modifierFlags.contains(.option))
            return
        }
        super.mouseDown(with: event)
    }
    /// The mark of a closed block answers the first click in a panel that is not in front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        guard let event, folding?.markedLine(at: convert(event.locationInWindow, from: nil)) != nil else { return super.acceptsFirstMouse(for: event) }
        return true
    }
    override func mouseMoved(with event: NSEvent) {
        if folding?.markedLine(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set() } else { super.mouseMoved(with: event) }
    }
    /// The find bar searches the text of the view, so closed blocks open first.
    override func performTextFinderAction(_ sender: Any?) {
        userMoved?()
        if (sender as? NSValidatedUserInterfaceItem)?.tag != NSTextFinder.Action.hideFindInterface.rawValue { folding?.openAll() }
        super.performTextFinderAction(sender)
    }

    /// Copies the text of closed blocks too.
    override func writeSelection(to board: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let text = folding?.selectedText() else { return super.writeSelection(to: board, types: types) }
        // AppKit still asks under the name of the days before UTIs.
        let isRich = types.contains { $0 == .rtf || $0.rawValue == "NeXT Rich Text Format v1.0 pasteboard type" }
        board.declareTypes(isRich ? [.rtf, .string] : [.string], owner: nil)
        if isRich, let rtf = text.rtf(from: NSRange(location: 0, length: text.length)) { board.setData(rtf, forType: .rtf) }
        return board.setString(text.string, forType: .string)
    }

    override func copy(_ sender: Any?) {
        guard folding?.hasClosed == true, selectedRange().length > 0 else { return super.copy(sender) }
        _ = writeSelection(to: .general, types: writablePasteboardTypes)
    }
}

enum CodeTextLayout {
    /// Calls `body(line, fragmentFrameInView, firstLineHeight, fragment)` for each laid-out paragraph that
    /// intersects `rect` (text view coordinates); `line` is the document's, whatever is closed above it.
    /// Starts at the fragment under the top edge, so big documents are never laid out from the beginning.
    @MainActor
    static func enumerateLines(of textView: NSTextView, in rect: NSRect, index: LineIndex,
                               _ body: (Int, NSRect, CGFloat, NSTextLayoutFragment) -> Void) {
        guard let tlm = textView.textLayoutManager, let tcs = textView.textContentStorage else { return }
        let origin = textView.textContainerOrigin
        let docStart = tlm.documentRange.location
        let top = CGPoint(x: 0, y: max(0, rect.minY - origin.y))
        guard let start = tlm.textLayoutFragment(for: top)?.rangeInElement.location
            ?? tlm.textViewportLayoutController.viewportRange?.location else { return }
        let length = textView.textStorage?.length ?? 0, folding = (textView as? CodeTextView)?.folding
        var bottom = -CGFloat.greatestFiniteMagnitude
        tlm.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { frag in
            var f = frag.layoutFragmentFrame
            // Below the visible part a line can still have its place from before blocks were closed or opened.
            if f.minY < bottom - 1 { return false }
            bottom = f.maxY
            f.origin.x += origin.x
            f.origin.y += origin.y
            if f.minY > rect.maxY { return false }
            let offset = tcs.offset(from: docStart, to: frag.rangeInElement.location)
            if offset < length || (offset == 0 && length == 0) {
                let h = frag.textLineFragments.first?.typographicBounds.height ?? f.height
                body(index.line(containing: folding?.documentOffset(offset) ?? offset), f, h, frag)
            }
            return true
        }
    }
}

/// Left of the code: line numbers and the arrows that close and open blocks, or one of the two. A plain
/// view instead of NSRulerView: modern scroll views overlap rulers with the content (the first columns
/// would start under the ruler).
final class GutterView: NSView {
    weak var codeView: CodeTextView?
    var numbers: CodeDocument.LineNumbers = .source
    /// Room for the arrows, also while the blocks are still looked for.
    var hasArrows = false
    static let arrowWidth: CGFloat = 14
    private var isPointerInside = false { didSet { if isPointerInside != oldValue { needsDisplay = true } } }
    let palette: CodePalette
    private let labelFont: NSFont
    private let labelAttributes: [NSAttributedString.Key: Any]
    private var widthConstraint: NSLayoutConstraint!

    init(codeView: CodeTextView, palette: CodePalette) {
        self.codeView = codeView
        self.palette = palette
        self.labelFont = NSFont.monospacedDigitSystemFont(ofSize: max(8, palette.font.pointSize - 1), weight: .regular)
        self.labelAttributes = [.font: labelFont, .foregroundColor: palette.lineNumber]
        super.init(frame: .zero)
        clipsToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        widthConstraint = widthAnchor.constraint(equalToConstant: 40)
        widthConstraint.isActive = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// `maxNumber` nil: no line numbers, only arrows.
    func updateWidth(maxNumber: Int?) {
        var width: CGFloat = hasArrows ? Self.arrowWidth : 0
        if let maxNumber {
            let digits = max(3, String(max(1, maxNumber)).count)
            width += ceil((String(repeating: "8", count: digits) as NSString).size(withAttributes: [.font: labelFont]).width + 18)
        } else {
            width += 4
        }
        widthConstraint.constant = width
        needsDisplay = true
    }

    func label(for line: Int) -> String? {
        switch numbers {
        case .source: return String(line + 1)
        case .none: return nil
        case let .mapped(source, continuation):
            guard line < source.count else { return nil }
            return continuation[line] ? "·" : String(source[line] + 1)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        palette.gutterBackground.setFill()
        bounds.fill()
        palette.lineNumber.withAlphaComponent(0.25).setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
        guard let tv = codeView, let index = tv.lineIndex else { return }
        let labelHeight = labelFont.ascender - labelFont.descender
        let width = bounds.width - (hasArrows ? Self.arrowWidth - 4 : 0)
        let folding = hasArrows ? tv.folding : nil
        CodeTextLayout.enumerateLines(of: tv, in: tv.visibleRect, index: index) { line, frame, lineHeight, _ in
            let y = self.convert(NSPoint(x: 0, y: frame.minY), from: tv).y
            if let folding, let fold = folding.state.fold(onLine: line) {
                self.drawArrow(closed: folding.state.isClosed(fold), middle: y + lineHeight / 2)
            }
            guard let s = self.label(for: line) else { return }
            let size = (s as NSString).size(withAttributes: self.labelAttributes)
            (s as NSString).draw(at: NSPoint(x: width - 9 - size.width, y: y + max(0, (lineHeight - labelHeight) / 2)),
                                 withAttributes: self.labelAttributes)
        }
    }

    // MARK: Arrows

    /// Closed blocks stand out; the arrows of open ones are quiet until the pointer comes near.
    private func drawArrow(closed: Bool, middle: CGFloat) {
        let x = bounds.maxX - 1 - Self.arrowWidth / 2, a: CGFloat = 3.2, b: CGFloat = 1.7
        let path = NSBezierPath()
        if closed {
            path.move(to: NSPoint(x: x - b, y: middle - a)); path.line(to: NSPoint(x: x + b, y: middle)); path.line(to: NSPoint(x: x - b, y: middle + a))
        } else {
            path.move(to: NSPoint(x: x - a, y: middle - b)); path.line(to: NSPoint(x: x, y: middle + b)); path.line(to: NSPoint(x: x + a, y: middle - b))
        }
        path.lineWidth = closed ? 1.6 : 1.3
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        (closed ? palette.foreground : isPointerInside ? palette.secondary : palette.lineNumber).setStroke()
        path.stroke()
    }

    /// The line at `point` when a block begins on it. The whole row counts, the arrow alone is small.
    func foldLine(at point: NSPoint) -> Int? {
        guard hasArrows, let tv = codeView, let folding = tv.folding, folding.hasFolds else { return nil }
        let y = convert(point, to: tv).y
        var found: Int?
        CodeTextLayout.enumerateLines(of: tv, in: NSRect(x: 0, y: y, width: 1, height: 0.1), index: folding.index) { line, frame, _, _ in
            if frame.minY <= y, y < frame.maxY { found = line }
        }
        return found.flatMap { folding.state.fold(onLine: $0) == nil ? nil : $0 }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Quick Look's panel moves when its background is dragged; a press here is meant for the arrows.
    override var mouseDownCanMoveWindow: Bool { !hasArrows }

    override func mouseDown(with event: NSEvent) {
        guard let line = foldLine(at: convert(event.locationInWindow, from: nil)) else { return super.mouseDown(with: event) }
        codeView?.userMoved?()
        codeView?.folding?.toggle(line: line, nested: event.modifierFlags.contains(.option))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) } // the tooltip has one of its own
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isPointerInside = true }
    override func mouseExited(with event: NSEvent) { isPointerInside = false }
    override func mouseMoved(with event: NSEvent) { setCursor(event) }
    override func cursorUpdate(with event: NSEvent) { setCursor(event) }
    private func setCursor(_ event: NSEvent) {
        (foldLine(at: convert(event.locationInWindow, from: nil)) == nil ? NSCursor.arrow : .pointingHand).set()
    }

    // MARK: VoiceOver: one disclosure triangle per visible block

    /// The arrows VoiceOver has been given, by line. It holds no element itself, and its cursor stays on one only while
    /// that is the same object.
    private var arrowElements: [Int: FoldArrowElement] = [:]

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        guard hasArrows, let tv = codeView, let folding = tv.folding else {
            arrowElements = [:]
            return nil
        }
        if arrowElements.values.first.map({ $0.folding !== folding }) ?? false { arrowElements = [:] }
        var arrows: [FoldArrowElement] = []
        CodeTextLayout.enumerateLines(of: tv, in: tv.visibleRect, index: folding.index) { line, frame, height, _ in
            guard let fold = folding.state.fold(onLine: line) else { return }
            let y = self.convert(NSPoint(x: 0, y: frame.minY), from: tv).y
            let arrow = self.arrowElements[line] ?? FoldArrowElement(line: line, folding: folding)
            self.arrowElements[line] = arrow
            arrow.setAccessibilityRole(.disclosureTriangle)
            arrow.setAccessibilityParent(self)
            arrow.setAccessibilityLabel(L10n.foldedLines(self.number(of: line), self.number(of: folding.state.folds[fold].hidden.upperBound - 1)))
            arrow.setAccessibilityDisclosed(!folding.state.isClosed(fold))
            arrow.setAccessibilityValue(folding.state.isClosed(fold) ? 0 : 1)
            // Parent space is not flipped.
            arrow.setAccessibilityFrameInParentSpace(NSRect(x: self.bounds.maxX - Self.arrowWidth, y: self.bounds.height - y - height, width: Self.arrowWidth, height: height))
            arrows.append(arrow)
        }
        return arrows
    }

    /// The arrows VoiceOver knows follow their lines when these move.
    func moveArrowElements() {
        if !arrowElements.isEmpty { _ = accessibilityChildren() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        moveArrowElements()
    }

    /// The number a line has in the file.
    private func number(of line: Int) -> Int {
        if case let .mapped(source, _) = numbers, line < source.count { return source[line] + 1 }
        return line + 1
    }
}

/// A block's arrow for VoiceOver.
private final class FoldArrowElement: NSAccessibilityElement {
    private let line: Int
    private(set) weak var folding: CodeFolding?

    init(line: Int, folding: CodeFolding) {
        self.line = line
        self.folding = folding
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        MainActor.assumeIsolated { folding?.toggle(line: line) ?? false }
    }
}

/// The code preview: header (chips for language, encoding, line endings, size, notes; Show/Hide values),
/// the coloured text with line numbers and, for some types, a summary panel (scene tree, outline, ...).
public final class CodePreviewView: NSView {
    public private(set) var document: CodeDocument
    public let textView: NSTextView
    public let palette: CodePalette
    let scrollView: NSScrollView
    let codeView: CodeTextView
    let showLineNumbers: Bool
    private(set) var gutter: GutterView?
    private(set) var folding: CodeFolding?
    private var foldScan: Task<Void, Never>?
    private(set) var foldButton: InlineControl?
    /// Plain content over the palette background, not glass: the Quick Look panel's toolbar is right above.
    let header = PreviewHeader()
    private var summaryScroll: NSScrollView?
    private var colouring: ColouringController?
    private var revealButton: InlineControl?
    private var observers: [NSObjectProtocol] = []
    /// Cut logs open at their end and stay there while Quick Look sizes the panel, until the user
    /// moves in the text.
    private(set) var followsEnd = false
    private var isScrollingToEnd = false

    /// `prepared` comes from `CodePreview.prepare` (built off the main thread).
    init(prepared: PreparedCode, showLineNumbers: Bool) {
        document = prepared.document
        palette = prepared.palette
        self.showLineNumbers = showLineNumbers
        scrollView = NSScrollView()
        codeView = CodeTextView(usingTextLayoutManager: true)
        textView = codeView
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        buildLayout()
        show(prepared)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        foldScan?.cancel()
    }

    /// True once every line that will ever be coloured has its colours (tests).
    public var isFullyColoured: Bool { colouring?.isComplete ?? true }

    /// Colours everything now, on the calling (main) thread (tests and goldens).
    public func colourAllNow() { colouring?.colourAllNow() }

    // MARK: Layout

    private func buildLayout() {
        header.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = palette.background

        let tv = codeView
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = false
        tv.usesRuler = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.drawsBackground = true
        tv.backgroundColor = palette.background
        tv.textContainerInset = NSSize(width: 6, height: 6)
        // No wrapping. A horizontally resizable text view would lay out the whole document to
        // find its width (~450 ms per MB), so the width is computed from the text instead.
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.autoresizingMask = []
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.lineFragmentPadding = 4
        tv.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        scrollView.documentView = tv

        addSubview(header)
        let content = NSStackView()
        content.orientation = .horizontal
        content.spacing = 0
        content.distribution = .fill
        content.alignment = .height
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(scrollView)
        addSubview(content)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: header.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        contentStack = content

        scrollView.contentView.postsBoundsChangedNotifications = true
        tv.postsFrameChangedNotifications = true
        tv.userMoved = { [weak self] in self?.followsEnd = false }
        func observe(_ name: Notification.Name, _ object: NSView, _ body: @escaping @MainActor (CodePreviewView) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { body(self) } }
            })
        }
        observe(NSView.boundsDidChangeNotification, scrollView.contentView) { $0.didScroll() }
        // TextKit corrects its estimate of the text height while it lays out.
        observe(NSView.frameDidChangeNotification, tv) { $0.scrollToEndIfFollowing() }
        observe(NSScrollView.willStartLiveScrollNotification, scrollView) { $0.followsEnd = false }
        observe(NSScrollView.didLiveScrollNotification, scrollView) { $0.followsEnd = false }
    }

    private var contentStack: NSStackView?

    /// The palette background shows behind the header.
    public override func draw(_ dirtyRect: NSRect) {
        palette.background.setFill()
        dirtyRect.fill()
    }

    private func didScroll() {
        gutter?.needsDisplay = true
        gutter?.moveArrowElements()
        colouring?.visibleRegionChanged()
    }

    public override func layout() {
        super.layout()
        updateTextWidth()
        scrollToEndIfFollowing()
        colouring?.visibleRegionChanged()
    }

    private func scrollToEndIfFollowing() {
        guard followsEnd, !isScrollingToEnd, let tlm = codeView.textLayoutManager else { return }
        isScrollingToEnd = true
        defer { isScrollingToEnd = false }
        // Laying out the last lines can move the end once more, so look again.
        for _ in 0..<4 {
            tlm.ensureLayout(for: NSTextRange(location: tlm.documentRange.endLocation))
            codeView.scrollToEndOfDocument(nil)
            tlm.textViewportLayoutController.layoutViewport()
            let clip = scrollView.contentView
            if clip.bounds.maxY >= codeView.frame.maxY - 1 || clip.bounds.height >= codeView.frame.height { break }
        }
    }

    private var neededWidth: CGFloat = 0
    /// Room for the marks of closed blocks, outside the text container.
    private var markWidth: CGFloat = 0

    private func updateTextWidth() {
        let width = max(scrollView.contentSize.width, neededWidth, markWidth)
        if abs(codeView.frame.width - width) > 0.5 { codeView.setFrameSize(NSSize(width: width, height: codeView.frame.height)) }
    }

    /// Width of the widest line; column count × digit width (wide glyphs already count double).
    private func setNeededWidth(columns: Int, extra: CGFloat) {
        let charWidth = ("0" as NSString).size(withAttributes: [.font: palette.font]).width
        codeView.charWidth = charWidth
        neededWidth = ceil(extra + CGFloat(columns + 2) * charWidth + codeView.textContainerInset.width * 2 + 2 * (codeView.textContainer?.lineFragmentPadding ?? 0))
        codeView.textContainer?.containerSize = NSSize(width: neededWidth, height: CGFloat.greatestFiniteMagnitude)
        updateTextWidth()
    }

    // MARK: Content

    func show(_ prepared: PreparedCode) {
        // The same file again with its values shown or hidden: closed blocks stay closed.
        let closedBefore = folding.flatMap { $0.hasClosed ? ($0.state, $0.topSpot()) : nil }
        foldScan?.cancel()
        folding?.detach()
        folding = nil
        document = prepared.document
        let doc = prepared.document
        codeView.lineIndex = prepared.index

        // Header: the language chip is the accent one, warnings and notes keep the emphasis.
        header.chips = doc.chips.map { HeaderChip($0.text, tone: $0.emphasis ? .accent : .neutral, toolTip: $0.text) }
        if doc.hasMaskableValues, doc.source != nil {
            let b = InlineControl(title: doc.valuesMasked ? L10n.showValues : L10n.hideValues) { [weak self] in self?.toggleValues() }
            revealButton = b
        } else {
            revealButton = nil
        }
        updateControls()

        // Text.
        let storage = NSMutableAttributedString(string: doc.text, attributes: palette.baseAttributes)
        codeView.swatches = doc.swatches
        codeView.swatchKern = prepared.swatchKern
        for swatch in doc.swatches where swatch.range.location > 0 {
            storage.addAttribute(.kern, value: prepared.swatchKern, range: NSRange(location: swatch.range.location - 1, length: 1))
        }
        codeView.textContentStorage?.performEditingTransaction {
            codeView.textStorage?.setAttributedString(storage)
        }
        setNeededWidth(columns: prepared.maxColumns, extra: CGFloat(prepared.maxSwatchesPerLine) * prepared.swatchKern)
        codeView.lineTint = doc.isDiff ? diffTint(doc.diffLines) : nil

        // Line numbers.
        let wantsNumbers: Bool = {
            guard showLineNumbers else { return false }
            if case .none = doc.lineNumbers { return false }
            return true
        }()
        var lastNumber: Int?
        if wantsNumbers {
            if case let .mapped(source, _) = doc.lineNumbers { lastNumber = (source.last ?? 0) + 1 } else { lastNumber = prepared.index.count }
        }
        updateGutter(numbers: wantsNumbers ? doc.lineNumbers : .none, lastNumber: lastNumber, arrows: prepared.folds.map { !$0.isEmpty } ?? true)

        // Summary panel.
        summaryScroll?.removeFromSuperview()
        summaryScroll = nil
        if !doc.summary.isEmpty, let content = contentStack {
            let s = makeSummary(doc.summary)
            content.addArrangedSubview(s)
            s.widthAnchor.constraint(equalTo: content.widthAnchor, multiplier: 0.3).isActive = true
            s.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
            summaryScroll = s
        }

        // Colours.
        colouring = ColouringController(prepared: prepared, textView: codeView)
        colouring?.start()

        // Blocks to close.
        markWidth = 0
        if let folds = prepared.folds {
            install(folds, prepared: prepared, closed: closedBefore)
        } else {
            foldScan = Task.detached(priority: .userInitiated) { [weak self] in
                let folds = prepared.findFolds { Task.isCancelled }
                await self?.finishScan(folds, prepared: prepared, closed: closedBefore, lastNumber: lastNumber)
            }
        }


        followsEnd = doc.scrollToEnd
        if followsEnd { DispatchQueue.main.async { [weak self] in self?.scrollToEndIfFollowing() } }
        gutter?.needsDisplay = true
    }

    private func updateGutter(numbers: CodeDocument.LineNumbers, lastNumber: Int?, arrows: Bool) {
        guard lastNumber != nil || arrows else {
            gutter?.removeFromSuperview()
            gutter = nil
            return
        }
        let g = gutter ?? GutterView(codeView: codeView, palette: palette)
        g.numbers = numbers
        g.hasArrows = arrows
        g.toolTip = arrows ? L10n.foldHint : nil
        g.updateWidth(maxNumber: lastNumber)
        guard gutter == nil else { return }
        contentStack?.insertArrangedSubview(g, at: 0)
        g.heightAnchor.constraint(equalTo: scrollView.heightAnchor).isActive = true
        gutter = g
    }

    private func updateControls() {
        var controls: [NSView] = []
        if let folding {
            let button = InlineControl(title: folding.hasClosed ? L10n.unfoldAll : L10n.foldAll) { [weak self] in self?.folding?.toggleAll() }
            foldButton = button
            controls.append(button)
        } else {
            foldButton = nil
        }
        if let revealButton { controls.append(revealButton) }
        header.accessories = controls
    }

    // MARK: Folding

    private func finishScan(_ folds: [Fold], prepared: PreparedCode, closed: (FoldState, CodeFolding.Spot?)?, lastNumber: Int?) {
        guard !Task.isCancelled else { return }
        if folds.isEmpty { updateGutter(numbers: gutter?.numbers ?? .none, lastNumber: lastNumber, arrows: false) }
        install(folds, prepared: prepared, closed: closed)
    }

    private func install(_ folds: [Fold], prepared: PreparedCode, closed: (FoldState, CodeFolding.Spot?)?) {
        guard !folds.isEmpty else { return }
        let folding = CodeFolding(folds: folds, index: prepared.index, palette: palette, codeView: codeView)
        self.folding = folding
        folding.finishColours = { [weak self] in self?.colouring?.colourAllNow() }
        folding.changed = { [weak self] in self?.foldsChanged() }
        if let closed { folding.adopt(closed.0, at: closed.1) }
        updateControls()
        gutter?.needsDisplay = true
    }

    private func foldsChanged() {
        guard let folding else { return }
        // The find bar looks for matches in the text as it was; ⌘F opens the blocks and begins anew.
        if folding.hasClosed, scrollView.isFindBarVisible {
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.hideFindInterface.rawValue
            codeView.performTextFinderAction(item)
        }
        let columns = folding.neededColumns()
        markWidth = columns == 0 ? 0 : ceil(CGFloat(columns + 2) * codeView.charWidth + codeView.textContainerInset.width * 2 + 2 * (codeView.textContainer?.lineFragmentPadding ?? 0))
        updateTextWidth()
        // The same button with its new name: the keyboard may be on it.
        let title = folding.hasClosed ? L10n.unfoldAll : L10n.foldAll
        if let foldButton, foldButton.title != title {
            foldButton.title = title
            foldButton.invalidateIntrinsicContentSize()
        }
        gutter?.moveArrowElements()
        gutter?.needsDisplay = true
    }

    /// Waits for the blocks of a longer file (tests).
    func waitForFolds() async { await foldScan?.value }

    /// Whether the line-number gutter is shown (tests).
    public var showsLineNumbers: Bool {
        guard let gutter else { return false }
        if case .none = gutter.numbers { return false }
        return true
    }

    private func diffTint(_ lines: [DiffStats.LineKind]) -> (Int) -> NSColor? {
        let added = palette.insertedLine, deleted = palette.deletedLine, hunk = palette.hunkLine
        return { line in
            guard line < lines.count else { return nil }
            switch lines[line] {
            case .added: return added
            case .deleted: return deleted
            case .hunk: return hunk
            case .other, .header, .context: return nil
            }
        }
    }

    private func makeSummary(_ sections: [CodeDocument.SummarySection]) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = true
        scroll.backgroundColor = palette.gutterBackground
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = true
        tv.backgroundColor = palette.gutterBackground
        tv.textContainerInset = NSSize(width: 10, height: 10)
        let out = NSMutableAttributedString()
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: palette.secondary]
        let rowFont = NSFont.monospacedSystemFont(ofSize: max(9, palette.font.pointSize - 1), weight: .regular)
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        let rowAttrs: [NSAttributedString.Key: Any] = [.font: rowFont, .foregroundColor: palette.foreground, .paragraphStyle: p]
        for (i, section) in sections.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n", attributes: rowAttrs)) }
            out.append(NSAttributedString(string: section.title.uppercasedHeader(turkish: L10n.turkish) + "\n", attributes: titleAttrs))
            out.append(NSAttributedString(string: section.rows.joined(separator: "\n") + "\n", attributes: rowAttrs))
        }
        tv.textStorage?.setAttributedString(out)
        tv.setAccessibilityLabel(L10n.summary)
        return scroll
    }

    private func toggleValues() {
        guard let source = document.source else { return }
        let masked = !document.valuesMasked
        let doc = CodeDocument.prepare(decoded: source, fileName: document.fileName, catalogEntryID: document.catalogEntryID,
                                       maskEnvValues: masked, maskVPNKeys: masked, isLog: document.isLog)
        show(CodePreview.prepare(doc, palette: palette))
    }

    /// Whether the control that shows and hides values is there (tests).
    public var hasRevealControl: Bool { revealButton != nil }

    /// Test hook: presses the reveal control.
    public func toggleEnvValuesForTesting() { toggleValues() }
}

/// The document in pieces that are coloured at once: at most 400 lines and, unless one line is
/// longer, `maxLength` characters (broken-up and wrapped files have long lines).
struct ColourChunks: Sendable {
    static let maxLines = 400
    static let maxLength = 16 * 1_024
    /// First line of every chunk, then the line count.
    private let starts: [Int]

    init(_ index: LineIndex) {
        var starts = [0]
        index.starts.withUnsafeBufferPointer { lines in // a broken-up file can have a million lines
            var first = 0, line = 1
            while line < lines.count {
                if line - first >= Self.maxLines || lines[line] - lines[first] >= Self.maxLength {
                    starts.append(line)
                    first = line
                }
                line += 1
            }
        }
        self.starts = starts + [index.count]
    }

    var count: Int { starts.count - 1 }
    func lines(_ chunk: Int) -> Range<Int> { starts[chunk]..<starts[chunk + 1] }

    func chunk(containing line: Int) -> Int {
        var lo = 0, hi = count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= line { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
}

/// Applies colours to the text view: synchronously for the first screen, then either the whole
/// document in background chunks (≤ 2 MB) or only what scrolls into view (larger files).
@MainActor
final class ColouringController {
    let colourer: Colourer
    let overlays: [StyledRun]
    let mode: CodeDocument.ColourMode
    weak var textView: NSTextView?
    private var done = IndexSet()
    private var pending = IndexSet()
    private let chunks: ColourChunks
    private let queue = DispatchQueue(label: "works.halil.dikiz.code.colour", qos: .userInitiated)
    private var generation = 0
    private static var generationCounter = 0

    init(prepared: PreparedCode, textView: NSTextView) {
        colourer = prepared.colourer
        overlays = prepared.overlays
        mode = prepared.document.colourMode
        self.textView = textView
        chunks = prepared.chunks
        Self.generationCounter += 1
        generation = Self.generationCounter
        if let first = prepared.firstChunkRuns {
            apply(first, chunk: 0)
        }
    }

    var isComplete: Bool {
        switch mode {
        case .none: return true
        case .full, .visibleOnly: return done.count >= chunks.count
        }
    }

    func start() {
        switch mode {
        case .none:
            apply([], chunk: nil)
        case .full:
            for c in 0..<chunks.count where !done.contains(c) { schedule(c) }
        case .visibleOnly:
            visibleRegionChanged()
            let colourer = self.colourer
            let lines = colourer.lineCount
            queue.async { colourer.prepareCheckpoints(upTo: lines) }
        }
    }

    func visibleRegionChanged() {
        guard mode == .visibleOnly, let tv = textView, let tlm = tv.textLayoutManager, let tcs = tv.textContentStorage,
              let viewport = tlm.textViewportLayoutController.viewportRange else { return }
        let docStart = tlm.documentRange.location
        let a = tcs.offset(from: docStart, to: viewport.location)
        let b = tcs.offset(from: docStart, to: viewport.endLocation)
        let first = chunks.chunk(containing: colourer.index.line(containing: a))
        let last = chunks.chunk(containing: colourer.index.line(containing: max(a, b)))
        for c in max(0, first - 1)...min(chunks.count - 1, last + 1) where !done.contains(c) && !pending.contains(c) {
            schedule(c)
        }
    }

    private func schedule(_ chunk: Int) {
        pending.insert(chunk)
        let colourer = self.colourer
        let lines = chunks.lines(chunk)
        queue.async { [weak self] in
            let runs = colourer.runs(lines: lines)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pending.remove(chunk)
                    self.apply(runs, chunk: chunk)
                }
            }
        }
    }

    func colourAllNow() {
        guard mode != .none else { return }
        for c in 0..<chunks.count where !done.contains(c) {
            apply(colourer.runs(lines: chunks.lines(c)), chunk: c)
        }
    }

    /// Applies syntax runs of a chunk plus overlays (ANSI colours, diff corrections) in the same range.
    /// `chunk == nil` applies every overlay (uncoloured documents).
    private func apply(_ runs: [StyledRun], chunk: Int?) {
        if let chunk {
            if done.contains(chunk) { return }
            done.insert(chunk)
        }
        guard let tv = textView, let storage = tv.textStorage else { return }
        let length = storage.length
        var range = NSRange(location: 0, length: length)
        if let chunk {
            let index = colourer.index
            let lines = chunks.lines(chunk)
            guard !lines.isEmpty else { return }
            let start = index.starts[lines.lowerBound]
            let end = lines.upperBound < index.count ? index.starts[lines.upperBound] : length
            range = NSRange(location: start, length: max(0, min(end, length) - start))
        }
        let overlaysHere = overlayRuns(in: range)
        if runs.isEmpty && overlaysHere.isEmpty { return }
        tv.textContentStorage?.performEditingTransaction {
            storage.beginEditing()
            for r in runs where NSMaxRange(r.range) <= length { storage.addAttributes(r.attributes, range: r.range) }
            for r in overlaysHere where NSMaxRange(r.range) <= length { storage.addAttributes(r.attributes, range: r.range) }
            storage.endEditing()
        }
    }

    private func overlayRuns(in range: NSRange) -> ArraySlice<StyledRun> {
        guard !overlays.isEmpty else { return [] }
        var lo = 0, hi = overlays.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if overlays[mid].range.location < range.location { lo = mid + 1 } else { hi = mid }
        }
        var end = lo
        let limit = NSMaxRange(range)
        while end < overlays.count && overlays[end].range.location < limit { end += 1 }
        return overlays[lo..<end]
    }
}
