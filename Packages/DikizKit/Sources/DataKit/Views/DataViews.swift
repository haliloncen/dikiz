import AppKit
import Core
import RenderKit

/// Builds the preview view of every Data format (main actor, after parsing off the main thread).
@MainActor
enum DataViews {
    // MARK: CSV / TSV

    static func table(_ t: DelimitedTable, name: String) -> NSView {
        var facts = [t.delimiterName, t.encodingName, t.hasHeader ? L("header row") : L("no header row"),
                     LF("%@ columns", DataFormat.count(t.columnCount))]
        if let exact = t.exactRowCount { facts.append(LF("%@ rows", DataFormat.count(exact))) }
        else { facts.append(LF("%@ rows", "~" + DataFormat.count(t.estimatedRowCount))) }
        facts.append(DataFormat.bytes(t.totalBytes))
        var banners: [(DataPage.BannerStyle, String)] = []
        if t.truncated {
            if let exact = t.exactRowCount {
                banners.append((.info, LF("Showing the first %@ of %@ rows.", DataFormat.count(t.rows.count), DataFormat.count(exact))))
            } else {
                banners.append((.info, LF("Showing the first %@ rows of about %@ (%@).", DataFormat.count(t.rows.count),
                                          DataFormat.count(t.estimatedRowCount), DataFormat.bytes(t.totalBytes))))
            }
        }
        if !t.maskedColumns.isEmpty { banners.append((.info, L("Secret-looking values are masked."))) }
        if !t.comments.isEmpty {
            let more = t.comments.count > 4 ? ["…"] : []
            banners.append((.info, (t.comments.prefix(4).map { DataFormat.cell($0, max: 200) } + more).joined(separator: "\n")))
        }
        if t.raggedRows > 0 { banners.append((.warning, LF("%@ rows have a different number of fields.", DataFormat.count(t.raggedRows)))) }
        let rows = t.rows
        let maskedColumns = Set(t.maskedColumns)
        let columns = (0..<t.columnCount).map { c -> GridTableView.Column in
            let kind = t.columnKinds[c]
            let sample = rows.prefix(200).map { c < $0.count ? $0[c] : "" }
            return GridTableView.Column(t.header[c], width: GridTableView.width(for: sample, header: t.header[c]),
                                        alignment: kind.isNumeric ? .right : .left, typeLabel: kind.label, monospaced: kind.isNumeric)
        }
        let grid = GridTableView(columns: columns, rowCount: rows.count, showRowNumbers: true, text: { r, c in
            let row = rows[r]
            return c < row.count ? SecretGuard.cell(DataFormat.cell(row[c])) : ""
        }, style: { r, c in
            rows[r].count <= c ? .secondary : (maskedColumns.contains(c) && rows[r][c] == Masking.mask ? .masked : .normal)
        })
        return DataPage(title: name, subtitle: nil, facts: facts, banners: banners, body: grid)
    }

    // MARK: Plist

    static func plist(_ doc: PlistDocument, name: String, title: String? = nil, banners extra: [(DataPage.BannerStyle, String)] = []) -> NSView {
        var banners = extra
        if doc.isKeyedArchive { banners.append((.info, L("NSKeyedArchiver archive: shown as raw structure, objects are not decoded."))) }
        if doc.truncated { banners.append((.info, LF("Only the first %@ nodes are shown.", DataFormat.count(doc.nodeCount)))) }
        var titles = [L("Tree")]
        var pages: [NSView] = [PlistOutlineView(root: doc.root)]
        if let source = doc.xmlSource {
            titles.append("XML")
            pages.append(textPane(source))
        }
        let tabs = TabbedView(titles: titles, pages: pages)
        let facts = [doc.formatLabel, LF("%@ items", DataFormat.count(doc.root.children.count))]
        return DataPage(title: title ?? name, subtitle: nil, facts: facts, banners: banners, body: tabs)
    }

