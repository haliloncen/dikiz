import Foundation

/// Finds the secret values of structured text by walking its structure: YAML (block and flow
/// style), JSON (with comments, single quotes and bare keys, as JSON5 and JSONC write them), and
/// TOML / INI / properties. `ConfigMasking` describes what counts as a secret; this type knows
/// where values begin and end: quoted and multi-line scalars, block scalars, values on the next
/// line, anchors and tags, lists, nested mappings, several documents in one file.
///
/// The parsers report what they see to one small set of rules (`key`, `scalar`, `open`, `close`), so
/// every format hides the same things. Three facts are known only at the end of a mapping, and
/// their values wait until then: `kind: Secret` may follow `data:` (kubectl sorts its keys),
/// `name:` may follow `value:`, and an object without a `kind` may be a cut-off Secret.
///
/// Tolerant: any text gives a result, malformed parts are read line by line, and where the
/// structure is unclear a value counts as part of the secret before it. Byte based and linear;
/// the text has LF line breaks (`LineBreaks`).
struct StructuredScanner {
    enum Dialect { case yaml, json, toml }

    // MARK: State

    /// What a key says about its value.
    struct Key: OptionSet {
        let rawValue: UInt16
        /// Names a secret (`ConfigMasking.isSensitiveKey`).
        static let sensitive = Key(rawValue: 1)
        /// Names a secret even as a label (`passwords`, `secrets`; not `auth`).
        static let strong = Key(rawValue: 2)
        /// `name`, `key`: its value names what `value` holds.
        static let name = Key(rawValue: 4)
        static let value = Key(rawValue: 8)
        static let kind = Key(rawValue: 16)
        /// `data`, `stringData`.
        static let data = Key(rawValue: 32)
        static let items = Key(rawValue: 64)
        static let apiVersion = Key(rawValue: 128)
        /// Stays readable in a secrets file (it names the object).
        static let structural = Key(rawValue: 256)
        /// A setting about the secret, not the secret (`type`, `file`, `description`).
        static let setting = Key(rawValue: 512)
        /// `secretName`: the mapping refers to a secret kept elsewhere.
        static let reference = Key(rawValue: 1024)
        /// Several words: part of a sentence, not a setting (looked at in prose only).
        static let words = Key(rawValue: 2048)
        /// Terraform state: `"sensitive": true` speaks of the `value` next to it.
        static let mark = Key(rawValue: 4096)
        /// Terraform state: what a `random_password` made.
        static let result = Key(rawValue: 8192)
    }

    /// What values below a sensitive key are.
    enum Inherited: UInt8 {
        case none
        /// The items of a list (`cookies: [x]`), not the mappings in it.
        case items
        /// Every value except settings (`passwords: {admin: x}`).
        case values
        /// Every value (JSON).
        case everything
    }

    /// An open mapping or list.
    struct Frame {
        let isMapping: Bool
        /// Column of a block mapping's keys or a block list's dashes; -1 in flow style.
        let column: Int
        var key: Key = []
        /// A key or a dash whose value has not come yet.
        var awaiting = false
        /// Flow style: the next token is a key.
        var expectsKey = true
        var inherited = Inherited.none
        /// Values here belong to `data` of an object whose kind may still come.
        var isCandidate = false
        /// Candidates of a closed child stay for the mapping around it (`items:` of a list).
        var keepsCandidates = false
        /// Values here belong to `value:` of a mapping whose `name:` may still come.
        var isPaired = false
        var sawKind = false, sawAPIVersion = false, sawData = false
        var isSecret = false
        var namesSecret = false
        /// `"sensitive": true` and the plain `value` next to it (not a schema below `value`).
        var isMarked = false
        var directValue: Range<Int>?
        /// Below an object whose type is `random_password`.
        var isGenerated = false
        /// The item before was a flag such as `--token`.
        var afterFlag = false
        /// The list is a command line of `redis-cli`, whose `-a` takes the password.
        var isRedis = false
        let firstCandidate: Int
        let firstPaired: Int
    }

    let b: UnsafePointer<UInt8>
    let n: Int
    /// Byte ranges to hide, in any order.
    var ranges: [Range<Int>] = []
    /// Starts of ranges whose mask gets quotes (a number in JSON), so the text stays valid.
    var quoted: Set<Int> = []
    var foundSecretObject = false

    private var frames: [Frame] = []
    private var candidates: [Range<Int>] = []
    private var paired: [Range<Int>] = []
    /// Containers opened past `maxDepth`; their values follow the rules of the last frame.
    private var overflow = 0
    private var dialect = Dialect.yaml
    /// A secrets file: every value is hidden, whatever its key.
    private let hidesEverything: Bool
    /// A comment, or a text over several lines in a string: sentences may stand between its settings.
    private let isProse: Bool
    /// Texts inside a value (a config file in a ConfigMap, JSON in a JSON string) go this deep.
    private let level: Int
    private var comments: [(line: Range<Int>, group: Int)] = []
    private let seen = InlineSecrets.Seen()

    static let maxDepth = 512
    static let maxLevel = 3

    init(b: UnsafePointer<UInt8>, n: Int, hidesEverything: Bool = false, isProse: Bool = false, level: Int = 0) {
        self.b = b; self.n = n
        self.hidesEverything = hidesEverything
        self.isProse = isProse
        self.level = level
    }

    // MARK: - Rules

    private mutating func open(mapping: Bool, column: Int = -1) {
        guard frames.count < Self.maxDepth else { overflow += 1; return }
        var frame = Frame(isMapping: mapping, column: column, firstCandidate: candidates.count, firstPaired: paired.count)
        if let parent = frames.last {
            let key = parent.key
            frame.isCandidate = parent.isCandidate || key.contains(.data)
            frame.keepsCandidates = parent.keepsCandidates || frame.isCandidate || key.contains(.items)
            frame.isPaired = parent.isPaired || key.contains(.value)
            frame.isGenerated = parent.isGenerated
            if parent.inherited == .values, key.contains(.setting) {
                frame.inherited = .none                                        // `password: {description: [...]}`
            } else if dialect == .json {
                frame.inherited = parent.inherited == .everything || key.contains(.sensitive) ? .everything : .none
            } else if parent.inherited == .values || key.contains(.strong) {
                frame.inherited = .values
            } else if parent.inherited == .items || key.contains(.sensitive) {
                frame.inherited = mapping ? .none : .items
            }
            frames[frames.count - 1].awaiting = false
        }
        frames.append(frame)
    }

