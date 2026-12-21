import AppKit
import Core
import RenderKit
import SecretSniff
import TextCore

enum SubtitleRender {
    /// Subtitle files are read up to this size (a feature film SRT is ~100 KB).
    static let maxBytes = 16 * 1024 * 1024

    struct Loaded {
        let doc: SubtitleDocument
        let encoding: String
        let truncated: Bool
    }

    static func load(_ url: URL, maxBytes: Int = maxBytes) throws -> Loaded {
        guard let decoded = try TextDecoding.read(url, maxBytes: maxBytes) else { throw MediaParseError.invalid("binary content") }
        let doc = SubtitleParser.parse(decoded.text, fileExtension: url.pathExtension)
        return Loaded(doc: doc, encoding: decoded.encodingName, truncated: decoded.truncated)
    }

    @MainActor
    static func makeView(url: URL) throws -> NSView {
        if case .secret = SecretSniff.check(url: url) {
            return CardView(title: SecretSniff.cardTitle, subtitle: SecretSniff.cardSubtitle, kind: .withheld)
        }
        let loaded = try load(url)
        let doc = loaded.doc
        let page = MediaPage()
        page.header(doc.title ?? url.lastPathComponent, subtitle: doc.format.rawValue)
        var rows: [(String, String)] = [
            (L10n.t("Cues"), "\(doc.cues.count)" + (doc.cues.count >= SubtitleParser.maxCues ? "+" : "")),
            (L10n.t("Duration"), Fmt.timestamp(doc.duration)),
            (L10n.t("Encoding"), loaded.encoding),
        ]
        if doc.skipped > 0 { rows.append((L10n.t("Unreadable blocks"), "\(doc.skipped)")) }
        if loaded.truncated { rows.append((L10n.t("Shown"), L10n.t("first 16 MB"))) }
        page.rows(rows)
        let table = SubtitleTable(cues: doc.cues)
        page.onWidthChange { [weak table] in table?.adapt(toPageWidth: $0) }
        page.add(table.scrollView, height: table.fittingHeight)
        Retain.attach(table, to: page.view)
        return page.view
    }

    /// A cue's text as the table and the thumbnail show it: the voice (WebVTT) or speaker/style (ASS)
    /// first, "Ayşe: Selam Ali".
    static func shownText(_ cue: SubtitleCue, maxCharacters: Int) -> String {
        (cue.speaker.map { "\($0.prefix(100)): " } ?? "") + String(cue.text.prefix(maxCharacters))
    }

    /// First cues card.
    static func thumbnail(input: ThumbnailInput) throws -> ThumbnailDrawing? {
        if case .secret = SecretSniff.check(url: input.url) { return nil }
        let loaded = try load(input.url, maxBytes: Limits.thumbnailTextBytes)
        let cues = loaded.doc.cues
        guard !cues.isEmpty else { return nil }
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: input.url.pathExtension.uppercased()) { ctx in
            let theme = Theme.thumbnail
            ThumbnailCanvas.drawPage(in: ctx, size: size, theme: theme)
            let margin = size.width * 0.07
            let timeFont = NSFont.monospacedDigitSystemFont(ofSize: max(3, size.width / 26), weight: .medium) as CTFont
            let textFont = NSFont.systemFont(ofSize: max(3.5, size.width / 18)) as CTFont
            var y = size.height - margin - size.width / 26
            let maxWidth = size.width - 2 * margin
            ctx.saveGState()
            ctx.clip(to: CGRect(origin: .zero, size: size).insetBy(dx: margin * 0.5, dy: margin * 0.5))
            for cue in cues {
                guard y > margin else { break }
                ThumbDraw.text(Fmt.timestamp(cue.start).replacingOccurrences(of: "00:", with: "", options: .anchored),
                               at: CGPoint(x: margin, y: y), font: timeFont, color: theme.accent.cgColor, in: ctx, maxWidth: maxWidth)
                y -= size.width / 16
                for line in shownText(cue, maxCharacters: 400).split(separator: "\n").prefix(2) {
                    guard y > margin * 0.6 else { break }
                    ThumbDraw.text(String(line), at: CGPoint(x: margin, y: y), font: textFont, color: theme.foreground.cgColor, in: ctx, maxWidth: maxWidth)
                    y -= size.width / 15
                }
                y -= size.width / 40
            }
            ctx.restoreGState()
            return true
        }
    }
}