    static func inset(_ v: NSView, by d: CGFloat = 8) -> NSView {
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        v.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: box.topAnchor, constant: d),
            v.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: d),
            v.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -d),
            v.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -d),
        ])
        return box
    }

    // MARK: Localisation

    static func localisation(_ t: LocTable, name: String) -> NSView {
        let langs = t.languages
        var facts = [t.format.label, LF("%@ keys", DataFormat.count(t.keyCount))]
        if let s = t.sourceLanguage { facts.append(LF("source language %@", s)) }
        if langs.count > 1 { facts.append(LF("%@ languages", DataFormat.count(langs.count))) }
        let chips = CompletionStrip(items: t.rows.isEmpty ? [] : langs.map { ($0, t.completion($0)) })
        var columns = [GridTableView.Column(L("Key"), width: GridTableView.width(for: t.rows.map(\.key), header: L("Key"), max: 260))]
        let hasSource = t.rows.contains { $0.source != nil }
        if hasSource {
            columns.append(.init(t.sourceLanguage ?? L("Source"), width: GridTableView.width(for: t.rows.compactMap(\.source), header: "source", max: 300)))
        }
        for lang in langs {
            columns.append(.init(lang, width: GridTableView.width(for: t.rows.map { $0.values[lang] ?? "" }, header: lang, max: 300)))
        }
        let hasComment = t.rows.contains { ($0.comment ?? "").isEmpty == false }
        if hasComment { columns.append(.init(L("Comment"), width: 220)) }
        let rows = t.rows
        let offset = hasSource ? 2 : 1
        let grid = GridTableView(columns: columns, rowCount: rows.count, showRowNumbers: false, text: { r, c in
            // A key pasted into a translation is masked here, wherever it is in the file.
            func shown(_ s: String) -> String { SecretGuard.cell(DataFormat.cell(s)) }
            let row = rows[r]
            if c == 0 { return shown(row.key) }
            if hasSource && c == 1 { return shown(row.source ?? "") }
            let li = c - offset
            if li < langs.count {
                let v = row.values[langs[li]] ?? ""
                return v.isEmpty ? "—" : shown(v)
            }
            return shown(row.comment ?? "")
        }, style: { r, c in
            let row = rows[r]
            if c == 0 { return row.translatable ? .normal : .secondary }
            if hasSource && c == 1 { return .normal }
            let li = c - offset
            guard li >= 0, li < langs.count else { return .secondary }
            switch row.states[langs[li]] {
            case .translated?: return .normal
            case .needsReview?: return .warning
            case .stale?: return .secondary
            default: return row.translatable ? .danger : .secondary
            }
        })
        var banners: [(DataPage.BannerStyle, String)] = []
        if t.truncated { banners.append((.info, LF("Only the first %@ entries are shown.", DataFormat.count(t.rows.count)))) }
        return DataPage(title: name, subtitle: nil, facts: facts, banners: banners, body: grid, extraHeader: langs.isEmpty || t.rows.isEmpty ? nil : chips)
    }

    // MARK: SQLite

    static func sqlite(_ s: SQLiteSummary, reader: SQLiteReader, firstRows: SQLiteRows?, name: String) -> NSView {
        SQLiteBrowser(summary: s, reader: reader, firstRows: firstRows, name: name)
    }

    // MARK: HAR

    static func har(_ h: HARDocument, name: String) -> NSView {
        let entries = h.entries
        let facts = [L("HTTP Archive") + " \(h.version)", LF("%@ requests", DataFormat.count(h.totalEntries)), DataFormat.bytes(h.totalBytes),
                     DataFormat.duration(milliseconds: h.span), h.creator]
        var banners: [(DataPage.BannerStyle, String)] = [(.info, L("Cookies, authorization headers and secret-looking values are masked."))]
        if h.partial { banners.append((.warning, LF("Reading stopped at the time limit: %@ of %@ requests are shown.", DataFormat.count(entries.count), DataFormat.count(h.totalEntries)))) }
        else if h.totalEntries > entries.count { banners.append((.info, LF("Only the first %@ entries are shown.", DataFormat.count(entries.count)))) }
        let columns: [GridTableView.Column] = [
            .init(L("Method"), width: 58),
            .init(L("Status"), width: 52, alignment: .right, monospaced: true),
            .init(L("Host"), width: GridTableView.width(for: entries.map(\.host), header: "Host", max: 200)),
            .init(L("Path"), width: GridTableView.width(for: entries.map(\.path), header: "Path", max: 280)),
            .init(L("Type"), width: GridTableView.width(for: entries.map(\.mimeType), header: "Type", max: 160)),
            .init(L("Size"), width: 70, alignment: .right, monospaced: true),
            .init(L("Time"), width: 64, alignment: .right, monospaced: true),
            .init(L("Timeline"), width: 160, isBar: true),
        ]
        let span = max(h.span, 1)
        let grid = GridTableView(columns: columns, rowCount: entries.count, showRowNumbers: true, text: { r, c in
            let e = entries[r]
            switch c {
            case 0: return e.method
            case 1: return e.status == 0 ? "–" : String(e.status)
            case 2: return e.host
            case 3: return DataFormat.cell(e.path)
            case 4: return e.mimeType
            case 5: return e.size < 0 ? "–" : DataFormat.bytes(e.size)
            case 6: return DataFormat.duration(milliseconds: e.time)
            default: return ""
            }
        }, style: { r, c in
            guard c == 1 else { return .normal }
            let s = entries[r].status
            return s >= 500 || s == 0 ? .danger : (s >= 400 ? .warning : (s >= 300 ? .secondary : .normal))
        }, bar: { r in (entries[r].startOffset, entries[r].time, span) })
        let detail = MonospacedTextView(fontSize: 11)
        func show(_ i: Int) {
            guard i < entries.count else { return }
            let text = harDetail(entries[i])
            detail.setPlainText(SecretGuard.containsSecret(text) ? L(SecretSniffTitle.subtitle) : foldLongLines(text), fontSize: 11)
        }
        grid.onSelect = show
        if !entries.isEmpty {
            show(0)
            grid.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        let split = FractionSplitView(vertical: false, fraction: 0.62, views: [grid, detail])
        return DataPage(title: name, subtitle: nil, facts: facts.filter { !$0.isEmpty && $0 != "?" }, banners: banners, body: split)
    }

    static func harDetail(_ e: HAREntry) -> String {
        var out = "\(e.method) \(DataFormat.cell(e.url, max: 8000))\n\(e.status) \(e.statusText)\n"
        let query = e.query, cookies = e.cookies
        if !query.isEmpty {
            out += "\n\(L("Query").uppercasedHeader(turkish: DataL10n.isTurkish))\n"
            for (k, v) in query { out += "  \(k) = \(v)\n" }
        }
        out += "\n\(L("Request headers").uppercasedHeader(turkish: DataL10n.isTurkish))\n"
        for (k, v) in e.requestHeaders { out += "  \(k): \(v)\n" }
        if let p = e.postSummary { out += "  [POST \(p)]\n" }
        out += "\n\(L("Response headers").uppercasedHeader(turkish: DataL10n.isTurkish))\n"
        for (k, v) in e.responseHeaders { out += "  \(k): \(v)\n" }
        if !cookies.isEmpty {
            out += "\n\(L("Cookies").uppercasedHeader(turkish: DataL10n.isTurkish))\n"
            for (k, v) in cookies { out += "  \(k) = \(v)\n" }
        }
        return out
    }

    // MARK: Terraform state

    static func tfstate(_ s: TFState, name: String) -> NSView {
        let facts = [L("Terraform state") + " v\(s.version)", "Terraform \(s.terraformVersion)", "serial \(s.serial)",
                     LF("%@ resources", DataFormat.count(s.resources.count))]
        let res = s.resources
        let resources = GridTableView(columns: [
            .init(L("Address"), width: GridTableView.width(for: res.map(\.address), header: "Address", max: 360)),
            .init(L("Provider"), width: GridTableView.width(for: res.map(\.provider), header: "Provider", max: 200)),
            .init(L("Instances"), width: 70, alignment: .right, monospaced: true),
            .init("ID", width: 260, monospaced: true),
        ], rowCount: res.count, showRowNumbers: true, text: { r, c in
            let x = res[r]
            switch c {
            case 0: return x.address
            case 1: return x.provider
            case 2: return String(x.instances)
            default: return DataFormat.cell(x.id)
            }
        }, style: { r, c in
            if c == 0 && res[r].mode == "data" { return .secondary }
            if c == 3 && res[r].id.hasPrefix(Masking.mask) { return .masked }
            return .normal
        })
        let outs = s.outputs
        let outputs = GridTableView(columns: [
            .init(L("Name"), width: GridTableView.width(for: outs.map { $0.sensitive ? "\($0.name) (\(L("sensitive")))" : $0.name }, header: "Name", max: 260)),
            .init(L("Type"), width: 90),
            .init(L("Value"), width: 420, monospaced: true),
        ], rowCount: outs.count, text: { r, c in
            let o = outs[r]
            switch c {
            case 0: return o.sensitive ? "\(o.name) (\(L("sensitive")))" : o.name
            case 1: return o.type
            default: return o.value
            }
        }, style: { r, c in c == 2 && outs[r].value.hasPrefix(Masking.mask) ? .masked : .normal })
        let split = FractionSplitView(vertical: false, fraction: 0.66, views: [
            Section(title: L("Resources"), content: resources), Section(title: L("Outputs"), content: outputs)])
        return DataPage(title: name, subtitle: nil, facts: facts, banners: [(.info, L("Sensitive outputs and secret-looking values are masked."))], body: split)
    }

    // MARK: Torrent

    static func torrent(_ t: TorrentInfo, name: String) -> NSView {
        var kv: [(String, String)] = [
            (L("Name"), t.name),
            (L("Total"), "\(DataFormat.bytes(t.totalSize)) · \(LF("%@ files", DataFormat.count(t.files.filter { !$0.isPadding }.count)))"),
            (L("Pieces"), "\(DataFormat.count(t.pieceCount)) × \(DataFormat.bytes(t.pieceLength))"),
        ]
        if let h = t.infoHashV1 { kv.append((L("Info hash") + " (v1)", h)) }
        if let h = t.infoHashV2 { kv.append((L("Info hash") + " (v2)", h)) }
        if !t.trackers.isEmpty { kv.append((L("Trackers"), t.shownTrackers.map { $0.joined(separator: ", ") }.joined(separator: "\n"))) }
        if !t.webSeeds.isEmpty { kv.append((L("Web seeds"), t.webSeeds.map { Masking.maskURL($0, passkeys: true) }.joined(separator: "\n"))) }
        if let c = t.createdBy { kv.append((L("Created by"), c)) }
        if let d = t.creationDate { kv.append((L("Created"), DataFormat.date(d))) }
        if let c = t.comment, !c.isEmpty { kv.append((L("Comment"), c)) }
        kv.append((L("Magnet link"), t.magnet))
        let files = t.files
        let grid = GridTableView(columns: [
            .init(L("Path"), width: 520),
            .init(L("Size"), width: 90, alignment: .right, monospaced: true),
        ], rowCount: files.count, showRowNumbers: true, text: { r, c in
            c == 0 ? files[r].path : DataFormat.bytes(files[r].length)
        }, style: { r, _ in files[r].isPadding ? .secondary : .normal })
        let facts = [L("Torrent") + " " + t.versionLabel, DataFormat.bytes(t.totalSize), t.isPrivate ? L("Private") : ""]
        var banners: [(DataPage.BannerStyle, String)] = [(.info, L("Nothing is downloaded; trackers are not contacted."))]
        if t.filesTruncated { banners.append((.info, LF("Only the first %@ entries are shown.", DataFormat.count(files.count)))) }
        return DataPage(title: name, subtitle: nil, facts: facts.filter { !$0.isEmpty }, banners: banners,
                        body: TopAndBody(top: KeyValueView(rows: kv), body: grid))
    }

    // MARK: Configuration profile

    static func profile(_ p: ConfigProfile, name: String) -> NSView {
        var kv: [(String, String)] = []
        if !p.displayName.isEmpty { kv.append((L("Name"), p.displayName)) }
        if !p.organization.isEmpty { kv.append((L("Organization"), p.organization)) }
        if !p.identifier.isEmpty { kv.append((L("Identifier"), p.identifier)) }
        if !p.scope.isEmpty { kv.append((L("Scope"), p.scope)) }
        kv.append((L("Signed by"), p.signed ? ([p.signers.joined(separator: ", "), p.signatureStatus].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")) : L("unsigned")))
        kv.append((L("Removal"), p.removalDisallowed ? L("not allowed") : (p.hasRemovalPassword ? L("password protected") : L("allowed"))))
        if !p.profileDescription.isEmpty { kv.append((L("Comment"), p.profileDescription)) }
        let payloads = p.payloads
        let grid = GridTableView(columns: [
            .init(L("Type"), width: 180),
            .init(L("Name"), width: 200),
            .init(L("Identifier"), width: 240, monospaced: true),
            .init("", width: 260),
        ], rowCount: payloads.count, showRowNumbers: true, text: { r, c in
            let x = payloads[r]
            switch c {
            case 0: return x.friendlyType
            case 1: return x.displayName
            case 2: return x.identifier
            default: return x.detail
            }
        })
        var banners: [(DataPage.BannerStyle, String)] = [(.info, L("Passwords, keys and certificates' private parts are masked."))]
        if p.encryptedContent { banners.append((.warning, L("Encrypted payload content: not shown."))) }
        let lower = FractionSplitView(vertical: false, fraction: 0.4, views: [
            Section(title: L("Payloads"), content: grid), Section(title: L("Tree"), content: PlistOutlineView(root: p.tree.root, expandDepth: 1))])
        return DataPage(title: name, subtitle: nil, facts: [L("Configuration profile"), LF("%@ payloads", DataFormat.count(payloads.count))],
                        banners: banners, body: TopAndBody(top: KeyValueView(rows: kv), body: lower))
    }

    // MARK: VPN

    static func vpn(_ v: VPNConfig, name: String) -> NSView {
        let title = v.kind == .openVPN ? L("OpenVPN configuration") : L("WireGuard configuration")
        var kv = v.summary
        let shownBlocks = v.blocks.map { "<\($0.tag)> \($0.masked ? L("masked") : ($0.summary.isEmpty ? LF("%@ lines", String($0.lines)) : $0.summary))" }
        if !shownBlocks.isEmpty { kv.append((L("Inline blocks"), shownBlocks.joined(separator: "\n"))) }
        let text = textPane(v.maskedText)
        let body = kv.isEmpty ? text : TopAndBody(top: KeyValueView(rows: kv), body: text)
        var banners: [(DataPage.BannerStyle, String)] = [(.info, L("Private keys, pre-shared keys and TLS keys are masked."))]
        if v.truncated { banners.append((.info, LF("Only the first %@ are shown.", DataFormat.bytes(VPNConfigParser.maxBytes)))) }
        return DataPage(title: name, subtitle: nil, facts: [title], banners: banners, body: body)
    }

    // MARK: Cards and fallbacks

    static func card(title: String, subtitle: String, rows: [CardView.Row], kind: CardView.Kind = .info) -> NSView {
        CardView(title: title, subtitle: subtitle, rows: rows, kind: kind)
    }

    static let fallbackCharacters = 512 * 1024

    static func textFallback(_ text: String, name: String, reason: String) -> NSView {
        var banners: [(DataPage.BannerStyle, String)] = [(.warning, LF("Shown as text because it could not be parsed: %@", reason))]
        let shown = DataFormat.clip(text, fallbackCharacters)
        if shown.utf8.count < text.utf8.count { banners.append((.info, LF("Only the first %@ are shown.", DataFormat.bytes(shown.utf8.count)))) }
        return DataPage(title: name, subtitle: nil, banners: banners, body: textPane(shown))
    }
}

/// Language chips with completion bars (localisation header).
final class CompletionStrip: NSView {
    private let items: [(String, Double)]

    init(items: [(String, Double)]) {
        self.items = Array(items.prefix(24))
        super.init(frame: NSRect(x: 0, y: 0, width: 700, height: 22))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: CGFloat(items.count) * 92, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        var x: CGFloat = 0
        let track = DikizStyle.chip(.neutral, for: effectiveAppearance).fill
        for (lang, fraction) in items {
            let label = "\(lang) \(DataFormat.percent(fraction))"
            let attrs: [NSAttributedString.Key: Any] = [.font: DikizStyle.Font.chip, .foregroundColor: NSColor.labelColor]
            let size = (label as NSString).size(withAttributes: attrs)
            let w = max(64, size.width + 2 * DikizStyle.Size.chipPaddingX)
            if x + w > bounds.width { break }
            let chip = NSRect(x: x, y: 2, width: w, height: DikizStyle.Size.chipHeight)
            track.setFill()
            NSBezierPath(roundedRect: chip, xRadius: 9, yRadius: 9).fill()
            let colour: NSColor = fraction >= 0.999 ? .systemGreen : (fraction >= 0.5 ? .systemOrange : .systemRed)
            colour.withAlphaComponent(0.35).setFill()
            let fill = NSRect(x: chip.minX, y: chip.minY, width: chip.width * CGFloat(max(0.0, min(1.0, fraction))), height: chip.height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: chip, xRadius: 9, yRadius: 9).addClip()
            NSBezierPath(rect: fill).fill()
            NSGraphicsContext.restoreGraphicsState()
            (label as NSString).draw(at: NSPoint(x: chip.minX + (w - size.width) / 2, y: chip.minY + (chip.height - size.height) / 2), withAttributes: attrs)
            x += w + DikizStyle.Spacing.chip
        }
    }
}

/// Key / Type / Value outline over a PlistNode tree (cell-based, draws offscreen).
final class PlistOutlineView: NSScrollView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = NSOutlineView()
    let root: PlistNode

    init(root: PlistNode, expandDepth: Int = 2) {
        self.root = root
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
        let specs: [(String, String, CGFloat)] = [("key", L("Key"), 260), ("type", L("Type"), 90), ("value", L("Value"), 420)]
        for (id, title, width) in specs {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            c.dataCell = GridTableView.textCell(alignment: .left, monospaced: id == "value")
            outline.addTableColumn(c)
            if id == "key" { outline.outlineTableColumn = c }
        }
        outline.rowSizeStyle = .custom
        outline.rowHeight = 18
        outline.usesAlternatingRowBackgroundColors = true
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.style = .plain
        outline.indentationPerLevel = 14
        outline.dataSource = self
        outline.delegate = self
        documentView = outline
        outline.reloadData()
        expand(root, depth: 0, maxDepth: expandDepth)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private func expand(_ node: PlistNode, depth: Int, maxDepth: Int) {
        guard depth < maxDepth, !node.children.isEmpty, node.children.count <= 400 else { return }
        outline.expandItem(node)
        for c in node.children { expand(c, depth: depth + 1, maxDepth: maxDepth) }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? PlistNode else { return 1 }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? PlistNode else { return root }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? PlistNode)?.children.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? {
        guard let node = item as? PlistNode else { return nil }
        switch tableColumn?.identifier.rawValue {
        case "key": return node.key
        case "type": return node.typeLabel
        default: return node.value
        }
    }

    func outlineView(_ outlineView: NSOutlineView, willDisplayCell cell: Any, for tableColumn: NSTableColumn?, item: Any) {
        guard let cell = cell as? NSTextFieldCell, let node = item as? PlistNode else { return }
        switch tableColumn?.identifier.rawValue {
        case "type": cell.textColor = .secondaryLabelColor
        case "value":
            if node.masked { cell.textColor = .tertiaryLabelColor }
            else if node.kind == .dictionary || node.kind == .array { cell.textColor = .secondaryLabelColor }
            else { cell.textColor = .labelColor }
        default: cell.textColor = .labelColor
        }
    }

    func outlineView(_ outlineView: NSOutlineView, shouldEdit tableColumn: NSTableColumn?, item: Any) -> Bool { false }
}
