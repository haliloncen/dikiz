import Foundation
import Yams

/// Front matter at the top of a Markdown file: YAML (`---`), TOML (`+++`) or a MultiMarkdown
/// metadata block (`Key: value` lines). Values keep their order for display.
public struct Frontmatter: Equatable {
    public enum Format: String { case yaml, toml, multimarkdown }

    /// A display value: scalars, lists (shown as chips) and nested maps.
    public indirect enum Value: Equatable {
        case scalar(String)
        case list([Value])
        case map([(String, Value)])
        case null

        public static func == (a: Value, b: Value) -> Bool {
            switch (a, b) {
            case let (.scalar(x), .scalar(y)): return x == y
            case let (.list(x), .list(y)): return x == y
            case let (.map(x), .map(y)): return x.map(\.0) == y.map(\.0) && x.map(\.1) == y.map(\.1)
            case (.null, .null): return true
            default: return false
            }
        }

        /// One-line text (thumbnails, titles).
        public var flatText: String {
            switch self {
            case .scalar(let s): return s
            case .list(let items): return items.map(\.flatText).joined(separator: ", ")
            case .map(let pairs): return pairs.map { "\($0.0): \($0.1.flatText)" }.joined(separator: "; ")
            case .null: return ""
            }
        }
    }

    public var format: Format
    /// Raw text between the fences.
    public var raw: String
    /// Parsed entries, or nil when the block is not a key/value map (shown raw).
    public var entries: [(String, Value)]?

    public static func == (a: Frontmatter, b: Frontmatter) -> Bool {
        a.format == b.format && a.raw == b.raw && a.entries?.map(\.0) == b.entries?.map(\.0)
            && a.entries?.map(\.1) == b.entries?.map(\.1)
    }

    /// Value of a top-level key (case-insensitive).
    public func value(_ key: String) -> Value? {
        entries?.first { $0.0.lowercased() == key.lowercased() }?.1
    }

