import Core
import Foundation
import TextCore

/// Column type inferred from the shown rows.
public enum ColumnKind: String, Sendable {
    case integer, decimal, date, bool, text, empty

    public var label: String {
        switch self {
        case .integer: return "123"
        case .decimal: return "1.5"
        case .date: return L("date")
        case .bool: return "✓/✗"
        case .text: return "abc"
        case .empty: return "–"
        }
    }

    public var isNumeric: Bool { self == .integer || self == .decimal }
}

/// A delimited-text table (CSV, TSV, PSV): the first rows of the file plus what we know about the rest.
public struct DelimitedTable: Sendable {
    public var delimiter: UInt8
    public var encodingName: String
    public var hasHeader: Bool
    public var header: [String]
    /// Columns whose cells are masked because of their name ("password", "api_key", ...).
    public var maskedColumns: [Int]
    /// `# ...` lines above the table, masked; they are not rows.
    public var comments: [String] = []
    /// Data rows shown (the header row excluded).
    public var rows: [[String]]
    public var columnKinds: [ColumnKind]
    /// Exact data-row count when the whole file was scanned, else nil.
    public var exactRowCount: Int?
    /// Estimated data-row count for files larger than the scanned prefix.
    public var estimatedRowCount: Int
    /// True when fewer rows are shown than the file has.
    public var truncated: Bool
    public var totalBytes: Int64
    /// Rows whose field count differs from the most common one.
    public var raggedRows: Int

    public var columnCount: Int { header.count }

    public var delimiterName: String { DelimitedParser.name(of: delimiter) }
}

public enum DelimitedError: Error, CustomStringConvertible {
    case binary
    case empty
    public var description: String {
        switch self {
        case .binary: return "binary content"
        case .empty: return "empty file"
        }
    }
}

/// RFC 4180 parser with delimiter, header and column-type detection.
public enum DelimitedParser {
    public static let previewMaxRows = 5_000
    public static let previewMaxBytes = 8 * 1024 * 1024
    public static let maxColumns = 512
    public static let candidates: [UInt8] = [UInt8(ascii: ","), UInt8(ascii: ";"), UInt8(ascii: "\t"), UInt8(ascii: "|")]

    public static func name(of delimiter: UInt8) -> String {
        switch delimiter {
        case UInt8(ascii: ","): return L("comma")
        case UInt8(ascii: ";"): return L("semicolon")
        case UInt8(ascii: "\t"): return L("tab")
        case UInt8(ascii: "|"): return L("pipe")
        default: return String(UnicodeScalar(delimiter))
        }
    }

    /// Reads at most `maxBytes` of `url` and parses up to `maxRows` data rows.
    public static func load(_ url: URL, maxRows: Int = previewMaxRows, maxBytes: Int = previewMaxBytes,
                            deadline: Date = .distantFuture) throws -> DelimitedTable {
        let total = FileReading.size(of: url) ?? 0
        let data = try FileReading.prefix(of: url, maxBytes: maxBytes)
        return try parse(data: data, totalBytes: total, extensionHint: url.pathExtension.lowercased(),
                         maxRows: maxRows, deadline: deadline)
    }

    /// Parses decoded bytes. `totalBytes` > `data.count` means `data` is a prefix of the file.
    public static func parse(data: Data, totalBytes: Int64? = nil, extensionHint: String = "",
                             maxRows: Int = previewMaxRows, deadline: Date = .distantFuture) throws -> DelimitedTable {
        let total = totalBytes ?? Int64(data.count)
        let isPrefix = Int64(data.count) < total
        if data.isEmpty { throw DelimitedError.empty }
        guard let decoded = TextDecoding.decode(data, truncated: isPrefix, totalBytes: total) else { throw DelimitedError.binary }
        var text = decoded.text
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text.makeContiguousUTF8()
        return text.utf8.withContiguousStorageIfAvailable { buf -> DelimitedTable in
            parse(bytes: buf, encodingName: decoded.encodingName, totalBytes: total, rawBytes: data.count, isPrefix: isPrefix,
                  extensionHint: extensionHint, maxRows: maxRows, deadline: deadline)
        } ?? Array(text.utf8).withUnsafeBufferPointer { buf in
            parse(bytes: buf, encodingName: decoded.encodingName, totalBytes: total, rawBytes: data.count, isPrefix: isPrefix,
                  extensionHint: extensionHint, maxRows: maxRows, deadline: deadline)
        }
    }

