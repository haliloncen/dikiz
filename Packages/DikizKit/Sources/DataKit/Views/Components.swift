import AppKit
import Core
import RenderKit

/// Page layout shared by every Data preview: the chrome kit's header (title, facts, banners and an
/// optional detail line) above the body. The header is content, not glass.
public final class DataPage: NSView {
    public enum BannerStyle {
        case info, warning

        var tone: DikizStyle.Tone { self == .warning ? .warning : .info }
    }

    public let body: NSView
    public let header: PreviewHeader

    public init(title: String, subtitle: String?, facts: [String] = [], banners: [(BannerStyle, String)] = [], body: NSView,
                extraHeader: NSView? = nil) {
        self.body = body
        let line = ([subtitle].compactMap { $0 } + facts).filter { !$0.isEmpty }
        header = PreviewHeader(title: title, facts: line.joined(separator: " · "),
                               banners: banners.map { HeaderBanner($0.1, tone: $0.0.tone) })
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        header.detail = extraHeader
        header.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(body)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.topAnchor.constraint(equalTo: header.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// The header is clear; the page under it (and under the section labels) is the content background.
    public override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

/// Cell-based, read-only table over a row/column text provider. Cell-based (not view-based) so
/// thousands of rows stay cheap and the table draws offscreen (golden tests, dikiz-render).
public final class GridTableView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    public struct Column {
        public var title: String
        public var width: CGFloat
        public var alignment: NSTextAlignment
        public var typeLabel: String?
        public var monospaced: Bool
        public var isBar: Bool

        public init(_ title: String, width: CGFloat = 120, alignment: NSTextAlignment = .left, typeLabel: String? = nil,
                    monospaced: Bool = false, isBar: Bool = false) {
            self.title = title; self.width = width; self.alignment = alignment; self.typeLabel = typeLabel
            self.monospaced = monospaced; self.isBar = isBar
        }
    }

    public enum CellStyle { case normal, secondary, warning, danger, success, masked }

    public let tableView = NSTableView()
    public private(set) var rowCount: Int
    private let columns: [Column]
    private let showRowNumbers: Bool
    /// The first column takes the width the others leave, so a narrow sidebar never hides its last column.
    public var fitsFirstColumn = false
    private let text: (Int, Int) -> String
    private let style: ((Int, Int) -> CellStyle)?
    private let bar: ((Int) -> (Double, Double, Double))?
    public var onSelect: ((Int) -> Void)?

    public init(columns: [Column], rowCount: Int, showRowNumbers: Bool = false, text: @escaping (Int, Int) -> String,
                style: ((Int, Int) -> CellStyle)? = nil, bar: ((Int) -> (Double, Double, Double))? = nil) {
        self.columns = columns
        self.rowCount = rowCount
        self.showRowNumbers = showRowNumbers
        self.text = text
        self.style = style
        self.bar = bar
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.gridStyleMask = [.solidVerticalGridLineMask]
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.rowSizeStyle = .custom
        tableView.rowHeight = 19
        tableView.intercellSpacing = NSSize(width: 6, height: 2)
        tableView.allowsColumnReordering = false
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.style = .plain
        if showRowNumbers {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("#"))
            c.title = ""
            let digits = CGFloat(max(2, String(rowCount).count))
            c.width = digits * 7.5 + 10
            c.minWidth = c.width
            c.dataCell = Self.textCell(alignment: .right, monospaced: true)
            c.headerCell = TypedHeaderCell(textCell: "")
            tableView.addTableColumn(c)
        }
        for (i, col) in columns.enumerated() {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(i)"))
            c.title = col.title
            c.width = col.width
            c.minWidth = 24
            c.maxWidth = 2000
            c.resizingMask = .userResizingMask
            let header = TypedHeaderCell(textCell: col.title)
            header.typeLabel = col.typeLabel
            header.alignment = col.alignment
            c.headerCell = header
            c.dataCell = col.isBar ? BarCell(textCell: "") : Self.textCell(alignment: col.alignment, monospaced: col.monospaced)
            c.headerToolTip = col.typeLabel.map { "\(col.title) (\($0))" } ?? col.title
            tableView.addTableColumn(c)
        }
        tableView.headerView = NSTableHeaderView()
        tableView.dataSource = self
        tableView.delegate = self
        documentView = tableView
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    static func textCell(alignment: NSTextAlignment, monospaced: Bool) -> NSTextFieldCell {
        let cell = NSTextFieldCell(textCell: "")
        cell.font = monospaced ? .monospacedSystemFont(ofSize: 11.5, weight: .regular) : .systemFont(ofSize: 12)
        cell.alignment = alignment
        cell.lineBreakMode = .byTruncatingTail
        cell.truncatesLastVisibleLine = true
        cell.isEditable = false
        cell.isSelectable = true
        cell.usesSingleLineMode = true
        return cell
    }

    /// Column width from a sample of its texts (header included), clamped.
    public static func width(for texts: [String], header: String, min minWidth: CGFloat = 44, max maxWidth: CGFloat = 340, charWidth: CGFloat = 7.2) -> CGFloat {
        var longest = header.prefix(200).count + 3
        // Longer than the widest column is wide enough; some cells are megabytes long.
        let limit = Int(maxWidth / charWidth) + 1
        var lengths = texts.prefix(200).map { $0.prefix(limit).count }
        lengths.sort()
        if !lengths.isEmpty {
            let p90 = lengths[min(lengths.count - 1, Int(Double(lengths.count) * 0.9))]
            longest = Swift.max(longest, p90)
        }
        return Swift.min(maxWidth, Swift.max(minWidth, CGFloat(longest) * charWidth + 14))
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { rowCount }

    public func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard let id = tableColumn?.identifier.rawValue else { return nil }
        if id == "#" { return String(row + 1) }
        guard let c = Int(id) else { return nil }
        if columns[c].isBar, let bar {
            let (s, d, total) = bar(row)
            return [s, d, total] as NSArray
        }
        return text(row, c)
    }

    public func tableView(_ tableView: NSTableView, willDisplayCell cell: Any, for tableColumn: NSTableColumn?, row: Int) {
        guard let cell = cell as? NSTextFieldCell, let id = tableColumn?.identifier.rawValue else { return }
        if id == "#" { cell.textColor = .tertiaryLabelColor; return }
        guard let c = Int(id) else { return }
        switch style?(row, c) ?? .normal {
        case .normal: cell.textColor = .labelColor
        case .secondary: cell.textColor = .secondaryLabelColor
        case .warning: cell.textColor = .systemOrange
        case .danger: cell.textColor = .systemRed
        case .success: cell.textColor = .systemGreen
        case .masked: cell.textColor = .tertiaryLabelColor
        }
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        if row >= 0 { onSelect?(row) }
    }

    public func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool { false }

    public override func layout() {
        super.layout()
        guard fitsFirstColumn, let first = tableView.tableColumns.first else { return }
        let others = tableView.tableColumns.dropFirst().reduce(CGFloat(0)) { $0 + $1.width }
        let spacing = tableView.intercellSpacing.width * CGFloat(tableView.numberOfColumns)
        let width = max(60, contentSize.width - others - spacing)
        if abs(first.width - width) > 0.5 { first.width = width }
    }

    /// Replaces the content (same columns).
    public func reload(rowCount: Int) {
        self.rowCount = rowCount
        tableView.reloadData()
    }
}

/// Header cell that shows the column type ("123", "abc", "date") in small secondary text: the chrome's
/// secondary grey (4.5:1), not tertiary, which fell below 2:1 in dark mode.
final class TypedHeaderCell: NSTableHeaderCell {
    var typeLabel: String?

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let label = typeLabel, !label.isEmpty, !stringValue.isEmpty else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: DikizStyle.textSecondary]
        let size = (label as NSString).size(withAttributes: attrs)
        var rest = cellFrame
        if cellFrame.width > size.width + 30 {
            let tag = NSRect(x: cellFrame.maxX - size.width - 6, y: cellFrame.midY - size.height / 2, width: size.width, height: size.height)
            (label as NSString).draw(in: tag, withAttributes: attrs)
            rest.size.width -= size.width + 6
        }
        super.drawInterior(withFrame: rest, in: controlView)
    }
}

