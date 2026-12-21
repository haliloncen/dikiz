import AppKit
import RenderKit

/// The catch-all's document view: a compact header line (encoding, line ending, size, "showing
/// the first N of M") above a scrollable, selectable monospaced text view.
/// Binary files put their format card (title + rows) at the top of the same text, followed
/// by the hex dump, so nothing gets squeezed and everything can be copied.
public final class PlainDocumentView: NSView {
    public let textView: MonospacedTextView
    /// The compact header (chrome kit); content, not glass.
    public let header: PreviewHeader
    /// The status text in the header.
    public var statusLabel: NSTextField { header.factsField }
    /// Rebuilds the text for a light/dark appearance (code colours are not dynamic colours).
    private let recolour: ((Bool) -> NSAttributedString)?
    private var renderedDark: Bool

    /// `wraps`: text documents wrap at the view's width. TextKit 2 then lays out only what is
    /// visible; without wrapping it lays out every line as soon as the view enters a window (about
    /// 15 µs per line, seconds for large files). Only the hex dump (at most 4,096 lines) stays unwrapped.
    init(status: String, text: NSAttributedString, dark: Bool, wraps: Bool = true, recolour: ((Bool) -> NSAttributedString)? = nil) {
        textView = MonospacedTextView()
        header = PreviewHeader(facts: status, density: .compact)
        self.recolour = recolour
        renderedDark = dark
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))

        header.factsField.setAccessibilityIdentifier("dikiz.plain.status")
        header.translatesAutoresizingMaskIntoConstraints = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        if wraps { textView.wrapLines() }
        textView.setAttributedText(text)

        addSubview(header)
        addSubview(textView)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.topAnchor.constraint(equalTo: header.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// The header is clear: it shows the page colour of the text below it.
    public override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard let recolour else { return } // large text: `showColours` uses colours that adapt
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard dark != renderedDark else { return }
        renderedDark = dark
        textView.setAttributedText(recolour(dark))
    }

    /// Plain string of the document (tests, golden text).
    public var documentString: String { textView.textView.string }

    /// Background colouring of a large document (first content shows a coloured head only).
    public private(set) var colouringTask: Task<Void, Never>?

    /// The whole text coloured for both appearances.
    struct Colours {
        let light: NSAttributedString
        let dark: NSAttributedString
    }
    private var colours: Colours?
    private var adaptiveColours: [[NSColor]: NSColor] = [:]

    /// Colours the whole text off the main thread, then shows the colours lazily (`showColours`).
    func colourInBackground(_ make: @escaping @Sendable (Bool) -> NSAttributedString) {
        colouringTask?.cancel()
        colouringTask = Task.detached(priority: .utility) { [weak self] in
            guard let colours = await BackgroundColouring.shared.run(make) else { return }
            await self?.showColours(colours)
        }
    }

    deinit { colouringTask?.cancel() }

    /// Uses `colours` (same text) for everything drawn from now on. They are rendering attributes,
    /// set per paragraph when TextKit is about to draw it: the text storage is not edited, so
    /// nothing is laid out again and a 2 MB text costs no more than a small one. (Copying the
    /// attributes into the storage froze the main thread for seconds.) TextKit asks once per
    /// paragraph, so the colours adapt to light and dark themselves.
    @MainActor
    func showColours(_ colours: Colours) {
        let length = textView.textView.textStorage?.length
        guard let layout = textView.textView.textLayoutManager, colours.light.length == length, colours.dark.length == length else { return }
        self.colours = colours
        layout.renderingAttributesValidator = { [weak self] layout, fragment in self?.colour(fragment, in: layout) }
        layout.invalidateRenderingAttributes(for: layout.documentRange)
        layout.textViewportLayoutController.layoutViewport() // asks the validator for the visible part
        textView.textView.needsDisplay = true
    }

    private func colour(_ fragment: NSTextLayoutFragment, in layout: NSTextLayoutManager) {
        guard let colours else { return }
        let paragraph = fragment.rangeInElement
        let start = layout.offset(from: layout.documentRange.location, to: paragraph.location)
        let length = layout.offset(from: paragraph.location, to: paragraph.endLocation)
        guard start >= 0, length > 0, start + length <= colours.light.length else { return }
        colours.light.enumerateAttribute(.foregroundColor, in: NSRange(location: start, length: length)) { light, range, _ in
            colours.dark.enumerateAttribute(.foregroundColor, in: range) { dark, range, _ in
                guard let light = light as? NSColor, let dark = dark as? NSColor,
                      let from = layout.location(paragraph.location, offsetBy: range.location - start),
                      let to = layout.location(from, offsetBy: range.length), let textRange = NSTextRange(location: from, end: to) else { return }
                layout.addRenderingAttribute(.foregroundColor, value: adaptive(light, dark), for: textRange)
            }
        }
    }

    private func adaptive(_ light: NSColor, _ dark: NSColor) -> NSColor {
        if let known = adaptiveColours[[light, dark]] { return known }
        let colour = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
        adaptiveColours[[light, dark]] = colour
        return colour
    }
}

/// One background colouring pass at a time. Passes whose view is gone are cancelled and skipped,
/// so stepping quickly through large files does not pile up work. A pass that already started runs
/// to its end: the highlighter cannot be interrupted.
actor BackgroundColouring {
    static let shared = BackgroundColouring()

    /// Both appearances, on two cores. No `await` in here: it would let the next pass in.
    func run(_ make: @Sendable (Bool) -> NSAttributedString) -> PlainDocumentView.Colours? {
        if Task.isCancelled { return nil }
        var results: [NSAttributedString?] = [nil, nil]
        results.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer // each iteration writes its own slot
            DispatchQueue.concurrentPerform(iterations: 2) { slots[$0] = make($0 == 1) }
        }
        guard let light = results[0], let dark = results[1] else { return nil }
        return PlainDocumentView.Colours(light: light, dark: dark)
    }
}

/// Builds the attributed header of a binary document: title, key/value rows, blank line.
enum BinaryDocument {
    static func attributed(info: BinaryInfo, hex: String, fontSize: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let mono = RenderKit.Theme.monospacedFont(size: fontSize)
        out.append(NSAttributedString(string: info.title + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: fontSize + 4, weight: .semibold), .foregroundColor: NSColor.textColor,
        ]))
        let keyWidth = max(140, CGFloat(info.rows.map(\.key.count).max() ?? 0) * fontSize * 0.62 + 16)
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: keyWidth)]
        paragraph.headIndent = keyWidth
        paragraph.paragraphSpacing = 2
        for row in info.rows {
            let lines = row.value.split(separator: "\n", omittingEmptySubsequences: false)
            let line = NSMutableAttributedString(string: row.key + "\t", attributes: [
                .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
            ])
            line.append(NSAttributedString(string: lines.joined(separator: "\u{2028}") + "\n", attributes: [
                .font: mono, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph,
            ]))
            out.append(line)
        }
        out.append(NSAttributedString(string: "\n", attributes: [.font: mono]))
        out.append(NSAttributedString(string: hex, attributes: [.font: mono, .foregroundColor: NSColor.textColor]))
        return out
    }

    /// Same content as plain text (golden files): "Key: value" rows.
    static func plainText(info: BinaryInfo, hex: String) -> String {
        var s = info.title + "\n"
        for row in info.rows { s += row.key + ": " + row.value.replacingOccurrences(of: "\n", with: "\n    ") + "\n" }
        return s + "\n" + hex
    }
}
