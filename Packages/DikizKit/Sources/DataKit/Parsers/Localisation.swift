import Core
import Foundation
import TextCore

public enum LocFormat: String, Sendable, CaseIterable {
    case strings, stringsdict, xcstrings, po, xliff, arb

    public init?(extension ext: String) {
        switch ext.lowercased() {
        case "strings": self = .strings
        case "stringsdict": self = .stringsdict
        case "xcstrings": self = .xcstrings
        case "po": self = .po
        case "xliff", "xlf": self = .xliff
        case "arb": self = .arb
        default: return nil
        }
    }

    public var label: String {
        switch self {
        case .strings: return L("Strings file")
        case .stringsdict: return L("Strings dictionary")
        case .xcstrings: return L("String Catalog")
        case .po: return L("Gettext PO")
        case .xliff: return L("XLIFF")
        case .arb: return L("Flutter ARB")
        }
    }
}

public enum LocState: String, Sendable {
    case translated, needsReview = "needs review", untranslated, stale

    public var label: String { L(rawValue) }
}

public struct LocRow: Sendable, Equatable {
    public var key: String
    public var source: String?
    public var values: [String: String]
    public var states: [String: LocState]
    public var comment: String?
    /// False for keys marked "do not translate" (excluded from completion).
    public var translatable: Bool = true
}

/// A localisation file as a key x language table.
public struct LocTable: Sendable {
    public var format: LocFormat
    public var sourceLanguage: String?
    /// Target languages, in display order (source language excluded).
    public var languages: [String]
    public var rows: [LocRow]
    public var truncated: Bool = false

    public var keyCount: Int { rows.count }

    /// Share of translatable rows translated (state `translated`) for `language`.
    public func completion(_ language: String) -> Double {
        // Nothing read is not "everything translated".
        if rows.isEmpty { return 0 }
        let candidates = rows.filter(\.translatable)
        guard !candidates.isEmpty else { return 1 }
        let done = candidates.filter { $0.states[language] == .translated }.count
        return Double(done) / Double(candidates.count)
    }

    /// Text dump for golden tests.
    public func describe() -> String {
        var out = "format=\(format.rawValue) source=\(sourceLanguage ?? "-") languages=\(languages.joined(separator: ",")) keys=\(rows.count)\n"
        for lang in languages { out += "  \(lang) \(DataFormat.percent(completion(lang)))\n" }
        for r in rows {
            var line = "\(r.key) | \(r.source ?? "-")"
            for lang in languages {
                line += " | \(lang)=\(r.values[lang] ?? "-")[\(r.states[lang]?.rawValue ?? "-")]"
            }
            if let c = r.comment { line += " # \(c)" }
            if !r.translatable { line += " (no-translate)" }
            out += line + "\n"
        }
        return out
    }
}

public enum LocError: Error, CustomStringConvertible {
    case unreadable(String)
    public var description: String {
        switch self { case .unreadable(let why): return why }
    }
}

/// Parsers for .strings, .stringsdict, .xcstrings, .po, .xliff and .arb.
public enum LocalisationParser {
    public static let maxBytes: Int64 = 32 * 1024 * 1024
    public static let maxRows = 20_000

    public static func load(_ url: URL, format: LocFormat? = nil, deadline: Date = .distantFuture) throws -> LocTable {
        guard let fmt = format ?? LocFormat(extension: url.pathExtension) else { throw LocError.unreadable("unknown format") }
        let data = try FileReading.mapped(url, maxBytes: maxBytes)
        var table = try parse(data, format: fmt, deadline: deadline)
        if table.languages.isEmpty || table.languages == ["value"], let lang = languageFromPath(url) {
            // Single-language files: name the column after the .lproj folder / file name.
            table.languages = [lang]
            table.rows = table.rows.map { row in
                var r = row
                if let v = r.values["value"] { r.values = [lang: v] }
                if let s = r.states["value"] { r.states = [lang: s] }
                return r
            }
        }
        return table
    }

    public static func parse(_ data: Data, format: LocFormat, deadline: Date = .distantFuture) throws -> LocTable {
        switch format {
        case .strings: return try parseStrings(data, deadline: deadline)
        case .stringsdict: return try parseStringsdict(data)
        case .xcstrings: return try parseXCStrings(data, deadline: deadline)
        case .po: return try parsePO(data, deadline: deadline)
        case .xliff: return try parseXLIFF(data, deadline: deadline)
        case .arb: return try parseARB(data)
        }
    }

