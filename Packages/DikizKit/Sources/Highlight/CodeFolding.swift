import AppKit
import TextCore

/// Closes and opens blocks in the text view. As in VS Code, the view then holds only the lines that are
/// shown: TextKit can leave out paragraphs too, but it looks at every hidden one again and again, which
/// takes seconds in a long file. `document` keeps the whole text; offsets and lines everywhere else are
/// those of the document, this class translates.
@MainActor
final class CodeFolding: NSObject {
    private(set) var state: FoldState { didSet { generation += 1 } }
    /// Counts the changes; marks measured before the last one are out of date.
    private(set) var generation = 0
    let index: LineIndex
    let palette: CodePalette
    private weak var codeView: CodeTextView?
    private let fragments = FoldLines()
    /// The whole text with its colours; nil while everything is open and the view has it.
    private var document: NSAttributedString?
    /// The hidden UTF-16 ranges, ascending and apart from each other, and how many characters are hidden before each.
    private var hidden: [Range<Int>] = []
    private var hiddenBefore: [Int] = []
    /// Called before the first block closes: colours still on their way go to the whole text.
    var finishColours: (() -> Void)?
    /// Called after blocks were closed or opened.
    var changed: (() -> Void)?

    init(folds: [Fold], index: LineIndex, palette: CodePalette, codeView: CodeTextView) {
        state = FoldState(folds)
        self.index = index
        self.palette = palette
        self.codeView = codeView
        super.init()
        // The first lines may have been laid out before their blocks were known, and in a long file one may have scrolled by then.
        let clip = codeView.enclosingScrollView?.contentView
        let line = (clip?.bounds.minY ?? 0) > 0 ? topLine() : nil
        let place = line.flatMap(top(of:)).map { $0 - (clip?.bounds.minY ?? 0) }
        fragments.folding = self
        codeView.textLayoutManager?.delegate = fragments
        codeView.folding = self
        if let tlm = codeView.textLayoutManager { tlm.invalidateLayout(for: tlm.documentRange) }
        codeView.needsLayout = true
        if let line, let place, let clip { keep(line, at: place, in: clip, isLaidOut: false) }
    }

    func detach() {
        guard let codeView, codeView.folding === self else { return }
        codeView.textLayoutManager?.delegate = nil
        codeView.folding = nil
    }

    var hasFolds: Bool { !state.folds.isEmpty }
    var hasClosed: Bool { !state.closed.isEmpty }

    // MARK: Offsets

