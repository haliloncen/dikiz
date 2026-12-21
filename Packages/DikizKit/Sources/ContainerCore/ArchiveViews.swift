import AppKit
import Core
import RenderKit
import SecretSniff

// MARK: - Small building blocks

/// Coloured one-paragraph band (partial listing, warnings, errors): the chrome kit's banner.
enum Band {
    enum Style {
        case info, warning, danger

        var tone: DikizStyle.Tone {
            switch self {
            case .info: return .info
            case .warning: return .warning
            case .danger: return .danger
            }
        }
    }

    @MainActor
    static func make(_ text: String, style: Style) -> HeaderBannerView {
        HeaderBannerView(HeaderBanner(text, tone: style.tone))
    }
}

/// Root view with the text background of the current appearance.
class BackedView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()       // views do not clip to bounds since macOS 14
    }
}

final class HairlineSplitView: NSSplitView {
    override func drawDivider(in rect: NSRect) {
        NSColor.separatorColor.setFill()
        rect.fill()
    }
}

/// Stack that lays its arranged views out top-down with fixed width (deterministic offscreen). The
/// header of archives and comics: title, facts, banners; `accessory` (a switch) sits at the right end of
/// the first line.
final class FlowStack: NSView {
    var spacing: CGFloat = 6
    var inset = NSEdgeInsets(top: 12, left: 16, bottom: 8, right: 16)
    /// Control at the right of the first line, e.g. the macOS metadata switch.
    var accessory: NSView? {
        didSet {
            if oldValue !== accessory { oldValue?.removeFromSuperview() }
            if let accessory { addSubview(accessory) }
            needsLayout = true
        }
    }
    override var isFlipped: Bool { true }

    /// The title line of a header.
    static func title(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = DikizStyle.Font.cardTitle
        f.lineBreakMode = .byTruncatingMiddle
        return f
    }

    /// One line of facts under the title ("ZIP · 7 files · 814 B uncompressed").
    static func facts(_ text: String, wraps: Bool = false) -> NSTextField {
        let f = wraps ? NSTextField(wrappingLabelWithString: text) : NSTextField(labelWithString: text)
        f.font = DikizStyle.Font.secondary
        f.textColor = DikizStyle.textSecondary
        if !wraps { f.lineBreakMode = .byTruncatingTail }
        return f
    }

    private var lines: [NSView] { subviews.filter { !$0.isHidden && $0 !== accessory } }

    private var accessorySize: CGSize? {
        guard let accessory, !accessory.isHidden else { return nil }
        let s = accessory.fittingSize
        return CGSize(width: ceil(s.width), height: ceil(s.height))
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        var y = inset.top
        let w = max(10, width - inset.left - inset.right)
        for (i, v) in lines.enumerated() {
            y += rowHeight(of: v, width: lineWidth(i, w)) + spacing
        }
        return lines.isEmpty ? 0 : y - spacing + inset.bottom
    }

    /// Width of line `i`: the first one leaves room for the accessory.
    private func lineWidth(_ i: Int, _ width: CGFloat) -> CGFloat {
        guard i == 0, let a = accessorySize else { return width }
        return max(10, width - a.width - DikizStyle.Spacing.headerItem)
    }

    private func rowHeight(of v: NSView, width: CGFloat) -> CGFloat {
        let h = size(of: v, width: width).height
        return v === lines.first ? max(h, accessorySize?.height ?? 0) : h
    }

    private func size(of v: NSView, width: CGFloat) -> CGSize {
        if let f = v as? NSTextField, let cell = f.cell {
            return CGSize(width: width, height: ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height))
        }
        if let b = v as? HeaderBannerView { return CGSize(width: width, height: b.height(forWidth: width)) }
        let fit = v.fittingSize
        return CGSize(width: min(width, max(fit.width, 10)), height: max(fit.height, 16))
    }

    override func layout() {
        super.layout()
        var y = inset.top
        let w = max(10, bounds.width - inset.left - inset.right)
        for (i, v) in lines.enumerated() {
            let lw = lineWidth(i, w)
            let s = size(of: v, width: lw), row = rowHeight(of: v, width: lw)
            let full = v is NSTextField || v is HeaderBannerView
            v.frame = CGRect(x: inset.left, y: y + ((row - s.height) / 2).rounded(), width: full ? lw : s.width, height: s.height)
            if i == 0, let accessory, let a = accessorySize {
                accessory.frame = CGRect(x: inset.left + w - a.width, y: y + ((row - a.height) / 2).rounded(), width: a.width, height: a.height)
            }
            y += row + spacing
        }
    }
}

