import Foundation

// Small, linear-time summaries of developer text formats. Every parser here is tolerant:
// malformed or truncated input yields partial results, never a crash or a hang.

/// Calls `body` with the bytes of each line of `text` without its terminator (LF, CRLF, CR).
/// Return false from `body` to stop.
func forEachLineBytes(_ text: String, limit: Int = .max, _ body: (Int, UnsafeBufferPointer<UInt8>) -> Bool) {
    var contiguous = text
    contiguous.withUTF8 { buf in forEachLine(in: buf, limit: limit, body) }
}

private func forEachLine(in buf: UnsafeBufferPointer<UInt8>, limit: Int, _ body: (Int, UnsafeBufferPointer<UInt8>) -> Bool) {
    guard let base = buf.baseAddress else { return }
    let count = buf.count
    var n = 0, start = 0
    // memchr finds LF and CR; the next CR is remembered so files without CR scan once.
    func find(_ byte: Int32, from: Int) -> Int {
        memchr(base + from, byte, count - from).map { base.distance(to: $0.assumingMemoryBound(to: UInt8.self)) } ?? count
    }
    var nextCR = find(13, from: 0)
    while start < count, n < limit {
        let lf = find(10, from: start)
        if nextCR < start { nextCR = find(13, from: start) }
        let end = min(lf, nextCR)
        if !body(n, UnsafeBufferPointer(start: base + start, count: end - start)) { return }
        n += 1
        start = end + 1
        if end < count, base[end] == 13, start < count, base[start] == 10 { start += 1 }
    }
}

/// Calls `body` for each line of `text` without its terminator (LF, CRLF, CR), scanning UTF-8.
/// Return false from `body` to stop.
func forEachLine(_ text: String, limit: Int = .max, _ body: (Int, Substring) -> Bool) {
    var contiguous = text
    contiguous.makeContiguousUTF8()
    let s = contiguous
    let u = s.utf8
    u.withContiguousStorageIfAvailable { buf in
        guard let base = buf.baseAddress else { return }
        // Lines point into this buffer, so their addresses give offsets in `s`. (A second
        // `withUTF8` would not do: short strings are copied to the stack each time.)
        forEachLine(in: buf, limit: limit) { n, line in
            let start = line.baseAddress.map { base.distance(to: $0) } ?? 0
            return body(n, s[u.index(u.startIndex, offsetBy: start)..<u.index(u.startIndex, offsetBy: start + line.count)])
        }
    }
}

extension UnsafeBufferPointer where Element == UInt8 {
    func hasPrefix(_ s: StaticString) -> Bool {
        let n = s.utf8CodeUnitCount
        return count >= n && n > 0 && memcmp(baseAddress!, s.utf8Start, n) == 0
    }
    func equals(_ s: StaticString) -> Bool { count == s.utf8CodeUnitCount && hasPrefix(s) }
    var string: String { String(decoding: self, as: UTF8.self) }
    func from(_ offset: Int) -> Self { offset < count ? Self(rebasing: self[offset...]) : Self(rebasing: self[count...]) }
    func offset(of s: StaticString) -> Int? {
        guard let base = baseAddress, let hit = memmem(base, count, s.utf8Start, s.utf8CodeUnitCount) else { return nil }
        return UnsafeRawPointer(base).distance(to: UnsafeRawPointer(hit))
    }
}

/// True when the line has only spaces and tabs.
func isBlank(_ line: Substring) -> Bool { line.utf8.allSatisfy { $0 == 32 || $0 == 9 } }

// MARK: - Diff

public struct DiffStats: Equatable, Sendable {
    public enum LineKind: UInt8, Sendable { case other, header, hunk, context, added, deleted }

    public var files = 0
    public var additions = 0
    public var deletions = 0
    public var hunks = 0
    public var fileNames: [String] = []
    /// What every line of the text is. `+` and `-` lines count only inside hunks, so the commit
    /// message and signature of `git format-patch` are `.other`.
    public var lines: [LineKind] = []

    /// Unified, combined (`git diff --cc`), normal and context diffs.
    public static func parse(_ text: String) -> DiffStats {
        var s = DiffStats()
        var parser = Parser()
        forEachLineBytes(text) { _, line in
            let kind = parser.next(line, &s)
            s.lines.append(kind)
            if kind == .added { s.additions += 1 } else if kind == .deleted { s.deletions += 1 } else if kind == .hunk { s.hunks += 1 }
            return true
        }
        if s.files == 0, s.hunks > 0 { s.files = 1 } // plain `diff a b` names no file
        return s
    }

    private struct Parser {
        /// `uncounted`: after the last counted line of a hunk. Hand-written patches often have
        /// more lines than their header says, so `+` and `-` lines right there still count.
        enum Section { case none, normal, contextOld, contextNew, uncounted }
        /// Lines the current hunk still has, per old file (combined diffs have several) and new.
        var old: [Int] = []
        var new = 0
        var inHunk = false
        var section = Section.none
        var named = false       // a `diff --git` line has named the next `+++` already
        var oldName = ""