    /// Offset in the document of a character of the view. Where lines are hidden it is that of the next
    /// line shown, so a selection from a closed block's line to the next one includes the block.
    func documentOffset(_ shown: Int) -> Int {
        var lo = 0, hi = hidden.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if hidden[mid].lowerBound - hiddenBefore[mid] <= shown { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? shown : shown + hiddenBefore[lo - 1] + hidden[lo - 1].count
    }

    /// Offset in the view; for a hidden character, where the next line shown begins.
    private func shownOffset(_ offset: Int) -> Int {
        var lo = 0, hi = hidden.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if hidden[mid].lowerBound <= offset { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? offset : max(offset, hidden[lo - 1].upperBound) - hiddenBefore[lo - 1] - hidden[lo - 1].count
    }

    /// The document's text from the first to the last selected character, closed blocks included.
    func selectedText() -> NSAttributedString? {
        guard let document, let selection = codeView?.selectedRange(), selection.length > 0 else { return nil }
        let start = documentOffset(selection.location), end = documentOffset(NSMaxRange(selection))
        return document.attributedSubstring(from: NSRange(location: start, length: end - start))
    }

    // MARK: Changes

    /// Closes or opens the block that begins on `line`; false when none does.
    @discardableResult
    func toggle(line: Int, nested: Bool = false) -> Bool {
        guard let fold = state.fold(onLine: line) else { return false }
        change(keeping: line) { $0.toggle(fold, nested: nested) }
        return true
    }

    /// Closes all blocks, or opens them when any is closed. The line at the top stays there, or the
    /// block that hides it now.
    func toggleAll() {
        change(keeping: topLine()) { if $0.closed.isEmpty { $0.closeAll() } else { $0.openAll() } }
    }

    func openAll() {
        if hasClosed { change(keeping: topLine()) { $0.openAll() } }
    }

    /// Closes what was closed in the same file before its text was prepared again.
    func adopt(_ other: FoldState) {
        if !other.closed.isEmpty { change(keeping: nil) { $0.adopt(other) } }
    }

    /// Changes the state and the lines in the view; `line` keeps its place on the screen.
    private func change(keeping line: Int?, _ body: (inout FoldState) -> Void) {
        guard let codeView, let storage = codeView.textStorage, let content = codeView.textContentStorage, let tlm = codeView.textLayoutManager else { return }
        let clip = codeView.enclosingScrollView?.contentView
        let place = line.flatMap(top(of:)).map { $0 - (clip?.bounds.minY ?? 0) }
        let selection = codeView.selectedRange()
        let selected = documentOffset(selection.location)..<documentOffset(NSMaxRange(selection))
        let closedBefore = state.closed
        body(&state)
        let changedFolds = state.closed.symmetricDifference(closedBefore)
        guard !changedFolds.isEmpty else { return }
        if document == nil {
            finishColours?()
            document = NSAttributedString(attributedString: storage)
        }
        let isSmall = replaceText(storage, content)
        if document != nil, hidden.isEmpty { document = nil }
        // The marks belong to lines whose own text did not change.
        for fold in changedFolds where isSmall {
            guard state.hiddenRange(containing: state.folds[fold].line) == nil else { continue }
            let start = shownOffset(index.starts[state.folds[fold].line])
            if let a = content.location(tlm.documentRange.location, offsetBy: start), let range = NSTextRange(location: a, end: content.location(a, offsetBy: 1)) {
                tlm.invalidateLayout(for: range)
            }
        }
        // Also without a selected character: Shift-click and the arrow keys go on from there.
        let start = shownOffset(selected.lowerBound)
        codeView.setSelectedRange(NSRange(location: start, length: shownOffset(selected.upperBound) - start))
        tlm.textViewportLayoutController.layoutViewport()
        changed?()
        if let line, let place, let clip {
            keep(state.hiddenRange(containing: line).map { $0.lowerBound - 1 } ?? line, at: place, in: clip, isLaidOut: isSmall)
        }
        codeView.needsDisplay = true
        NSAccessibility.post(element: codeView, notification: .layoutChanged)
    }

    /// Scrolls a shown line to its place on the screen. `isLaidOut`: the lines before it kept their layout.
    private func keep(_ line: Int, at place: CGFloat, in clip: NSClipView, isLaidOut: Bool) {
        guard let codeView, let content = codeView.textContentStorage, let tlm = codeView.textLayoutManager else { return }
        let start = shownOffset(index.starts[line])
        if !isLaidOut, line > 0, let location = content.location(tlm.documentRange.location, offsetBy: start) {
            // Up to some thousand lines before this one are laid out now, then all places are exact; for more,
            // TextKit chooses a place near the right one.
            let hiddenLines = state.hidden.prefix { $0.lowerBound <= line }.reduce(0) { $0 + $1.count }
            if line - hiddenLines <= 4_000, let before = NSTextRange(location: tlm.documentRange.location, end: location) {
                tlm.ensureLayout(for: before)
            } else {
                codeView.scrollRangeToVisible(NSRange(location: start, length: 0))
            }
        }
        for _ in 0..<4 { // laying out the lines there can still correct their place
            guard let now = top(of: line), scroll(clip, to: now - place) else { break }
        }
    }

    /// Brings the text of the view in line with the state. True when a short piece was edited in place
    /// and everything before it keeps its layout.
    private func replaceText(_ storage: NSTextStorage, _ content: NSTextContentStorage) -> Bool {
        guard let document else { return true }
        let old = hidden, new = state.hidden.map { lines in
            index.starts[lines.lowerBound]..<(lines.upperBound < index.count ? index.starts[lines.upperBound] : index.length)
        }
        var head = 0, tail = 0
        let common = min(old.count, new.count)
        while head < common, old[head] == new[head] { head += 1 }
        while tail < common - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let oldPart = old[head..<(old.count - tail)], newPart = new[head..<(new.count - tail)]
        let from = min(oldPart.first?.lowerBound ?? .max, newPart.first?.lowerBound ?? .max)
        let to = max(oldPart.last?.upperBound ?? 0, newPart.last?.upperBound ?? 0)
        guard from < to else { return true }
        let start = shownOffset(from), range = NSRange(location: start, length: shownOffset(to) - start)
        hidden = new
        hiddenBefore = []
        hiddenBefore.reserveCapacity(new.count)
        var count = 0
        for range in new { hiddenBefore.append(count); count += range.count }
        if max(range.length, to - from) <= 64 * 1_024 {
            let text = Self.text(of: document, from: from, to: to, without: newPart)
            content.performEditingTransaction { storage.replaceCharacters(in: range, with: text) }
            return true
        }
        // Editing takes ~1 s per MB, because TextKit moves its layout along; a new storage takes some
        // milliseconds and is laid out from what is on the screen.
        content.textStorage = NSTextStorage(attributedString: new.isEmpty ? document : Self.text(of: document, from: 0, to: document.length, without: new[...]))
        return false
    }

    private static func text(of document: NSAttributedString, from: Int, to: Int, without gaps: ArraySlice<Range<Int>>) -> NSAttributedString {
        let text = NSMutableAttributedString()
        text.beginEditing()
        var at = from
        for gap in gaps {
            if gap.lowerBound > at { text.append(document.attributedSubstring(from: NSRange(location: at, length: gap.lowerBound - at))) }
            at = gap.upperBound
        }
        if at < to { text.append(document.attributedSubstring(from: NSRange(location: at, length: to - at))) }
        text.endEditing()
        return text
    }

    /// False when it is there already.
    private func scroll(_ clip: NSClipView, to y: CGFloat) -> Bool {
        guard let codeView else { return false }
        let y = max(0, min(y, codeView.frame.height - clip.bounds.height))
        guard abs(clip.bounds.minY - y) >= 0.5 else { return false }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        codeView.enclosingScrollView?.reflectScrolledClipView(clip)
        codeView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        return true
    }

    /// Top edge of a shown line in the text view.
    private func top(of line: Int) -> CGFloat? {
        guard let codeView, let tlm = codeView.textLayoutManager, let content = codeView.textContentStorage,
              let place = content.location(tlm.documentRange.location, offsetBy: shownOffset(index.starts[line])) else { return nil }
        var top: CGFloat?
        // `textLayoutFragment(for:)` also returns lines that are not laid out, and those are all at 0.
        tlm.enumerateTextLayoutFragments(from: place, options: [.ensuresLayout]) { fragment in
            top = fragment.layoutFragmentFrame.minY + codeView.textContainerOrigin.y
            return false
        }
        return top
    }

    /// The first line in the visible part.
    private func topLine() -> Int? {
        guard let codeView else { return nil }
        var first: Int?
        CodeTextLayout.enumerateLines(of: codeView, in: codeView.visibleRect, index: index) { line, _, _, _ in if first == nil { first = line } }
        return first
    }

    // MARK: The mark of a closed block

    /// Place of the mark, in the coordinates of its line's layout fragment.
    struct Mark {
        /// The capsule with the three dots.
        var dots: CGRect
        /// The end of the block (`}`), drawn after it.
        var tail: NSAttributedString?
        var tailOrigin: CGPoint
        /// All of it; a click here opens the block.
        var bounds: CGRect
    }

    /// The mark after the first line of a closed block; nil for every other line.
    func mark(line: Int, fragment: NSTextLayoutFragment) -> Mark? {
        guard let codeView, let fold = state.fold(onLine: line), state.isClosed(fold), let last = fragment.textLineFragments.first(where: { $0.characterRange.length > 0 }) else { return nil }
        let text = last.typographicBounds, cell = codeView.charWidth
        let height = min(text.height - 2, ceil(palette.font.pointSize * 0.95))
        let dots = CGRect(x: text.maxX + cell * 0.75, y: text.midY - height / 2, width: ceil(cell * 2.5), height: height)
        var mark = Mark(dots: dots, tail: nil, tailOrigin: CGPoint(x: dots.maxX + cell * 0.75, y: text.minY), bounds: dots)
        if let range = state.folds[fold].tail, let tail = document?.attributedSubstring(from: range) {
            mark.tail = tail
            mark.bounds = dots.union(CGRect(x: mark.tailOrigin.x, y: text.minY, width: ceil(tail.size().width), height: text.height))
        }
        return mark
    }

    func tint(line: Int) -> NSColor? {
        state.fold(onLine: line).flatMap { state.isClosed($0) ? palette.foldedLine : nil }
    }

    /// The closed block whose mark is at `point` (text view coordinates).
    func markedLine(at point: NSPoint) -> Int? {
        guard hasClosed, let codeView else { return nil }
        var found: Int?
        CodeTextLayout.enumerateLines(of: codeView, in: NSRect(x: point.x, y: point.y, width: 1, height: 0.1), index: index) { line, frame, _, fragment in
            guard let mark = mark(line: line, fragment: fragment) else { return }
            if mark.bounds.insetBy(dx: -3, dy: -2).offsetBy(dx: frame.minX, dy: frame.minY).contains(point) { found = line }
        }
        return found
    }

    /// Width the text view needs for the marks: a closed line is longer than any line of the file may be.
    func neededColumns() -> Int {
        guard hasClosed, let text = document?.string as NSString? else { return 0 }
        var widest = 0
        for fold in state.closed {
            let f = state.folds[fold]
            if state.hiddenRange(containing: f.line) != nil { continue }
            var columns = LineIndex.maxColumns(text.substring(with: index.contentRange(of: f.line, in: text)) as NSString) + 5
            if let tail = f.tail { columns += LineIndex.maxColumns(text.substring(with: tail) as NSString) }
            widest = max(widest, columns)
        }
        return widest
    }
}

/// Gives the first lines of blocks their own layout fragment.
private final class FoldLines: NSObject, NSTextLayoutManagerDelegate {
    weak var folding: CodeFolding?

    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in element: NSTextElement) -> NSTextLayoutFragment {
        guard let folding, let content = manager.textContentManager, let range = element.elementRange else {
            return NSTextLayoutFragment(textElement: element, range: element.elementRange)
        }
        let line = MainActor.assumeIsolated { () -> Int? in
            let line = folding.index.line(containing: folding.documentOffset(content.offset(from: content.documentRange.location, to: range.location)))
            return folding.state.fold(onLine: line) == nil ? nil : line
        }
        guard let line else { return NSTextLayoutFragment(textElement: element, range: range) }
        return FoldLineFragment(textElement: element, range: range, line: line, folding: folding)
    }
}

/// The first line of a block: draws "… }" behind its text while the block is closed.
private final class FoldLineFragment: NSTextLayoutFragment {
    private let line: Int
    private weak var folding: CodeFolding?
    /// TextKit asks for the bounds again and again while scrolling.
    private var measured: (generation: Int, mark: CodeFolding.Mark)?

