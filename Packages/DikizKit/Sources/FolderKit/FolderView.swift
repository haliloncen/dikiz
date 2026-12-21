import AppKit
import RenderKit

/// One row of the outline. Children are read when the row is opened.
@MainActor
final class FolderNode: NSObject {
    let entry: FolderEntry
    let path: String
    let isPackage: Bool
    let kindText: String
    var size: FolderSize?
    var children: [FolderNode]?
    var loading = false

    init(entry: FolderEntry, path: String, isPackage: Bool, kindText: String) {
        self.entry = entry; self.path = path; self.isPackage = isPackage; self.kindText = kindText
    }

    var isDirectory: Bool { entry.kind == .folder }
    var isExpandable: Bool { isDirectory && !isPackage && !entry.dataless }
    var sortSize: Int64 { isDirectory ? (size?.bytes ?? -1) : entry.size }
}

/// Contents list: header with totals and the hidden-files switch, sortable columns,
/// subfolders open in place. Folder sizes arrive in the background.
@MainActor
final class FolderView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    enum Column: String, CaseIterable { case name, size, kind, date }

    let root: String
    let listing: FolderListing
    let recursionAllowed: Bool
    let format: FolderFormat
    private(set) var nodes: [FolderNode] = []
    private(set) var showHidden: Bool
    private let outline = NSOutlineView()
    private let scroll = NSScrollView()
    /// Folder name and totals; the hidden-files switch sits at its right end.
    let header = PreviewHeader()
    private let emptyField = NSTextField(labelWithString: "")
    let hiddenSwitch: HeaderSwitch
    /// Background sizing has nothing left to do (tests wait for it).
    var isSettled: Bool { !sizing }
    private var cancel = CancelFlag()
    private var sizingPasses = 0
    private var sizing: Bool { sizingPasses > 0 }
    private var fittedWidth: CGFloat = 0
    private var wasInWindow = false

    init(path: String, listing: FolderListing, sizes: [String: FolderSize], recursionAllowed: Bool, showHidden: Bool = false,
         format: FolderFormat? = nil) {
        self.root = path
        self.listing = listing
        self.recursionAllowed = recursionAllowed
        self.showHidden = showHidden
        self.format = format ?? FolderFormat()
        hiddenSwitch = HeaderSwitch(title: "", isOn: showHidden)
        super.init(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        nodes = makeNodes(listing.entries, in: path)
        for n in nodes { n.size = sizes[n.entry.name] }
        build()
        refreshHeader()
        outline.reloadData()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    deinit { cancel.cancel() }

    override var isFlipped: Bool { true }

    private func makeNodes(_ entries: [FolderEntry], in directory: String) -> [FolderNode] {
        entries.map { e in
            FolderNode(entry: e, path: (directory as NSString).appendingPathComponent(e.name), isPackage: format.isPackage(e), kindText: format.kind(e))
        }
    }

    // MARK: Layout

    private func build() {
        header.icon = NSWorkspace.shared.icon(for: .folder)
        header.title = FolderEntry(name: (root as NSString).lastPathComponent, kind: .folder, size: 0, modified: nil,
                                   hidden: false, dataless: false).displayName
        header.accessories = [hiddenSwitch]
        hiddenSwitch.onChange = { [weak self] on in self?.show(hidden: on) }
        emptyField.font = .systemFont(ofSize: 15)
        emptyField.textColor = .tertiaryLabelColor
        emptyField.alignment = .center

        for c in Column.allCases {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.rawValue))
            switch c {
            case .name: col.title = L10n.t("Name"); col.minWidth = 180; col.width = 360; col.resizingMask = [.autoresizingMask, .userResizingMask]
            case .size: col.title = L10n.t("Size"); col.width = 90; col.minWidth = 60; col.headerCell.alignment = .right; col.resizingMask = .userResizingMask
            case .kind: col.title = L10n.t("Kind"); col.width = 150; col.minWidth = 60; col.resizingMask = .userResizingMask
            case .date: col.title = L10n.t("Date Modified"); col.width = 160; col.minWidth = 80; col.resizingMask = .userResizingMask
            }
            col.sortDescriptorPrototype = NSSortDescriptor(key: c.rawValue, ascending: c == .name || c == .kind)
            outline.addTableColumn(col)
            if c == .name { outline.outlineTableColumn = col }
        }
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.rowHeight = 22
        outline.usesAlternatingRowBackgroundColors = true
        outline.allowsMultipleSelection = true
        outline.style = .fullWidth
        outline.dataSource = self
        outline.delegate = self
        outline.sortDescriptors = [NSSortDescriptor(key: Column.name.rawValue, ascending: true)]
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        for v in [header, scroll, emptyField] as [NSView] { addSubview(v) }
    }

    override func layout() {
        super.layout()
        let h = header.height(forWidth: bounds.width)
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: h)
        scroll.frame = NSRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
        emptyField.frame = NSRect(x: 0, y: h + (bounds.height - h) / 2 - 12, width: bounds.width, height: 24)
        if fittedWidth != bounds.width, let name = outline.tableColumns.first {
            // The name column takes what the fixed columns leave.
            fittedWidth = bounds.width
            let others = outline.tableColumns.dropFirst().reduce(CGFloat(0)) { $0 + $1.width }
            let spacing = outline.intercellSpacing.width * CGFloat(outline.tableColumns.count)
            name.width = max(name.minWidth, bounds.width - others - spacing - 4)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    // MARK: Header

    var visibleRoots: [FolderNode] { sortedVisible(nodes) }

    /// "12 items · 3 folders, 9 files · 4.5 MB in 120 files" for the rows shown. When the folder has
    /// more items than rows, the count is the folder's and everything else is a lower bound.
    var summary: String {
        let shown = nodes.filter { showHidden || !$0.entry.hidden }
        let cut = listing.isTruncated
        let count = cut ? max(shown.count, listing.totalCount - (nodes.count - shown.count)) : shown.count
        var parts = [listing.countComplete || count == 1 ? L10n.n(count, "%d items") : L10n.n(count, "at least %d items")]
        let folders = shown.filter { $0.isDirectory && !$0.isPackage }.count
        let files = shown.count - folders
        if folders > 0 && files > 0 && !cut {
            parts.append([L10n.n(folders, "%d folders"), L10n.n(files, "%d files")].joined(separator: ", "))
        }
        let directories = shown.filter(\.isDirectory)
        let bytes = shown.reduce(Int64(0)) { $0 + ($1.isDirectory ? ($1.size?.bytes ?? 0) : $1.entry.size) }
        let pending = directories.contains { $0.size == nil }
        let partial = cut || directories.contains { $0.size?.complete == false }
        /// Files at any depth, worth saying only when there are subfolders.
        func total() -> String {
            let text = format.size(bytes)
            guard !directories.isEmpty else { return text }
            let n = directories.reduce(shown.count - directories.count) { $0 + ($1.size?.files ?? 0) }
            return String(format: L10n.table.pluralForm("%@ in %d files", count: n, language: L10n.language), locale: L10n.locale, text, n)
        }
        if !recursionAllowed && !directories.isEmpty {
            if files > 0 { parts.append(L10n.f("at least %@", format.size(bytes))) }
            parts.append(L10n.t("Folder sizes are not counted here"))
        } else if pending {
            parts.append(sizing ? L10n.t("calculating…") : L10n.f("at least %@", total()))
        } else if !shown.isEmpty {
            parts.append(partial ? L10n.f("at least %@", total()) : total())
        }
        if cut {
            parts.append(listing.countComplete ? L10n.f("Showing %d of %d items", listing.entries.count, listing.totalCount)
                                               : L10n.f("Showing the first %d items", listing.entries.count))
        }
        return parts.joined(separator: " · ")
    }

    private func refreshHeader() {
        header.facts = summary
        let hidden = nodes.filter(\.entry.hidden).count
        hiddenSwitch.title = L10n.f("Show hidden files (%d)", hidden)
        hiddenSwitch.isHidden = hidden == 0
        header.needsLayout = true
        emptyField.stringValue = nodes.isEmpty ? L10n.t("Empty folder") : L10n.t("Only hidden files")
        emptyField.isHidden = nodes.contains { showHidden || !$0.entry.hidden }
        needsLayout = true
    }

    /// What the hidden-files switch does.
    func show(hidden: Bool) {
        showHidden = hidden
        hiddenSwitch.isOn = hidden
        outline.reloadData()
        refreshHeader()
    }

    // MARK: Sorting

    func sortedVisible(_ list: [FolderNode]) -> [FolderNode] {
        let visible = list.filter { showHidden || !$0.entry.hidden }
        let d = outline.sortDescriptors.first
        let column = d?.key.flatMap(Column.init(rawValue:)) ?? .name
        let up = d?.ascending ?? true
        func name(_ a: FolderNode, _ b: FolderNode) -> Bool {
            let r = a.entry.displayName.localizedStandardCompare(b.entry.displayName)
            return r == .orderedSame ? a.entry.name < b.entry.name : r == .orderedAscending
        }
        return visible.sorted { a, b in
            switch column {
            case .name: return up ? name(a, b) : name(b, a)
            case .size: return a.sortSize == b.sortSize ? name(a, b) : (a.sortSize < b.sortSize) == up
            case .kind:
                let r = a.kindText.localizedStandardCompare(b.kindText)
                return r == .orderedSame ? name(a, b) : (r == .orderedAscending) == up
            case .date:
                let x = a.entry.modified ?? .distantPast, y = b.entry.modified ?? .distantPast
                return x == y ? name(a, b) : (x < y) == up
            }
        }
    }

    func sort(by column: Column, ascending: Bool) {
        outline.sortDescriptors = [NSSortDescriptor(key: column.rawValue, ascending: ascending)]
    }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        cache.removeAll()
        outlineView.reloadData()
    }

    // MARK: Data source

    /// Sorted rows per parent ("" = root); dropped when sorting, filtering or loading changes.
    private var cache: [String: [FolderNode]] = [:]
    private var cacheHidden = false

    private func rows(of item: Any?) -> [FolderNode] {
        if cacheHidden != showHidden { cache.removeAll(); cacheHidden = showHidden }
        let node = item as? FolderNode
        let key = node?.path ?? ""
        if let hit = cache[key] { return hit }
        let made = sortedVisible(node == nil ? nodes : (node?.children ?? []))
        if node == nil || node?.children != nil { cache[key] = made }
        return made
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { rows(of: item).count }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { rows(of: item)[index] }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? FolderNode)?.isExpandable ?? false }

    func text(for node: FolderNode, _ column: Column) -> String {
        switch column {
        case .name: return node.entry.displayName
        case .kind: return node.kindText
        case .date: return format.date(node.entry.modified)
        case .size:
            guard node.isDirectory else { return node.entry.kind == .file ? format.size(node.entry.size) : "--" }
            guard let s = node.size else { return sizing ? "…" : "--" }
            return s.complete ? format.size(s.bytes) : "≥ " + format.size(s.bytes)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let id = tableColumn?.identifier, let column = Column(rawValue: id.rawValue), let node = item as? FolderNode else { return nil }
        let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? RowCell ?? RowCell(id: id, withIcon: column == .name, right: column == .size)
        cell.textField?.stringValue = text(for: node, column)
        cell.textField?.textColor = column == .name ? .labelColor : .secondaryLabelColor
        cell.alphaValue = node.entry.hidden ? 0.55 : 1
        if column == .name { cell.imageView?.image = format.icon(node.entry, path: node.path) }
        return cell
    }

    // MARK: Expanding

    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? FolderNode else { return }
        load(node)
    }

    /// Reads the children of a subfolder off the main thread and shows them when ready.
    func load(_ node: FolderNode) {
        guard node.children == nil, !node.loading, node.isExpandable else { return }
        node.loading = true
        let path = node.path
        Task { [weak self] in
            let listed = await Task.detached { try? FolderLister.list(path: path, deadline: Date().addingTimeInterval(1)) }.value
            guard let self else { return }
            node.loading = false
            node.children = self.makeNodes(listed?.entries ?? [], in: path)
            self.cache[path] = nil
            self.outline.reloadItem(node, reloadChildren: true)
            if self.recursionAllowed { self.startSizing(node.children ?? []) }
        }
    }

    func expand(_ node: FolderNode) { outline.expandItem(node) }

    // MARK: Background sizes

    /// Sizes the folders that have none yet, one after another, within `FolderSizer.totalBudget`.
    func startSizing() { if recursionAllowed { startSizing(nodes) } }

    /// The rows read so far, at any depth.
    private var loadedNodes: [FolderNode] {
        func all(_ list: [FolderNode]) -> [FolderNode] { list.flatMap { [$0] + all($0.children ?? []) } }
        return all(nodes)
    }

    private func startSizing(_ list: [FolderNode]) {
        let pending = sortedVisible(list).filter { $0.isDirectory && $0.size == nil } + list.filter { $0.isDirectory && $0.size == nil && $0.entry.hidden && !showHidden }
        guard !pending.isEmpty else { return }
        sizingPasses += 1
        refreshHeader()
        let flag = cancel
        let paths = pending.map(\.path)
        let deadline = Date().addingTimeInterval(FolderSizer.totalBudget)
        Task { [weak self] in
            for (i, path) in paths.enumerated() {
                // A folder reached after the time limit keeps "--" instead of a false "≥ 0".
                if flag.isCancelled || Date() > deadline { break }
                let size = await Task.detached(priority: .utility) { FolderSizer.measure(path: path, deadline: deadline, cancel: flag) }.value
                guard let self else { return }
                if flag.isCancelled { break }
                pending[i].size = size
                self.refreshSize(of: pending[i])
            }
            guard let self else { return }
            self.sizingPasses -= 1
            if self.outline.sortDescriptors.first?.key == Column.size.rawValue { self.cache.removeAll() }
            self.outline.reloadData()
            self.refreshHeader()
        }
    }

    private func refreshSize(of node: FolderNode) {
        let row = outline.row(forItem: node)
        if row >= 0, let c = outline.tableColumns.firstIndex(where: { $0.identifier.rawValue == Column.size.rawValue }) {
            outline.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: c))
        }
        header.facts = summary
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            if wasInWindow { cancel.cancel() }
        } else {
            wasInWindow = true
            guard cancel.isCancelled else { return }
            // Shown again: go on with the folders that have no size yet.
            cancel = CancelFlag()
            if recursionAllowed { startSizing(loadedNodes) }
        }
    }
}

/// Icon (name column only) and one line of text.
final class RowCell: NSTableCellView {
    init(id: NSUserInterfaceItemIdentifier, withIcon: Bool, right: Bool) {
        super.init(frame: .zero)
        identifier = id
        let t = NSTextField(labelWithString: "")
        t.font = .systemFont(ofSize: 12)
        t.lineBreakMode = withIcon ? .byTruncatingMiddle : .byTruncatingTail
        t.alignment = right ? .right : .natural
        t.translatesAutoresizingMaskIntoConstraints = false
        addSubview(t)
        textField = t
        var leading = leadingAnchor
        if withIcon {
            let i = NSImageView()
            i.translatesAutoresizingMaskIntoConstraints = false
            addSubview(i)
            imageView = i
            NSLayoutConstraint.activate([
                i.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), i.centerYAnchor.constraint(equalTo: centerYAnchor),
                i.widthAnchor.constraint(equalToConstant: 16), i.heightAnchor.constraint(equalToConstant: 16),
            ])
            leading = i.trailingAnchor
        }
        NSLayoutConstraint.activate([
            t.leadingAnchor.constraint(equalTo: leading, constant: 4),
            t.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            t.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
}