        mutating func next(_ b: UnsafeBufferPointer<UInt8>, _ s: inout DiffStats) -> LineKind {
            if inHunk {
                if let kind = hunkLine(b) {
                    inHunk = new > 0 || (old.count == 1 ? old[0] > 0 : old.contains { $0 > 0 })
                    return kind
                }
                inHunk = false // the hunk is shorter than its header says
            }
            guard let first = b.first else { return .other }
            switch first {
            case 100 where b.hasPrefix("diff "): // diff --git a/x b/x
                section = .none
                named = true
                if b.hasPrefix("diff --git ") {
                    s.files += 1
                    if let at = b.offset(of: " b/") { s.fileNames.append(b.from(at + 3).string) }
                } else if b.hasPrefix("diff --cc ") || b.hasPrefix("diff --combined ") {
                    s.files += 1
                    s.fileNames.append(b.string.split(separator: " ", maxSplits: 2).last.map(String.init) ?? "")
                } else { named = false } // diff -ru a b: the +++ line has the name
                return .header
            case 64 where b.hasPrefix("@@"):
                readCounts(b)
                return .hunk
            case 43 where b.hasPrefix("+++ "):
                if !named {
                    var name = Self.name(b)
                    if name == "/dev/null" { name = oldName }
                    s.files += 1
                    s.fileNames.append(name)
                }
                named = false
                return .header
            case 45 where b.hasPrefix("--- "):
                if section == .contextOld || section == .contextNew, b.last == 45 { section = .contextNew; return .header } // --- 1,6 ----
                oldName = Self.name(b)
                return .header
            case 42 where b.hasPrefix("***************"):
                section = .contextOld
                return .hunk
            case 42 where b.hasPrefix("*** "):
                if b.last == 42 { if section != .none { section = .contextOld } } else { s.files += 1; s.fileNames.append(Self.name(b)); section = .none }
                return .header
            case 48...57 where Self.isNormalHunk(b): // 12,14c12
                section = .normal
                return .hunk
            default: break
            }
            switch (section, first) {
            case (.normal, 60): return .deleted  // <
            case (.normal, 62): return .added    // >
            case (.contextOld, 45), (.contextNew, 45): return .deleted
            case (.contextOld, 43), (.contextNew, 43), (.uncounted, 43): return .added
            case (.contextOld, 33): return .deleted // ! changed lines stand in both halves
            case (.contextNew, 33): return .added
            case (.uncounted, 45) where b.count <= 3 && b.hasPrefix("--") && (b.count == 2 || b[2] == 32): // mail signature
                section = .none
                return .other
            case (.uncounted, 45): return .deleted
            case (.uncounted, 32), (.uncounted, 92): return .context
            case (.uncounted, _): section = .none; return .other
            default: return .other
            }
        }

        /// nil when the line cannot belong to a hunk.
        private mutating func hunkLine(_ b: UnsafeBufferPointer<UInt8>) -> LineKind? {
            let first = b.first ?? 32 // an empty context line may have lost its space
            if first == 92 { return .context } // \ No newline at end of file
            if old.count == 1 {
                switch first {
                case 32 where old[0] > 0 && new > 0: old[0] -= 1; new -= 1; return .context
                case 43 where new > 0: new -= 1; return .added
                case 45 where old[0] > 0: old[0] -= 1; return .deleted
                default: return nil
                }
            }
            var added = false, deleted = false
            for i in 0..<old.count where i < b.count {
                switch b[i] {
                case 43: added = true
                case 45: deleted = true
                case 32: break
                default: return nil
                }
            }
            for i in 0..<old.count {
                let sign = i < b.count ? b[i] : 32
                if sign == (deleted ? 45 : 32) { old[i] -= 1 }
            }
            if !deleted { new -= 1 }
            return deleted ? .deleted : added ? .added : .context
        }

        /// `@@ -1,4 +1,5 @@`; `@@@ -1,2 -1,2 +1,3 @@@` has one old range per parent.
        private mutating func readCounts(_ b: UnsafeBufferPointer<UInt8>) {
            old = []; new = 0; inHunk = false; section = .uncounted
            var i = 0
            while i < b.count, b[i] == 64 { i += 1 }
            let parents = min(i - 1, 16)
            var sawNew = false
            while i < b.count, b[i] != 64 {
                guard b[i] == 45 || b[i] == 43 else { i += 1; continue }
                let isNew = b[i] == 43
                i += 1
                var values = [0, 1], field = 0, digits = 0
                while i < b.count, (b[i] >= 48 && b[i] <= 57) || (b[i] == 44 && field == 0) {
                    if b[i] == 44 { field = 1; values[1] = 0 } else if digits < 12 { values[field] = values[field] * 10 + Int(b[i] - 48); digits += 1 }
                    i += 1
                }
                if isNew { new = values[1]; sawNew = true; break }
                old.append(values[1])
            }
            inHunk = sawNew && old.count == parents && (new > 0 || old.contains { $0 > 0 })
        }