/// Selectable, wrapping key/value card in a scroll view (manifests, entry info, single files).
enum TextCard {
    @MainActor
    static func make(title: String?, rows: [SummaryCard.Row], footer: String? = nil) -> NSScrollView {
        let scroll = MonospacedTextView()
        scroll.textView.isRichText = true
        let s = NSMutableAttributedString()
        if let title {
            s.append(NSAttributedString(string: title + "\n", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                                                                           .foregroundColor: NSColor.labelColor]))
        }
        let keyWidth: CGFloat = min(170, max(80, rows.map { ($0.key as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width }.max() ?? 80) + 12)
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .left, location: keyWidth)]
        para.headIndent = keyWidth
        para.paragraphSpacing = 3
        for r in rows {
            s.append(NSAttributedString(string: r.key + "\t", attributes: [.font: NSFont.systemFont(ofSize: 12),
                                                                          .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]))
            s.append(NSAttributedString(string: r.value.replacingOccurrences(of: "\n", with: "\u{2028}") + "\n",
                                        attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: para]))
        }
        if let footer {
            s.append(NSAttributedString(string: "\n" + footer, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]))
        }
        scroll.textView.textContainer?.widthTracksTextView = true
        scroll.textView.isHorizontallyResizable = false
        scroll.hasHorizontalScroller = false
        scroll.setAttributedText(s)
        return scroll
    }
}

// MARK: - Entry content

enum EntryViews {
    static func kindName(_ k: ArchiveItem.Kind) -> String {
        switch k {
        case .file: return L10n.t("File")
        case .directory: return L10n.t("Folder")
        case .symlink: return L10n.t("Symbolic link")
        case .hardlink: return L10n.t("Hard link")
        case .device: return L10n.t("Device")
        case .fifo: return L10n.t("Pipe")
        case .other: return L10n.t("Other")
        }
    }

    /// "rwxr-xr-x" (with s/t for setuid, setgid and sticky).
    static func modeString(_ mode: UInt32) -> String {
        var out = ""
        for (shift, special, letter) in [(6, UInt32(0o4000), "s"), (3, 0o2000, "s"), (0, 0o1000, "t")] as [(UInt32, UInt32, String)] {
            let b = mode >> shift
            out += b & 4 != 0 ? "r" : "-"
            out += b & 2 != 0 ? "w" : "-"
            let x = b & 1 != 0
            out += mode & special != 0 ? (x ? letter : letter.uppercased()) : (x ? "x" : "-")
        }
        return out
    }

    static func infoRows(_ item: ArchiveItem) -> [SummaryCard.Row] {
        var rows: [SummaryCard.Row] = [.init(L10n.t("Path"), ArchiveSafety.displayName(item.path)), .init(L10n.t("Kind"), kindName(item.kind))]
        if let s = item.size { rows.append(.init(L10n.t("Size"), L10n.bytes(s) + (s >= 1000 ? " (\(s) B)" : ""))) }
        if let p = item.packedSize, item.kind == .file { rows.append(.init(L10n.t("Packed"), L10n.bytes(p))) }
        if let r = item.ratio { rows.append(.init(L10n.t("Ratio"), L10n.ratio(r))) }
        if let m = item.modified { rows.append(.init(L10n.t("Modified"), L10n.date(m))) }
        if let m = item.mode { rows.append(.init(L10n.t("Mode"), "\(modeString(m)) (\(String(m & 0o7777, radix: 8)))")) }
        if let me = item.method { rows.append(.init(L10n.t("Method"), me)) }
        if let c = item.crc32 { rows.append(.init("CRC-32", String(format: "%08x", c))) }
        if let l = item.linkTarget { rows.append(.init(L10n.t("Link"), ArchiveSafety.displayName(l))) }
        if item.isEncrypted { rows.append(.init(L10n.t("Encrypted"), L10n.t("yes"))) }
        return rows
    }

