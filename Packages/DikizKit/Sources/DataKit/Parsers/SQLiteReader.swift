import Core
import Foundation
import SQLite3

/// The 100-byte SQLite header, read without SQLite (works for corrupt and WAL files).
public struct SQLiteHeader: Sendable, Equatable {
    public static let magic: [UInt8] = Array("SQLite format 3".utf8) + [0]

    public let pageSize: Int
    public let writeVersion: UInt8
    public let readVersion: UInt8
    public let pageCount: UInt32
    public let textEncoding: UInt32
    public let userVersion: UInt32
    public let applicationID: UInt32
    public let sqliteVersion: UInt32

    public var isWAL: Bool { writeVersion == 2 || readVersion == 2 }

    public init?(_ data: Data) {
        let b = [UInt8](data.prefix(100))
        guard b.count >= 100, Array(b[0..<16]) == Self.magic else { return nil }
        func u16(_ o: Int) -> Int { Int(b[o]) << 8 | Int(b[o + 1]) }
        func u32(_ o: Int) -> UInt32 { UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3]) }
        let raw = u16(16)
        pageSize = raw == 1 ? 65536 : raw
        writeVersion = b[18]
        readVersion = b[19]
        pageCount = u32(28)
        textEncoding = u32(56)
        userVersion = u32(60)
        applicationID = u32(68)
        sqliteVersion = u32(96)
    }

    public var encodingName: String {
        switch textEncoding {
        case 1: return "UTF-8"
        case 2: return "UTF-16LE"
        case 3: return "UTF-16BE"
        default: return "UTF-8"
        }
    }

    public var sqliteVersionString: String {
        let v = Int(sqliteVersion)
        guard v > 3_000_000 else { return "–" }
        return "\(v / 1_000_000).\((v / 1000) % 1000).\(v % 1000)"
    }

    /// Well-known `PRAGMA application_id` values.
    public var applicationName: String? {
        switch applicationID {
        case 0: return nil
        case 0x4750_4B47: return "GeoPackage"
        case 0x4750_3130: return "GeoPackage 1.0"
        case 0x4D50_4258: return "MBTiles"
        case 0x0F05_5112, 0x0F05_5113: return "Fossil"
        default: return String(format: "0x%08X", applicationID)
        }
    }
}

/// One object from `sqlite_schema`.
public struct SQLiteObject: Sendable, Equatable {
    public enum Kind: String, Sendable { case table, view, index, trigger }
    public let kind: Kind
    public let name: String
    public let tableName: String
    public let sql: String
    public var isInternal: Bool { name.hasPrefix("sqlite_") }
    public var isVirtual: Bool { sql.uppercased().hasPrefix("CREATE VIRTUAL TABLE") }
}

/// A cell value for display.
public enum SQLiteValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Int, String)

    public var display: String {
        switch self {
        case .null: return "NULL"
        case .integer(let i): return String(i)
        case .real(let d): return d == d.rounded() && abs(d) < 1e15 ? String(format: "%.1f", d) : "\(d)"
        case .text(let s): return s
        case .blob(_, let summary): return summary
        }
    }

    public var isNumeric: Bool {
        switch self { case .integer, .real: return true; default: return false }
    }
}

public struct SQLiteRows: Sendable {
    public let columns: [String]
    public let rows: [[SQLiteValue]]
    public let error: String?
}

public enum SQLiteError: Error, CustomStringConvertible {
    case notSQLite
    case open(String)
    case query(String)
    public var description: String {
        switch self {
        case .notSQLite: return "not an SQLite database"
        case .open(let m): return m
        case .query(let m): return m
        }
    }
}

/// Read-only SQLite access: `file:...?immutable=1` with SQLITE_OPEN_READONLY (the sandbox cannot
/// see -wal/-shm and `mode=ro` fails with SQLITE_CANTOPEN; research F25). Every query runs under a
/// progress-handler deadline; the schema is never trusted (`trusted_schema=OFF`, `query_only`).
public final class SQLiteReader {
    public let url: URL
    public let header: SQLiteHeader
    public let fileSize: Int64
    private var db: OpaquePointer?
    private let deadlineBox = DeadlineBox()

    public static func isSQLite(_ url: URL) -> Bool {
        guard let head = try? FileReading.prefix(of: url, maxBytes: 100) else { return false }
        return SQLiteHeader(head) != nil
    }