    static func parse(bytes: UnsafeBufferPointer<UInt8>, encodingName: String, totalBytes: Int64, rawBytes: Int, isPrefix: Bool,
                      extensionHint: String, maxRows: Int, deadline: Date) -> DelimitedTable {
        // When only a prefix was read, drop the last (probably cut) line.
        var end = bytes.count
        if isPrefix, let lastNewline = lastLineBreak(in: bytes) { end = lastNewline + 1 }
        let slice = UnsafeBufferPointer(rebasing: bytes[0..<end])
        let declared = separatorLine(slice)
        let delimiter = declared?.delimiter ?? detectDelimiter(slice, hint: extensionHint)
        var reader = RecordReader(bytes: slice, delimiter: delimiter)
        reader.pos = declared?.length ?? 0
        let comments = skipComments(&reader)
        var records: [[String]] = []
        records.reserveCapacity(min(maxRows + 1, 10_000))
        var checkCounter = 0
        while records.count < maxRows + 1, let rec = reader.next(materialise: true) {
            records.append(rec)
            checkCounter += 1
            if checkCounter & 255 == 0 && Date() > deadline { break }
        }
        let shownAll = reader.atEnd
        // Count the remaining records without building strings.
        var remaining = 0
        if !shownAll {
            while reader.next(materialise: false) != nil {
                remaining += 1
                checkCounter += 1
                if checkCounter & 4095 == 0 && Date() > deadline { break }
            }
        }
        let scannedAll = reader.atEnd
        // Drop trailing empty records (blank lines at the end).
        while let last = records.last, last.count == 1, last[0].isEmpty { records.removeLast() }

        let fieldCounts = records.map(\.count)
        let modeCount = mode(fieldCounts) ?? 1
        let columnCount = min(maxColumns, max(modeCount, fieldCounts.max() ?? 1))
        var ragged = 0
        for c in fieldCounts where c != modeCount { ragged += 1 }

        let hasHeader = records.count >= 1 && detectHeader(records)
        var header: [String]
        var dataRows: [[String]]
        if hasHeader {
            header = records[0]
            dataRows = Array(records.dropFirst())
        } else {
            header = []
            dataRows = records
        }
        if header.count < columnCount {
            for i in header.count..<columnCount { header.append(hasHeader ? "" : columnName(i)) }
        }
        for i in 0..<header.count where header[i].trimmingCharacters(in: .whitespaces).isEmpty { header[i] = columnName(i) }
        header = Array(header.prefix(columnCount))
        if dataRows.count > maxRows { dataRows = Array(dataRows.prefix(maxRows)) }
        let kinds = (0..<columnCount).map { inferKind(column: $0, rows: dataRows, delimiter: delimiter) }

        let shownData = dataRows.count
        let extraAfterShown = (records.count - (hasHeader ? 1 : 0)) - shownData
        let countedData = shownData + max(0, extraAfterShown) + remaining
        let exact: Int? = (scannedAll && !isPrefix) ? countedData : nil
        var estimate = countedData
        if exact == nil, isPrefix, end > 0 {
            // `end` counts decoded UTF-8 bytes; the file may hold UTF-16 or CP1254. Scale by file bytes.
            let fileBytesRead = Double(rawBytes) * Double(end) / Double(max(1, bytes.count))
            estimate = Int(min(1e15, Double(countedData) * Double(totalBytes) / max(1, fileBytesRead)))
        }
        // Password-manager and key exports: never show those cells (preview or Finder thumbnail). The
        // names count even when the first row was taken for data.
        let names = hasHeader ? header : (dataRows.first ?? [])
        let maskedColumns = names.indices.filter { c in
            // A sentence in the first data row may mention a password; a column name is short.
            c < columnCount && (hasHeader || names[c].utf8.count <= 40 && Masking.words(names[c]).count <= 4) && Masking.isSecretColumn(names[c])
        }
        if !maskedColumns.isEmpty {
            for r in dataRows.indices where hasHeader || r > 0 {
                for c in maskedColumns where c < dataRows[r].count && !dataRows[r][c].isEmpty { dataRows[r][c] = Masking.mask }
            }
        }
        maskKeyBlocks(in: &dataRows, bytes: slice)
        return DelimitedTable(delimiter: delimiter, encodingName: encodingName, hasHeader: hasHeader, header: header, maskedColumns: maskedColumns,
                              comments: comments, rows: dataRows, columnKinds: kinds, exactRowCount: exact, estimatedRowCount: estimate,
                              truncated: shownData < (exact ?? estimate), totalBytes: totalBytes, raggedRows: ragged)
    }