    /// What the reader must know about the shown text: cut, indented, folded, masked.
    static func textNotes(_ t: EntryText) -> [String] {
        var notes: [String] = []
        if t.truncated {
            let shown = UInt64(t.shownBytes)
            if let total = t.totalBytes, total > shown { notes.append(L10n.f("Showing the first %@ of %@.", L10n.bytes(shown), L10n.bytes(total))) }
            else { notes.append(L10n.f("Showing the first %@.", L10n.bytes(shown))) }
        }
        if t.masked { notes.append(L10n.t("Values are masked.")) }
        if t.reformatted { notes.append(L10n.t("Indented for reading.")) }
        if t.folded { notes.append(L10n.t("Long lines are folded.")) }
        return notes
    }

    /// View for one entry's content (the detail pane, or a single compressed file).
    @MainActor
    static func view(for content: EntryContent, item: ArchiveItem, settings: SharedSettings) -> NSView {
        func card(_ title: String, _ footer: String? = nil) -> NSView { TextCard.make(title: title, rows: infoRows(item), footer: footer) }
        switch content {
        case .directory: return card(L10n.t("Folder"))
        case .link(let target): return card(target.map { L10n.f("Link to %@", ArchiveSafety.displayName($0)) } ?? L10n.t("Link"))
        case .encrypted: return card(L10n.t("Encrypted entry: content not shown."))
        case .secret: return card(L10n.t("Secret key file"), L10n.t("Content is not shown."))
        case .tooLarge(let n): return card(L10n.f("Too large to preview (%@).", L10n.bytes(n)))
        case .nestedTooDeep: return card(L10n.t("Nested archive"), L10n.n(Limits.archiveMaxNesting, "Nested archives deeper than %d levels are not opened."))
        case .failed(let why): return card(L10n.f("Could not read this entry: %@", why))
        case .binary(let hex, let total):
            let v = MonospacedTextView(fontSize: CGFloat(settings.codeFontSize))
            let head = L10n.t("Binary data") + (total.map { " · " + L10n.bytes($0) } ?? "")
            v.setPlainText(head + "\n\n" + hex, fontSize: CGFloat(settings.codeFontSize))
            return v
        case .text(let t):
            let v = EntryTextView(t, name: item.name, fontSize: CGFloat(settings.codeFontSize))
            let notes = textNotes(t)
            return notes.isEmpty ? v : Stacked(top: Band.make((notes + [t.encoding]).joined(separator: " · "), style: .info), body: v)
        case .image(let img):
            let iv = NSImageView(image: NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height)))
            iv.imageScaling = .scaleProportionallyDown
            iv.imageAlignment = .alignCenter
            return iv
        case .nested(let doc):
            return ArchiveBrowserView(doc: doc, settings: settings, compact: true)
        }
    }
}

/// Entry text: plain at once, coloured shortly after when the host gave a styler
/// (`ArchivePreview.textStyler`; the appex passes the shared CodeHighlighter).
final class EntryTextView: NSView {
    /// Colouring stops here; the rest stays plain (the text itself is capped at 2 MB).
    static let styledCharacters = 512 * 1024
    private let source: String
    private let colourable: Int
    private let name: String
    private let size: CGFloat
    let body: MonospacedTextView
    private var styledDark: Bool?
    private var task: Task<Void, Never>?

    init(_ entry: EntryText, name: String, fontSize: CGFloat) {
        source = entry.text; self.name = name; size = fontSize
        colourable = min(entry.colourable, Self.styledCharacters)
        body = MonospacedTextView(fontSize: fontSize)
        super.init(frame: body.frame)
        body.setPlainText(source, fontSize: fontSize)
        body.autoresizingMask = [.width, .height]
        addSubview(body)
        style()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
    deinit { task?.cancel() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        style()
    }

    private func style() {
        guard let styler = ArchivePreview.textStyler, colourable > 0 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard styledDark != dark else { return }
        styledDark = dark
        task?.cancel()
        let (source, name, size, limit) = (source, name, size, colourable)
        task = Task { [weak self] in
            let styled = await Task.detached(priority: .userInitiated) { () -> NSAttributedString in
                let all = source as NSString
                // Cut at a line start so no token is split.
                let cut = all.length > limit ? all.lineRange(for: NSRange(location: limit, length: 0)).location : all.length
                let out = NSMutableAttributedString(attributedString: styler(all.substring(to: cut), name, size, dark))
                if cut < all.length {
                    out.append(NSAttributedString(string: all.substring(from: cut), attributes: [
                        .font: Theme.monospacedFont(size: size), .foregroundColor: NSColor.textColor]))
                }
                return out
            }.value
            guard !Task.isCancelled, let self else { return }
            self.body.setAttributedText(styled)
        }
    }
}

/// A band (or any header) above a body view.
final class Stacked: NSView {
    let top: NSView, body: NSView
    init(top: NSView, body: NSView) {
        self.top = top; self.body = body
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        addSubview(top); addSubview(body)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        var h: CGFloat = 0
        if let banner = top as? HeaderBannerView {
            h = banner.height(forWidth: bounds.width - 16) + 8
            top.frame = CGRect(x: 8, y: 4, width: bounds.width - 16, height: h - 8)
        } else if let f = top as? NSTextField, let cell = f.cell {
            h = ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: bounds.width - 16, height: 10_000)).height) + 8
            top.frame = CGRect(x: 8, y: 4, width: bounds.width - 16, height: h - 8)
        } else {
            h = top.fittingSize.height
            top.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        }
        body.frame = CGRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
    }
}

