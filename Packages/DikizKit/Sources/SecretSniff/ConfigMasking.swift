import Foundation

/// Hides secret VALUES in structured config files whose keys stay readable, like the `.env`
/// mask (same six dots): a Kubernetes `kind: Secret` manifest (everything under `data` and
/// `stringData`), a file named like a secrets file (`secrets.yaml`, `db-secret.yml`: every
/// value), and values of sensitive keys in YAML, JSON, TOML, INI and properties files — the same
/// name rules as every other text mask (`SecretNames.isSensitiveKey`: `password`, `pwd`, `pass`,
/// `cookie`, `credentials`, `Authorization`, `client_secret`, `api_key`, `DB_PASS`, `*_token`,
/// ...). Also the `value:` next to a sensitive `name:` (Kubernetes `env` lists), `- KEY=value`
/// list items (Docker Compose) and the item after a sensitive flag in an argument list
/// (`["--token", "x"]`). The scheme word of `Authorization: Bearer x` stays. References such as
/// `${DB_PASSWORD}`, `{{ .Values.x }}` and documentation placeholders stay visible: they are not
/// secrets.
///
/// Pure and line based (JSON: token based, so minified files work too). Nothing is decoded,
/// so base64 values stay hidden whatever they contain.
public enum ConfigMasking {
    public enum Reason: String, Sendable { case kubernetesSecret, secretFile, sensitiveKeys }

    public struct Result: Equatable, Sendable {
        public var text: String
        public var maskedValues: Int
        public var reason: Reason
    }

    static let mask = EnvMasking.mask

    /// nil when nothing is hidden. `languageID` is the Highlight language ("yaml", "json",
    /// "toml", "ini"); unknown languages are left alone.
    public static func mask(_ text: String, fileName: String, languageID: String) -> Result? {
        let lower = fileName.lowercased()
        let ext = (lower as NSString).pathExtension
        switch languageID {
        case "yaml":
            return maskYAML(text, wholeFile: isSecretsFileName(lower))
        case "json":
            return maskJSON(text)
        case "toml", "ini":
            guard hasSensitiveMarker(text) else { return nil }
            return maskAssignments(text)
        default:
            if ["yaml", "yml"].contains(ext) { return maskYAML(text, wholeFile: isSecretsFileName(lower)) }
            return nil
        }
    }

    /// `secrets.yaml`, `secret.yml`, `db-secret.yaml`, `app.secrets.yaml`; not `secretary.yaml`.
    public static func isSecretsFileName(_ lower: String) -> Bool {
        let ext = (lower as NSString).pathExtension
        guard ext == "yaml" || ext == "yml" else { return false }
        let stem = (lower as NSString).deletingPathExtension
        let words = stem.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.contains { $0 == "secret" || $0 == "secrets" }
    }

    // MARK: - Keys and values

    static let sensitiveSuffixes = ["password", "passwd", "secret", "token", "apikey", "api_key", "private_key",
                                    "secret_key", "access_key", "auth_key", "encryption_key", "signing_key", "passphrase"]
    /// Keys a secrets file keeps readable (they name the object, they are not secret).
    static let structuralKeys: Set<String> = ["apiversion", "kind", "name", "namespace", "type", "immutable"]