/// Table of cues: #, start, end, text.
@MainActor
final class SubtitleTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    /// Text drawn per cell: a row shows four lines at most, and a damaged file can hold one giant cue.
    static let maxCellCharacters = 1000
    /// Below this page width only the start time stays next to the text.
    static let narrowWidth: CGFloat = 500

    let cues: [SubtitleCue]
    private let lines: [Int]
    let scrollView = NSScrollView()
    let table = NSTableView()

    init(cues: [SubtitleCue]) {
        self.cues = cues
        lines = cues.map { cue in cue.text.utf8.prefix(4000).split(separator: 0x0A, maxSplits: 4).count }
        super.init()
        for (id, title, width) in [("n", "#", 44.0), ("start", L10n.t("Start"), 96), ("end", L10n.t("End"), 96),
                                   ("text", L10n.t("Text"), 420)] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = CGFloat(width)
            if id == "text" { col.resizingMask = .autoresizingMask }
            let cell = NSTextFieldCell(textCell: "")
            cell.isEditable = false
            cell.isSelectable = true
            cell.wraps = id == "text"
            cell.truncatesLastVisibleLine = true
            cell.font = id == "text" ? .systemFont(ofSize: 12) : .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            cell.textColor = id == "text" ? .labelColor : .secondaryLabelColor
            col.dataCell = cell
            table.addTableColumn(col)
        }
        table.usesAlternatingRowBackgroundColors = true
        table.usesAutomaticRowHeights = false
        table.rowHeight = 20
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.style = .plain
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        table.sizeLastColumnToFit()
    }

    /// Narrow panes (Finder's preview column is about 320 pt) keep the text on screen.
    func adapt(toPageWidth width: CGFloat) {
        let narrow = width < SubtitleTable.narrowWidth
        for id in ["n", "end"] {
            guard let column = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id)), column.isHidden != narrow else { continue }
            column.isHidden = narrow
        }
        // The text column takes what the visible ones leave; its width from a wide layout must not stay.
        if let text = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("text")) { text.width = text.minWidth }
        table.sizeLastColumnToFit()
    }

    /// The table stops scrolling on its own below this height; the page scrolls instead.
    static let maxHeight: CGFloat = 2000

    func rowHeight(_ row: Int) -> CGFloat { CGFloat(max(1, min(lines[row], 4))) * 16 + 4 }

    /// Height that shows every row (header, rows with their line counts, spacing, bezel) up to `maxHeight`.
    /// A fixed per-cue estimate cut two-line cues off and left empty striped rows under short files.
    var fittingHeight: CGFloat {
        let header = max(table.headerView?.frame.height ?? 0, 24)
        var rows: CGFloat = 0
        for row in cues.indices {
            rows += rowHeight(row) + table.intercellSpacing.height
            if rows > SubtitleTable.maxHeight { break }
        }
        return min(ceil(header + max(rows, table.rowHeight) + 4), SubtitleTable.maxHeight)
    }

    nonisolated func numberOfRows(in tableView: NSTableView) -> Int { MainActor.assumeIsolated { cues.count } }

    nonisolated func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        MainActor.assumeIsolated { rowHeight(row) }
    }

    /// Cell-based on purpose: view rows bring one wrapping label with constraints per cell, and laying
    /// out a 20,000-cue table that way took 25 s and then crashed AppKit while the fields were released
    /// (SIGSEGV in -[NSView _removeFromKeyViewLoop], macOS 27.3). Cells draw only the visible rows.
    nonisolated func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        MainActor.assumeIsolated {
            guard row < cues.count else { return nil }
            let cue = cues[row]
            switch tableColumn?.identifier.rawValue {
            case "n": return "\(cue.index)"
            case "start": return Fmt.timestamp(cue.start)
            case "end": return Fmt.timestamp(cue.end)
            default: return SubtitleRender.shownText(cue, maxCharacters: SubtitleTable.maxCellCharacters)
            }
        }
    }
}