// MARK: - Tree

final class TreeNode {
    let name: String
    var item: ArchiveItem?
    var isDirectory: Bool
    var children: [TreeNode] = []
    var lookup: [String: TreeNode] = [:]
    var totalSize: UInt64 = 0
    var fileCount = 0

    init(name: String, isDirectory: Bool, item: ArchiveItem? = nil) {
        self.name = name; self.isDirectory = isDirectory; self.item = item
    }

    /// Folders created for paths without an entry of their own; past this a path stays one row.
    static let maxImpliedFolders = 200_000

    /// Builds the tree from flat paths; missing parent folders are created. Paths deeper than
    /// `ArchiveLimits.treeDepth` keep their end as one row, so the size of the tree and the recursion
    /// below do not depend on how deep a file claims to be.
    static func build(_ items: [ArchiveItem], includeMeta: Bool) -> TreeNode {
        let root = TreeNode(name: "", isDirectory: true)
        var implied = 0
        for it in items where includeMeta || !it.isMacMetadata {
            var parts = split(it.path)
            var node = root
            var i = 0
            while i < parts.count {
                let last = i == parts.count - 1
                // A second file with the same name gets its own row.
                if let child = node.lookup[parts[i]], !(last && it.kind != .directory && (!child.isDirectory || child.item != nil)) {
                    if last { child.item = it } else { child.isDirectory = true }        // "a" and "a/b" in one archive
                    node = child
                } else {
                    if !last {
                        if implied < maxImpliedFolders { implied += 1 } else {
                            parts = Array(parts[..<i]) + [parts[i...].joined(separator: "/")]
                            continue
                        }
                    }
                    let child = TreeNode(name: parts[i], isDirectory: !last || it.kind == .directory, item: last ? it : nil)
                    if node.lookup[child.name] == nil { node.lookup[child.name] = child }
                    node.children.append(child)
                    node = child
                }
                i += 1
            }
        }
        root.finish()
        return root
    }

    /// Path components; the last one holds the rest of a path that is deeper than the tree.
    private static func split(_ path: String) -> [String] {
        var path = path
        return path.withUTF8 { b in
            var parts: [String] = []
            var i = 0
            while i < b.count {
                if b[i] == UInt8(ascii: "/") { i += 1; continue }
                let start = b.baseAddress! + i, left = b.count - i
                let hit = parts.count == ArchiveLimits.treeDepth - 1 ? nil : memchr(start, Int32(UInt8(ascii: "/")), left)
                let n = hit.map { UnsafeRawPointer($0) - UnsafeRawPointer(start) } ?? left
                parts.append(String(decoding: UnsafeBufferPointer(start: start, count: n), as: UTF8.self))
                i += n + 1
            }
            return parts
        }
    }

    @discardableResult
    func finish() -> (UInt64, Int) {
        lookup = [:]
        if !isDirectory { return (item?.size ?? 0, 1) }
        var s: UInt64 = 0, n = 0
        for c in children { let (cs, cn) = c.finish(); s = s.clampedAdding(cs); n += cn }
        totalSize = s
        fileCount = n
        children.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return (s, n)
    }
}

// MARK: - Archive browser (header + tree + detail pane)