        private static func name(_ b: UnsafeBufferPointer<UInt8>) -> String {
            var name = b.from(4)
            if let tab = name.offset(of: "\t") { name = UnsafeBufferPointer(rebasing: name[..<tab]) } // a time stamp follows
            return (name.hasPrefix("a/") || name.hasPrefix("b/") ? name.from(2) : name).string
        }

        private static func isNormalHunk(_ b: UnsafeBufferPointer<UInt8>) -> Bool {
            guard b.count <= 48, let op = b.firstIndex(where: { $0 == 97 || $0 == 99 || $0 == 100 }), op + 1 < b.count else { return false }
            return b.indices.allSatisfy { $0 == op || (b[$0] >= 48 && b[$0] <= 57) || b[$0] == 44 }
        }
    }
}

// MARK: - JSON Lines

public struct JSONLinesSummary: Sendable {
    /// Complete records in the text. With `partial`, the file has more.
    public var records = 0
    public var partial = false
    public var invalidLines: [Int] = []   // 1-based line numbers (first 100)
    public var invalidCount = 0
    /// Records that were parsed to see whether they are valid.
    public var checkedRecords = 0
    /// Display text: the first `shownRecords` records pretty-printed, with `// #n` markers.
    public var display = ""
    public var shownRecords = 0

    /// `truncated`: the text is the start of a longer file, so its last line may be cut. A cut
    /// line is neither counted nor called invalid; it is shown only when there is nothing else.
    public static func parse(_ text: String, truncated: Bool = false, showRecords: Int = 200, validateRecords: Int = 20_000) -> JSONLinesSummary {
        var s = JSONLinesSummary()
        s.partial = truncated
        let cutLine = truncated && text.utf8.last != 10 && text.utf8.last != 13
        var parts: [String] = []
        var pending: (line: Int, text: Substring)?
        func add(_ n: Int, _ line: Substring) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return }
            s.records += 1
            var valid = true
            if s.checkedRecords < validateRecords {
                s.checkedRecords += 1
                valid = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])) != nil
                if !valid {
                    s.invalidCount += 1
                    if s.invalidLines.count < 100 { s.invalidLines.append(n + 1) }
                }
            }
            if s.shownRecords < showRecords {
                s.shownRecords += 1
                parts.append("// #\(s.records) (line \(n + 1))" + (valid ? "\n" + JSONPretty.format(trimmed) : " INVALID JSON\n" + trimmed))
            }
        }
        // One line behind, so the last one can be left out.
        forEachLine(text) { n, line in
            if let p = pending { add(p.line, p.text) }
            pending = (n, line)
            return true
        }
        if let p = pending {
            if !cutLine { add(p.line, p.text) } else if parts.isEmpty {
                parts.append("// #1 (line \(p.line + 1)) …\n" + JSONPretty.format(String(p.text)))
            }
        }
        s.display = parts.joined(separator: "\n\n") + (parts.isEmpty ? "" : "\n")
        return s
    }
}

// MARK: - Source map

public struct SourceMapSummary: Equatable, Sendable {
    public var version: Int?
    public var file: String?
    public var sources: [String] = []
    /// The text ended inside the source list: there are more sources.
    public var sourcesCut = false
    public var hasSourcesContent = false
    public var names = 0
    public var mappingsLength = 0
    public var isIndexMap = false

    /// Walks the top-level keys without building the JSON tree: key order does not matter (many
    /// bundlers write `mappings` after megabytes of `sourcesContent`) and a cut file still gives
    /// what it has. nil when the keys are not those of a source map.
    public static func parse(_ text: String) -> SourceMapSummary? {
        var input = text
        return input.withUTF8 { buf -> SourceMapSummary? in
            var r = JSONWalker(buf)
            if buf.hasPrefix(")]}'") { r.i = 4 } // XSSI guard some servers put in front
            var s = SourceMapSummary()
            var known = 0
            guard r.object({ key, r in read(key, &r, &s, &known, depth: 0) }) else { return nil }
            return s.version != nil && known > 0 || !s.sources.isEmpty ? s : nil
        }
    }

    private static func read(_ key: String, _ r: inout JSONWalker, _ s: inout SourceMapSummary, _ known: inout Int, depth: Int) {
        switch key {
        case "version": s.version = r.integer() ?? s.version
        case "file": s.file = r.string()
        case "sources":
            known += 1
            let closed = r.array { r in
                if r.peek() == 34 { if let source = r.string() { s.sources.append(source) } } else { s.sources.append("(null)"); r.skipValue() }
            }
            if !closed { s.sourcesCut = true }
        case "sourcesContent": r.array { r in s.hasSourcesContent = true; r.skipValue() }
        case "names": r.array { r in s.names += 1; r.skipValue() }
        case "mappings":
            known += 1
            s.mappingsLength += r.skipString() ?? 0
        case "sections" where depth < 4:
            known += 1
            s.isIndexMap = true
            r.array { r in
                let isObject = r.object { key, r in
                    let isMap = key == "map" && r.object { key, r in
                        if key == "version" { r.skipValue() } else { read(key, &r, &s, &known, depth: depth + 1) }
                    }
                    if !isMap { r.skipValue() }
                }
                if !isObject { r.skipValue() }
            }
        default: r.skipValue()
        }
    }
}

