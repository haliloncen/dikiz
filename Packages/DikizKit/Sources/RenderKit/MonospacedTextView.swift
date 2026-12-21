import AppKit

/// Read-only, selectable, scrollable monospaced text (TextKit 2). CodePreview adds colour;
/// PlainPreview reuses it for sniffed text.
public final class MonospacedTextView: NSScrollView {
    public let textView: NSTextView

    public init(frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600), fontSize: CGFloat = 12) {
        let tv = FixedOriginTextView(usingTextLayoutManager: true)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.textColor = .textColor
        tv.font = Theme.monospacedFont(size: fontSize)
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        self.textView = tv
        super.init(frame: frame)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        documentView = tv
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// Soft-wraps at the width of the view (no horizontal scrolling).
    public func wrapLines() {
        hasHorizontalScroller = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.setFrameSize(NSSize(width: contentSize.width, height: textView.frame.height))
    }

    public func setPlainText(_ text: String, fontSize: CGFloat = 12) {
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.monospacedFont(size: fontSize), .foregroundColor: NSColor.textColor]
        textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    public func setAttributedText(_ text: NSAttributedString) {
        textView.textStorage?.setAttributedString(text)
    }
}

/// `NSTextView` works out where its text starts from the height of the whole text, so it lays out
/// every line before it draws the first one (7 s for 400,000 lines). Our text always starts at the
/// inset; saying so keeps the layout to the visible part.
final class FixedOriginTextView: NSTextView {
    override var textContainerOrigin: NSPoint { NSPoint(x: textContainerInset.width, y: textContainerInset.height) }
}
