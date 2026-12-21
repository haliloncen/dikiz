import AppKit
import Core

/// A preview as Quick Look shows it: the content, and under it the Dikiz bar (`PreviewFooter`) when the setting is on and
/// the preview is large enough. The appex (`DikizPreviewController.show`), the app's Try a File and `dikiz-render` all build
/// this view, so a rendered picture is what Quick Look shows.
///
/// The bar never covers the content: the content gets the bounds minus the bar's height, and everything a module puts
/// over its content (a `FloatingCluster`) stays above the bar. The rule is checked again on every resize.
public final class PreviewComposition: NSView {
    /// Narrower than this, the bar is gone: the kit's line for a narrow preview (`FloatingCluster.compactBelow`, where the
    /// cluster keeps only its primary items). Finder's column and gallery preview panes and Get Info are narrower; the
    /// Quick Look panel opens wider.
    public static let minimumWidth = FloatingCluster.compactBelow
    /// Lower than this, the bar is gone: it never takes the height a floating cluster needs to stay (its 200 plus the bar).
    public static let minimumHeight = FloatingCluster.minimumHeight + PreviewFooter.height

    /// The rule for a preview of `size`.
    public static func showsFooter(in size: CGSize) -> Bool {
        size.width >= minimumWidth && size.height >= minimumHeight
    }

    public let content: NSView
    /// nil when the bar is switched off (`SharedSettings.showPreviewFooter`).
    public let footer: PreviewFooter?

    /// The content with the bar the input's settings ask for.
    public convenience init(content: NSView, input: PreviewInput) {
        self.init(content: content, footer: input.settings.showPreviewFooter ? PreviewFooter(for: input) : nil)
    }

    public init(content: NSView, footer: PreviewFooter?) {
        self.content = content
        self.footer = footer
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        for view in [content, footer].compactMap({ $0 }) {
            view.translatesAutoresizingMaskIntoConstraints = true
            view.autoresizingMask = []
            addSubview(view)
        }
        arrange()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// The bar is on and the preview is large enough for it.
    public var isFooterShown: Bool { footer.map { !$0.isHidden } ?? false }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        arrange()
    }

    public override func layout() {
        super.layout()
        arrange()
    }

    private func arrange() {
        let shown = footer != nil && Self.showsFooter(in: bounds.size)
        let bar = shown ? PreviewFooter.height : 0
        if let footer {
            footer.isHidden = !shown
            if shown { footer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bar) }
        }
        let frame = NSRect(x: 0, y: bar, width: bounds.width, height: max(0, bounds.height - bar))
        if content.frame != frame { content.frame = frame }
    }
}