/// Forward-only reader for the shape of a JSON text. Never throws: at the end of the input (or on
/// anything unexpected) every call returns and makes progress. Linear; no recursion on input.
struct JSONWalker {
    let p: UnsafeBufferPointer<UInt8>
    var i = 0

    init(_ p: UnsafeBufferPointer<UInt8>) { self.p = p }

    mutating func peek() -> UInt8? {
        while i < p.count, p[i] <= 32 { i += 1 }
        return i < p.count ? p[i] : nil
    }

    /// Skips a string and returns its length in bytes; nil when there is none.
    mutating func skipString() -> Int? {
        guard peek() == 34, let base = p.baseAddress else { return nil }
        let start = i + 1
        i = start
        while i < p.count {
            guard let q = memchr(base + i, 34, p.count - i) else { i = p.count; return i - start }
            let quote = base.distance(to: q.assumingMemoryBound(to: UInt8.self))
            var b = quote
            while b > start, p[b - 1] == 92 { b -= 1 }
            i = quote + 1
            if (quote - b) % 2 == 0 { return quote - start }
        }
        return i - start
    }

    /// nil when there is no complete string here.
    mutating func string() -> String? {
        guard peek() == 34 else { skipValue(); return nil }
        let start = i
        guard let n = skipString(), start + n + 2 == i else { return nil }
        let raw = UnsafeBufferPointer(rebasing: p[start..<i])
        if !raw.contains(92) { return String(UnsafeBufferPointer(rebasing: p[(start + 1)..<(i - 1)]).string) }
        return (try? JSONSerialization.jsonObject(with: Data(raw), options: .fragmentsAllowed)) as? String ?? raw.string
    }

    mutating func integer() -> Int? {
        _ = peek()
        let start = i
        while i < p.count, p[i] >= 48, p[i] <= 57, i - start < 12 { i += 1 }
        let value = i > start ? Int(UnsafeBufferPointer(rebasing: p[start..<i]).string) : nil
        if value == nil { skipValue() }
        return value
    }

    /// Skips one value of any kind.
    mutating func skipValue() {
        var depth = 0
        while let c = peek() {
            switch c {
            case 34: _ = skipString()
            case 123, 91: depth += 1; i += 1
            case 125, 93:
                if depth == 0 { return } // belongs to the caller
                depth -= 1; i += 1
            case 44, 58:
                if depth == 0 { return }
                i += 1
            default:
                i += 1
                while i < p.count, p[i] > 32, p[i] != 44, p[i] != 93, p[i] != 125, p[i] != 58, p[i] != 34 { i += 1 }
            }
            if depth == 0 { return }
        }
    }

    /// Calls `body` at each value of an object; `body` consumes the value. False when there is no
    /// object here. The end of the input ends it like a closing brace.
    @discardableResult
    mutating func object(_ body: (String, inout JSONWalker) -> Void) -> Bool {
        guard peek() == 123 else { return false }
        i += 1
        while let c = peek(), c != 125 {
            let before = i
            if c == 34, let key = string(), peek() == 58 { i += 1; body(key, &self) }
            if peek() == 44 || i == before { i += 1 }
        }
        if i < p.count { i += 1 }
        return true
    }

    /// Calls `body` at each element; `body` consumes it. False when the input ended first.
    @discardableResult
    mutating func array(_ body: (inout JSONWalker) -> Void) -> Bool {
        guard peek() == 91 else { skipValue(); return true }
        i += 1
        while let c = peek() {
            if c == 93 { i += 1; return true }
            let before = i
            body(&self)
            if peek() == 44 || i == before { i += 1 }
        }
        return false
    }
}

// MARK: - Lock files

public struct LockfileSummary: Equatable, Sendable {
    public var manager: String
    public var packages: Int
    /// Language used to colour the file ("yaml", "toml", "json", ...).
    public var language: String

    /// Lock files that do not end in `.lock`.
    static let otherNames: Set<String> = ["package-lock.json", "npm-shrinkwrap.json", "package.resolved", "pnpm-lock.yaml"]