    private mutating func close() {
        guard overflow == 0 else { overflow -= 1; return }
        guard let frame = frames.popLast() else { return }
        if frame.namesSecret { for r in paired[frame.firstPaired...] { hide(r) } }
        if frame.isMarked, let r = frame.directValue { hide(r) }
        if !frame.isPaired { paired.removeSubrange(frame.firstPaired...) }
        // An API object without a kind is one whose text was cut off before it.
        if frame.isSecret || (frame.sawAPIVersion && frame.sawData && !frame.sawKind) {
            foundSecretObject = true
            for r in candidates[frame.firstCandidate...] { hide(r) }
            candidates.removeSubrange(frame.firstCandidate...)
        } else if !frame.keepsCandidates {
            candidates.removeSubrange(frame.firstCandidate...)
        }
        finishValue()
    }

    private mutating func closeAll(downTo count: Int = 0) {
        overflow = 0
        while frames.count > count { close() }
    }

    /// The value of the current key, or the current item, is complete.
    private mutating func finishValue() {
        guard let last = frames.indices.last, overflow == 0 else { return }
        frames[last].awaiting = false
        frames[last].expectsKey = true
        if !frames[last].isMapping { frames[last].key = [] }
    }

    private mutating func key(_ r: Range<Int>) {
        guard let last = frames.indices.last, overflow == 0 else { return }
        let key = classify(r, settings: frames[last].inherited == .values)
        frames[last].key = key
        frames[last].awaiting = true
        frames[last].expectsKey = false
        if key.contains(.data) { frames[last].sawData = true }
        if key.contains(.apiVersion) { frames[last].sawAPIVersion = true }
        if key.contains(.reference), frames[last].inherited == .values { frames[last].inherited = .none }
    }

    enum Style { case plain, quoted, block }

    /// One value. `isReference`: an alias or a tag such as `!Ref`, which names a value kept elsewhere.
    private mutating func scalar(_ r: Range<Int>, _ style: Style, isReference: Bool = false) {
        defer { finishValue() }
        guard !r.isEmpty else { return }
        let last = overflow == 0 ? frames.indices.last : nil
        let frame = last.map { frames[$0] }
        let key = frame?.key ?? []
        if let last, frame?.isMapping == true {
            if key.contains(.kind) {
                frames[last].sawKind = true
                if equals(r, "Secret") || equals(r, "SecretList") { frames[last].isSecret = true }
            }
            if key.contains(.name), namesSecret(r) { frames[last].namesSecret = true }
            if key.contains(.mark), equals(r, "true") { frames[last].isMarked = true }
            if key.contains(.value), !isHarmless(r, style) { frames[last].directValue = r }
            if key == .structural, equals(r, "random_password") { frames[last].isGenerated = true }
        }
        // Read again: `kind` and `name` of this very mapping may just have been set.
        let namesSecret = last.map { frames[$0].namesSecret } ?? false
        guard !isReference, !(style == .plain && isLiteral(r)) else {
            if let last { frames[last].afterFlag = false }
            return
        }

        let secret: Bool
        if overflow > 0 {
            secret = true                                                      // nested deeper than any real file
        } else if hidesEverything, !key.contains(.structural), !isProse || (frame?.isMapping == true && !key.contains(.words)) {
            secret = true
        } else if isProse, style == .plain, memchr(b + r.lowerBound, 32, r.count) != nil,
                  !key.contains(.strong) || key.contains(.words) || !startsOnKeyLine(r) {
            secret = false                                                     // a sentence
        } else if key.contains(.sensitive) || (key.contains(.value) && namesSecret) || (key.contains(.result) && frame?.isGenerated == true) {
            secret = !isHarmless(r, style)
        } else {
            switch frames.last?.inherited ?? .none {
            case .everything: secret = !isHarmless(r, style)
            case .values: secret = !key.contains(.setting) && !isSmallNumber(r) && !isHarmless(r, style)
            case .items: secret = !isHarmless(r, style)
            case .none: secret = frame?.afterFlag == true && b[r.lowerBound] != 45 && !isHarmless(r, style)
            }
        }
        if secret {
            // `- NAME=value` of a secrets file keeps the name.
            if hidesEverything, frame?.isMapping == false, let value = assignedValue(r) { hide(value) } else { hide(r, style) }
            if let last { frames[last].afterFlag = false }
            return
        }
        if frame?.isCandidate == true || key.contains(.data) { candidates.append(r) }
        if frame?.isPaired == true || key.contains(.value), !isHarmless(r, style) { paired.append(r) }
        if let last, frame?.isMapping == false {
            if endsWith("redis-cli", r) { frames[last].isRedis = true }
            frames[last].afterFlag = InlineSecrets.isFlag(r, b, seen: seen) || (frame?.isRedis == true && equals(r, "-a"))
        } else if let last { frames[last].afterFlag = false }
        inside(r, style)
    }

    private mutating func hide(_ r: Range<Int>, _ style: Style = .quoted) {
        let r = References.valuePart(of: InlineSecrets.withoutScheme(r, b), b)
        guard !r.isEmpty, !isMask(r) else { return }
        if dialect == .json, style == .plain { quoted.insert(r.lowerBound) }
        ranges.append(r)
    }

    // MARK: Names and values