/// Waterfall bar: objectValue = [start, duration, total] (milliseconds).
final class BarCell: NSCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let values = objectValue as? NSArray, values.count == 3,
              let start = (values[0] as? NSNumber)?.doubleValue, let duration = (values[1] as? NSNumber)?.doubleValue,
              let total = (values[2] as? NSNumber)?.doubleValue, total > 0 else { return }
        let inset = cellFrame.insetBy(dx: 2, dy: 4)
        let x = inset.minX + inset.width * CGFloat(max(0, min(1, start / total)))
        let w = max(2, inset.width * CGFloat(max(0, min(1, max(0, duration) / total))))
        let rect = NSRect(x: x, y: inset.minY, width: min(w, inset.maxX - x), height: inset.height)
        NSColor.controlAccentColor.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
    }
}

/// Split view that puts its first divider at a fraction of its size on the first real layout.
final class FractionSplitView: NSSplitView {
    private let fraction: CGFloat
    private let minimum: CGFloat
    private var applied = false

    /// `minimum` is the least length of the first view, up to half of the split view.
    init(vertical: Bool, fraction: CGFloat, minimum: CGFloat = 0, views: [NSView]) {
        self.fraction = fraction
        self.minimum = minimum
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        isVertical = vertical
        dividerStyle = .thin
        for v in views { addArrangedSubview(v) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        let length = isVertical ? bounds.width : bounds.height
        if !applied && length > 50 && arrangedSubviews.count > 1 {
            applied = true
            setPosition(max(length * fraction, min(minimum, length / 2)), ofDividerAt: 0)
        }
    }
}

/// Key/value grid for summaries (torrent, profile, VPN).
final class KeyValueView: NSView {
    init(rows: [(String, String)]) {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 100))
        translatesAutoresizingMaskIntoConstraints = false
        if rows.isEmpty {
            // An empty NSGridView has no columns to configure (and raises when asked for one).
            heightAnchor.constraint(equalToConstant: 0).isActive = true
            return
        }
        let grid = NSGridView(views: rows.map { row -> [NSView] in
            let k = NSTextField(labelWithString: row.0)
            k.textColor = .secondaryLabelColor
            k.font = .systemFont(ofSize: 12)
            k.alignment = .right
            let v = NSTextField(wrappingLabelWithString: row.1)
            v.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            v.isSelectable = true
            v.maximumNumberOfLines = 4
            v.lineBreakMode = .byTruncatingMiddle
            v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            v.preferredMaxLayoutWidth = 680
            return [k, v]
        })
        grid.rowSpacing = 4
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
}