    public static func isLockfileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".lock") || otherNames.contains(lower)
    }

    public static func parse(fileName: String, text: String) -> LockfileSummary? {
        let name = fileName.lowercased()
        func lock(_ manager: String, _ packages: Int, _ language: String) -> LockfileSummary {
            LockfileSummary(manager: manager, packages: packages, language: language)
        }
        switch name {
        case "yarn.lock":
            return lock("Yarn", countLines(text) { $0.first != 32 && $0.first != 35 && $0.last == 58 && !$0.hasPrefix("__metadata") }, "yarnlock")
        case "cargo.lock", "uv.lock", "poetry.lock", "pdm.lock":
            let manager = ["cargo.lock": "Cargo", "uv.lock": "uv", "poetry.lock": "Poetry", "pdm.lock": "PDM"][name] ?? name
            return lock(manager, countLines(text) { $0.hasPrefix("[[package]]") }, "toml")
        case "gopkg.lock":
            return lock("dep", countLines(text) { $0.hasPrefix("[[projects]]") }, "toml")
        case "podfile.lock":
            var inPods = false
            return lock("CocoaPods", countLines(text) { line in
                if line.first != 32, !line.isEmpty { inPods = line.equals("PODS:") }
                return inPods && line.hasPrefix("  - ")
            }, "yaml")
        case "gemfile.lock":
            var inSpecs = false
            return lock("Bundler", countLines(text) { line in
                if line.equals("  specs:") { inSpecs = true } else if !line.hasPrefix("  ") { inSpecs = false }
                return inSpecs && line.hasPrefix("    ") && !line.hasPrefix("      ")
            }, "gemlock")
        case "pubspec.lock", "pnpm-lock.yaml":
            var inPackages = false
            return lock(name == "pubspec.lock" ? "Dart pub" : "pnpm", countLines(text) { line in
                if line.first != 32, !line.isEmpty { inPackages = line.equals("packages:") }
                return inPackages && line.hasPrefix("  ") && !line.hasPrefix("   ") && line.last == 58
            }, "yaml")
        case "mix.lock":
            return lock("Mix", countLines(text) { $0.hasPrefix("  \"") }, "elixir")
        case "composer.lock", "flake.lock", "deno.lock", "bun.lock", "pipfile.lock", "package.resolved", "package-lock.json",
             "npm-shrinkwrap.json":
            let manager = ["composer.lock": "Composer", "flake.lock": "Nix flake", "deno.lock": "Deno", "bun.lock": "Bun",
                           "pipfile.lock": "Pipenv", "package.resolved": "SwiftPM", "package-lock.json": "npm", "npm-shrinkwrap.json": "npm"][name] ?? name
            return lock(manager, jsonPackageCount(text, name: name), "json")
        default:
            // Unknown *.lock: guess by content.
            if text.prefix(512).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
                return lock("lock", jsonPackageCount(text, name: name), "json")
            }
            let n = countLines(text) { $0.hasPrefix("[[package]]") }
            return n > 0 ? lock("lock", n, "toml") : nil
        }
    }

    private static func countLines(_ text: String, _ counts: (UnsafeBufferPointer<UInt8>) -> Bool) -> Int {
        var n = 0
        forEachLineBytes(text) { _, line in
            if counts(line) { n += 1 }
            return true
        }
        return n
    }

    /// Counts by walking the top-level keys, so a cut file still gives what it has.
    static func jsonPackageCount(_ text: String, name: String) -> Int {
        var input = text
        return input.withUTF8 { buf in
            var r = JSONWalker(buf)
            var counts: [String: Int] = [:]
            r.object { key, r in
                switch (key, r.peek()) {
                // Package.resolved 1 and deno.lock 3 keep them one level down.
                case ("object", 123), ("packages", 123) where key == "object" || name == "deno.lock":
                    r.object { inner, r in counts[inner, default: 0] += count(&r) }
                default: counts[key, default: 0] += count(&r)
                }
            }
            switch name {
            case "flake.lock": return max(0, (counts["nodes"] ?? 0) - 1)
            case "pipfile.lock": return (counts["default"] ?? 0) + (counts["develop"] ?? 0)
            case "deno.lock": return (counts["npm"] ?? 0) + (counts["jsr"] ?? 0)
            default: break
            }
            if let pins = counts["pins"] { return pins }
            if let packages = counts["packages"] { return packages + (counts["packages-dev"] ?? 0) }
            return counts["dependencies"] ?? 0
        }
    }

    /// Elements of the array or named members of the object at the walker; 0 for other values.
    private static func count(_ r: inout JSONWalker) -> Int {
        var n = 0
        switch r.peek() {
        case 91: r.array { r in n += 1; r.skipValue() }
        case 123: r.object { key, r in if !key.isEmpty { n += 1 }; r.skipValue() } // npm's "" is the project itself
        default: r.skipValue()
        }
        return n
    }
}

// MARK: - YAML flavours

public struct YAMLSummary: Equatable, Sendable {
    public var documents = 1
    /// Kubernetes kinds in document order ("Deployment", "Service").
    public var kinds: [String] = []
    /// "Kubernetes", "Docker Compose", "GitHub Actions", "ESPHome", "Helm chart", "OpenAPI", ...
    public var flavour: String?