final class ArchiveBrowserView: BackedView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let doc: ArchiveDocument
    let settings: SharedSettings
    let compact: Bool
    private(set) var root: TreeNode
    private let header = FlowStack()
    let outline = NSOutlineView()
    private let treeScroll = NSScrollView()
    private let split = HairlineSplitView()
    private let detail = NSView()
    private var detailView: NSView?
    private var loadTask: Task<Void, Never>?
    private var didSetDivider = false
    private(set) var selectedItem: ArchiveItem?
    let metaCount: Int
    private var treeTask: Task<Void, Never>?

    init(doc: ArchiveDocument, settings: SharedSettings, compact: Bool = false) {
        self.doc = doc
        self.settings = settings
        self.compact = compact
        self.root = doc.tree
        self.metaCount = doc.listing.items.reduce(0) { $0 + ($1.isMacMetadata ? 1 : 0) }
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        buildHeader()
        buildTree()
        split.isVertical = true
        split.dividerStyle = .thin
        split.arrangesAllSubviews = false
        split.addSubview(treeScroll)
        split.addSubview(detail)
        addSubview(header)
        addSubview(split)
        showSummary()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    deinit { loadTask?.cancel(); treeTask?.cancel() }

    // Header

    private func buildHeader() {
        let l = doc.listing
        if !compact { header.addSubview(FlowStack.title(ArchiveSafety.displayName(doc.displayName))) }
        header.addSubview(FlowStack.facts(subtitle()))
        if let p = l.partial { header.addSubview(Band.make(Self.partialText(p, count: l.items.count), style: .info)) }
        for w in doc.warnings { header.addSubview(Band.make(Self.warningText(w), style: Self.style(w))) }
        if metaCount > 0 {
            header.accessory = HeaderSwitch(title: L10n.f("Show macOS metadata (%d)", metaCount)) { [weak self] on in self?.showMeta(on) }
        }
        if compact { header.inset = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8) }
    }

    /// The macOS metadata switch in the header.
    var metaSwitch: HeaderSwitch? { header.accessory as? HeaderSwitch }

    func subtitle() -> String {
        let l = doc.listing
        let files = l.items.filter { $0.kind != .directory }.count
        let dirs = max(l.items.filter { $0.kind == .directory }.count, root.children.isEmpty ? 0 : countDirs(root) )
        var parts = [doc.formatName, L10n.n(files, "%d files")]
        if dirs > 0 { parts.append(L10n.n(dirs, "%d folders")) }
        let total = l.totalSize
        if let packed = l.totalPacked, total > 0, doc.kind == .zip {
            parts.append(L10n.f("%@ uncompressed", L10n.bytes(total)))
            if let saved = L10n.saved(size: total, packed: packed) { parts.append(L10n.f("%@ packed, %@ saved", L10n.bytes(packed), saved)) }
            else { parts.append(L10n.bytes(packed) + " " + L10n.t("Packed").lowercased()) }
        } else if total > 0 {
            parts.append(L10n.f("%@ uncompressed", L10n.bytes(total)))
        }
        if l.isSolid { parts.append(L10n.t("Solid archive")) }
        return parts.joined(separator: " · ")
    }

    private func countDirs(_ n: TreeNode) -> Int {
        n.children.reduce(0) { $0 + ($1.isDirectory ? 1 + countDirs($1) : 0) }
    }

    static func partialText(_ p: PartialReason, count: Int) -> String {
        switch p {
        case .entries(let n): return L10n.n(min(n, ArchiveLimits.maxListedEntries), "Partial listing: first %d entries shown.")
        case .time(let s, let t):
            return t > 0 ? L10n.f("Partial listing: %@ of %@ scanned within the time budget.", L10n.bytes(s), L10n.bytes(t))
                : L10n.t("Partial listing: listing stopped within the time budget.")
        case .bytes(let s, let t): return L10n.f("Partial listing: %@ of %@ scanned within the size budget.", L10n.bytes(s), L10n.bytes(t))
        case .damaged(let why): return L10n.f("Partial listing: the archive is damaged after %d entries (%@).", count, why)
        }
    }

    static func style(_ w: ArchiveWarning) -> Band.Style {
        switch w {
        case .encryptedEntries, .multiVolume, .encryptedHeaders: return .info
        case .pathTraversal, .absolutePath, .zipBomb, .overlappingEntries, .bidiName, .linkOutside: return .danger
        default: return .warning
        }
    }

    static func warningText(_ w: ArchiveWarning) -> String {
        switch w {
        case .pathTraversal(let n):
            return L10n.n(n, "%d entries climb out of the folder with “..” (path traversal).")
        case .absolutePath(let n): return L10n.n(n, "%d entries have absolute paths.")
        case .linkOutside(let n): return L10n.n(n, "%d links point outside the archive.")
        case .bidiName(let n):
            return L10n.n(n, "%d names contain bidirectional control characters (shown as ⟨U+…⟩).")
        case .controlCharacters(let n):
            return L10n.n(n, "%d names contain control characters (shown as ⟨U+…⟩).")
        case .deepPaths(let n):
            return L10n.n(n, "%d entries are nested very deeply: the ends of their paths are one row each.")
        case .duplicateNames(let n): return L10n.n(n, "%d duplicate names.")
        case .setuid(let n): return L10n.n(n, "%d files have the setuid/setgid bit.")
        case .zipBomb(let r): return L10n.n(r, "Possible zip bomb: expands %d times its size.")
        case .highRatioEntries(let n): return L10n.n(n, "%d entries have a suspicious compression ratio.")
        case .overlappingEntries: return L10n.t("Entries share the same data (zip-bomb pattern).")
        case .encryptedEntries(let n): return L10n.n(n, "%d encrypted entries: content not shown.")
        case .encryptedHeaders: return L10n.t("Encrypted archive: the file list itself is encrypted.")
        case .multiVolume(let v):
            return v.number.map { L10n.f("Part %d of a multi-part archive. Other parts cannot be read in Quick Look.", $0) }
                ?? L10n.t("Part of a multi-part archive. Other parts cannot be read in Quick Look.")
        }
    }

    func showMeta(_ showMeta: Bool) {
        let doc = doc
        treeTask?.cancel()
        treeTask = Task { [weak self] in
            let tree = await Task.detached(priority: .userInitiated) { showMeta ? TreeNode.build(doc.listing.items, includeMeta: true) : doc.tree }.value
            guard !Task.isCancelled, let self else { return }
            self.root = tree
            self.outline.reloadData()
            self.expandInitial()
        }
    }

    // Tree

    private func buildTree() {
        let columns: [(String, String, CGFloat)] = compact
            ? [("name", "Name", 200), ("size", "Size", 64), ("modified", "Modified", 112)]
            : [("name", "Name", 200), ("size", "Size", 64), ("ratio", "Ratio", 52), ("modified", "Modified", 112), ("mode", "Mode", 76)]
        // Permissions matter in Unix archives and packages; zips rarely carry them.
        let showMode = doc.kind != .zip && doc.listing.items.contains { $0.mode != nil }
        for (id, title, w) in columns {
            if id == "mode" && !showMode { continue }
            if id == "ratio" && doc.listing.items.allSatisfy({ $0.packedSize == nil }) { continue }
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = L10n.t(title)
            c.width = w
            c.minWidth = 40
            if id != "name" { c.headerCell.alignment = id == "modified" || id == "mode" ? .left : .right }
            outline.addTableColumn(c)
            if id == "name" { outline.outlineTableColumn = c }
        }
        outline.headerView = NSTableHeaderView()
        outline.rowHeight = 18
        outline.style = .plain
        outline.usesAlternatingRowBackgroundColors = true
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.autosaveExpandedItems = false
        treeScroll.documentView = outline
        treeScroll.hasVerticalScroller = true
        treeScroll.hasHorizontalScroller = false
        treeScroll.autohidesScrollers = true
        treeScroll.borderType = .noBorder
        // Last, and inside a scroll view that has a size: an outline view without a visible area makes
        // a cell for every row as soon as it has data (350 root folders took 33 s and 1.4 GB).
        treeScroll.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        outline.dataSource = self
        outline.delegate = self
        outline.reloadData()
        expandInitial()
    }

    private func expandInitial() {
        // Expand a single top-level folder (the usual "project-1.0/" layout).
        if root.children.count == 1, root.children[0].isDirectory { outline.expandItem(root.children[0]) }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? TreeNode) ?? root).children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? TreeNode) ?? root).children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? TreeNode)?.isDirectory == true && !((item as? TreeNode)?.children.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? TreeNode, let col = tableColumn?.identifier.rawValue else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell-" + col)
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? Self.makeCell(id: id, withImage: col == "name")
        let tf = cell.textField!
        tf.alignment = ["name", "modified", "mode"].contains(col) ? .left : .right
        tf.textColor = .labelColor
        switch col {
        case "name":
            tf.stringValue = ArchiveSafety.displayName(node.name)
            let it = node.item
            let symbol = node.isDirectory ? "folder" : it?.isEncrypted == true ? "lock.doc" : (it?.kind == .symlink || it?.kind == .hardlink) ? "link" : "doc"
            cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            cell.imageView?.contentTintColor = node.isDirectory ? .systemBlue : .secondaryLabelColor
            if node.name == ".." || node.name == "~" { tf.textColor = .systemRed }
            if let it, ArchiveSafety.hasTraversal(it.path) || ArchiveSafety.isAbsolute(it.path) || ArchiveSafety.hasBidi(it.path) {
                tf.textColor = .systemRed
            }
        case "size":
            tf.stringValue = node.isDirectory ? (node.totalSize > 0 ? L10n.bytes(node.totalSize) : "—") : (node.item?.size.map(L10n.bytes) ?? "—")
            tf.textColor = node.isDirectory ? .secondaryLabelColor : .labelColor
        case "packed": tf.stringValue = node.item?.packedSize.map(L10n.bytes) ?? ""
        case "ratio": tf.stringValue = node.item?.ratio.map(L10n.ratio) ?? ""
        case "modified": tf.stringValue = node.item?.modified.map(L10n.date) ?? ""
        case "mode":
            tf.stringValue = node.item?.mode.map { EntryViews.modeString($0) } ?? ""
            if let m = node.item?.mode, m & 0o6000 != 0, !node.isDirectory { tf.textColor = .systemRed }
        default: tf.stringValue = ""
        }
        return cell
    }

    static func makeCell(id: NSUserInterfaceItemIdentifier, withImage: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let tf = NSTextField(labelWithString: "")
        tf.font = withImage ? .systemFont(ofSize: 12) : .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        tf.lineBreakMode = .byTruncatingMiddle
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        if withImage {
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.imageScaling = .scaleProportionallyDown
            cell.addSubview(iv)
            cell.imageView = iv
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 15), iv.heightAnchor.constraint(equalToConstant: 15),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 4),
            ])
        } else {
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2).isActive = true
        }
        NSLayoutConstraint.activate([
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard let node = outline.item(atRow: outline.selectedRow) as? TreeNode else { showSummary(); return }
        guard let item = node.item else {
            setDetail(TextCard.make(title: ArchiveSafety.displayName(node.name), rows: [
                .init(L10n.t("Kind"), L10n.t("Folder")), .init(L10n.t("Size"), L10n.bytes(node.totalSize)),
                .init(L10n.t("Files"), "\(node.fileCount)")]))
            return
        }
        select(item)
    }

    /// Loads the inner preview of `item` off the main thread (budgeted), then shows it.
    func select(_ item: ArchiveItem) {
        selectedItem = item
        loadTask?.cancel()
        let loading = NSTextField(labelWithString: L10n.t("Loading…"))
        loading.textColor = .secondaryLabelColor
        setDetail(Stacked(top: loading, body: NSView()))
        let doc = self.doc
        loadTask = Task { [weak self] in
            let content = await Task.detached(priority: .userInitiated) { doc.content(for: item) }.value
            guard !Task.isCancelled, let self else { return }
            self.show(content, for: item)
        }
    }

    /// Shows already computed content (tests call this directly).
    func show(_ content: EntryContent, for item: ArchiveItem) {
        selectedItem = item
        let view = EntryViews.view(for: content, item: item, settings: settings)
        // Cards name the entry themselves; content views get a caption line.
        switch content {
        case .text, .image, .binary, .nested:
            var parts = [ArchiveSafety.displayName(item.name)]
            if let s = item.size { parts.append(L10n.bytes(s)) }
            if let m = item.modified { parts.append(L10n.date(m)) }
            if case .text(let t) = content { parts.append(t.encoding) }
            if case .image(let img) = content { parts.append("\(img.width) × \(img.height)") }
            let caption = NSTextField(labelWithString: parts.joined(separator: " · "))
            caption.font = .systemFont(ofSize: 11)
            caption.textColor = .secondaryLabelColor
            caption.lineBreakMode = .byTruncatingMiddle
            setDetail(Stacked(top: caption, body: view))
        default: setDetail(view)
        }
    }

    func showSummary() {
        var rows = doc.summary?.rows ?? []
        if rows.isEmpty {
            rows = [.init(L10n.t("Format"), doc.formatName), .init(L10n.t("Files"), "\(doc.listing.files.count)")]
            if let s = doc.fileSize { rows.append(.init(L10n.t("Size"), L10n.bytes(s))) }
            if doc.listing.totalSize > 0 { rows.append(.init(L10n.t("Uncompressed"), L10n.bytes(doc.listing.totalSize))) }
        }
        if let c = doc.listing.comment, !c.isEmpty { rows.append(.init(L10n.t("Archive comment"), String(c.prefix(2000)))) }
        setDetail(TextCard.make(title: doc.summary?.title ?? doc.formatName, rows: rows, footer: L10n.t("Select an entry to preview it here.")))
    }

    private func setDetail(_ v: NSView) {
        detailView?.removeFromSuperview()
        detailView = v
        detail.addSubview(v)
        v.frame = detail.bounds
        v.autoresizingMask = [.width, .height]
    }

    /// Narrower than this the details go under the tree: side by side, both columns would be too narrow
    /// for names and paths (Finder's preview column, Spotlight).
    static let stackBelow: CGFloat = 520
    /// True when the details sit under the tree.
    var detailsStacked: Bool { !split.isVertical }

    override func layout() {
        super.layout()
        let h = header.height(forWidth: bounds.width)
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        split.frame = CGRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        let sideBySide = bounds.width >= Self.stackBelow
        if split.isVertical != sideBySide {
            split.isVertical = sideBySide
            didSetDivider = false
        }
        if !didSetDivider && bounds.width > 100 {
            // Classic NSSplitView: give the panes their first sizes, then it keeps proportions.
            let d = split.dividerThickness
            if sideBySide {
                let left = floor(bounds.width * (compact ? 0.5 : 0.56))
                treeScroll.frame = CGRect(x: 0, y: 0, width: left, height: split.bounds.height)
                detail.frame = CGRect(x: left + d, y: 0, width: max(0, bounds.width - left - d), height: split.bounds.height)
            } else {
                let top = floor(split.bounds.height * 0.6)
                treeScroll.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
                detail.frame = CGRect(x: 0, y: top + d, width: bounds.width, height: max(0, split.bounds.height - top - d))
            }
            didSetDivider = true
        }
        split.adjustSubviews()
        detailView?.frame = detail.bounds
        // The name column takes whatever the fixed columns leave.
        let others = outline.tableColumns.dropFirst().reduce(CGFloat(0)) { $0 + $1.width + outline.intercellSpacing.width }
        let avail = treeScroll.contentSize.width - others - outline.intercellSpacing.width - outline.indentationPerLevel
        outline.tableColumns.first?.width = max(120, floor(avail))
    }
}