    private func text(_ r: Range<Int>) -> String { String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self) }

    private func classify(_ r: Range<Int>, settings: Bool) -> Key {
        guard !r.isEmpty, r.count <= 1024 else { return [] }
        var key: Key = []
        switch r.count {
        case 3 where equals(r, "key", anyCase: true): key = .name
        case 4:
            if equals(r, "name", anyCase: true) { key = [.name, .structural] }
            else if equals(r, "kind", anyCase: true) { key = [.kind, .structural] }
            else if equals(r, "data") { key = .data }
            else if equals(r, "type", anyCase: true) { key = .structural }
        case 5:
            if equals(r, "value", anyCase: true) { key = .value } else if equals(r, "items") { key = .items }
        case 6 where equals(r, "result"): key = .result
        case 8 where equals(r, "variable", anyCase: true): key = .name
        case 9:
            if equals(r, "namespace", anyCase: true) || equals(r, "immutable", anyCase: true) { key = .structural }
            else if equals(r, "sensitive") { key = .mark }
        case 10:
            if equals(r, "stringData") { key = .data }
            else if equals(r, "apiVersion", anyCase: true) { key = [.apiVersion, .structural] }
            else if equals(r, "secretName") { key = .reference }
        case 11 where equals(r, "bcrypt_hash"): key = .result
        case 12 where equals(r, "ParameterKey"): key = .name                    // CloudFormation
        case 14 where equals(r, "ParameterValue"): key = .value
        default: break
        }
        if isSensitiveName(r) {
            key.insert(.sensitive)
            if SecretNames.isStrongSecretName(name(r)) { key.insert(.strong) }
        }
        if settings, ConfigMasking.isSetting(text(r)) { key.insert(.setting) }
        if isProse, memchr(b + r.lowerBound, 32, r.count) != nil { key.insert(.words) }
        return key
    }

    /// The value of `name:` names a secret (`- name: DB_PASSWORD`).
    private func namesSecret(_ r: Range<Int>) -> Bool {
        r.count <= 256 && isSensitiveName(r)
    }

    private func isSensitiveName(_ r: Range<Int>) -> Bool {
        let bytes = UnsafeBufferPointer(start: b + r.lowerBound, count: r.count)
        guard SecretNames.mayBeSensitive(bytes) || memchr(b + r.lowerBound, 92, r.count) != nil else { return false }
        return seen.keys.answer(bytes) { ConfigMasking.isSensitiveKey(Substring(name(r))) }
    }

    /// A key without its escapes (`"\u015fifre"`, as many JSON writers put letters outside ASCII).
    private func name(_ r: Range<Int>) -> String {
        guard memchr(b + r.lowerBound, 92, r.count) != nil else { return text(r) }
        return String(decoding: Unescaped(b, r).bytes, as: UTF8.self)
    }

    private func isLiteral(_ r: Range<Int>) -> Bool {
        switch r.count {
        case 1: return b[r.lowerBound] == 126
        case 4: return equals(r, "true", anyCase: true) || equals(r, "null", anyCase: true)
        case 5: return equals(r, "false", anyCase: true)
        default: return false
        }
    }

    /// References and placeholders stay readable. Text over several lines is one only as a template.
    private func isHarmless(_ r: Range<Int>, _ style: Style) -> Bool {
        guard style != .block, r.count <= 8192 else { return false }
        let r = InlineSecrets.withoutScheme(r, b)
        if memchr(b + r.lowerBound, 10, r.count) != nil {
            return find("{{", r) == r.lowerBound && References.isWhole(r, b) { ConfigMasking.isHarmless(Substring(text($0))) }
        }
        return ConfigMasking.isHarmless(Substring(text(r)))
    }

    /// A count or a limit (`min_length: 12`).
    private func isSmallNumber(_ r: Range<Int>) -> Bool { r.count <= 3 && r.allSatisfy { b[$0] >= 48 && b[$0] <= 57 } }

    /// The value stands on the line of its key.
    private func startsOnKeyLine(_ r: Range<Int>) -> Bool {
        var p = r.lowerBound
        while p > 0, isSpace(b[p - 1]) { p -= 1 }
        return p > 0 && b[p - 1] == 58
    }

    private func assignedValue(_ r: Range<Int>) -> Range<Int>? {
        var i = r.lowerBound
        while i < r.upperBound, InlineSecrets.isNameByte(b[i]) { i += 1 }
        guard i > r.lowerBound, i + 1 < r.upperBound, b[i] == 61 else { return nil }
        return i + 1..<r.upperBound
    }

    private func isMask(_ r: Range<Int>) -> Bool {
        let m = CredentialMasking.maskBytes
        return r.count == m.count && memcmp(b + r.lowerBound, m, m.count) == 0
    }

    private func equals(_ r: Range<Int>, _ word: StaticString, anyCase: Bool = false) -> Bool {
        guard r.count == word.utf8CodeUnitCount else { return false }
        let w = word.utf8Start
        if memcmp(b + r.lowerBound, w, r.count) == 0 { return true }
        guard anyCase else { return false }
        for k in 0..<r.count where b[r.lowerBound + k] != w[k] {
            guard b[r.lowerBound + k] | 0x20 == w[k] | 0x20 else { return false }
        }
        return true
    }

    // MARK: Text inside a value

    /// A value that is not hidden as a whole: assignments, flags and headers in it, and the text
    /// file or JSON document it may hold.
    private mutating func inside(_ r: Range<Int>, _ style: Style) {
        guard r.count >= 5 else { return }
        if style != .block { InlineSecrets.scan(r, b, seen: seen) { ranges.append($0) } }
        guard level < Self.maxLevel, r.count >= 12, ConfigMasking.markers.contains(in: b + r.lowerBound, count: r.count) else { return }
        guard style == .quoted else { return }
        // A quoted text: JSON in a string, or several lines written with `\n`.
        var first = r.lowerBound
        while first < r.upperBound, isSpace(b[first]) || b[first] == 10 { first += 1 }
        let isDocument = first < r.upperBound && (b[first] == 123 || b[first] == 91 || (b[first] == 92 && first + 1 < r.upperBound && b[first + 1] == 110))
        guard isDocument || find("\\n", r) != nil || memchr(b + r.lowerBound, 10, r.count) != nil else { return }
        let inner = Unescaped(b, r)
        inner.bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for hit in Self.document(base, buf.count, level: level + 1) { ranges.append(inner.source(hit)) }
        }
    }

    /// Secrets of a text that is a file of its own (its kind is unknown).
    static func document(_ b: UnsafePointer<UInt8>, _ n: Int, level: Int) -> [Range<Int>] {
        var first = 0
        while first < n, b[first] == 32 || b[first] == 9 || b[first] == 10 { first += 1 }
        guard first < n else { return [] }
        var scanner = StructuredScanner(b: b, n: n, isProse: true, level: level)
        if b[first] == 123 || b[first] == 91 { scanner.json() } else { scanner.yaml() }
        return scanner.ranges + CredentialMasking.ranges(in: Array(UnsafeBufferPointer(start: b, count: n)), mode: .text)
    }

    /// The text of a string with its escapes resolved, and where each byte came from.
    struct Unescaped {
        private(set) var bytes: [UInt8] = []
        private var origin: [Int32] = []
        private let start: Int

        init(_ b: UnsafePointer<UInt8>, _ r: Range<Int>) {
            start = r.lowerBound
            bytes.reserveCapacity(r.count)
            origin.reserveCapacity(r.count + 1)
            var i = r.lowerBound
            let e = r.upperBound
            while i < e {
                var c = b[i]
                var length = 1
                if c == 92, i + 1 < e {
                    length = 2
                    switch b[i + 1] {
                    case 110: c = 10
                    case 116: c = 9
                    case 114:
                        // `\r\n` is one line break.
                        if i + 3 < e, b[i + 2] == 92, b[i + 3] == 110 { i += 2 }
                        c = 10
                    case 117:
                        length = min(6, e - i)
                        let code = UInt32(String(decoding: UnsafeBufferPointer(start: b + i + 2, count: length - 2), as: UTF8.self), radix: 16) ?? 0xFFFD
                        c = code < 0x80 ? UInt8(code) : TurkishNames.plain(code) ?? 63
                    default: c = b[i + 1]
                    }
                }
                bytes.append(c)
                origin.append(Int32(clamping: i - start))
                i += length
            }
            origin.append(Int32(clamping: e - start))
        }

        func source(_ r: Range<Int>) -> Range<Int> { start + Int(origin[r.lowerBound])..<start + Int(origin[r.upperBound]) }
    }

    // MARK: - Comments

    /// Commented-out settings are read like the file; prose in comments stays.
    private mutating func finishComments() {
        guard level < Self.maxLevel else { return }
        var i = 0
        while i < comments.count {
            var j = i + 1
            while j < comments.count, comments[j].group == comments[i].group { j += 1 }
            let whole = comments[i].line.lowerBound..<comments[j - 1].line.upperBound
            if !whole.isEmpty, hidesEverything || ConfigMasking.markers.contains(in: b + whole.lowerBound, count: whole.count) {
                var scanner = StructuredScanner(b: b, n: n, hidesEverything: hidesEverything, isProse: true, level: level + 1)
                scanner.yaml(lines: comments[i..<j].flatMap { Self.lines(b, $0.line) }.map { line in
                    // Without the comment marks: `#`, `//`, `/*`, `*`.
                    var s = line.lowerBound
                    while s < line.upperBound, isSpace(b[s]) { s += 1 }
                    guard s < line.upperBound, b[s] == 35 || b[s] == 47 || b[s] == 42 else { return line }
                    while s < line.upperBound, b[s] == 35 || b[s] == 47 || b[s] == 42 { s += 1 }
                    return s..<line.upperBound
                })
                ranges += scanner.ranges
            }
            i = j
        }
        comments = []
    }

    // MARK: - Flow style and JSON

    /// Every value of a JSON text (one document, JSON Lines, or a text cut off anywhere).
    mutating func json() {
        dialect = .json
        var i = 0
        while i < n { i = flow(i, n).next }
        closeAll()
        finishComments()
    }

    /// Reads tokens from `start` until the container opened first is closed again, or `end`.
    private mutating func flow(_ start: Int, _ end: Int) -> (next: Int, closed: Bool) {
        let base = frames.count
        var depth = 0
        var i = start
        // A value came since the last comma: a token that is no key goes on with it.
        var afterValue = false
        while i < end {
            let c = b[i]
            switch c {
            case 32, 9, 10, 13: i += 1
            case 44:
                if let last = frames.indices.last, frames[last].isMapping, frames.count > base { frames[last].key = []; frames[last].expectsKey = true }
                afterValue = false
                i += 1
            case 123 where i + 1 < end && b[i + 1] == 123 && find("}}", i..<min(end, i + 512)) != nil:
                // `{{ .Values.password }}`: a template, not a mapping.
                let close = find("}}", i..<min(end, i + 512))! + 2
                i = token(i..<close, .plain, next: close, end, afterValue: &afterValue, isReference: true)
            case 123, 91:
                open(mapping: c == 123)
                depth += 1
                afterValue = false
                i += 1
            case 125, 93:
                if depth > 0 { close(); depth -= 1 }
                afterValue = true
                i += 1
                if depth == 0 { return (i, true) }
            case 34, 39:
                let s = string(i, end)
                i = token(s.content, .quoted, next: s.next, end, afterValue: &afterValue)
            case 35:
                i = comment(i, lineEnd(i, end))
            case 47 where dialect == .json && i + 1 < end && (b[i + 1] == 47 || b[i + 1] == 42):
                if b[i + 1] == 47 { i = comment(i, lineEnd(i, end)) } else { i = comment(i, find("*/", i + 2..<end).map { $0 + 2 } ?? end) }
            case 58, 61: i += 1
            case 38 where dialect == .yaml, 33 where dialect == .yaml, 42 where dialect == .yaml:
                let e = plainEnd(i, end, stopsAtSpace: true)
                if c == 42 || (c == 33 && isReferenceTag(i..<e, value: skipSpaces(e, end), end)) {
                    // `*alias`, or `!Ref Name` with its value.
                    var stop = e
                    if c == 33 { let v = skipSpaces(e, end); if v < end, b[v] != 34, b[v] != 39, b[v] != 91, b[v] != 123 { stop = max(e, plainEnd(v, end)) } }
                    i = token(i..<stop, .plain, next: stop, end, afterValue: &afterValue, isReference: true)
                } else {
                    i = max(e, i + 1)
                }
            default:
                let e = plainEnd(i, end)
                guard e > i else { i += 1; continue }
                i = token(i..<trimmed(i, e), .plain, next: e, end, afterValue: &afterValue)
            }
            if depth == 0, dialect == .json, frames.count == base { return (i, true) }   // a value outside any container
        }
        return (end, false)
    }

    /// A key when a separator follows, otherwise a value; returns where reading goes on.
    private mutating func token(_ content: Range<Int>, _ style: Style, next: Int, _ end: Int, afterValue: inout Bool, isReference: Bool = false) -> Int {
        var k = next
        while k < end, isSpace(b[k]) || b[k] == 10 { k += 1 }
        let last = frames.indices.last
        let isMapping = last.map { frames[$0].isMapping } ?? false
        let expectsKey = last.map { frames[$0].expectsKey } ?? false
        if k < end, last != nil, b[k] == (dialect == .toml ? 61 : 58), expectsKey || !isMapping {
            key(content)
            afterValue = false
            return k + 1
        }
        if let last, isMapping, expectsKey, !afterValue { frames[last].key = [] }    // `{a, b}`
        scalar(content, style, isReference: isReference)
        afterValue = true
        return next
    }

    /// The content of the string that opens at `i`, and the byte after its closing quote.
    private func string(_ i: Int, _ end: Int) -> (content: Range<Int>, next: Int, closed: Bool) {
        let quote = b[i]
        if dialect == .toml, i + 2 < end, b[i + 1] == quote, b[i + 2] == quote {
            var from = i + 3
            while let at = find(quote == 34 ? "\"\"\"" : "'''", from..<end) {
                if quote == 34, isEscaped(at, i + 3) { from = at + 1; continue }
                var close = at                                                 // up to two more quotes belong to the text
                while close + 3 < end, b[close + 3] == quote, close < at + 2 { close += 1 }
                return (i + 3..<close, close + 3, true)
            }
            return (i + 3..<end, end, false)
        }
        // A backslash escapes in double quotes, and in the single quotes of JSON5.
        let escapes = quote == 34 || dialect == .json
        let stop = dialect == .toml ? lineEnd(i, end) : end
        var from = i + 1
        while from < stop, let hit = memchr(b + from, Int32(quote), stop - from) {
            let at = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
            if escapes, isEscaped(at, i + 1) { from = at + 1; continue }
            if !escapes, dialect == .yaml, at + 1 < stop, b[at + 1] == 39 { from = at + 2; continue } // 'it''s'
            return (i + 1..<at, at + 1, true)
        }
        return (i + 1..<stop, stop, false)
    }

    private func isEscaped(_ at: Int, _ start: Int) -> Bool {
        var k = at
        while k > start, b[k - 1] == 92 { k -= 1 }
        return (at - k) % 2 == 1
    }

    /// End of an unquoted token in flow style.
    private func plainEnd(_ i: Int, _ end: Int, stopsAtSpace: Bool = false) -> Int {
        var j = i
        while j < end {
            switch b[j] {
            case 10, 44, 91, 93, 123, 125: return j
            case 34, 39: if dialect == .json { return j }
            case 32, 9:
                if dialect == .json || stopsAtSpace { return j }
                if j + 1 < end, b[j + 1] == 35 { return j }
            case 58:
                if dialect == .json { return j }
                if dialect == .yaml, j + 1 >= end || isSpace(b[j + 1]) || b[j + 1] == 10 || b[j + 1] == 44 || b[j + 1] == 125 || b[j + 1] == 93 { return j }
            case 61: if dialect == .toml { return j }
            default: break
            }
            j += 1
        }
        return end
    }

    private mutating func comment(_ s: Int, _ e: Int) -> Int {
        // One group per comment: flow style and JSON keep commented-out settings on one line.
        comments.append((s..<e, (comments.last?.group ?? 0) + 1))
        return max(e, s + 1)
    }

    // MARK: - YAML blocks

    private var lines: [Range<Int>] = []
    /// First line after the current document.
    private var documentEnd = 0
    /// A `{` or `[` of this document (or TOML file) is never closed: later ones are read on their own line only.
    private var hasOpenFlow = false

    mutating func yaml() {
        let hasMark = n >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF      // UTF-8 byte order mark
        yaml(lines: Self.lines(b, (hasMark ? 3 : 0)..<n))
    }

    private static func lines(_ b: UnsafePointer<UInt8>, _ r: Range<Int>) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var s = r.lowerBound
        while s < r.upperBound {
            let e = memchr(b + s, 10, r.upperBound - s).map { UnsafeRawPointer($0) - UnsafeRawPointer(b) } ?? r.upperBound
            out.append(s..<e)
            s = e + 1
        }
        return out
    }

    private mutating func yaml(lines all: [Range<Int>]) {
        dialect = .yaml
        lines = all
        var i = 0
        while i < lines.count { i = max(line(i), i + 1) }
        closeAll()
        finishComments()
    }

    private func indent(_ line: Range<Int>) -> Int { skipSpaces(line.lowerBound, line.upperBound) - line.lowerBound }

    /// `---` on a line of its own; at the start of a line text may follow it.
    private func isSeparator(_ line: Range<Int>) -> Bool {
        let p = skipSpaces(line.lowerBound, line.upperBound)
        guard line.upperBound - p >= 3, b[p] == 45 || b[p] == 46, b[p + 1] == b[p], b[p + 2] == b[p] else { return false }
        return trimmed(p, line.upperBound) == p + 3 || (p == line.lowerBound && isSpace(b[p + 3]))
    }

    /// Reads the line `i` and every line that belongs to its value; returns the next line.
    private mutating func line(_ i: Int) -> Int {
        let s = lines[i].lowerBound, e = lines[i].upperBound
        var p = skipSpaces(s, e)
        guard p < e else { return i + 1 }
        if b[p] == 35 { commentLine(i, p); return i + 1 }
        if isSeparator(lines[i]) {
            closeAll()
            hasOpenFlow = false
            p = skipSpaces(p + 3, e)
            return p < e ? content(p, column: p - s, line: i) : i + 1
        }
        // `{{- if .Values.x }}`, `{% for x in y %}`: control lines of a template.
        if b[p] == 123, p + 1 < e, b[p + 1] == 37 || (b[p + 1] == 123 && endsWith("}}", p..<e) && findKey(p, e) == nil) { return i + 1 }
        while isIndicator(45, p, e) {
            item(column: p - s)
            p = skipSpaces(p + 1, e)
            guard p < e else { return i + 1 }
            if b[p] == 35 { return trailingComment(p, line: i) }
        }
        if isIndicator(63, p, e) {
            // `? key`, its value follows as `: value`.
            mapping(column: p - s)
            let k = skipSpaces(p + 1, e)
            key(unquoted(k..<trimmed(k, e)))
            return i + 1
        }
        if isIndicator(58, p, e), let last = frames.last, last.isMapping, last.column <= p - s {
            return value(p + 1, parent: last.column, line: i)
        }
        return content(p, column: p - s, line: i)
    }

    /// `- `, `? ` or `: ` at `p`.
    private func isIndicator(_ c: UInt8, _ p: Int, _ e: Int) -> Bool { p < e && b[p] == c && (p + 1 == e || isSpace(b[p + 1])) }

    /// `key: value`, or a value alone, at `column`.
    private mutating func content(_ p: Int, column: Int, line i: Int) -> Int {
        let e = lines[i].upperBound
        // `&anchor` and `!tag` in front of a key or a value.
        var q = p
        while q < e, b[q] == 38 || b[q] == 33 {
            while q < e, !isSpace(b[q]) { q += 1 }
            q = skipSpaces(q, e)
        }
        if let found = findKey(q, e) {
            mapping(column: column)
            key(found.name)
            return value(found.colon + 1, parent: column, line: i)
        }
        // A value on its own line belongs to the key or the dash that waits for it. Text at the
        // column of a key that has its value already counts as more of that value.
        while let last = frames.last, last.column > column { close() }
        return value(p, parent: frames.last?.column ?? -1, line: i)
    }

    /// A key at `column`: closes what is deeper and opens a mapping when none is there.
    private mutating func mapping(column: Int) {
        while let last = frames.last, last.column > column || (last.column == column && !last.isMapping) { close() }
        if let last = frames.last, last.isMapping, last.column == column { return }
        open(mapping: true, column: column)
    }

    /// A dash at `column`.
    private mutating func item(column: Int) {
        while let last = frames.last, last.column > column { close() }
        if let last = frames.indices.last, frames[last].column == column {
            if !frames[last].isMapping { frames[last].awaiting = true; frames[last].key = []; return }
            if !frames[last].awaiting { frames[last].key = [] }                 // a list where a key belongs
        }
        open(mapping: false, column: column)
        if overflow == 0, let last = frames.indices.last { frames[last].awaiting = true }
    }

    /// The key at the start of `p..<e` and its colon: `key:`, `"key":`, `key with spaces:`.
    private func findKey(_ p: Int, _ e: Int) -> (name: Range<Int>, colon: Int)? {
        guard p < e else { return nil }
        let c = b[p]
        if c == 34 || c == 39 {
            var k = p + 1
            while k < e {
                if b[k] == 92, c == 34 { k += 2; continue }
                if b[k] == c {
                    if c == 39, k + 1 < e, b[k + 1] == 39 { k += 2; continue }
                    let colon = skipSpaces(k + 1, e)
                    return colon < e && b[colon] == 58 ? (p + 1..<k, colon) : nil
                }
                k += 1
            }
            return nil
        }
        var from = p
        if c == 123 {
            guard p + 1 < e, b[p + 1] == 123, let close = find("}}", p..<e) else { return nil }
            from = close + 2
        } else if c == 91 || c == 124 || c == 62 || c == 35 {
            return nil
        }
        while from < e, let hit = memchr(b + from, 58, e - from) {
            let at = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
            if at + 1 == e || isSpace(b[at + 1]) {
                let name = p..<trimmed(p, at)
                return name.isEmpty || find(" #", name) != nil ? nil : (name, at)
            }
            from = at + 1
        }
        return nil
    }

    /// The value that starts at `p` on line `i`, of a key or a dash at column `parent`.
    private mutating func value(_ p: Int, parent: Int, line i: Int) -> Int {
        let e = lines[i].upperBound
        var q = skipSpaces(p, e)
        var isReference = false
        while q < e, b[q] == 38 || b[q] == 33 {
            let start = q
            while q < e, !isSpace(b[q]) { q += 1 }
            let v = skipSpaces(q, e)
            if b[start] == 33, isReferenceTag(start..<q, value: v, e) { isReference = true }
            q = v
        }
        guard q < e, b[q] != 35 else { return q < e ? trailingComment(q, line: i) : i + 1 }
        switch b[q] {
        case 124, 62:
            if isBlockHeader(q, e) { return blockScalar(parent: parent, line: i) }
        case 34, 39:
            if let next = quotedScalar(q, parent: parent, line: i, isReference: isReference) { return next }
        case 123, 91:
            if !(b[q] == 123 && q + 1 < e && b[q + 1] == 123) {
                if let next = flowValue(q, line: i) { return next }
                // Never closed. Its values were read; as the value of a secret all of it is hidden.
                guard hidesEverything || frames.last?.key.contains(.sensitive) == true else { return i + 1 }
            }
        case 42:
            scalar(q..<trimmed(q, e), .plain, isReference: true)
            return i + 1
        default: break
        }
        return plainScalar(q, parent: parent, line: i, isReference: isReference)
    }

    private func isBlockHeader(_ q: Int, _ e: Int) -> Bool {
        var k = q + 1
        while k < e, b[k] == 43 || b[k] == 45 || (b[k] >= 48 && b[k] <= 57) { k += 1 }
        return k == e || (isSpace(b[k]) && (skipSpaces(k, e) == e || b[skipSpaces(k, e)] == 35))
    }

    /// `key: |` and the deeper lines after it.
    private mutating func blockScalar(parent: Int, line i: Int) -> Int {
        var first: Int?, last = i
        var k = i + 1
        while k < lines.count {
            let indent = indent(lines[k])
            if indent == lines[k].count { k += 1; continue }
            guard indent > parent else { break }
            if first == nil { first = k }
            last = k
            k += 1
        }
        guard let first else { return i + 1 }                                  // the key still waits
        let start = lines[first].lowerBound + indent(lines[first])
        let content = start..<lines[last].upperBound
        let hidden = ranges.count
        scalar(content, .block)
        if ranges.count == hidden, level < Self.maxLevel, ConfigMasking.markers.contains(in: b + start, count: content.count) {
            // A file in the file: `config.yaml: |`, `run: |`.
            var inner = StructuredScanner(b: b, n: n, level: level + 1)
            inner.yaml(lines: Array(lines[first...last]))
            ranges += inner.ranges
            for r in CredentialMasking.ranges(in: Array(UnsafeBufferPointer(start: b + start, count: content.count)), mode: .text) {
                ranges.append(start + r.lowerBound..<start + r.upperBound)
            }
        }
        return last + 1
    }

    /// A quoted scalar, over several lines if they are deeper than `parent`; nil when it never ends.
    private mutating func quotedScalar(_ q: Int, parent: Int, line i: Int, isReference: Bool) -> Int? {
        var s = string(q, lines[i].upperBound)
        var last = i
        if !s.closed {
            while last + 1 < lines.count {
                let next = lines[last + 1], indent = indent(next)
                if indent < next.count, indent <= parent || isSeparator(next) { break }
                last += 1
            }
            s = string(q, lines[last].upperBound)
            guard s.closed else { return nil }
            last = i
            while lines[last].upperBound < s.next { last += 1 }
        }
        let e = lines[last].upperBound
        let rest = skipSpaces(s.next, e)
        if rest < e, b[rest] != 35 {
            // Text after the closing quote: malformed, all of it is the value.
            scalar(q..<plainStop(rest, e), .plain, isReference: isReference)
        } else {
            scalar(s.content, .quoted, isReference: isReference)
        }
        return rest < e && b[rest] == 35 ? trailingComment(rest, line: last) : last + 1
    }

    /// `{…}` or `[…]`, over several lines; nil when it is not closed in this document.
    private mutating func flowValue(_ q: Int, line i: Int) -> Int? {
        var end = lines[i].upperBound
        if !hasOpenFlow {
            if documentEnd <= i {
                documentEnd = i + 1
                while documentEnd < lines.count, !isSeparator(lines[documentEnd]) { documentEnd += 1 }
            }
            end = lines[documentEnd - 1].upperBound
        }
        let depth = frames.count, saved = frames.last
        let result = flow(q, end)
        var last = i
        while last + 1 < lines.count, lines[last].upperBound < result.next { last += 1 }
        let e = lines[last].upperBound, rest = skipSpaces(result.next, e)
        let isMalformed = result.closed && rest < e && b[rest] != 35           // `[ab]cd`
        guard result.closed, !isMalformed else {
            closeAll(downTo: depth)
            if let saved { frames[depth - 1] = saved }
            if isMalformed, last == i {
                scalar(q..<plainStop(q, e), .plain)                            // all of it is the value
                return i + 1
            }
            hasOpenFlow = true                                                 // a bracket of a later line closed it
            return nil
        }
        return rest < e ? trailingComment(rest, line: last) : last + 1
    }

    /// An unquoted scalar and the deeper lines that go on with it.
    private mutating func plainScalar(_ q: Int, parent: Int, line i: Int, isReference: Bool) -> Int {
        let e = lines[i].upperBound
        var stop = plainStop(q, e)
        var last = i
        if stop < e, skipSpaces(stop, e) < e { _ = trailingComment(skipSpaces(stop, e), line: i) } else {
            var k = i + 1
            while k < lines.count {
                let indent = indent(lines[k]), start = lines[k].lowerBound + indent, lineEnd = lines[k].upperBound
                if start == lineEnd { k += 1; continue }
                guard indent > parent, b[start] != 35, !isSeparator(lines[k]) else { break }
                var text = start
                while isIndicator(45, text, lineEnd) { text = skipSpaces(text + 1, lineEnd) }
                guard text < lineEnd, findKey(text, lineEnd) == nil else { break }
                stop = plainStop(start, lineEnd)
                last = k
                k += 1
                if stop < lineEnd, skipSpaces(stop, lineEnd) < lineEnd { break }  // a comment ends the value
            }
        }
        scalar(q..<max(q, stop), .plain, isReference: isReference)
        return last + 1
    }

    /// End of unquoted text: before ` #` and the spaces around it.
    private func plainStop(_ q: Int, _ e: Int) -> Int {
        var from = q
        while from < e, let hit = memchr(b + from, 35, e - from) {
            let at = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
            if at > q, isSpace(b[at - 1]) { return trimmed(q, at) }
            from = at + 1
        }
        return trimmed(q, e)
    }

    private mutating func trailingComment(_ p: Int, line i: Int) -> Int {
        comments.append((p..<lines[i].upperBound, (comments.last?.group ?? 0) + 1))
        return i + 1
    }

    private mutating func commentLine(_ i: Int, _ p: Int) {
        let line = p..<lines[i].upperBound
        // The lines of one comment belong together (a commented-out block).
        let follows = i > 0 && comments.last.map { $0.line.upperBound == lines[i - 1].upperBound && isProseLine(i - 1) } == true
        comments.append((line, (comments.last?.group ?? 0) + (follows ? 0 : 1)))
        // A commented-out entry of a Secret.
        if let last = frames.last, last.isCandidate || last.key.contains(.data) {
            var k = p
            while k < line.upperBound, b[k] == 35 || isSpace(b[k]) { k += 1 }
            if let found = findKey(k, line.upperBound) {
                let v = skipSpaces(found.colon + 1, line.upperBound)
                if v < line.upperBound { candidates.append(v..<trimmed(v, line.upperBound)) }
            }
        }
    }

    private func isProseLine(_ i: Int) -> Bool {
        let p = skipSpaces(lines[i].lowerBound, lines[i].upperBound)
        return p < lines[i].upperBound && b[p] == 35
    }

    /// Tags that name a value kept elsewhere: CloudFormation `!Ref`, Home Assistant `!secret`,
    /// Ansible `!vault`. `!!str`, `!!binary` and unknown tags are not: their value is the text.
    private func isReferenceTag(_ tag: Range<Int>, value: Int, _ end: Int) -> Bool {
        let name = String(decoding: UnsafeBufferPointer(start: b + tag.lowerBound, count: tag.count), as: UTF8.self).dropFirst().lowercased()
        // `!Sub` and `!Join` build text: a reference only when they hold one.
        if name == "sub" || name == "join" { return find("${", value..<lineEnd(value, end)) != nil || find("!", value..<lineEnd(value, end)) != nil }
        return ["ref", "getatt", "importvalue", "findinmap", "select", "secret", "env_var", "env", "include", "vault", "reference", "if"].contains(name)
    }

    // MARK: - TOML, INI and properties

    /// `key = value` lines in sections. `toml`: strings over several lines, inline tables and lists;
    /// otherwise `key: value` counts too and a value may go on in deeper lines or after a backslash.
    mutating func settings(toml: Bool) {
        dialect = toml ? .toml : .json
        open(mapping: true)
        var s = 0
        while s < n {
            let e = lineEnd(s, n)
            let p = skipSpaces(s, e)
            guard p < e, b[p] != 35, b[p] != 59 else { s = e + 1; continue }
            if b[p] == 91, let name = section(p, e) {
                closeAll()
                open(mapping: true)
                if SecretNames.isStrongSecretName(text(name)), !frames.isEmpty { frames[0].inherited = .values }
                s = e + 1
                continue
            }
            s = setting(p, e, toml: toml) + 1
        }
        closeAll()
    }

    /// The name in `[section]`, `[[table]]` or `[section "name"]`.
    private func section(_ p: Int, _ e: Int) -> Range<Int>? {
        var s = p, stop = plainStop(p, e)
        while stop > s, b[stop - 1] != 93 { stop -= 1 }
        while s < stop, b[s] == 91 { s += 1; if stop > s, b[stop - 1] == 93 { stop -= 1 } }
        guard s < stop else { return nil }
        return s..<stop
    }

    /// One `key = value`; returns the end of its last line.
    private mutating func setting(_ p: Int, _ e: Int, toml: Bool) -> Int {
        var sep = p
        if b[p] == 34 || b[p] == 39 { sep = min(e, string(p, e).next) }
        while sep < e, b[sep] != 61, toml || b[sep] != 58 { sep += 1 }
        guard sep < e else { return e }
        let name = unquoted(p..<trimmed(p, sep))
        guard !name.isEmpty else { return e }
        if memchr(b + name.lowerBound, 32, name.count) != nil {
            // Prose has colons and equals signs too; `User Password = x` is a setting.
            guard b[sep] == 61, name.count <= 48, SecretNames.isStrongSecretName(text(name)) else { return e }
        }
        key(name)
        let v = skipSpaces(sep + 1, e)
        // Only the value of a secret goes on in the next lines: any other line is read as a setting.
        let isSensitive = frames.last.map { $0.key.contains(.sensitive) || $0.inherited == .values } ?? false
        guard v < e else { return isSensitive && !toml ? continued(sep + 1, e, column: p) : e }
        if toml {
            if b[v] == 34 || b[v] == 39 {
                var s = string(v, n)
                if !s.closed { s = (v + 1..<e, e, false) }                    // never closed: this line only
                scalar(s.content, .quoted)
                return lineEnd(min(s.next, n), n)
            }
            if b[v] == 123 || b[v] == 91 {
                // The first one that is never closed was read to the end, with every setting in it.
                let result = flow(v, hasOpenFlow ? e : n)
                if result.closed { return lineEnd(min(result.next, n), n) }
                hasOpenFlow = true
                closeAll(downTo: 1)
                return e
            }
            scalar(v..<plainStop(v, e), .plain)
            return e
        }
        if !isSensitive, b[v] == 123 || b[v] == 91 {
            let depth = frames.count
            _ = flow(v, e)
            closeAll(downTo: depth)
            return e
        }
        guard isSensitive else { scalar(unquoted(v..<trimmed(v, e)), .quoted); return e }
        return continued(v, e, column: p)
    }

    /// The value of a secret INI setting, with the lines a backslash or a deeper indentation adds.
    private mutating func continued(_ v: Int, _ e: Int, column p: Int) -> Int {
        var start = v, stop = e
        var indent = 0
        while p - indent > 0, b[p - indent - 1] != 10 { indent += 1 }
        while stop < n {
            let next = stop + 1, end = lineEnd(next, n), text = skipSpaces(next, end)
            if stop > start, isEscaped(stop, start) { stop = end; continue }
            guard text < end, text - next > indent, b[text] != 35, b[text] != 59, !(next..<end).contains(where: { b[$0] == 61 }) else { break }
            stop = end
        }
        while start < stop, isSpace(b[start]) || b[start] == 10 { start += 1 }
        let content = start..<trimmed(start, stop)
        let inner = unquoted(content)
        let style: Style = memchr(b + start, 10, content.count) != nil ? .block : .quoted
        scalar(inner, style)
        return stop
    }

    // MARK: - Bytes

    @inline(__always) private func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }

    private func skipSpaces(_ i: Int, _ e: Int) -> Int {
        var p = i
        while p < e, isSpace(b[p]) { p += 1 }
        return p
    }

    private func trimmed(_ s: Int, _ e: Int) -> Int {
        var end = e
        while end > s, isSpace(b[end - 1]) { end -= 1 }
        return end
    }

    /// Without the quotes around it.
    private func unquoted(_ r: Range<Int>) -> Range<Int> {
        guard r.count >= 2, b[r.lowerBound] == 34 || b[r.lowerBound] == 39, b[r.upperBound - 1] == b[r.lowerBound] else { return r }
        return r.lowerBound + 1..<r.upperBound - 1
    }

    private func lineEnd(_ i: Int, _ end: Int) -> Int {
        guard i < end, let hit = memchr(b + i, 10, end - i) else { return end }
        return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
    }

    private func find(_ needle: StaticString, _ r: Range<Int>) -> Int? {
        guard r.count >= needle.utf8CodeUnitCount, let hit = memmem(b + r.lowerBound, r.count, needle.utf8Start, needle.utf8CodeUnitCount) else { return nil }
        return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
    }

    private func endsWith(_ word: StaticString, _ r: Range<Int>) -> Bool {
        let e = trimmed(r.lowerBound, r.upperBound), k = word.utf8CodeUnitCount
        return e - r.lowerBound >= k && memcmp(b + e - k, word.utf8Start, k) == 0
    }
}