    init(textElement: NSTextElement, range: NSTextRange?, line: Int, folding: CodeFolding) {
        self.line = line
        self.folding = folding
        super.init(textElement: textElement, range: range)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private var mark: CodeFolding.Mark? {
        MainActor.assumeIsolated {
            guard let folding else { return nil }
            if let measured, measured.generation == folding.generation { return measured.mark }
            let mark = folding.mark(line: line, fragment: self)
            measured = mark.map { (folding.generation, $0) }
            return mark
        }
    }

    override var renderingSurfaceBounds: CGRect {
        let own = super.renderingSurfaceBounds
        return mark.map { own.union($0.bounds.insetBy(dx: -2, dy: -1)) } ?? own
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        MainActor.assumeIsolated {
            guard let folding, let mark = self.mark else { return }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            let dots = mark.dots.offsetBy(dx: point.x, dy: point.y)
            folding.palette.foldMark.setFill()
            NSBezierPath(roundedRect: dots, xRadius: dots.height / 3, yRadius: dots.height / 3).fill()
            folding.palette.foldDots.setFill()
            let size = max(2, dots.height * 0.2), step = size * 1.9
            for i in -1...1 {
                NSBezierPath(ovalIn: CGRect(x: dots.midX + CGFloat(i) * step - size / 2, y: dots.midY - size / 2, width: size, height: size)).fill()
            }
            mark.tail?.draw(at: CGPoint(x: mark.tailOrigin.x + point.x, y: mark.tailOrigin.y + point.y))
        }
    }
}