    /// "A", "B", ..., "Z", "AA", ... like a spreadsheet.
    static func columnName(_ i: Int) -> String {
        var n = i
        var s = ""
        repeat {
            s = String(UnicodeScalar(UInt8(65 + n % 26))) + s
            n = n / 26 - 1
        } while n >= 0
        return s
    }

    static func lastLineBreak(in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        var i = bytes.count - 1
        while i >= 0 {
            if bytes[i] == 10 || bytes[i] == 13 { return i }
            i -= 1
        }
        return nil
    }

    static func mode(_ values: [Int]) -> Int? {
        var counts: [Int: Int] = [:]
        for v in values { counts[v, default: 0] += 1 }
        return counts.max { a, b in a.value == b.value ? a.key < b.key : a.value < b.value }?.key
    }

    /// Excel's `sep=;` first line: the delimiter it names and the length of the line.
    static func separatorLine(_ bytes: UnsafeBufferPointer<UInt8>) -> (delimiter: UInt8, length: Int)? {
        var line = Array(bytes.prefix(16).prefix { $0 != 10 && $0 != 13 })
        let quote = UInt8(ascii: "\"")
        var length = line.count
        if line.first == quote, line.last == quote, line.count > 2 { line = Array(line.dropFirst().dropLast()) }
        guard line.count == 5, String(decoding: line[0..<4], as: UTF8.self).lowercased() == "sep=", line[4] < 0x80, line[4] != quote,
              !(48...57).contains(line[4]), !(65...90).contains(line[4]), !(97...122).contains(line[4]) else { return nil }
        if length < bytes.count, bytes[length] == 13 { length += 1 }
        if length < bytes.count, bytes[length] == 10 { length += 1 }
        return (line[4], length)
    }

    /// Leading `# ...` lines with fewer fields than the table are comments. One with as many fields is
    /// the header ("#CHROM<tab>POS<tab>ID").
    static func skipComments(_ reader: inout RecordReader) -> [String] {
        let hash = UInt8(ascii: "#")
        guard reader.pos < reader.bytes.count, reader.bytes[reader.pos] == hash else { return [] }
        var probe = reader
        var lines: [(text: String, fields: Int, end: Int)] = []
        while probe.pos < probe.bytes.count, probe.bytes[probe.pos] == hash, lines.count < 1000 {
            let start = probe.pos
            let end = probe.skipLine()
            let line = UnsafeBufferPointer(rebasing: probe.bytes[start..<end])
            var fields = RecordReader(bytes: line, delimiter: probe.delimiter)
            lines.append((String(decoding: line.prefix(2000), as: UTF8.self), fields.next(materialise: false, countOnly: true) ?? 1, probe.pos))
        }
        var counts: [Int] = []
        while counts.count < 40, let n = probe.next(materialise: false, countOnly: true) { counts.append(n) }
        guard let usual = mode(counts), usual > 1 else { return [] }
        let comments = lines.prefix { $0.fields < usual }
        guard let last = comments.last else { return [] }
        reader.pos = last.end
        return comments.map { Masking.maskString($0.text) }
    }

    /// A PEM key pasted into a table spreads over many rows; only its first line carries the marker.
    /// Masks every cell from that line to the end marker.
    static func maskKeyBlocks(in rows: inout [[String]], bytes: UnsafeBufferPointer<UInt8>) {
        let marker = Array("PRIVATE KEY-----".utf8)
        guard let base = bytes.baseAddress, memmem(base, bytes.count, marker, marker.count) != nil else { return }
        var inside = false
        for r in rows.indices {
            for c in rows[r].indices where !rows[r][c].isEmpty {
                let begin = rows[r][c].range(of: "-----BEGIN"), end = rows[r][c].range(of: "-----END")
                if let begin, rows[r][c][begin.upperBound...].contains("PRIVATE KEY-----") { inside = end.map { $0.lowerBound < begin.lowerBound } ?? true }
                else if inside { if end != nil { inside = false } }
                else { continue }
                rows[r][c] = Masking.mask
            }
        }
    }