    /// "tr" from ".../tr.lproj/Localizable.strings", "app_tr.arb" or "tr.po"; "pt_BR" from
    /// "app_pt_BR.arb"; "zh-Hans" from "messages.zh-Hans.xlf". Nil when the name has no known language.
    static func languageFromPath(_ url: URL) -> String? {
        let parent = url.deletingLastPathComponent().lastPathComponent
        if parent.hasSuffix(".lproj") { return String(parent.dropLast(6)) }
        let stem = url.deletingPathExtension().lastPathComponent
        // Parts with the index where each begins, so the code is returned as it is written.
        let parts = stem.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "." })
        for (i, part) in parts.enumerated().suffix(3) where isLanguageCode(part) {
            let rest = parts[(i + 1)...]
            let isTail: Bool
            switch rest.count {
            case 0: isTail = true
            case 1: isTail = isRegion(rest.first!) || isScript(rest.first!)
            default: isTail = isScript(rest.first!) && isRegion(rest.last!)
            }
            if isTail { return String(stem[part.startIndex...]) }
        }
        return nil
    }

    /// ISO 639-1 codes, plus the three-letter codes apps really ship (most three-letter words, such
    /// as "app" or "log", are also the code of some small language).
    static func isLanguageCode(_ s: Substring) -> Bool {
        s.allSatisfy { $0.isASCII && $0.isLowercase } && (s.count == 2 ? twoLetterLanguages : threeLetterLanguages).contains(String(s))
    }

    static let twoLetterLanguages = Set(Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 }).union(["he", "iw", "id", "in", "no", "sh"])
    static let threeLetterLanguages: Set<String> = [
        "fil", "haw", "yue", "ckb", "kab", "ceb", "hmn", "kok", "mai", "bho", "doi", "ilo", "kri", "mni", "nso", "ast", "arn", "chr", "gsw",
        "hsb", "dsb", "sah", "tet", "tpi", "syr", "shi", "zgh", "vai", "sat", "scn", "szl", "vec", "lmo", "lij", "fur", "frr", "nds", "csb",
        "sco", "fry", "crh", "kmr", "pcm", "quz", "quc", "tzm", "bem", "ber", "cgg", "lzh", "nan", "hak", "wuu", "arz", "ary", "apc",
        "eng", "tur", "deu", "ger", "fra", "fre", "spa", "ita", "por", "rus", "jpn", "kor", "zho", "chi", "ara", "nld", "dut", "pol", "ukr", "ell",
    ]

    static func isRegion(_ s: Substring) -> Bool {
        s.count == 2 && s.allSatisfy { $0.isASCII && $0.isUppercase } || s.count == 3 && s.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func isScript(_ s: Substring) -> Bool {
        s.count == 4 && s.first!.isUppercase && s.dropFirst().allSatisfy { $0.isASCII && $0.isLowercase }
    }

    static func text(_ data: Data) throws -> String {
        guard let d = TextDecoding.decode(data) else { throw LocError.unreadable("binary content") }
        var s = d.text
        if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        return s
    }

    // MARK: .strings

    static func parseStrings(_ data: Data, deadline: Date) throws -> LocTable {
        if data.starts(with: Array("bplist".utf8)) {
            // Compiled .strings in app bundles: a binary plist dictionary.
            guard let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw LocError.unreadable("binary strings file is not a dictionary")
            }
            let rows = dict.keys.sorted().prefix(maxRows).map { k in
                LocRow(key: k, source: nil, values: ["value": ScalarText.of(dict[k])], states: ["value": .translated], comment: nil)
            }
            return LocTable(format: .strings, sourceLanguage: nil, languages: ["value"], rows: Array(rows), truncated: dict.count > maxRows)
        }
        var scanner = StringsScanner(text: try text(data))
        var table = LocTable(format: .strings, sourceLanguage: nil, languages: ["value"], rows: [])
        var comment: String?
        while let token = try scanner.next() {
            switch token {
            case .comment(let c): comment = c
            case .pair(let k, let v):
                table.rows.append(LocRow(key: k, source: nil, values: ["value": v], states: ["value": v.isEmpty ? .untranslated : .translated], comment: comment))
                comment = nil
                if table.rows.count >= maxRows || table.rows.count & 255 == 0 && Date() > deadline {
                    table.truncated = !scanner.atEnd
                    return table
                }
            }
        }
        return table
    }

    /// Tokenizer for the OpenStep strings-file syntax: `"key" = "value"; /* comment */ // comment`.
    /// Works on UTF-8 bytes, so CR, LF and CRLF all end a line (Swift sees CRLF as one Character).
    struct StringsScanner {
        enum Token { case comment(String), pair(String, String) }
        let bytes: [UInt8]
        var i = 0
        init(text: String) { bytes = Array(text.utf8) }

        var atEnd: Bool { i >= bytes.count }

        mutating func next() throws -> Token? {
            skipSpace()
            guard i < bytes.count else { return nil }
            if let c = comment() { return .comment(c) }
            let key = try value()
            skipSpaceAndComments()
            var v = key
            if i < bytes.count && bytes[i] == UInt8(ascii: "=") {
                i += 1
                skipSpaceAndComments()
                v = try value()
                skipSpaceAndComments()
            }
            if i < bytes.count {
                guard bytes[i] == UInt8(ascii: ";") else { throw LocError.unreadable("expected ';' on line \(line)") }
                i += 1
            }
            return .pair(key, v)
        }

        /// 1-based line of the current position (error messages only).
        private var line: Int {
            var n = 1
            for k in 0..<min(i, bytes.count) where bytes[k] == 10 || bytes[k] == 13 && !(k + 1 < bytes.count && bytes[k + 1] == 10) { n += 1 }
            return n
        }

        private func starts(with a: Character, _ b: Character) -> Bool {
            i + 1 < bytes.count && bytes[i] == a.asciiValue && bytes[i + 1] == b.asciiValue
        }

        /// Reads the comment at the current position, if there is one.
        private mutating func comment() -> String? {
            let start = i + 2
            if starts(with: "/", "*") {
                i = start
                while i < bytes.count && !starts(with: "*", "/") { i += 1 }
                let end = min(i, bytes.count)
                i = min(i + 2, bytes.count)
                return String(decoding: bytes[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if starts(with: "/", "/") {
                while i < bytes.count && bytes[i] != 10 && bytes[i] != 13 { i += 1 }
                return String(decoding: bytes[min(start, i)..<i], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            }
            return nil
        }

        private mutating func skipSpace() {
            while i < bytes.count {
                switch bytes[i] {
                case 9...13, 32: i += 1
                case 0xC2 where i + 1 < bytes.count && (bytes[i + 1] == 0xA0 || bytes[i + 1] == 0x85): i += 2             // NBSP, NEL
                case 0xEF where i + 2 < bytes.count && bytes[i + 1] == 0xBB && bytes[i + 2] == 0xBF: i += 3                // BOM
                case 0xE2 where i + 2 < bytes.count && bytes[i + 1] == 0x80 && (0x80...0xAF).contains(bytes[i + 2]): i += 3 // U+2000...U+202F
                case 0xE3 where i + 2 < bytes.count && bytes[i + 1] == 0x80 && bytes[i + 2] == 0x80: i += 3                // U+3000
                default: return
                }
            }
        }

        private mutating func skipSpaceAndComments() {
            repeat { skipSpace() } while comment() != nil
        }

        private mutating func value() throws -> String {
            guard i < bytes.count else { throw LocError.unreadable("unexpected end") }
            let quote = bytes[i]
            if quote == UInt8(ascii: "\"") {
                i += 1
                var out: [UInt8] = []
                while i < bytes.count && bytes[i] != quote {
                    if bytes[i] == UInt8(ascii: "\\") && i + 1 < bytes.count {
                        i += 1
                        escape(into: &out)
                    } else {
                        out.append(bytes[i])
                        i += 1
                    }
                }
                guard i < bytes.count else { throw LocError.unreadable("unterminated string") }
                i += 1
                return String(decoding: out, as: UTF8.self)
            }
            // Unquoted OpenStep token.
            let start = i
            while i < bytes.count, Self.isBare(bytes[i]) { i += 1 }
            guard i > start else { throw LocError.unreadable("unexpected character on line \(line)") }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }

        private static func isBare(_ c: UInt8) -> Bool {
            c >= 0x80 || (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || "_$+/:.-".utf8.contains(c)
        }

        /// The character after a backslash; `\Uxxxx` is a UTF-16 unit, so emoji come as two.
        private mutating func escape(into out: inout [UInt8]) {
            let c = bytes[i]
            switch c {
            case UInt8(ascii: "n"): out.append(10)
            case UInt8(ascii: "t"): out.append(9)
            case UInt8(ascii: "r"): out.append(13)
            case UInt8(ascii: "U"), UInt8(ascii: "u"):
                guard let first = hex4(at: i + 1) else { out.append(c); break }
                i += 4
                var units = [first]
                if (0xD800...0xDBFF).contains(first), i + 2 < bytes.count, bytes[i + 1] == UInt8(ascii: "\\"),
                   bytes[i + 2] | 0x20 == UInt8(ascii: "u"), let second = hex4(at: i + 3), (0xDC00...0xDFFF).contains(second) {
                    units.append(second)
                    i += 6
                }
                out.append(contentsOf: String(decoding: units, as: UTF16.self).utf8)
            default: out.append(c)
            }
            i += 1
        }

        private func hex4(at start: Int) -> UInt16? {
            guard start + 4 <= bytes.count, bytes[start..<start + 4].allSatisfy({ isxdigit(Int32($0)) != 0 }) else { return nil }
            return UInt16(String(decoding: bytes[start..<start + 4], as: UTF8.self), radix: 16)
        }
    }

    // MARK: .stringsdict

    static func parseStringsdict(_ data: Data) throws -> LocTable {
        guard let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw LocError.unreadable("not a property-list dictionary")
        }
        var rows: [LocRow] = []
        for key in dict.keys.sorted() {
            guard let entry = dict[key] as? [String: Any] else {
                rows.append(LocRow(key: key, source: nil, values: ["value": ScalarText.of(dict[key])], states: ["value": .translated], comment: nil))
                continue
            }
            let format = entry["NSStringLocalizedFormatKey"] as? String ?? ""
            rows.append(LocRow(key: key, source: nil, values: ["value": format], states: ["value": format.isEmpty ? .untranslated : .translated], comment: nil))
            for variable in entry.keys.sorted() where variable != "NSStringLocalizedFormatKey" {
                guard let spec = entry[variable] as? [String: Any] else { continue }
                for category in ["zero", "one", "two", "few", "many", "other"] {
                    if let v = spec[category] as? String {
                        rows.append(LocRow(key: "\(key) · \(variable) · \(category)", source: nil, values: ["value": v],
                                           states: ["value": v.isEmpty ? .untranslated : .translated], comment: nil))
                    }
                }
            }
            if rows.count >= maxRows { break }
        }
        return LocTable(format: .stringsdict, sourceLanguage: nil, languages: ["value"], rows: Array(rows.prefix(maxRows)), truncated: rows.count > maxRows)
    }

    // MARK: .xcstrings

    static func jsonObject(_ data: Data) throws -> [String: Any] {
        do {
            if let root = try SafeJSON.dictionary(with: data) { return root }
        } catch let error as JSONDocError { throw LocError.unreadable(error.description) } catch {}
        throw LocError.unreadable("not a JSON object")
    }

    static func parseXCStrings(_ data: Data, deadline: Date) throws -> LocTable {
        let root = try jsonObject(data)
        let source = root["sourceLanguage"] as? String ?? "en"
        let strings = root["strings"] as? [String: Any] ?? [:]
        var languages = Set<String>()
        var rows: [LocRow] = []
        for key in strings.keys.sorted() {
            let entry = strings[key] as? [String: Any] ?? [:]
            let locs = entry["localizations"] as? [String: Any] ?? [:]
            var values: [String: String] = [:]
            var states: [String: LocState] = [:]
            for (lang, raw) in locs {
                guard let loc = raw as? [String: Any] else { continue }
                let (v, s) = xcValue(loc)
                values[lang] = v
                states[lang] = s
                languages.insert(lang)
            }
            let sourceValue = values[source] ?? key
            var row = LocRow(key: key, source: sourceValue, values: values, states: states,
                             comment: entry["comment"] as? String)
            if let should = entry["shouldTranslate"] as? Bool, !should { row.translatable = false }
            if entry["extractionState"] as? String == "stale" {
                for lang in row.states.keys { row.states[lang] = .stale }
            }
            rows.append(row)
            if rows.count >= maxRows || rows.count & 255 == 0 && Date() > deadline { break }
        }
        languages.remove(source)
        return LocTable(format: .xcstrings, sourceLanguage: source, languages: languages.sorted(), rows: rows,
                        truncated: strings.count > rows.count)
    }

    /// Value and state of one localisation (stringUnit, or plural/device variations).
    static func xcValue(_ loc: [String: Any]) -> (String, LocState) {
        if let unit = loc["stringUnit"] as? [String: Any] {
            return (unit["value"] as? String ?? "", xcState(unit["state"] as? String))
        }
        if let variations = loc["variations"] as? [String: Any] {
            var parts: [String] = []
            var allTranslated = true
            var anyReview = false
            for kind in variations.keys.sorted() {
                guard let cases = variations[kind] as? [String: Any] else { continue }
                let order = ["zero", "one", "two", "few", "many", "other"]
                let keys = cases.keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
                for c in keys {
                    guard let sub = cases[c] as? [String: Any] else { continue }
                    let (v, s) = xcValue(sub)
                    parts.append("\(c): \(v)")
                    if s != .translated { allTranslated = false }
                    if s == .needsReview { anyReview = true }
                }
            }
            return (parts.joined(separator: " · "), anyReview ? .needsReview : (allTranslated && !parts.isEmpty ? .translated : .untranslated))
        }
        return ("", .untranslated)
    }

    static func xcState(_ s: String?) -> LocState {
        switch s {
        case "translated": return .translated
        case "needs_review": return .needsReview
        case "stale": return .stale
        default: return .untranslated
        }
    }

    // MARK: .po

    static func parsePO(_ data: Data, deadline: Date) throws -> LocTable {
        let text = try text(data)
        struct Entry { var ctx: String?; var id: String?; var plural: String?; var strs: [Int: String] = [:]; var fuzzy = false; var comment: String?; var obsolete = false; var seenStr = false }
        var entries: [Entry] = []
        var cur = Entry()
        var field: String?  // "msgctxt", "msgid", "msgid_plural", "msgstr[n]"
        func flush() {
            if cur.id != nil { entries.append(cur) }
            cur = Entry()
            field = nil
        }
        // Appends in place: a text can go on over any number of lines.
        func add(_ s: String, to text: inout String?) { if text?.append(s) == nil { text = s } }
        func append(_ s: String) {
            switch field {
            case "msgctxt": add(s, to: &cur.ctx)
            case "msgid": add(s, to: &cur.id)
            case "msgid_plural": add(s, to: &cur.plural)
            case let f? where f.hasPrefix("msgstr["):
                let idx = Int(f.dropFirst(7).dropLast()) ?? 0
                cur.strs[idx, default: ""].append(s)
            default: break
            }
        }
        var cut = false
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if entries.count > maxRows || entries.count & 255 == 255 && Date() > deadline { cut = true; break }
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            var obsolete = false
            if line.hasPrefix("#~") {
                obsolete = true
                line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
            } else if line.hasPrefix("#") {
                if cur.seenStr { flush() }
                if line.hasPrefix("#,") && line.contains("fuzzy") { cur.fuzzy = true }
                if line.hasPrefix("#.") { cur.comment = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                continue
            }
            if line.hasPrefix("\"") { append(poUnquote(line)); continue }
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let keyword = String(parts[0])
            if (keyword == "msgctxt" || keyword == "msgid") && cur.seenStr { flush() }
            if obsolete { cur.obsolete = true }
            switch keyword {
            case "msgctxt", "msgid", "msgid_plural": field = keyword
            case "msgstr": field = "msgstr[0]"; cur.seenStr = true
            default:
                if keyword.hasPrefix("msgstr[") { field = keyword; cur.seenStr = true } else { field = nil }
            }
            if field == "msgid" && cur.id == nil { cur.id = "" }
            append(poUnquote(String(parts[1])))
        }
        flush()
        var language: String?
        var rows: [LocRow] = []
        for e in entries where !e.obsolete {
            guard let id = e.id else { continue }
            if id.isEmpty && e.ctx == nil {
                // Header entry: "Language: tr\n".
                for line in (e.strs[0] ?? "").split(separator: "\n") where line.lowercased().hasPrefix("language:") {
                    let v = line.dropFirst(9).trimmingCharacters(in: .whitespaces)
                    if !v.isEmpty { language = v }
                }
                continue
            }
            let translation: String
            if e.plural != nil {
                translation = e.strs.keys.sorted().map { "[\($0)] \(e.strs[$0] ?? "")" }.joined(separator: " · ")
            } else {
                translation = e.strs[0] ?? ""
            }
            let empty = e.strs.values.allSatisfy { $0.isEmpty }
            let state: LocState = empty ? .untranslated : (e.fuzzy ? .needsReview : .translated)
            let key = e.ctx.map { "\($0) · \(id)" } ?? id
            rows.append(LocRow(key: key, source: e.plural.map { "\(id) / \($0)" } ?? id, values: ["value": translation],
                               states: ["value": state], comment: e.comment))
            if rows.count >= maxRows { break }
        }
        let lang = language ?? "value"
        let mapped = rows.map { r -> LocRow in
            var m = r
            m.values = [lang: r.values["value"] ?? ""]
            m.states = [lang: r.states["value"] ?? .untranslated]
            return m
        }
        return LocTable(format: .po, sourceLanguage: nil, languages: [lang], rows: mapped, truncated: cut || rows.count >= maxRows)
    }

    static func poUnquote(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("\"") else { return "" }
        t.removeFirst()
        if t.hasSuffix("\"") { t.removeLast() }
        var out = ""
        var it = t.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() {
                switch n {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                default: out.append(n)
                }
            } else {
                out.append(c)
            }
        }
        return out
    }

    // MARK: .xliff (1.2 and 2.x)

    static func parseXLIFF(_ data: Data, deadline: Date) throws -> LocTable {
        let delegate = XLIFFDelegate(deadline: deadline)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        let ok = parser.parse()
        if !ok && delegate.rows.isEmpty {
            throw LocError.unreadable(parser.parserError.map { "XML error: \(($0 as NSError).code)" } ?? "XML error")
        }
        // One row per (file, id). The same unit in another target language fills another column of that
        // row; a repeated id in the same language is a different unit and gets its own row.
        struct RowKey: Hashable { let file: String, id: String, repeatCount: Int }
        struct UnitKey: Hashable { let file: String, id: String, lang: String }
        let names = shortestDistinctPaths(delegate.files)
        var byKey: [RowKey: Int] = [:]
        var seen: [UnitKey: Int] = [:]
        var rows: [LocRow] = []
        var languages: [String] = []
        for u in delegate.rows {
            if !languages.contains(u.lang) { languages.append(u.lang) }
            let unit = UnitKey(file: u.file, id: u.id, lang: u.lang)
            let key = RowKey(file: u.file, id: u.id, repeatCount: seen[unit, default: 0])
            seen[unit, default: 0] += 1
            if let idx = byKey[key] {
                rows[idx].values[u.lang] = u.target ?? ""
                rows[idx].states[u.lang] = u.state
            } else {
                if rows.count >= maxRows { break }
                byKey[key] = rows.count
                let label = names.count < 2 || u.file.isEmpty ? u.id : "\(names[u.file] ?? u.file) · \(u.id)"
                rows.append(LocRow(key: label, source: u.source, values: [u.lang: u.target ?? ""], states: [u.lang: u.state], comment: u.note,
                                   translatable: u.translatable))
            }
        }
        return LocTable(format: .xliff, sourceLanguage: delegate.sourceLanguage, languages: languages, rows: rows,
                        truncated: !ok || rows.count >= maxRows)
    }

    /// Shortest trailing part of each path that no other path shares:
    /// "Localizable.strings", but "App/en.lproj/InfoPlist.strings" next to "Widget/en.lproj/InfoPlist.strings".
    static func shortestDistinctPaths(_ paths: Set<String>) -> [String: String] {
        let parts = paths.map { ($0, $0.split(separator: "/").map(String.init)) }
        var out: [String: String] = [:]
        var open = parts
        var length = 1
        while !open.isEmpty {
            func tail(_ p: [String]) -> String { p.suffix(length).joined(separator: "/") }
            let counts = Dictionary(grouping: open, by: { tail($0.1) }).mapValues(\.count)
            var next: [(String, [String])] = []
            for p in open {
                if counts[tail(p.1)] == 1 || length >= p.1.count { out[p.0] = p.1.isEmpty ? p.0 : tail(p.1) } else { next.append(p) }
            }
            open = next
            length += 1
        }
        return out
    }

    final class XLIFFDelegate: NSObject, XMLParserDelegate {
        struct Unit { var file: String; var id: String; var source: String; var target: String?; var state: LocState; var note: String?; var lang: String; var translatable: Bool }
        let deadline: Date
        var rows: [Unit] = []
        var sourceLanguage: String?
        var targetLanguage = "target"
        /// Full `original` path of the current file.
        var fileName = ""
        var files = Set<String>()
        var unitID: String?
        /// `translate` attribute of the open file and group elements, innermost last.
        var translate: [Bool] = []
        var unitTranslatable = true
        /// Depth inside elements with suggestions, not the translation itself.
        var ignored = 0
        static let ignoredElements: Set<String> = ["alt-trans", "matches", "glossary", "reference"]
        var source = "", target: String?, note: String?
        var targetState: String?
        var segmentState: String?
        var capture: String?  // "source" | "target" | "note"
        var buffer = ""
        var elementCount = 0

        init(deadline: Date) { self.deadline = deadline }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            elementCount += 1
            if elementCount & 1023 == 0 && Date() > deadline { parser.abortParsing() }
            let local = name.split(separator: ":").last.map(String.init) ?? name
            if Self.ignoredElements.contains(local) { ignored += 1 }
            if ignored > 0 { return }
            let translatable = attributes["translate"].map { $0 != "no" } ?? (translate.last ?? true)
            switch local {
            case "xliff":
                if let s = attributes["srcLang"] { sourceLanguage = s }
                if let t = attributes["trgLang"] { targetLanguage = t }
            case "file":
                fileName = attributes["original"] ?? attributes["id"] ?? ""
                files.insert(fileName)
                translate.append(translatable)
                if let s = attributes["source-language"] { sourceLanguage = s }
                if let t = attributes["target-language"] { targetLanguage = t }
            case "group":
                translate.append(translatable)
            case "trans-unit", "unit":
                unitTranslatable = translatable
                unitID = attributes["resname"] ?? attributes["id"] ?? attributes["name"] ?? "?"
                source = ""; target = nil; note = nil; targetState = nil; segmentState = nil
            case "segment":
                segmentState = attributes["state"]
            case "source", "target", "note":
                if unitID != nil && capture == nil {
                    capture = local
                    buffer = ""
                    if local == "target" { targetState = attributes["state"] ?? targetState }
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if ignored == 0 && capture != nil && buffer.utf16.count < 100_000 { buffer += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let local = name.split(separator: ":").last.map(String.init) ?? name
            if Self.ignoredElements.contains(local) { ignored = max(0, ignored - 1); return }
            if ignored > 0 { return }
            if local == "file" || local == "group" { _ = translate.popLast() }
            if let c = capture, c == local {
                switch c {
                case "source": source += buffer
                case "target": target = (target ?? "") + buffer
                default: note = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                capture = nil
                return
            }
            if local == "trans-unit" || local == "unit", let id = unitID {
                let state = Self.state(targetState ?? segmentState, hasTarget: !(target ?? "").isEmpty)
                rows.append(Unit(file: fileName, id: id, source: source, target: target, state: state, note: note, lang: targetLanguage, translatable: unitTranslatable))
                unitID = nil
            }
        }

        static func state(_ raw: String?, hasTarget: Bool) -> LocState {
            switch raw {
            case "translated", "final", "signed-off", "reviewed": return hasTarget ? .translated : .untranslated
            case "needs-review-translation", "needs-review-l10n", "needs-review-adaptation", "needs-translation", "needs-l10n", "needs-adaptation":
                return hasTarget ? .needsReview : .untranslated
            case "new", "initial": return hasTarget ? .needsReview : .untranslated
            default: return hasTarget ? .translated : .untranslated
            }
        }
    }

    // MARK: .arb

    static func parseARB(_ data: Data) throws -> LocTable {
        let root = try jsonObject(data)
        let lang = root["@@locale"] as? String ?? "value"
        var rows: [LocRow] = []
        for key in root.keys.sorted() where !key.hasPrefix("@") {
            let v = ScalarText.of(root[key])
            let meta = root["@\(key)"] as? [String: Any]
            rows.append(LocRow(key: key, source: nil, values: [lang: v], states: [lang: v.isEmpty ? .untranslated : .translated],
                               comment: meta?["description"] as? String))
            if rows.count >= maxRows { break }
        }
        return LocTable(format: .arb, sourceLanguage: nil, languages: [lang], rows: rows)
    }
}
