import Foundation

/// Markdown, where personal notes keep their secrets (also MDX, R Markdown and notebook markdown
/// cells; owner rule 2026-12-19: masking has no exceptions). Each part with the rules of what it is:
/// - front matter (`---` YAML, `+++` TOML) as that config file (`ConfigMasking`), so the front
///   matter table shows masked values;
/// - fenced code by its info string (`bash`, `zsh`, `fish`, `console` as a shell file; `env`,
///   `ini`, `conf`, `toml`, `yaml`, `json`, `ps1`, `dockerfile`, `python`, ... as that language);
///   a fence without a language as plain text;
/// - prose as plain text (`CredentialMasking.Mode.text`: `NAME=value`, `Password: value`, URL
///   passwords, token formats; a one-word label hides a value with spaces only for a strong name);
/// - tables: every cell of a column whose header is a sensitive name (`| password |`), and in a
///   two-column table the one-word value after a sensitive name (`| api_key | x |`).
/// Line breaks are kept, so the page shows the same lines.
public enum MarkdownMasking {
    public static func mask(_ text: String) -> (text: String, maskedValues: Int) {
        if let breaks = LineBreaks(text) {
            let masked = mask(breaks.text)
            return (breaks.restored(masked.text), masked.maskedValues)
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var segments: [String] = []
        var count = 0
        var prose: [Substring] = []
        func flushProse() {
            guard !prose.isEmpty else { return }
            let tables = maskTables(prose)
            let r = CredentialMasking.mask(tables.lines.joined(separator: "\n"), mode: .text, language: "markdown")
            segments.append(r.text)
            count += tables.count + r.maskedValues
            prose = []
        }
        func block(_ body: ArraySlice<Substring>, language: String) {
            guard !body.isEmpty else { return }
            let joined = body.joined(separator: "\n")
            if let r = TextMasking.mask(joined, fileName: "", languageID: language), r.maskedValues > 0 {
                segments.append(r.text); count += r.maskedValues
            } else {
                segments.append(joined)
            }
        }
        var i = 0
        if let fm = frontMatter(lines) {
            segments.append(String(lines[0]))
            block(lines[1..<fm.close], language: fm.language)
            segments.append(String(lines[fm.close]))
            i = fm.close + 1
        }
        // Fences that no later line closes: another one like it needs no search (at most one search
        // for each kind, and 64 in all, so the time stays linear).
        var unclosed: [Fence] = []
        func isUnclosed(_ fence: Fence) -> Bool {
            fence.indent > 3 && (unclosed.count >= 64 || unclosed.contains { $0.char == fence.char && fence.length >= $0.length && fence.indent <= $0.indent })
        }
        while i < lines.count {
            guard let fence = openingFence(lines[i]), !isUnclosed(fence) else { prose.append(lines[i]); i += 1; continue }
            var j = i + 1
            while j < lines.count, !isClosingFence(lines[j], fence) { j += 1 }
            // Deeper than three spaces it is a fence only inside a list, where it is closed too.
            if fence.indent > 3, j == lines.count { unclosed.append(fence); prose.append(lines[i]); i += 1; continue }
            flushProse()
            segments.append(String(lines[i]))
            block(lines[(i + 1)..<j], language: fence.language)
            if j < lines.count { segments.append(String(lines[j])) }
            i = j + 1
        }
        flushProse()
        return (segments.joined(separator: "\n"), count)
    }

    // MARK: Front matter

    /// `---` … `---` (or `...`) YAML, `+++` … `+++` TOML at the very start: index of the closing line.
    static func frontMatter(_ lines: [Substring]) -> (close: Int, language: String)? {
        guard let first = lines.first else { return nil }
        let head = trimmed(first.hasPrefix("\u{FEFF}") ? first.dropFirst() : first)
        let language: String
        switch head {
        case "---": language = "yaml"
        case "+++": language = "toml"
        default: return nil
        }
        for k in 1..<min(lines.count, 4000) {
            let t = trimmed(lines[k])
            if t == head || (language == "yaml" && t == "...") { return (k, language) }
        }
        return nil
    }

    // MARK: Fenced code

    struct Fence { let char: Character; let length: Int; let indent: Int; let language: String }

    static func openingFence(_ line: Substring) -> Fence? {
        let indent = line.prefix { $0 == " " }.count
        let rest = line.dropFirst(indent)
        guard let c = rest.first, c == "`" || c == "~" else { return nil }
        let run = rest.prefix { $0 == c }.count
        guard run >= 3 else { return nil }
        let info = rest.dropFirst(run)
        if c == "`", info.contains("`") { return nil }
        return Fence(char: c, length: run, indent: indent, language: language(forInfo: info))
    }

    static func isClosingFence(_ line: Substring, _ fence: Fence) -> Bool {
        let indent = line.prefix { $0 == " " }.count
        guard indent <= max(3, fence.indent) else { return false }
        let rest = line.dropFirst(indent)
        let run = rest.prefix { $0 == fence.char }.count
        return run >= fence.length && trimmed(rest.dropFirst(run)).isEmpty
    }

    /// The Highlight language for a fence's info string (`bash`, `{.python}`, `yaml title="x"`).
    static func language(forInfo info: Substring) -> String {
        let word = info.drop { $0 == " " || $0 == "{" || $0 == "." }
            .prefix { !($0 == " " || $0 == "}" || $0 == "," || $0 == "{" || $0 == "\r") }.lowercased()
        switch word {
        case "": return "plaintext"
        case "sh", "bash", "zsh", "shell", "fish", "ksh", "csh", "tcsh", "console", "shellsession", "shell-session", "terminal", "envrc", "zshrc", "bashrc":
            return "shell"
        case "env", "dotenv": return "dotenv"
        case "ini", "cfg", "gitconfig", "editorconfig", "properties", "npmrc": return "ini"
        case "nginx": return "nginx"
        case "apache", "apacheconf": return "apache"
        case "conf", "sshconfig", "ssh-config", "ssh_config": return "conf"
        case "text", "txt", "plain", "plaintext", "output", "log", "http", "curl", "md", "markdown": return "plaintext"
        case "toml": return "toml"
        case "yaml", "yml": return "yaml"
        case "json", "jsonc", "json5": return "json"
        case "ps1", "powershell", "pwsh", "ps": return "powershell"
        case "bat", "cmd", "batch": return "batch"
        case "dockerfile", "docker": return "dockerfile"
        case "makefile", "make", "mk": return "makefile"
        case "hcl", "tf", "terraform": return "hcl"
        case "xml", "plist": return "xml"
        case "py", "python3": return "python"
        case "js", "node": return "javascript"
        case "ts": return "typescript"
        default: return word
        }
    }

    // MARK: Tables

    /// Table cells under a sensitive header, and the one-word value next to a sensitive name in a
    /// two-column table.
    static func maskTables(_ lines: [Substring]) -> (lines: [String], count: Int) {
        var out = lines.map(String.init)
        var count = 0
        var i = 0
        while i + 1 < lines.count {
            guard lines[i].contains("|"), isDelimiterRow(lines[i + 1]) else { i += 1; continue }
            let header = cells(lines[i]).map { name(lines[i][$0]) }
            let hidden = header.map { !$0.isEmpty && (SecretNames.isSensitiveKey($0) || SecretNames.isStrongSecretName($0)) }
            var j = i + 2
            while j < lines.count, lines[j].contains("|"), !trimmed(lines[j]).isEmpty {
                let row = lines[j]
                let ranges = cells(row)
                var masked: [Range<String.Index>] = []
                for (c, r) in ranges.enumerated() {
                    let value = trimmed(row[r])
                    guard !value.isEmpty, !isPlaceholder(value) else { continue }
                    if c < hidden.count, hidden[c] { masked.append(r); continue }
                    if ranges.count == 2, c == 1, !value.contains(" ") {
                        let key = name(row[ranges[0]])
                        if !key.isEmpty, SecretNames.isSensitiveKey(key) || SecretNames.isStrongSecretName(key) { masked.append(r) }
                    }
                }
                if !masked.isEmpty {
                    var line = String(row)
                    for r in masked.reversed() {
                        let cell = row[r]
                        let lead = cell.prefix { $0 == " " || $0 == "\t" }.count
                        let trail = cell.reversed().prefix { $0 == " " || $0 == "\t" }.count
                        let start = line.index(line.startIndex, offsetBy: row.distance(from: row.startIndex, to: r.lowerBound) + lead)
                        let end = line.index(line.startIndex, offsetBy: row.distance(from: row.startIndex, to: r.upperBound) - trail)
                        let value = String(line[start..<end])
                        let shown = value.hasPrefix("`") && value.hasSuffix("`") && value.count >= 2 ? "`" + EnvMasking.mask + "`" : EnvMasking.mask
                        line.replaceSubrange(start..<end, with: shown)
                    }
                    out[j] = line
                    count += masked.count
                }
                j += 1
            }
            i = j
        }
        return (out, count)
    }

    /// `|---|:--:|`, `--- | ---`.
    static func isDelimiterRow(_ line: Substring) -> Bool {
        let t = trimmed(line)
        guard t.contains("-"), t.contains("|") || t.hasPrefix("-") else { return false }
        return t.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0 == " " || $0 == "\t" } && t.contains("|")
    }

