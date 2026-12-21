import AppKit
import RenderKit

/// SQLite preview: header facts, a sidebar of tables/views, and the selected table's schema and
/// first rows. Rows of other tables load on selection (time-boxed, read-only connection kept by
/// this view).
@MainActor
final class SQLiteBrowser: NSView {
    nonisolated static let rowLimit = 50

    struct Item {
        let title: String
        let detail: String
        let object: SQLiteObject?
        let isHeader: Bool
    }

    let summary: SQLiteSummary
    let reader: SQLiteReader
    private var items: [Item] = []
    private let detailHolder = NSView()
    private var sidebar: GridTableView!

    init(summary: SQLiteSummary, reader: SQLiteReader, firstRows: SQLiteRows?, name: String) {
        self.summary = summary
        self.reader = reader
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        for t in summary.tables {
            let count = t.rowCount.map { (t.rowCountEstimated ? "~" : "") + DataFormat.count($0) } ?? "?"
            items.append(Item(title: t.object.name, detail: count, object: t.object, isHeader: false))
        }
        for v in summary.views { items.append(Item(title: v.name, detail: L("view"), object: v, isHeader: false)) }
        let rows = items
        sidebar = GridTableView(columns: [
            .init(L("Tables"), width: 170),
            .init(L("Rows"), width: 64, alignment: .right, monospaced: true),
        ], rowCount: rows.count, text: { r, c in c == 0 ? rows[r].title : rows[r].detail },
           style: { r, c in rows[r].object?.kind == .view || c == 1 ? .secondary : .normal })
        sidebar.fitsFirstColumn = true
        sidebar.onSelect = { [weak self] row in self?.select(row) }

        detailHolder.translatesAutoresizingMaskIntoConstraints = false
        let split = FractionSplitView(vertical: true, fraction: 0.27, minimum: 240, views: [sidebar, detailHolder])

        let h = summary.header
        var facts = [L("SQLite database"), DataFormat.bytes(summary.fileSize), LF("%@ tables", DataFormat.count(summary.tables.filter { !$0.object.isInternal }.count))]
        if !summary.views.isEmpty { facts.append(LF("%@ views", DataFormat.count(summary.views.count))) }
        if !summary.indexes.isEmpty { facts.append(LF("%@ indexes", DataFormat.count(summary.indexes.count))) }
        facts.append("\(L("Page size")) \(DataFormat.bytes(h.pageSize))")
        facts.append(h.encodingName)
        facts.append("\(L("Journal")) \(h.isWAL ? "WAL" : "rollback")")
        if h.userVersion != 0 { facts.append("\(L("User version")) \(h.userVersion)") }
        if let app = h.applicationName { facts.append("\(L("Application")) \(app)") }
        var banners: [(DataPage.BannerStyle, String)] = []
        if h.isWAL { banners.append((.warning, L("WAL mode: changes not yet checkpointed into the main file are not shown (Quick Look cannot read the -wal file)."))) }
        let page = DataPage(title: name, subtitle: nil, facts: facts, banners: banners, body: split)
        page.translatesAutoresizingMaskIntoConstraints = false
        addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: topAnchor), page.bottomAnchor.constraint(equalTo: bottomAnchor),
            page.leadingAnchor.constraint(equalTo: leadingAnchor), page.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        if !items.isEmpty {
            showDetail(for: 0, preloaded: firstRows)
            sidebar.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        } else {
            install(textPane(summary.tables.isEmpty ? L("none") : ""))
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private func select(_ row: Int) { showDetail(for: row, preloaded: nil) }

    private func showDetail(for row: Int, preloaded: SQLiteRows?) {
        guard row < items.count, let object = items[row].object else { return }
        let data = preloaded ?? reader.firstRows(of: object.name, limit: Self.rowLimit)
        install(Self.detailView(object: object, summary: summary, rows: data))
    }

    private func install(_ v: NSView) {
        detailHolder.subviews.forEach { $0.removeFromSuperview() }
        v.translatesAutoresizingMaskIntoConstraints = false
        detailHolder.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: detailHolder.topAnchor), v.bottomAnchor.constraint(equalTo: detailHolder.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: detailHolder.leadingAnchor), v.trailingAnchor.constraint(equalTo: detailHolder.trailingAnchor),
        ])
    }

    static func detailView(object: SQLiteObject, summary: SQLiteSummary, rows: SQLiteRows) -> NSView {
        var schema = object.sql
        for i in summary.indexes where i.tableName == object.name && !i.sql.isEmpty { schema += ";\n" + i.sql }
        for t in summary.triggers where t.tableName == object.name && !t.sql.isEmpty { schema += ";\n" + t.sql }
        let schemaPane = textPane(schema.isEmpty ? object.name : schema + ";", fontSize: 11)
        let body: NSView
        if let error = rows.error, rows.rows.isEmpty {
            body = textPane(LF("Could not read rows: %@", error))
        } else {
            let data = rows.rows
            let columns = rows.columns.enumerated().map { i, name -> GridTableView.Column in
                let sample = data.prefix(50).compactMap { i < $0.count ? $0[i] : nil }
                let numeric = sample.contains { $0.isNumeric } && !sample.contains { if case .text = $0 { return true } else { return false } }
                return .init(name, width: GridTableView.width(for: data.prefix(100).map { i < $0.count ? $0[i].display : "" }, header: name, max: 280),
                             alignment: numeric ? .right : .left, monospaced: numeric)
            }
            let masking = RowMasking(table: object.name, columns: rows.columns)
            func shown(_ r: Int, _ c: Int) -> String {
                guard c < data[r].count else { return "" }
                return masking.display(data[r], c)
            }
            body = GridTableView(columns: columns, rowCount: data.count, showRowNumbers: true, text: shown, style: { r, c in
                guard c < data[r].count else { return .secondary }
                if shown(r, c).hasPrefix(Masking.mask) { return .masked }
                switch data[r][c] {
                case .null, .blob: return .secondary
                default: return .normal
                }
            })
        }
        return FractionSplitView(vertical: false, fraction: 0.3, views: [
            Section(title: L("Schema"), content: schemaPane),
            Section(title: LF("First %@ rows", String(rowLimit)), content: body),
        ])
    }
}