    /// `SecretNames.isSensitiveKey`, plus a case-insensitive suffix match on the key with `-` and
    /// `.` read as `_`, and `auth` as a whole word (Docker's `config.json` keeps `user:password` in
    /// base64 under `"auth"`).
    public static func isSensitiveKey(_ key: Substring) -> Bool {
        let k = key.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: ".", with: "_")
        return sensitiveSuffixes.contains { k.hasSuffix($0) } || k == "auth" || k.hasSuffix("_auth") || SecretNames.isSensitiveKey(key)
    }

    /// A flag whose next argument is a secret (`--token`, `-password`), or the value of
    /// `--token=x`: (name is sensitive, value after "=" if any).
    static func sensitiveFlag(_ item: Substring) -> (sensitive: Bool, valueStart: Substring.Index?) {
        guard item.hasPrefix("-") else { return (false, nil) }
        let body = item.drop { $0 == "-" }
        let eq = body.firstIndex(of: "=")
        let name = eq.map { body[..<$0] } ?? body
        guard !name.isEmpty, !name.contains(" "), SecretNames.isSensitiveVariable(name) else { return (false, nil) }
        return (true, eq.map { body.index(after: $0) })
    }

    /// The mask in place of `value`, quotes kept; `Bearer x` keeps its scheme word.
    static func maskedValue(_ value: String) -> String {
        var v = Substring(value)
        var quote = ""
        if let f = v.first, f == "\"" || f == "'", v.count >= 2, v.last == f { quote = String(f); v = v.dropFirst().dropLast() }
        for scheme in ["Bearer ", "Basic ", "Token ", "Digest "] where v.lowercased().hasPrefix(scheme.lowercased()) {
            let rest = v.dropFirst(scheme.count).drop { $0 == " " }
            guard !rest.isEmpty else { break }
            return quote + v.prefix(v.count - rest.count) + mask + quote
        }
        return quoted(mask, like: value)
    }

    /// References and placeholders are shown: `${X}`, `$X`, `{{ x }}`, `<token>`, `%X%`, `ENV[...]`
    /// lookups, YAML aliases, `changeme`, `example`, `xxxxx`, booleans and null.
    static func isHarmless(_ value: Substring) -> Bool {
        var v = value.trimmingCharacters(in: .whitespaces)
        if v.count >= 2, let f = v.first, f == "\"" || f == "'", v.last == f { v = String(v.dropFirst().dropLast()) }
        if v.isEmpty { return true }
        let first = v.first!
        if first == "<" || first == "*" || first == "&" { return true }
        if v.hasPrefix("${") || v.hasPrefix("$(") || v.hasPrefix("{{") || v.hasPrefix("%") { return true }
        if first == "$", let second = v.dropFirst().first, second.isUppercase || second == "_" { return true }
        let l = v.lowercased()
        if ["true", "false", "yes", "no", "on", "off", "null", "~", "none", "nil", "\"\"", "''", "[]", "{}"].contains(l) { return true }
        return ["example", "placeholder", "changeme", "change-me", "change_me", "redacted", "your_", "your-",
                "xxxxx", "*****", "secretkeyref", "valuefrom"].contains { l.contains($0) }
    }

    /// True when the text names something sensitive at all (fast reject for big files).
    static func hasSensitiveMarker(_ text: String) -> Bool { markers.contains(text) }

    /// Every trigger syllable of `SecretNames` in lower case, upper case and capitalised
    /// (`password`, `DB_PASS`, `dbPassword`, `Authorization`, `pwd`, `cookie`, `--token`).
    static let markers = NeedleSet(SecretNames.triggerSyllables.flatMap { [$0, $0.uppercased(), $0.prefix(1).uppercased() + $0.dropFirst()] })

    // MARK: - YAML

    /// `kind: Secret` documents (data/stringData), secrets files (every value) and sensitive keys.
    static func maskYAML(_ text: String, wholeFile: Bool) -> Result? {
        guard wholeFile || hasSensitiveMarker(text) else { return nil }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var masked = 0
        var sawSecretDoc = false
        // Documents are separated by `---`.
        var docStart = 0
        func process(_ range: Range<Int>) {
            let secretDoc = range.contains { i in
                let l = lines[i]
                guard l.hasPrefix("kind:") else { return false }
                let v = l.dropFirst(5).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'\r"))
                return v == "Secret"
            }
            if secretDoc { sawSecretDoc = true }
            // `data:`/`stringData:` of a Secret: every value below it is hidden (keys stay).
            var dataBlock: Int?
            // A block scalar (`key: |`) whose value is hidden: its lines are replaced whole.
            var scalarBlock: Int?
            // Key column of a mapping whose `name:` is sensitive: its `value:` is hidden too
            // (Kubernetes `env: [{name: DB_PASSWORD, value: x}]`).
            var nameColumn: Int?
            // Dash column of a list whose last item was a sensitive flag (`- --token`).
            var flagColumn: Int?
            for i in range {
                var line = lines[i]
                let cr = line.hasSuffix("\r")
                if cr { line.removeLast() }
                let indent = line.prefix { $0 == " " }.count
                let body = line.dropFirst(indent)
                if body.isEmpty { continue }
                if let block = scalarBlock {
                    if indent > block {
                        lines[i] = String(repeating: " ", count: indent) + mask + (cr ? "\r" : "")
                        masked += 1
                        continue
                    }
                    scalarBlock = nil
                }
                if body.hasPrefix("#") { continue }
                if let block = dataBlock {
                    if indent > block {
                        if let out = maskLine(body, indent: indent, force: true) {
                            lines[i] = out.line + (cr ? "\r" : ""); masked += out.count
                            if out.opensBlockScalar { scalarBlock = indent }
                        }
                        continue
                    }
                    dataBlock = nil
                }
                if body.hasPrefix("---") || body.hasPrefix("...") { continue }
                if secretDoc, indent == 0, body.hasPrefix("data:") || body.hasPrefix("stringData:") {
                    let rest = body.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces)
                    if rest.isEmpty || rest.hasPrefix("#") { dataBlock = 0; continue }
                    // Flow mapping on one line: data: {a: b}
                    lines[i] = String(body.prefix { $0 != ":" }) + ": " + mask + (cr ? "\r" : ""); masked += 1
                    continue
                }
                var item = body
                var dashes = 0
                while item.hasPrefix("- ") { item = item.dropFirst(2); dashes += 1 }
                let column = indent + 2 * dashes
                if let c = nameColumn, column < c || (column == c && dashes > 0) { nameColumn = nil }
                let afterFlag = flagColumn == indent && dashes == 1
                flagColumn = nil
                if dashes == 1, sensitiveFlag(item).sensitive, sensitiveFlag(item).valueStart == nil { flagColumn = indent }
                if afterFlag, keyColon(in: item) == nil {
                    // `- --token` then `- value`.
                    let v = item.trimmingCharacters(in: .whitespaces)
                    if !isHarmless(Substring(v)) {
                        lines[i] = String(repeating: " ", count: indent) + "- " + maskedValue(v) + (cr ? "\r" : ""); masked += 1
                    }
                    continue
                }
                if let colon = keyColon(in: item) {
                    let key = item[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    let value = item[item.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if key == "name" {
                        let v = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                        if SecretNames.isSensitiveKey(v) { nameColumn = column }
                    } else if key == "value", nameColumn == column, !value.isEmpty, !isHarmless(Substring(value)), !value.hasPrefix("&"), !value.hasPrefix("*") {
                        if value.hasPrefix("|") || value.hasPrefix(">") { scalarBlock = indent; continue }
                        lines[i] = String(repeating: " ", count: indent) + String(repeating: "- ", count: dashes) + item[...colon] + " " + maskedValue(value) + (cr ? "\r" : "")
                        masked += 1
                        continue
                    }
                }
                if let out = maskLine(body, indent: indent, force: wholeFile) {
                    lines[i] = out.line + (cr ? "\r" : ""); masked += out.count
                    if out.opensBlockScalar { scalarBlock = indent }
                } else if let flow = maskFlowFlags(lines[i]) {
                    lines[i] = flow.line; masked += flow.count               // `args: ["--token", "x"]`
                }
            }
        }
        for i in lines.indices where lines[i] == "---" || lines[i].hasPrefix("--- ") || lines[i] == "---\r" {
            process(docStart..<i)
            docStart = i + 1
        }
        process(docStart..<lines.count)
        guard masked > 0 else { return nil }
        return Result(text: lines.joined(separator: "\n"), maskedValues: masked,
                      reason: sawSecretDoc ? .kubernetesSecret : (wholeFile ? .secretFile : .sensitiveKeys))
    }

    /// One YAML line without its indentation. `force` hides any scalar value (structural keys
    /// excepted); otherwise only sensitive keys. Returns nil when nothing changes.
    static func maskLine(_ body: Substring, indent: Int, force: Bool) -> (line: String, count: Int, opensBlockScalar: Bool)? {
        let pad = String(repeating: " ", count: indent)
        var prefix = ""
        var rest = body
        // List items: "- value", "- key: value", "- KEY=value" (docker compose environment).
        while rest.hasPrefix("- ") || rest == "-" {
            prefix += "- "
            rest = rest.dropFirst(2)
        }
        guard !rest.isEmpty else { return nil }
        if let colon = keyColon(in: rest) {
            let rawKey = rest[..<colon]
            let key = rawKey.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            var value = rest[rest.index(after: colon)...]
            var comment = ""
            if let hash = value.range(of: " #") { comment = String(value[hash.lowerBound...]); value = value[..<hash.lowerBound] }
            let v = value.trimmingCharacters(in: .whitespaces)
            if v.isEmpty { return nil }                                     // a nested mapping follows
            let sensitive = isSensitiveKey(Substring(key))
            guard sensitive || (force && !structuralKeys.contains(key.lowercased())) else { return nil }
            if v.hasPrefix("|") || v.hasPrefix(">") {                       // block scalar: hide the lines below
                return (pad + prefix + rawKey + ": " + v + comment, 0, true)
            }
            if v.hasPrefix("&") || v.hasPrefix("*") { return nil }           // anchors and aliases
            if force {
                if ["true", "false", "null", "~"].contains(v.lowercased()) { return nil }
            } else if v.hasPrefix("!") || isHarmless(Substring(v)) {         // !Ref X, ${X}, changeme
                return nil
            }
            return (pad + prefix + rawKey + ": " + maskedValue(v) + comment, 1, false)
        }
        guard !prefix.isEmpty else {
            // A continuation line of a plain multi-line scalar inside a hidden block.
            return force ? (pad + mask, 1, false) : nil
        }
        // "- KEY=value", "- --token=value", "- 'KEY=value'"
        if let eq = rest.firstIndex(of: "="), !rest[..<eq].contains(" "), isSensitiveKey(rest[..<eq]) || force {
            var value = rest[rest.index(after: eq)...]
            var close = ""
            if let q = rest.first, q == "\"" || q == "'", value.last == q { value = value.dropLast(); close = String(q) }
            if value.isEmpty || (!force && isHarmless(value)) { return nil }
            return (pad + prefix + rest[...eq] + quoted(mask, like: String(value)) + close, 1, false)
        }
        guard force else { return nil }
        let v = rest.trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("&") || v.hasPrefix("*") { return nil }
        return (pad + prefix + quoted(mask, like: v), 1, false)
    }

    /// The `:` that ends a YAML key (followed by a space or the end of the line, outside quotes).
    static func keyColon(in s: Substring) -> Substring.Index? {
        var quote: Character?
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if let q = quote { if c == q { quote = nil } }
            else if (c == "\"" || c == "'") && i == s.startIndex { quote = c }
            else if c == ":" {
                let next = s.index(after: i)
                if next == s.endIndex || s[next] == " " || s[next] == "\t" { return i }
            }
            i = s.index(after: i)
        }
        return nil
    }

    static func quoted(_ mask: String, like value: String) -> String {
        if value.hasPrefix("\"") { return "\"\(mask)\"" }
        if value.hasPrefix("'") { return "'\(mask)'" }
        return mask
    }

    /// A flow list on one line (`args: ["--token", "x"]`, `[--password=x]`): the item after a
    /// sensitive flag and the value of `--flag=value`. nil when nothing changes.
    static func maskFlowFlags(_ line: String) -> (line: String, count: Int)? {
        let bytes = Array(line.utf8)
        guard let open = bytes.firstIndex(of: 91), bytes[open...].contains(45) else { return nil }
        var out = Array(bytes[..<open])
        out.reserveCapacity(bytes.count)
        var count = 0
        var depth = 0
        var pending = false
        var lastFlag: (bytes: ArraySlice<UInt8>, flag: (sensitive: Bool, valueStart: Substring.Index?))?
        var i = open
        while i < bytes.count {
            let c = bytes[i]
            if c == 91 { depth += 1; out.append(c); i += 1; continue }
            if c == 93 { depth -= 1; pending = false; out.append(c); i += 1; continue }
            if c == 44 || depth <= 0 { out.append(c); i += 1; continue }
            // One item: up to the next "," or "]" outside quotes.
            var j = i
            var quote: UInt8 = 0
            while j < bytes.count {
                let d = bytes[j]
                if quote != 0 { if d == quote { quote = 0 } } else if d == 34 || d == 39 { quote = d } else if d == 44 || d == 93 || d == 91 { break }
                j += 1
            }
            var a = i, z = j
            while a < z, bytes[a] == 32 { a += 1 }
            while z > a, bytes[z - 1] == 32 { z -= 1 }
            var ca = a, cz = z
            if z - a >= 2, bytes[a] == 34 || bytes[a] == 39, bytes[z - 1] == bytes[a] { ca += 1; cz -= 1 }
            let content = bytes[ca..<cz]
            if pending, !content.isEmpty, content.first != 45 {
                let text = String(decoding: content, as: UTF8.self)
                if !isHarmless(Substring(text)) {
                    out += bytes[i..<a] + Array(maskedValue(String(decoding: bytes[a..<z], as: UTF8.self)).utf8) + bytes[z..<j]
                    count += 1
                    pending = false
                    i = j
                    continue
                }
            }
            pending = false
            guard content.first == 45 else { out += bytes[i..<j]; i = j; continue }
            let flag: (sensitive: Bool, valueStart: Substring.Index?)
            let text = String(decoding: content, as: UTF8.self)
            if let last = lastFlag, last.flag.valueStart == nil, last.bytes == content { flag = last.flag } else { flag = sensitiveFlag(Substring(text)); lastFlag = (content, flag) }
            if flag.sensitive, let start = flag.valueStart {
                let value = Substring(text)[start...]
                if !value.isEmpty, !isHarmless(value) {
                    out += bytes[i..<ca] + Array((Substring(text)[..<start] + mask).utf8) + bytes[cz..<j]
                    count += 1
                    i = j
                    continue
                }
            }
            out += bytes[i..<j]
            pending = flag.sensitive && flag.valueStart == nil
            i = j
        }
        return count > 0 ? (String(decoding: out, as: UTF8.self), count) : nil
    }

    // MARK: - TOML / INI / properties

    /// `key = value` and `key: value` lines whose key is sensitive.
    static func maskAssignments(_ text: String) -> Result? {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var masked = 0
        for i in lines.indices {
            let line = lines[i]
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") || trimmed.hasPrefix("[") { continue }
            guard let sep = trimmed.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let key = trimmed[..<sep].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            guard !key.isEmpty, !key.contains(" "), isSensitiveKey(Substring(key)) else { continue }
            var value = trimmed[trimmed.index(after: sep)...]
            var tail = ""
            if value.hasSuffix("\r") { value = value.dropLast(); tail = "\r" }
            let v = value.trimmingCharacters(in: .whitespaces)
            guard !isHarmless(Substring(v)) else { continue }
            let lead = line.prefix(line.count - trimmed.count)
            let space = value.prefix { $0 == " " || $0 == "\t" }
            lines[i] = lead + trimmed[...sep] + space + maskedValue(v) + tail
            masked += 1
        }
        guard masked > 0 else { return nil }
        return Result(text: lines.joined(separator: "\n"), maskedValues: masked, reason: .sensitiveKeys)
    }

    // MARK: - JSON

    /// Values of sensitive keys anywhere, and every value under `data`/`stringData` when the
    /// document is a Kubernetes Secret. Token based: works on minified JSON.
    static func maskJSON(_ text: String) -> Result? {
        guard hasSensitiveMarker(text) else { return nil }
        let bytes = Array(text.utf8)
        let isSecretDoc = containsKindSecret(bytes)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        let maskBytes = Array(mask.utf8)
        var masked = 0
        // Container stack: for objects, the key whose value is being read and whether values are hidden.
        struct Frame { var isObject: Bool; var key: [UInt8]? = nil; var expectKey = true; var hidden: Bool; var flag = false }
        var stack: [Frame] = []
        // The last flag looked at (an argument list repeats a few).
        var lastFlag: (bytes: [UInt8], flag: (sensitive: Bool, valueStart: Substring.Index?))?
        var i = 0
        let n = bytes.count
        func valueHidden() -> Bool {
            guard let top = stack.last else { return false }
            if top.hidden { return true }
            if top.isObject, let key = top.key { return isSensitiveKey(Substring(String(decoding: key, as: UTF8.self))) }
            return false
        }
        func childHidden() -> Bool {
            guard let top = stack.last else { return false }
            if top.hidden { return true }
            guard top.isObject, let key = top.key else { return false }
            let k = String(decoding: key, as: UTF8.self)
            if isSecretDoc && (k == "data" || k == "stringData") { return true }
            return isSensitiveKey(Substring(k))
        }
        while i < n {
            let c = bytes[i]
            switch c {
            case 34: // string
                var j = i + 1
                while j < n && bytes[j] != 34 { j += bytes[j] == 92 ? 2 : 1 }
                j = min(j, n - 1)
                let content = Array(bytes[(i + 1)..<max(i + 1, j)])
                if var top = stack.last, top.isObject, top.expectKey {
                    top.key = content
                    top.expectKey = false
                    stack[stack.count - 1] = top
                    out.append(contentsOf: bytes[i...j])
                } else if valueHidden(), !content.isEmpty, !isHarmless(Substring(String(decoding: content, as: UTF8.self))) {
                    out.append(34); out.append(contentsOf: Array(maskedValue(String(decoding: content, as: UTF8.self)).utf8)); out.append(34)
                    masked += 1
                } else if var top = stack.last, !top.isObject, top.flag || content.first == 45 {
                    // An argument list: `["--token", "x"]`, `["--password=x"]`.
                    let text = String(decoding: content, as: UTF8.self)
                    let flag: (sensitive: Bool, valueStart: Substring.Index?)
                    if let last = lastFlag, last.flag.valueStart == nil, last.bytes == content { flag = last.flag } else { flag = sensitiveFlag(Substring(text)); lastFlag = (content, flag) }
                    if top.flag, !content.isEmpty, !text.hasPrefix("-"), !isHarmless(Substring(text)) {
                        out.append(34); out.append(contentsOf: Array(maskedValue(text).utf8)); out.append(34)
                        masked += 1
                        top.flag = false
                    } else if let start = flag.valueStart, !text[start...].isEmpty, !isHarmless(text[start...]) {
                        out.append(34); out.append(contentsOf: Array((text[..<start] + mask).utf8)); out.append(34)
                        masked += 1
                        top.flag = false
                    } else {
                        out.append(contentsOf: bytes[i...j])
                        top.flag = flag.sensitive && flag.valueStart == nil
                    }
                    stack[stack.count - 1] = top
                } else {
                    out.append(contentsOf: bytes[i...j])
                }
                i = j + 1
                continue
            case 123, 91: // { [
                let hidden = childHidden()
                stack.append(Frame(isObject: c == 123, hidden: hidden))
            case 125, 93: // } ]
                if !stack.isEmpty { stack.removeLast() }
            case 44: // ,
                if var top = stack.last, top.isObject { top.expectKey = true; top.key = nil; stack[stack.count - 1] = top }
            case 45, 48...57, 116, 102, 110: // number or literal as a value
                var j = i
                while j < n, ![44, 125, 93, 32, 10, 13, 9].contains(bytes[j]) { j += 1 }
                let token = Array(bytes[i..<j])
                let literal = token == Array("true".utf8) || token == Array("false".utf8) || token == Array("null".utf8)
                if !literal, valueHidden() {
                    out.append(34); out.append(contentsOf: maskBytes); out.append(34)
                    masked += 1
                } else {
                    out.append(contentsOf: token)
                }
                i = j
                continue
            default: break
            }
            out.append(c)
            i += 1
        }
        guard masked > 0 else { return nil }
        return Result(text: String(decoding: out, as: UTF8.self), maskedValues: masked,
                      reason: isSecretDoc ? .kubernetesSecret : .sensitiveKeys)
    }

    /// `"kind": "Secret"` anywhere (spaces allowed).
    static func containsKindSecret(_ b: [UInt8]) -> Bool {
        let key = Array("\"kind\"".utf8), value = Array("\"Secret\"".utf8)
        var i = 0
        while i + key.count < b.count {
            guard let at = b.withUnsafeBufferPointer({ p -> Int? in
                guard let hit = memmem(p.baseAddress! + i, b.count - i, key, key.count) else { return nil }
                return UnsafeRawPointer(hit) - UnsafeRawPointer(p.baseAddress!)
            }) else { return false }
            var j = at + key.count
            while j < b.count, [32, 9, 10, 13].contains(b[j]) { j += 1 }
            if j < b.count, b[j] == 58 {
                j += 1
                while j < b.count, [32, 9, 10, 13].contains(b[j]) { j += 1 }
                if j + value.count <= b.count, Array(b[j..<(j + value.count)]) == value { return true }
            }
            i = at + 1
        }
        return false
    }
}