    /// Picks the candidate giving the most consistent field count (> 1) over the first records.
    static func detectDelimiter(_ bytes: UnsafeBufferPointer<UInt8>, hint: String) -> UInt8 {
        let sample = UnsafeBufferPointer(rebasing: bytes[0..<min(bytes.count, 64 * 1024)])
        let expected = preferred(hint)
        if hintIsExplicit(hint) {
            // ".tsv" says what the delimiter is; take its word when it splits a fair share of the records.
            let counts = fieldCounts(sample, delimiter: expected)
            let split = counts.filter { $0 > 1 }.count
            if split > 0, split * 3 >= counts.count { return expected }
        }
        var best: (UInt8, Double) = (expected, -1)
        for d in candidates {
            let counts = fieldCounts(sample, delimiter: d)
            guard let m = mode(counts), m > 1 else { continue }
            let consistency = Double(counts.filter { $0 == m }.count) / Double(counts.count)
            var score = consistency * 100 + Double(min(m, 30)) * 0.5
            if d == expected { score += 8 }
            if score > best.1 { best = (d, score) }
        }
        return best.0
    }

    /// Field counts of the first records, without blank lines and leading `#` comments.
    private static func fieldCounts(_ sample: UnsafeBufferPointer<UInt8>, delimiter: UInt8) -> [Int] {
        var reader = RecordReader(bytes: sample, delimiter: delimiter)
        var counts: [Int] = []
        while counts.count < 40, reader.pos < sample.count {
            let first = sample[reader.pos]
            if first == 10 || first == 13 || counts.isEmpty && first == UInt8(ascii: "#") { _ = reader.skipLine(); continue }
            guard let n = reader.next(materialise: false, countOnly: true) else { break }
            counts.append(n)
        }
        // A cut last line in the sample would skew the counts.
        if !reader.atEnd && counts.count > 2 { counts.removeLast() }
        return counts
    }

    /// Extensions that name their delimiter (".csv" does not: semicolons are common).
    static func hintIsExplicit(_ ext: String) -> Bool { ext == "tsv" || ext == "tab" || ext == "psv" }

    static func preferred(_ ext: String) -> UInt8 {
        switch ext {
        case "tsv", "tab": return UInt8(ascii: "\t")
        case "psv": return UInt8(ascii: "|")
        default: return UInt8(ascii: ",")
        }
    }

    /// Compares the first row with the rows below, column by column. Text above a typed column speaks for
    /// a header, a value of the column's own kind against it. Years and dates above plain numbers are
    /// labels ("Country,2019,2020,2021").
    static func detectHeader(_ records: [[String]]) -> Bool {
        guard let first = records.first else { return false }
        let kinds = first.map { classify($0, delimiter: 0) }
        let body = Array(records.dropFirst().prefix(200))
        if body.isEmpty {
            return !first.contains { $0.isEmpty } && !kinds.contains { $0.isNumeric || $0 == .date }
        }
        let years = first.map(year)
        var header = 0, data = 0, leadIsData = false
        for (c, kind) in kinds.enumerated() {
            let below = inferKind(column: c, rows: body, delimiter: 0)
            switch kind {
            case .text:
                if below.isNumeric || below == .date, !isPlaceholder(first[c]) { header += 1 }
            case .integer, .decimal, .date:
                if let y = years[c] {
                    // A label, unless the column below holds years as well. 2019, 2020 side by side is a header.
                    if body.filter({ c < $0.count && year($0[c]) != nil }).count * 2 > body.count { data += 1 }
                    else if c > 0, years[c - 1] == y - 1 { header += 1 }
                } else if kind != .date || below == .date {
                    data += 1
                    if c == 0 { leadIsData = true }
                }
            case .bool, .empty:
                break
            }
        }
        return data == 0 || header > data || header == data && !leadIsData
    }

    /// 1800...2199 written as four digits.
    static func year(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.utf8.count == 4, let n = Int(t), (1800...2199).contains(n) else { return nil }
        return n
    }

    /// Markers for a missing value: text, but not a column name.
    static func isPlaceholder(_ s: String) -> Bool {
        ["na", "n/a", "nan", "null", "none", "nil", "-", "--", "?", "unknown", "inf", "yok"].contains(s.trimmingCharacters(in: .whitespaces).lowercased())
    }