    public static func parse(_ text: String, path: String? = nil) -> YAMLSummary {
        var s = YAMLSummary()
        var docs = 0
        var sawContent = false
        var topKeys = Set<String>()
        var kindByDoc: [String] = []
        var apiVersion = false
        var serviceImage = false
        forEachLine(text, limit: 200_000) { _, line in
            if line.hasPrefix("---") {
                if sawContent { docs += 1 }
                sawContent = false
                return true
            }
            if line.utf8.first == 35 || isBlank(line) { return true }
            sawContent = true
            guard let first = line.utf8.first, first != 32, first != 9, first != 45 else {
                if !serviceImage, topKeys.contains("services"), line.contains("image:") || line.contains("build:") { serviceImage = true }
                return true
            }
            if let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                topKeys.insert(key)
                if key == "kind" {
                    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { kindByDoc.append(value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))) }
                }
                if key == "apiVersion" { apiVersion = true }
            }
            return true
        }
        if sawContent { docs += 1 }
        s.documents = max(1, docs)
        let lowerPath = (path ?? "").lowercased()
        if apiVersion, !kindByDoc.isEmpty {
            s.flavour = "Kubernetes"; s.kinds = kindByDoc
        } else if topKeys.contains("services"), topKeys.contains("version") || topKeys.contains("volumes") || topKeys.contains("networks") || serviceImage || lowerPath.contains("compose") {
            s.flavour = "Docker Compose"
        } else if topKeys.contains("jobs"), topKeys.contains("on") || topKeys.contains("\"on\"") || lowerPath.contains(".github/workflows") {
            s.flavour = "GitHub Actions"
        } else if topKeys.contains("esphome") {
            s.flavour = "ESPHome"
        } else if lowerPath.hasSuffix("chart.yaml"), topKeys.contains("apiVersion"), topKeys.contains("name") {
            s.flavour = "Helm chart"
        } else if topKeys.contains("openapi") || topKeys.contains("swagger") {
            s.flavour = "OpenAPI"
        } else if topKeys.contains("stages") && (topKeys.contains("image") || topKeys.contains("variables")) {
            s.flavour = "GitLab CI"
        } else if lowerPath.hasSuffix("pubspec.yaml") {
            s.flavour = "Dart pubspec"
        }
        return s
    }
}

// MARK: - Godot text scenes and resources

public struct GodotScene: Sendable {
    public struct Node: Sendable, Equatable {
        public var name: String
        public var type: String?
        public var parent: String?
        public var instance: String?
        public var depth: Int
    }
    public struct Resource: Sendable, Equatable {
        public var type: String
        public var path: String?
        public var id: String?
    }
    public var header: String = ""     // gd_scene, gd_resource
    public var uid: String?
    public var format: Int?
    public var resourceType: String?   // gd_resource type="..."
    public var nodes: [Node] = []
    public var extResources: [Resource] = []
    public var subResources = 0
    public var connections = 0

    public var root: Node? { nodes.first { $0.parent == nil } }

    /// Parses `[section key=value ...]` headers of .tscn/.tres/.escn text files.
    public static func parse(_ text: String) -> GodotScene? {
        var s = GodotScene()
        var any = false
        forEachLineBytes(text, limit: 500_000) { _, line in
            guard line.first == 91, let h = Header(line) else { return true }
            any = true
            if h.tag.equals("node") {
                let parent = h.parent?.string
                let depth = parent == nil ? 0 : (parent == "." ? 1 : 1 + parent!.utf8.split(separator: 47).count)
                s.nodes.append(Node(name: h.name?.string ?? "?", type: h.type?.string, parent: parent,
                                    instance: h.instance?.string, depth: depth))
            } else if h.tag.equals("gd_scene") || h.tag.equals("gd_resource") {
                s.header = h.tag.string
                s.uid = h.uid?.string
                s.format = h.format.flatMap { Int($0.string) }
                s.resourceType = h.type?.string
            } else if h.tag.equals("ext_resource") {
                s.extResources.append(Resource(type: h.type?.string ?? "?", path: h.path?.string, id: h.id?.string))
            } else if h.tag.equals("sub_resource") {
                s.subResources += 1
            } else if h.tag.equals("connection") {
                s.connections += 1
            }
            return true
        }
        return any ? s : nil
    }

    /// `[tag name="x" parent=3 instance=ExtResource("1")]`: the tag and the values of the keys
    /// that are used. Scenes have thousands of these, so nothing is copied here.
    private struct Header {
        typealias Bytes = UnsafeBufferPointer<UInt8>
        var tag: Bytes
        var name, type, parent, instance, path, id, uid, format: Bytes?

