import AppKit
import Core

/// Side panel with titled key/value sections, an optional image and notes (dynamic colours,
/// so it follows light/dark appearance).
final class InfoPanel: NSView {
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private let document = FlippedView()
    /// Text wraps to the panel width, which depends on the window (see `layout`).
    private var fullWidthLabels: [NSTextField] = []
    private var grids: [(view: NSGridView, keyWidth: CGFloat, values: [NSTextField])] = []
    private static let inset: CGFloat = 16
    private static let columnSpacing: CGFloat = 10

    init(title: String, subtitle: String?, sections: [InfoSection], notes: [String], image: CGImage? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 16, left: Self.inset, bottom: 16, right: Self.inset)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let titleField = label(title, font: .systemFont(ofSize: 17, weight: .semibold), colour: .labelColor)
        titleField.lineBreakMode = .byCharWrapping
        titleField.maximumNumberOfLines = 2
        titleField.cell?.truncatesLastVisibleLine = true
        titleField.toolTip = title
        fullWidthLabels.append(titleField)
        stack.addArrangedSubview(titleField)
        if let subtitle {
            stack.addArrangedSubview(label(subtitle, font: .systemFont(ofSize: 11), colour: .secondaryLabelColor))
        }
        if let image {
            let view = NSImageView()
            view.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            view.imageScaling = .scaleProportionallyUpOrDown
            view.translatesAutoresizingMaskIntoConstraints = false
            let aspect = CGFloat(image.height) / CGFloat(max(image.width, 1))
            view.widthAnchor.constraint(equalToConstant: 240).isActive = true
            view.heightAnchor.constraint(equalToConstant: min(240, 240 * aspect)).isActive = true
            stack.addArrangedSubview(view)
        }
        for section in sections where !section.rows.isEmpty {
            stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)
            stack.addArrangedSubview(label(section.title.uppercasedHeader(turkish: L10n.isTurkish), font: .systemFont(ofSize: 10, weight: .semibold), colour: .tertiaryLabelColor))
            // Rows without a value (object names, feature lists) use the whole width.
            var pairs: [(NSTextField, NSTextField)] = []
            func flush() {
                guard !pairs.isEmpty else { return }
                let grid = NSGridView(views: pairs.map { [$0.0, $0.1] })
                grid.rowSpacing = 3
                grid.columnSpacing = Self.columnSpacing
                grid.column(at: 0).xPlacement = .leading
                grid.column(at: 1).xPlacement = .leading
                grid.setContentHuggingPriority(.required, for: .horizontal)
                let keyWidth = pairs.map { ceil($0.0.intrinsicContentSize.width) }.max() ?? 0
                stack.addArrangedSubview(grid)
                stack.setCustomSpacing(3, after: grid)
                grids.append((grid, keyWidth, pairs.map(\.1)))
                pairs = []
            }
            for (key, value) in section.rows {
                if value.isEmpty {
                    flush()
                    let v = wrapping(key, font: .systemFont(ofSize: 12), colour: .labelColor, lines: 6)
                    stack.addArrangedSubview(v)
                    stack.setCustomSpacing(3, after: v)
                } else {
                    let k = label(key, font: .systemFont(ofSize: 12), colour: .secondaryLabelColor)
                    k.lineBreakMode = .byTruncatingMiddle
                    let v = label(value, font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular), colour: .labelColor)
                    v.isSelectable = true
                    v.lineBreakMode = .byWordWrapping
                    v.maximumNumberOfLines = 3
                    pairs.append((k, v))
                }
            }
            flush()
        }
        if !notes.isEmpty {
            stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)
            for n in notes {
                stack.addArrangedSubview(wrapping("• " + n, font: .systemFont(ofSize: 11), colour: .secondaryLabelColor, lines: 4))
            }
        }
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
        ])
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        addSubview(scroll)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let available = max(bounds.width - 2 * Self.inset, 60)
        for l in fullWidthLabels where l.preferredMaxLayoutWidth != available { l.preferredMaxLayoutWidth = available }
        for g in grids {
            let key = min(g.keyWidth, available * 0.5)
            let value = max(available - key - Self.columnSpacing, 30)
            g.view.column(at: 0).width = key
            for v in g.values where v.preferredMaxLayoutWidth != value { v.preferredMaxLayoutWidth = value }
        }
        stack.layoutSubtreeIfNeeded()
        let fitting = stack.fittingSize
        document.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(fitting.height, bounds.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
    }

    private func wrapping(_ s: String, font: NSFont, colour: NSColor, lines: Int) -> NSTextField {
        let f = label(s, font: font, colour: colour)
        f.lineBreakMode = .byWordWrapping
        f.maximumNumberOfLines = lines
        fullWidthLabels.append(f)
        return f
    }

    private func label(_ s: String, font: NSFont, colour: NSColor) -> NSTextField {
        let f = NSTextField(labelWithString: s)
        f.font = font
        f.textColor = colour
        return f
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Content area + info panel: panel on the right when wide, below when narrow.
final class SplitPreviewView: NSView {
    let content: NSView
    private(set) var panel: NSView
    var panelWidth: CGFloat = 300

    init(content: NSView, panel: NSView) {
        self.content = content
        self.panel = panel
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        addSubview(content)
        addSubview(panel)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func replacePanel(with new: NSView) {
        panel.removeFromSuperview()
        panel = new
        addSubview(new)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if bounds.width >= 620 {
            let pw = min(panelWidth, bounds.width * 0.42)
            content.frame = NSRect(x: 0, y: 0, width: bounds.width - pw, height: bounds.height)
            panel.frame = NSRect(x: bounds.width - pw, y: 0, width: pw, height: bounds.height)
        } else {
            let ph = min(bounds.height * 0.42, 260)
            content.frame = NSRect(x: 0, y: ph, width: bounds.width, height: bounds.height - ph)
            panel.frame = NSRect(x: 0, y: 0, width: bounds.width, height: ph)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}