    static func inferKind(column: Int, rows: [[String]], delimiter: UInt8) -> ColumnKind {
        var counts: [ColumnKind: Int] = [:]
        var nonEmpty = 0
        for row in rows.prefix(1000) where column < row.count {
            let k = classify(row[column], delimiter: delimiter)
            if k == .empty { continue }
            nonEmpty += 1
            counts[k, default: 0] += 1
        }
        if nonEmpty == 0 { return .empty }
        let ints = counts[.integer] ?? 0, decs = counts[.decimal] ?? 0
        let threshold = Double(nonEmpty) * 0.9
        if Double(ints) >= threshold { return .integer }
        if Double(ints + decs) >= threshold { return .decimal }
        for k in [ColumnKind.date, .bool] where Double(counts[k] ?? 0) >= threshold { return k }
        return .text
    }

    /// Classifies one field without regular expressions.
    static func classify(_ raw: String, delimiter: UInt8) -> ColumnKind {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return .empty }
        let lower = s.lowercased()
        // l10n-scan: off (Turkish words a CSV column may hold, recognised as booleans)
        if ["true", "false", "yes", "no", "evet", "hayır", "doğru", "yanlış"].contains(lower) { return .bool }
        // l10n-scan: on
        let b = Array(s.utf8)
        if b.count > 40 { return .text }
        var i = 0
        if b[0] == UInt8(ascii: "+") || b[0] == UInt8(ascii: "-") { i = 1 }
        var digits = 0, seps = 0, lastSep: UInt8 = 0
        var dashes = 0, slashes = 0, dots = 0, colons = 0, other = 0, letters = 0
        for j in i..<b.count {
            let c = b[j]
            switch c {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digits += 1
            case UInt8(ascii: "."), UInt8(ascii: ","):
                seps += 1; lastSep = c
                if c == UInt8(ascii: ".") { dots += 1 }
            case UInt8(ascii: "-"): dashes += 1
            case UInt8(ascii: "/"): slashes += 1
            case UInt8(ascii: ":"): colons += 1
            case UInt8(ascii: "T"), UInt8(ascii: "Z"), UInt8(ascii: " "): letters += 1
            default: other += 1
            }
        }
        if digits == 0 { return .text }
        // Dates first: 2026-12-19, 2026-12-19T05:01:00Z, 19.12.2026, 19/12/2026, 12/19/2026 10:00
        if i == 0 && other == 0 && digits >= 6 {
            if dashes == 2 && slashes == 0 && b.count >= 10 && b[4] == UInt8(ascii: "-") { return .date }
            if slashes == 2 && dashes == 0 { return .date }
            if dots == 2 && seps == 2 && dashes == 0 && slashes == 0 {
                let datePart = s.split(separator: " ").first ?? Substring(s)
                let groups = datePart.split(separator: ".", omittingEmptySubsequences: false)
                if groups.count == 3, (1...2).contains(groups[0].count), (1...2).contains(groups[1].count), groups[2].count == 4 { return .date }
            }
        }
        if other == 0 && dashes == 0 && slashes == 0 && colons == 0 && letters == 0 {
            if seps == 0 { return .integer }
            // 1.5 / 1,5 (comma decimals only when the delimiter is not a comma) / 1,234.5 / 1.234.567
            if seps == 1 && (lastSep == UInt8(ascii: ".") || delimiter != UInt8(ascii: ",")) { return .decimal }
            if seps > 1 { return isGroupedNumber(b[i...]) ? .decimal : .text }
            return .text
        }
        return .text
    }

    /// Several separators make a number only with thousands groups: 1.234.567, 1,234.5, 12,34,567 (India).
    /// 192.168.1.10 and 1.2.3 are addresses and versions.
    static func isGroupedNumber(_ digits: ArraySlice<UInt8>) -> Bool {
        let dot = UInt8(ascii: "."), comma = UInt8(ascii: ",")
        guard let separator = digits.first(where: { $0 == dot || $0 == comma }) else { return false }
        var whole = digits
        // A different last separator starts the decimals.
        if let last = digits.lastIndex(where: { $0 == dot || $0 == comma }), digits[last] != separator { whole = digits[..<last] }
        let groups = whole.split(separator: separator, omittingEmptySubsequences: false)
        guard groups.count > 1, let lead = groups.first, let tail = groups.last, (1...3).contains(lead.count), tail.count == 3,
              !whole.contains(separator == dot ? comma : dot) else { return false }
        let middle = groups.dropFirst().dropLast()
        return middle.allSatisfy { $0.count == 3 } || separator == comma && lead.count <= 2 && middle.allSatisfy { $0.count == 2 }
    }
}