        init?(_ chars: Bytes) {
            guard let p = chars.baseAddress, chars.count > 1 else { return nil }
            let n = chars.count
            func bytes(_ a: Int, _ b: Int) -> Bytes { Bytes(start: p + a, count: b - a) }
            var i = 1
            while i < n, p[i] == 32 || p[i] == 9 { i += 1 }
            let tagStart = i
            while i < n, p[i] != 32, p[i] != 93 { i += 1 }
            guard i > tagStart else { return nil }
            tag = bytes(tagStart, i)
            var steps = 0
            while i < n, steps < 1_000 {
                steps += 1
                while i < n, p[i] == 32 || p[i] == 9 { i += 1 }
                guard i < n, p[i] != 93 else { break }
                let keyStart = i
                while i < n, p[i] != 61, p[i] != 32, p[i] != 93 { i += 1 }
                let key = bytes(keyStart, i)
                guard i < n, p[i] == 61 else { if i == keyStart { i += 1 }; continue }
                i += 1
                let value: Bytes
                if i < n, p[i] == 34 {
                    i += 1
                    let start = i
                    while i < n, p[i] != 34 { i += p[i] == 92 ? 2 : 1 }
                    value = bytes(start, min(i, n))
                    i += 1
                } else {
                    let start = i
                    var parens = 0
                    while i < n {
                        let c = p[i]
                        if c == 40 { parens += 1 } else if c == 41 { parens -= 1 }
                        if parens <= 0, c == 32 || c == 93 { break }
                        i += 1
                    }
                    value = bytes(start, i)
                }
                if key.equals("name") { name = value } else if key.equals("type") { type = value }
                else if key.equals("parent") { parent = value } else if key.equals("instance") { instance = value }
                else if key.equals("path") { path = value } else if key.equals("id") { id = value }
                else if key.equals("uid") { uid = value } else if key.equals("format") { format = value }
            }
        }
    }
}

// MARK: - LaTeX and BibTeX

public struct LaTeXOutline: Sendable {
    public struct Heading: Sendable, Equatable {
        public var level: Int        // 0 part, 1 chapter, 2 section, 3 subsection, 4 subsubsection, 5 paragraph
        public var title: String
        public var line: Int         // 1-based
    }
    public var documentClass: String?
    public var title: String?
    public var author: String?
    public var headings: [Heading] = []
    public var packages: [String] = []

    static let levels = ["part": 0, "chapter": 1, "section": 2, "subsection": 3, "subsubsection": 4, "paragraph": 5]

    /// More headings than any outline panel shows; scanning stops there.
    static let maxHeadings = 2_000
    /// Longest `[options]` or `{title}` that is followed, in bytes.
    static let maxArgument = 4_096

    public static func parse(_ text: String) -> LaTeXOutline {
        var o = LaTeXOutline()
        forEachLine(text, limit: 200_000) { n, raw in
            guard o.headings.count < maxHeadings else { return false }
            guard raw.utf8.contains(92) else { return true }
            var line = Array(raw.utf8)
            if let pct = line.indices.first(where: { line[$0] == 37 && ($0 == 0 || line[$0 - 1] != 92) }) {
                line.removeSubrange(pct...) // comment
            }
            var i = 0
            while i < line.count {
                guard line[i] == 92 else { i += 1; continue }
                var j = i + 1
                let nameStart = j
                while j < line.count, (line[j] | 0x20) >= 97, (line[j] | 0x20) <= 122 { j += 1 }
                guard j > nameStart else { i = j + 1; continue }
                let name = String(decoding: line[nameStart..<j], as: UTF8.self)
                i = j
                let level = levels[name]
                guard level != nil || name == "documentclass" || name == "title" || name == "author" || name == "usepackage" else { continue }
                if j < line.count, line[j] == 42 { j += 1 } // starred form
                if j < line.count, line[j] == 91 { // [options]
                    guard let close = line[j..<min(line.count, j + maxArgument)].firstIndex(of: 93) else { break }
                    j = close + 1
                    i = j
                }
                guard j < line.count, line[j] == 123 else { continue }
                // An argument that does not close nearby: give up on this line. Looking again
                // from every later command would be quadratic on a line of `\section{\section{…`.
                guard let arg = braced(line, from: j) else { break }
                i = arg.end
                let plain = readable(arg.value)
                switch name {
                case "documentclass": o.documentClass = plain
                case "title": o.title = plain
                case "author": o.author = plain
                case "usepackage": o.packages += plain.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                default: if let level { o.headings.append(Heading(level: level, title: plain, line: n + 1)) }
                }
            }
            return true
        }
        return o
    }