    /// Title from `title`, else nil.
    public var title: String? {
        guard let v = value("title") else { return nil }
        let t = v.flatText.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    // MARK: Splitting

    /// Max size of a front matter block we parse (bigger blocks are shown as code).
    static let maxBytes = 64 * 1024
    /// Max nodes converted from YAML (guards against alias expansion "billion laughs").
    static let maxNodes = 4_000
    static let maxDepth = 8

    /// Splits front matter from the body. `multimarkdown` enables `Key: value` headers.
    public static func split(_ text: String, multimarkdown: Bool = false) -> (Frontmatter?, String) {
        // Only the start of the file is looked at; bytes keep an unclosed fence linear.
        let b = Array(text.utf8.prefix(maxBytes + 64))
        let start = b.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0 // byte order mark
        for (fence, format) in [(UInt8(ascii: "-"), Format.yaml), (UInt8(ascii: "+"), Format.toml)] {
            guard b.count >= start + 3, b[start] == fence, b[start + 1] == fence, b[start + 2] == fence else { continue }
            let first = lineEnd(b, from: start)
            guard first < b.count, isFence(b[start..<first], fence) else { continue }
            let contentStart = first + 1
            var lineStart = contentStart
            var close: Range<Int>?
            while lineStart < b.count {
                let end = lineEnd(b, from: lineStart)
                // A line cut off by the prefix is past the size limit.
                if end == b.count && text.utf8.count > b.count { break }
                let line = b[lineStart..<end]
                if isFence(line, fence) || (format == .yaml && isFence(line, UInt8(ascii: "."))) {
                    close = lineStart..<end
                    break
                }
                lineStart = end + 1
            }
            guard let close else { return (nil, text) }
            let raw = String(decoding: b[contentStart..<close.lowerBound], as: UTF8.self)
            let rest = String(decoding: text.utf8.dropFirst(close.upperBound + 1), as: UTF8.self)
            // "---" followed by text and "---" could be a thematic break + setext heading; only
            // accept it as front matter when the block looks like key/value data.
            let fm = format == .yaml ? parseYAML(raw) : parseTOML(raw)
            if fm.entries == nil && format == .yaml && !raw.contains(":") { return (nil, text) }
            return (fm, rest)
        }
        if multimarkdown, let (fm, rest) = splitMultiMarkdown(start > 0 ? String(decoding: text.utf8.dropFirst(start), as: UTF8.self) : text) { return (fm, rest) }
        return (nil, text)
    }

    private static func lineEnd(_ b: [UInt8], from start: Int) -> Int {
        var i = start
        while i < b.count && b[i] != 10 { i += 1 }
        return i
    }

    /// A line of exactly three `char`s, ignoring surrounding blanks.
    private static func isFence(_ line: ArraySlice<UInt8>, _ char: UInt8) -> Bool {
        func isBlank(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 13 }
        var i = line.startIndex, end = line.endIndex
        while i < end && isBlank(line[i]) { i += 1 }
        while end > i && isBlank(line[end - 1]) { end -= 1 }
        return end - i == 3 && line[i] == char && line[i + 1] == char && line[i + 2] == char
    }

    static func splitMultiMarkdown(_ text: String) -> (Frontmatter, String)? {
        var entries: [(key: String, lines: [String])] = []
        var lines: [Substring] = []
        var consumed = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            consumed += line.utf8.count + 1
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) { break }
            if consumed > maxBytes { return nil }
            if let colon = line.firstIndex(of: ":"), line.first.map({ $0.isLetter || $0.isNumber }) == true {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty, key.count <= 40, !key.contains("  ") else { return nil }
                entries.append((key, [line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)]))
            } else if line.first == " " || line.first == "\t", !entries.isEmpty {
                entries[entries.count - 1].lines.append(line.trimmingCharacters(in: .whitespaces))
            } else {
                return nil
            }
            lines.append(line)
        }
        guard !entries.isEmpty else { return nil }
        let rest = consumed >= text.utf8.count ? "" : String(decoding: text.utf8.dropFirst(consumed), as: UTF8.self)
        return (Frontmatter(format: .multimarkdown, raw: lines.joined(separator: "\n"),
                            entries: entries.map { ($0.key, .scalar($0.lines.joined(separator: " "))) }), rest)
    }

    // MARK: YAML

    public static func parseYAML(_ raw: String) -> Frontmatter {
        guard raw.utf8.count <= maxBytes else { return Frontmatter(format: .yaml, raw: raw, entries: nil) }
        guard let node = try? Yams.compose(yaml: raw) else { return Frontmatter(format: .yaml, raw: raw, entries: nil) }
        var budget = maxNodes
        guard case .mapping(let mapping) = node else { return Frontmatter(format: .yaml, raw: raw, entries: nil) }
        var entries: [(String, Value)] = []
        for (k, v) in mapping {
            budget -= 1
            if budget <= 0 { break }
            entries.append((scalarText(k), convert(v, depth: 1, budget: &budget)))
        }
        return Frontmatter(format: .yaml, raw: raw, entries: entries)
    }

    static func scalarText(_ node: Node) -> String {
        if case .scalar(let s) = node { return s.string }
        return (try? Yams.serialize(node: node).trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
    }

    static func convert(_ node: Node, depth: Int, budget: inout Int) -> Value {
        budget -= 1
        if budget <= 0 || depth > maxDepth { return .scalar("…") }
        switch node {
        case .scalar(let s):
            if s.style == .plain && (s.string == "~" || s.string == "null" || s.string.isEmpty) { return .null }
            return .scalar(s.string)
        case .sequence(let seq):
            var items: [Value] = []
            for child in seq {
                if budget <= 0 { items.append(.scalar("…")); break }
                items.append(convert(child, depth: depth + 1, budget: &budget))
            }
            return .list(items)
        case .mapping(let map):
            var pairs: [(String, Value)] = []
            for (k, v) in map {
                if budget <= 0 { pairs.append(("…", .null)); break }
                pairs.append((scalarText(k), convert(v, depth: depth + 1, budget: &budget)))
            }
            return .map(pairs)
        case .alias:
            return .scalar("*alias")
        }
    }

    // MARK: TOML (flat subset: key = value, arrays of scalars, [tables] as nested maps)

    public static func parseTOML(_ raw: String) -> Frontmatter {
        var entries: [(String, Value)] = []
        var table: String?
        var tableEntries: [(String, Value)] = []
        func closeTable() {
            if let t = table { entries.append((t, .map(tableEntries))) }
            tableEntries = []
        }
        for line in raw.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("#") { continue }
            if l.hasPrefix("[") && l.hasSuffix("]") {
                closeTable()
                table = String(l.dropFirst().dropLast()).trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                continue
            }
            guard let eq = l.firstIndex(of: "=") else { return Frontmatter(format: .toml, raw: raw, entries: nil) }
            let key = l[..<eq].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let value = tomlValue(l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces))
            if table != nil { tableEntries.append((key, value)) } else { entries.append((key, value)) }
        }
        closeTable()
        return Frontmatter(format: .toml, raw: raw, entries: entries.isEmpty ? nil : entries)
    }

    static func tomlValue(_ v: String) -> Value {
        if v.hasPrefix("[") && v.hasSuffix("]") {
            let inner = v.dropFirst().dropLast()
            let items = inner.split(separator: ",").map { tomlValue($0.trimmingCharacters(in: .whitespaces)) }
            return .list(items.filter { $0 != .scalar("") })
        }
        if v.count >= 2, let f = v.first, f == "\"" || f == "'", v.last == f {
            return .scalar(String(v.dropFirst().dropLast()))
        }
        return .scalar(v)
    }
}