/// Streaming record reader over UTF-8 bytes (RFC 4180, lenient: CR, LF, CRLF; stray quotes kept).
struct RecordReader {
    let bytes: UnsafeBufferPointer<UInt8>
    let delimiter: UInt8
    var pos = 0
    static let maxFieldBytes = 1 << 20

    init(bytes: UnsafeBufferPointer<UInt8>, delimiter: UInt8) {
        self.bytes = bytes
        self.delimiter = delimiter
    }

    var atEnd: Bool { pos >= bytes.count }

    /// Moves to the next line without looking at quotes; returns where the line ended.
    mutating func skipLine() -> Int {
        while pos < bytes.count, bytes[pos] != 10, bytes[pos] != 13 { pos += 1 }
        let end = pos
        if pos < bytes.count, bytes[pos] == 13 { pos += 1 }
        if pos < bytes.count, bytes[pos] == 10, pos == end || bytes[pos - 1] == 13 { pos += 1 }
        return end
    }

    /// Field count of the next record (no strings built), or nil at the end.
    mutating func next(materialise: Bool, countOnly: Bool) -> Int? {
        guard pos < bytes.count else { return nil }
        return readRecord(nil)
    }

    /// Next record or nil at the end. Without `materialise` the fields are skipped (empty array).
    mutating func next(materialise: Bool) -> [String]? {
        guard pos < bytes.count else { return nil }
        if !materialise {
            _ = readRecord(nil)
            return []
        }
        var fields: [String] = []
        _ = readRecord { fields.append($0) }
        return fields
    }

    /// Tab-separated files are often written without quoting, so a quote may be plain text. True when the
    /// quote at `start` has a partner that ends a field; without one the rest of the file would become
    /// a single cell.
    private func isClosedQuote(at start: Int) -> Bool {
        let quote = UInt8(ascii: "\"")
        let limit = min(bytes.count, start + Self.maxFieldBytes)
        var i = start + 1
        while i < limit {
            if bytes[i] == quote {
                guard i + 1 < bytes.count else { return true }
                let next = bytes[i + 1]
                if next == quote { i += 2; continue }
                return next == delimiter || next == 10 || next == 13
            }
            i += 1
        }
        return false
    }

    /// Reads one record, calls `emit` with every field (if non-nil) and returns the field count.
    private mutating func readRecord(_ emit: ((String) -> Void)?) -> Int {
        let quote = UInt8(ascii: "\"")
        let n = bytes.count
        var fieldCount = 0
        var value: [UInt8] = []
        func append(_ from: Int, _ to: Int) {
            guard emit != nil, to > from, value.count < Self.maxFieldBytes else { return }
            value.append(contentsOf: bytes[from..<min(to, from + Self.maxFieldBytes - value.count)])
        }
        while true {
            value.removeAll(keepingCapacity: true)
            if pos < n && bytes[pos] == quote && (delimiter != UInt8(ascii: "\t") || isClosedQuote(at: pos)) {
                pos += 1
                var segStart = pos
                var closed = false
                while pos < n {
                    if bytes[pos] == quote {
                        append(segStart, pos)
                        if pos + 1 < n && bytes[pos + 1] == quote {
                            if emit != nil { value.append(quote) }
                            pos += 2
                            segStart = pos
                            continue
                        }
                        pos += 1
                        closed = true
                        break
                    }
                    pos += 1
                }
                if !closed { append(segStart, pos) }
            }
            // Unquoted field, or junk after a closing quote (kept as text).
            let start = pos
            while pos < n {
                let c = bytes[pos]
                if c == delimiter || c == 10 || c == 13 { break }
                pos += 1
            }
            append(start, pos)
            emit?(String(decoding: value, as: UTF8.self))
            fieldCount += 1
            if pos >= n { return fieldCount }
            let c = bytes[pos]
            pos += 1
            if c == delimiter {
                if pos >= n { emit?(""); return fieldCount + 1 }
                continue
            }
            // Line break: CR, LF or CRLF.
            if c == 13 && pos < n && bytes[pos] == 10 { pos += 1 }
            return fieldCount
        }
    }
}