    public init(url: URL) throws {
        self.url = url
        let head = try FileReading.prefix(of: url, maxBytes: 100)
        guard let header = SQLiteHeader(head) else { throw SQLiteError.notSQLite }
        self.header = header
        self.fileSize = FileReading.size(of: url) ?? 0
        let uri = url.absoluteURL.standardizedFileURL.absoluteString + "?immutable=1"
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "error \(rc)"
            if let handle { sqlite3_close_v2(handle) }
            throw SQLiteError.open(message)
        }
        db = handle
        sqlite3_extended_result_codes(handle, 1)
        sqlite3_limit(handle, SQLITE_LIMIT_LENGTH, 64 * 1024 * 1024)
        sqlite3_limit(handle, SQLITE_LIMIT_SQL_LENGTH, 1024 * 1024)
        sqlite3_exec(handle, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; PRAGMA cell_size_check=ON;", nil, nil, nil)
        sqlite3_progress_handler(handle, 1000, { ctx in
            guard let ctx else { return 0 }
            let box = Unmanaged<DeadlineBox>.fromOpaque(ctx).takeUnretainedValue()
            return Date() > box.deadline ? 1 : 0
        }, Unmanaged.passUnretained(deadlineBox).toOpaque())
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    /// Everything in `sqlite_schema` (tables, views, indexes, triggers).
    public func schema(budget: TimeInterval = 1.0) throws -> [SQLiteObject] {
        let rows = try query("SELECT type, name, tbl_name, sql FROM sqlite_schema ORDER BY type, name", budget: budget, maxRows: 10_000)
        return rows.rows.compactMap { r in
            guard r.count == 4, case .text(let t) = r[0], let kind = SQLiteObject.Kind(rawValue: t) else { return nil }
            func text(_ v: SQLiteValue) -> String { if case .text(let s) = v { return s }; return "" }
            return SQLiteObject(kind: kind, name: text(r[1]), tableName: text(r[2]), sql: text(r[3]))
        }
    }

    /// `count(*)` within `budget`, else nil.
    public func rowCount(of table: String, budget: TimeInterval = 0.2) -> Int? {
        guard let rows = try? query("SELECT count(*) FROM \(Self.quote(table))", budget: budget, maxRows: 1),
              let first = rows.rows.first?.first, case .integer(let n) = first else { return nil }
        return Int(n)
    }

    /// Estimated row counts from `sqlite_stat1` ("nrow ..." of the table's first entry), if analysed.
    public func statRowCounts() -> [String: Int] {
        guard let rows = try? query("SELECT tbl, stat FROM sqlite_stat1", budget: 0.2, maxRows: 10_000) else { return [:] }
        var out: [String: Int] = [:]
        for r in rows.rows where r.count == 2 {
            if case .text(let t) = r[0], case .text(let s) = r[1], let n = Int(s.split(separator: " ").first ?? "") {
                out[t] = max(out[t] ?? 0, n)
            }
        }
        return out
    }

    /// Column names and declared types (PRAGMA table_info).
    public func columns(of table: String) -> [(name: String, type: String, primaryKey: Bool)] {
        guard let rows = try? query("PRAGMA table_info(\(Self.quote(table)))", budget: 0.2, maxRows: 2000) else { return [] }
        return rows.rows.compactMap { r in
            guard r.count >= 6, case .text(let name) = r[1] else { return nil }
            var type = ""
            if case .text(let t) = r[2] { type = t }
            var pk = false
            if case .integer(let p) = r[5] { pk = p > 0 }
            return (name, type, pk)
        }
    }

    /// First `limit` rows of a table or view.
    public func firstRows(of table: String, limit: Int = 50, budget: TimeInterval = 0.5) -> SQLiteRows {
        do {
            return try query("SELECT * FROM \(Self.quote(table)) LIMIT \(limit)", budget: budget, maxRows: limit)
        } catch {
            return SQLiteRows(columns: [], rows: [], error: String(describing: error))
        }
    }

    /// Runs a read-only statement with a time budget.
    public func query(_ sql: String, budget: TimeInterval, maxRows: Int) throws -> SQLiteRows {
        guard let db else { throw SQLiteError.query("closed") }
        deadlineBox.deadline = Date().addingTimeInterval(budget)
        defer { deadlineBox.deadline = .distantFuture }
        var stmt: OpaquePointer?
        let prc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prc == SQLITE_OK, let stmt else {
            throw SQLiteError.query(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        // Only plain reads: refuse anything that is not read-only (belt and braces next to query_only).
        guard sqlite3_stmt_readonly(stmt) != 0 else { throw SQLiteError.query("statement is not read-only") }
        let n = Int(sqlite3_column_count(stmt))
        let columns = (0..<n).map { String(cString: sqlite3_column_name(stmt, Int32($0))) }
        var rows: [[SQLiteValue]] = []
        var error: String?
        while rows.count < maxRows {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                rows.append((0..<n).map { Self.value(stmt, Int32($0)) })
            } else if rc == SQLITE_DONE {
                break
            } else {
                error = String(cString: sqlite3_errmsg(db))
                if rows.isEmpty { throw SQLiteError.query(error ?? "error \(rc)") }
                break
            }
        }
        return SQLiteRows(columns: columns, rows: rows, error: error)
    }

    static func value(_ stmt: OpaquePointer, _ i: Int32) -> SQLiteValue {
        switch sqlite3_column_type(stmt, i) {
        case SQLITE_NULL: return .null
        case SQLITE_INTEGER: return .integer(sqlite3_column_int64(stmt, i))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(stmt, i))
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(stmt, i))
            var head = Data()
            if count > 0, let p = sqlite3_column_blob(stmt, i) { head = Data(bytes: p, count: min(count, 16)) }
            return .blob(count, blobSummary(head, count: count))
        default:
            let count = Int(sqlite3_column_bytes(stmt, i))
            guard let p = sqlite3_column_text(stmt, i) else { return .text("") }
            let shown = min(count, 2048)
            var s = String(decoding: UnsafeBufferPointer(start: p, count: shown), as: UTF8.self)
            if count > shown { s += "…" }
            return .text(SecretGuard.cell(DataFormat.cell(s)))
        }
    }