    /// `A \textbf{B}~{C}` → "A B C": without commands, line breaks and grouping braces.
    static func readable(_ s: String) -> String {
        var out = "", command = false
        var previous: Character = " "
        for c in s {
            if command {
                if c.isASCII, c.isLetter { previous = c; continue }
                command = false
                if previous == "\\" { // a control symbol: \& is &, \\ a line break
                    out.append(c == "\\" ? " " : c)
                    previous = c
                    continue
                }
                if c == " " { out.append(" "); previous = c; continue }
            }
            if c == "\\" { command = true } else if c == "~" { out.append(" ") } else if c != "{", c != "}" { out.append(c) }
            previous = c
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    /// `{...}` with nested braces on one line, at most `maxArgument` bytes; `end` is the index
    /// after the closing brace.
    static func braced(_ s: [UInt8], from open: Int) -> (value: String, end: Int)? {
        var depth = 0
        for i in open..<min(s.count, open + maxArgument) {
            if s[i] == 123 { depth += 1 } else if s[i] == 125 {
                depth -= 1
                if depth == 0 { return (String(decoding: s[(open + 1)..<i], as: UTF8.self), i + 1) }
            }
        }
        return nil
    }
}

public struct BibTeXEntry: Sendable, Equatable {
    public var type: String
    public var key: String
    public var fields: [String: String]
    public var line: Int

    public static func parse(_ text: String, limit: Int = 5_000) -> [BibTeXEntry] {
        let chars = Array(text.unicodeScalars)
        var entries: [BibTeXEntry] = []
        var i = 0
        var line = 1
        let n = chars.count
        while i < n, entries.count < limit {
            let c = chars[i]
            if c == "\n" { line += 1 }
            guard c == "@" else { i += 1; continue }
            let entryLine = line
            var j = i + 1
            let typeStart = j
            while j < n, chars[j].properties.isAlphabetic { j += 1 }
            let type = String(String.UnicodeScalarView(chars[typeStart..<j])).lowercased()
            while j < n, chars[j] == " " { j += 1 }
            guard j < n, chars[j] == "{" || chars[j] == "(", !type.isEmpty else { i = j; continue }
            if type == "comment" || type == "preamble" || type == "string" { i = j + 1; continue }
            j += 1
            let keyStart = j
            while j < n, chars[j] != ",", chars[j] != "}", chars[j] != "\n" { j += 1 }
            let key = String(String.UnicodeScalarView(chars[keyStart..<j])).trimmingCharacters(in: .whitespaces)
            // Fields up to the matching close brace.
            var fields: [String: String] = [:]
            var depth = 1
            var k = j
            var fieldName = ""
            var buffer = ""
            var inValue = false
            var valueDepth = 0
            var steps = 0
            while k < n, depth > 0, steps < 200_000 {
                steps += 1
                let ch = chars[k]
                if ch == "\n" { line += 1 }
                if !inValue {
                    if ch == "{" { depth += 1 } else if ch == "}" || ch == ")" { depth -= 1 }
                    else if ch == "=" { fieldName = buffer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); buffer = ""; inValue = true; valueDepth = 0 }
                    else if ch == "," { buffer = "" }
                    else { buffer.unicodeScalars.append(ch) }
                } else {
                    if ch == "{" { valueDepth += 1; if valueDepth == 1 { k += 1; continue } }
                    if ch == "}" {
                        if valueDepth == 0 { depth -= 1; fields[fieldName] = clean(buffer); buffer = ""; inValue = false; k += 1; continue }
                        valueDepth -= 1
                        if valueDepth == 0 { k += 1; continue }
                    }
                    if ch == ",", valueDepth == 0 { fields[fieldName] = clean(buffer); buffer = ""; inValue = false; k += 1; continue }
                    buffer.unicodeScalars.append(ch)
                }
                k += 1
            }
            if !key.isEmpty { entries.append(BibTeXEntry(type: type, key: key, fields: fields, line: entryLine)) }
            i = max(k, i + 1)
        }
        return entries
    }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// MARK: - OpenSCAD customizer

public struct SCADParameter: Sendable, Equatable {
    public var group: String?
    public var name: String
    public var value: String
    /// `[min:max]`, `[a, b, c]` and similar hints after `//`.
    public var hint: String?
    public var description: String?
    public var line: Int

    /// Customizer parameters: top-level assignments before the first `module`/`function`,
    /// grouped by `/* [Group] */`; the `[Hidden]` group is skipped (OpenSCAD's rules).
    public static func parse(_ text: String) -> [SCADParameter] {
        var params: [SCADParameter] = []
        var group: String?
        var pendingDescription: String?
        var depth = 0
        var inBlockComment = false
        forEachLine(text, limit: 100_000) { n, raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if inBlockComment { if line.contains("*/") { inBlockComment = false }; return true }
            if line.hasPrefix("/*") {
                // A description is the `//` line directly above its parameter; a group marker in between ends it.
                pendingDescription = nil
                if let open = line.range(of: "["), let close = line.range(of: "]"), open.upperBound <= close.lowerBound {
                    group = String(line[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
                }
                if !line.contains("*/") { inBlockComment = true }
                return true
            }
            if line.hasPrefix("module ") || line.hasPrefix("function ") || line.hasPrefix("module(") { return false }
            if line.hasPrefix("//") { pendingDescription = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces); return true }
            if line.isEmpty { pendingDescription = nil; return true }
            let opens = line.filter { $0 == "{" }.count, closes = line.filter { $0 == "}" }.count
            defer { depth = max(0, depth + opens - closes) }
            guard depth == 0, let eq = line.firstIndex(of: "="), let semi = line.firstIndex(of: ";"), eq < semi else {
                pendingDescription = nil; return true
            }
            let name = line[..<eq].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }), name.first != "$" else { return true }
            let value = line[line.index(after: eq)..<semi].trimmingCharacters(in: .whitespaces)
            var hint: String?
            if let c = line.range(of: "//", range: semi..<line.endIndex) {
                hint = String(line[c.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            if group?.lowercased() != "hidden" {
                params.append(SCADParameter(group: group, name: name, value: value, hint: hint, description: pendingDescription, line: n + 1))
            }
            pendingDescription = nil
            return true
        }
        return params
    }
}