/// Vertical stack: a fixed top view and a body that takes the rest.
final class TopAndBody: NSView {
    init(top: NSView, body: NSView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        top.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(top)
        addSubview(body)
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sep)
        top.setContentHuggingPriority(.required, for: .vertical)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor),
            top.leadingAnchor.constraint(equalTo: leadingAnchor),
            top.trailingAnchor.constraint(equalTo: trailingAnchor),
            sep.topAnchor.constraint(equalTo: top.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.topAnchor.constraint(equalTo: sep.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
}

/// Small titled section ("Request headers") above a view.
final class Section: NSView {
    init(title: String, content: NSView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        let label = NSTextField(labelWithString: title.uppercasedHeader(turkish: DataL10n.isTurkish))
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        addSubview(content)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 4),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
}

/// Read-only monospaced text (RenderKit) with secrets refused at the last moment and long lines folded.
@MainActor
func textPane(_ text: String, fontSize: CGFloat = 11.5) -> NSView {
    let pane = MonospacedTextView(fontSize: fontSize)
    if SecretGuard.containsSecret(text) {
        pane.setPlainText("\(L(SecretSniffTitle.title))\n\(L(SecretSniffTitle.subtitle))", fontSize: fontSize)
    } else {
        pane.setPlainText(foldLongLines(text), fontSize: fontSize)
    }
    return pane
}

/// Breaks lines longer than `limit` characters. One line of a megabyte takes seconds and
/// hundreds of megabytes to lay out; the same text in pieces does not. Nothing is dropped.
func foldLongLines(_ text: String, limit: Int = Limits.longLineFold) -> String {
    var text = text
    return text.withUTF8 { bytes -> String? in
        var out: [UInt8] = []
        var lineStart = 0
        var folded = false
        var i = 0
        while i < bytes.count {
            if bytes[i] == 10 || bytes[i] == 13 {
                lineStart = i + 1
            } else if i - lineStart >= limit, bytes[i] & 0xC0 != 0x80 { // never inside a UTF-8 sequence
                if !folded { out.reserveCapacity(bytes.count + bytes.count / limit * 8); folded = true; out.append(contentsOf: bytes[0..<i]) }
                out.append(contentsOf: "\n↪ ".utf8)
                lineStart = i
            }
            if folded { out.append(bytes[i]) }
            i += 1
        }
        return folded ? String(decoding: out, as: UTF8.self) : nil
    } ?? text
}

/// Titles of the secret card (SecretSniff's English strings, translated here).
enum SecretSniffTitle {
    static let title = "Secret key file"
    static let subtitle = "Content is not shown."
}

/// Tabs over pages (tree / XML): the chrome kit's segment rail, drawn by hand so it renders offscreen
/// (NSTabView and NSSegmentedControl do not draw their labels there).
final class TabbedView: NSView {
    let rail: SegmentRail
    private let container = NSView()
    private let pages: [NSView]
    private static let railInsets = NSEdgeInsets(top: 6, left: DikizStyle.Spacing.headerPaddingX, bottom: 6, right: DikizStyle.Spacing.headerPaddingX)

    init(titles: [String], pages: [NSView]) {
        self.pages = pages
        rail = SegmentRail(titles: titles, label: L("Views"))
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        rail.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false
        rail.isHidden = pages.count < 2
        addSubview(rail)
        addSubview(container)
        let i = Self.railInsets
        NSLayoutConstraint.activate([
            rail.topAnchor.constraint(equalTo: topAnchor, constant: rail.isHidden ? 0 : i.top),
            rail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: i.left),
            rail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -i.right),
            rail.heightAnchor.constraint(equalToConstant: rail.isHidden ? 0 : SegmentRail.height),
            container.topAnchor.constraint(equalTo: rail.bottomAnchor, constant: rail.isHidden ? 0 : i.bottom),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        rail.onSelect = { [weak self] i in self?.show(i) }
        show(0)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// The page on show.
    private(set) var shown = 0

    func show(_ index: Int) {
        guard index < pages.count else { return }
        shown = index
        rail.selection = index
        container.subviews.forEach { $0.removeFromSuperview() }
        let v = pages[index]
        v.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: container.topAnchor), v.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: container.leadingAnchor), v.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
    }
}