    static func blobSummary(_ head: Data, count: Int) -> String {
        var kind = "BLOB"
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { kind = "PNG" }
        else if head.starts(with: [0xFF, 0xD8, 0xFF]) { kind = "JPEG" }
        else if head.starts(with: Array("GIF8".utf8)) { kind = "GIF" }
        else if head.starts(with: Array("bplist".utf8)) { kind = "bplist" }
        else if head.starts(with: [0x1F, 0x8B]) { kind = "gzip" }
        else if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) { kind = "zip" }
        else if head.starts(with: Array("%PDF".utf8)) { kind = "PDF" }
        let hex = head.isEmpty ? "" : " · " + DataFormat.hexPreview(head, max: 8)
        return "\(kind) \(DataFormat.bytes(count))\(hex)"
    }

    /// `"name"` with embedded quotes doubled.
    static func quote(_ identifier: String) -> String {
        "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    final class DeadlineBox { var deadline = Date.distantFuture }
}

/// Everything the preview and the thumbnail show for a database, gathered in one pass.
public struct SQLiteSummary {
    public struct Table: Sendable {
        public let object: SQLiteObject
        public let columns: [(name: String, type: String, primaryKey: Bool)]
        public let rowCount: Int?
        public let rowCountEstimated: Bool
    }

    public let header: SQLiteHeader
    public let fileSize: Int64
    public let tables: [Table]
    public let views: [SQLiteObject]
    public let indexes: [SQLiteObject]
    public let triggers: [SQLiteObject]

    /// Reads the schema and (time-boxed) row counts.
    public static func read(_ reader: SQLiteReader, countBudget: TimeInterval = 1.0, perTable: TimeInterval = 0.15) throws -> SQLiteSummary {
        let objects = try reader.schema()
        let stats = reader.statRowCounts()
        let started = Date()
        var tables: [Table] = []
        for o in objects where o.kind == .table && !o.isInternal || o.kind == .table && o.name == "sqlite_sequence" {
            var count: Int?
            var estimated = false
            if Date().timeIntervalSince(started) < countBudget {
                count = reader.rowCount(of: o.name, budget: perTable)
            }
            if count == nil, let s = stats[o.name] { count = s; estimated = true }
            tables.append(Table(object: o, columns: reader.columns(of: o.name), rowCount: count, rowCountEstimated: estimated))
        }
        // User tables first, internal (sqlite_sequence) last.
        tables.sort { ($0.object.isInternal ? 1 : 0, $0.object.name.lowercased()) < ($1.object.isInternal ? 1 : 0, $1.object.name.lowercased()) }
        return SQLiteSummary(header: reader.header, fileSize: reader.fileSize, tables: tables,
                             views: objects.filter { $0.kind == .view },
                             indexes: objects.filter { $0.kind == .index && !$0.isInternal },
                             triggers: objects.filter { $0.kind == .trigger })
    }

    public func describe() -> String {
        var out = "page_size=\(header.pageSize) pages=\(header.pageCount) encoding=\(header.encodingName) wal=\(header.isWAL) user_version=\(header.userVersion)\n"
        for t in tables {
            out += "table \(t.object.name) rows=\(t.rowCount.map(String.init) ?? "?")\(t.rowCountEstimated ? "~" : "") columns=\(t.columns.map { "\($0.name):\($0.type)\($0.primaryKey ? "*" : "")" }.joined(separator: ","))\n"
        }
        for v in views { out += "view \(v.name)\n" }
        for i in indexes { out += "index \(i.name) on \(i.tableName)\n" }
        for t in triggers { out += "trigger \(t.name) on \(t.tableName)\n" }
        return out
    }
}