// MARK: - Single compressed file

final class SingleFileView: BackedView {
    init(doc: ArchiveDocument, content: EntryContent, settings: SharedSettings) {
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let header = FlowStack()
        header.addSubview(FlowStack.title(ArchiveSafety.displayName(doc.displayName)))
        let item = doc.listing.items.first
        var parts = [L10n.t("Compressed file"), doc.formatName]
        if let s = doc.fileSize { parts.append(L10n.bytes(s) + (item?.size.map { " → " + L10n.bytes($0) } ?? "")) }
        if let s = doc.fileSize, let u = item?.size, s > 0 { parts.append(L10n.ratio(Double(u) / Double(s))) }
        header.addSubview(FlowStack.facts(parts.joined(separator: " · ")))
        var info: [String] = []
        if let n = doc.gzipInfo?.originalName { info.append(L10n.t("Original name") + ": " + ArchiveSafety.displayName(n)) }
        if let m = item?.modified { info.append(L10n.t("Modified") + ": " + L10n.date(m)) }
        if let c = doc.gzipInfo?.comment, !c.isEmpty { info.append(L10n.t("Comment") + ": " + String(c.prefix(200))) }
        if !info.isEmpty { header.addSubview(FlowStack.facts(info.joined(separator: " · "), wraps: true)) }
        if doc.singleTimedOut { header.addSubview(Band.make(L10n.t("Preview took too long and was stopped."), style: .warning)) }
        if let e = doc.singleError { header.addSubview(Band.make(L10n.f("The compressed data is damaged: %@", e), style: .warning)) }
        let body: NSView = item.map { EntryViews.view(for: content, item: $0, settings: settings) } ?? NSView()
        self.header = header
        self.body = body
        addSubview(header)
        addSubview(body)
    }
    private var header = FlowStack()
    private var body = NSView()
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
    override func layout() {
        super.layout()
        let h = header.height(forWidth: bounds.width)
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        body.frame = CGRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
    }
}