    /// The cells of a row (without the outer pipes; `\|` and pipes in code spans stay in a cell).
    static func cells(_ row: Substring) -> [Range<String.Index>] {
        var start = row.startIndex
        var end = row.endIndex
        while start < end, row[start] == " " || row[start] == "\t" { start = row.index(after: start) }
        while end > start, row[row.index(before: end)] == " " || row[row.index(before: end)] == "\t" || row[row.index(before: end)] == "\r" { end = row.index(before: end) }
        if start < end, row[start] == "|" { start = row.index(after: start) }
        if end > start, row[row.index(before: end)] == "|" {
            let before = row.index(before: end)
            if before == start || row[row.index(before: before)] != "\\" { end = before }
        }
        var out: [Range<String.Index>] = []
        var cellStart = start
        var code = false
        var k = start
        while k < end {
            let c = row[k]
            if c == "`" { code.toggle() }
            else if c == "\\" { k = row.index(after: k); if k < end { k = row.index(after: k) }; continue }
            else if c == "|", !code { out.append(cellStart..<k); cellStart = row.index(after: k) }
            k = row.index(after: k)
        }
        out.append(cellStart..<end)
        return out
    }

    /// A cell as a name: without emphasis, code marks and spaces at the ends.
    static func name(_ cell: Substring) -> String {
        trimmed(cell).trimmingCharacters(in: CharacterSet(charactersIn: "*_`"))
    }

    /// Cells that hold no value: `-`, `—`, `n/a`, `none`, `<token>`, `${X}`.
    static func isPlaceholder(_ v: String) -> Bool {
        let l = v.lowercased()
        if ["-", "—", "–", "n/a", "na", "none", "null", "nil", "tbd", "?", "...", "…", "yes", "no", "true", "false"].contains(l) { return true }
        if l.hasPrefix("<") && l.hasSuffix(">") { return true }
        if l.hasPrefix("${") || l.hasPrefix("`${") || l.hasPrefix("{{") { return true }
        return false
    }

    static func trimmed<S: StringProtocol>(_ s: S) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))
    }
}