/// Which cells of a table are masked: secret-named columns, the values of cookie tables, and the value
/// of a key/value row whose key is a secret name (`smtp_password`).
struct RowMasking {
    private let secret: Set<Int>
    private let keys: [Int]
    private let values: Set<Int>

    static let keyNames: Set<String> = ["key", "name", "k", "setting", "settingname", "settingkey", "optionname", "option", "param", "parameter", "property",
                                        "field", "fieldname", "metakey", "configkey", "configname", "varname", "variable", "attribute"]
    static let valueNames: Set<String> = ["value", "val", "v", "settingvalue", "optionvalue", "metavalue", "configvalue", "data", "content", "encryptedvalue", "text"]

    init(table: String, columns: [String]) {
        let names = columns.map(Masking.normalise)
        values = Set(names.indices.filter { Self.valueNames.contains(names[$0]) })
        keys = names.indices.filter { Self.keyNames.contains(names[$0]) }
        var secret = Set(columns.indices.filter { Masking.isSecretName(columns[$0]) })
        // Browsers keep live sessions in moz_cookies.value and cookies.encrypted_value.
        if Masking.normalise(table).contains("cookie") { secret.formUnion(values) }
        self.secret = secret
    }

    func display(_ row: [SQLiteValue], _ c: Int) -> String {
        let value = row[c]
        if case .null = value { return value.display }
        if secret.contains(c) || values.contains(c) && keys.contains(where: { isSecretKey(row, $0) }) { return Masking.masked(value.display) }
        if case .text(let s) = value { return DataFormat.cell(Masking.maskString(s)) }
        return DataFormat.cell(value.display)
    }

    private func isSecretKey(_ row: [SQLiteValue], _ c: Int) -> Bool {
        guard c < row.count, case .text(let name) = row[c] else { return false }
        return Masking.isSecretName(name)
    }
}
