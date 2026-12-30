import Foundation

/// Hides secret VALUES in structured config files whose keys stay readable, like the `.env`
/// mask (same six dots):
/// - a Kubernetes `kind: Secret` wherever it stands (a document, an item of `kind: List`, a
///   manifest inside another file): everything under `data` and `stringData`;
/// - a file named like a secrets file (`secrets.yaml`, `db-secret.yml`): every value;
/// - the value of a sensitive key in YAML, JSON, TOML, INI and properties files, by the same name
///   rules as every other text mask (`SecretNames.isSensitiveKey`: `password`, `pwd`, `pass`,
///   `cookie`, `credentials`, `Authorization`, `client_secret`, `api_key`, `DB_PASS`, `*_token`,
///   ...), however it is written, and the lists and mappings below it;
/// - the `value` next to a sensitive `name` (Kubernetes `env` lists), in either order;
/// - inside a value: `NAME=value` (Docker Compose, `docker inspect`), connection strings, flags
///   (`["--token", "x"]`), headers, and a config file or JSON text kept in it (`InlineSecrets`,
///   `StructuredScanner`).
///
/// The scheme word of `Authorization: Bearer x` stays. References such as `${DB_PASSWORD}`,
/// `{{ .Values.x }}` and documentation placeholders stay visible: they are not secrets.
///
/// Pure. `StructuredScanner` walks the structure, so minified files, several documents and any
/// line break work. Nothing is decoded, so base64 values stay hidden whatever they contain.
public enum ConfigMasking {
    public enum Reason: String, Sendable { case kubernetesSecret, secretFile, sensitiveKeys }

    public struct Result: Equatable, Sendable {
        public var text: String
        public var maskedValues: Int
        public var reason: Reason
    }

    /// nil when nothing is hidden. `languageID` is the Highlight language ("yaml", "json",
    /// "toml", "ini", "properties"); unknown languages are left alone.
    public static func mask(_ text: String, fileName: String, languageID: String) -> Result? {
        if let lines = LineBreaks(text) {
            guard var result = mask(lines.text, fileName: fileName, languageID: languageID) else { return nil }
            result.text = lines.restored(result.text)
            return result
        }
        let lower = fileName.lowercased()
        let isYAML = languageID == "yaml" || (!["json", "toml", "ini", "properties"].contains(languageID) && ["yaml", "yml"].contains((lower as NSString).pathExtension))
        guard isYAML || ["json", "toml", "ini", "properties"].contains(languageID) else { return nil }
        let wholeFile = isYAML && isSecretsFileName(lower)
        guard wholeFile || hasSensitiveMarker(text) else { return nil }
        var text = text
        return text.withUTF8 { bytes -> Result? in
            guard let b = bytes.baseAddress else { return nil }
            var scanner = StructuredScanner(b: b, n: bytes.count, hidesEverything: wholeFile)
            switch languageID {
            case "json": scanner.json()
            case "toml": scanner.settings(toml: true)
            case "ini", "properties": scanner.settings(toml: false)
            default: scanner.yaml()
            }
            guard !scanner.ranges.isEmpty else { return nil }
            let out = MaskedRanges.apply(scanner.ranges, to: b, count: bytes.count, quoted: scanner.quoted)
            return Result(text: out.text, maskedValues: out.count,
                          reason: scanner.foundSecretObject ? .kubernetesSecret : (wholeFile ? .secretFile : .sensitiveKeys))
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
                                    "secret_key", "access_key", "auth_key", "encryption_key", "signing_key", "passphrase", "client_key_data"]
    /// Keys below a sensitive key that describe the secret and do not hold it.
    static let settingKeys: Set<String> = ["apiversion", "kind", "name", "namespace", "type", "immutable", "required", "external",
                                           "environment", "driver", "optional", "path", "file", "url", "description"]

    /// A setting next to a secret (`type`, `file`, `username`, `expires`), by its last word.
    static func isSetting(_ key: String) -> Bool {
        if settingKeys.contains(key.lowercased()) { return true }
        guard let last = SecretNames.variableParts(key).last else { return false }
        return SecretNames.harmlessLastWords.contains(last)
    }

    /// `SecretNames.isSensitiveKey`, plus a case-insensitive suffix match on the key with `-` and
    /// `.` read as `_`, and `auth` as a whole word (Docker's `config.json` keeps `user:password` in
    /// base64 under `"auth"`).
    public static func isSensitiveKey(_ key: Substring) -> Bool {
        let k = key.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: ".", with: "_")
        return sensitiveSuffixes.contains { k.hasSuffix($0) } || k == "auth" || k.hasSuffix("_auth") || SecretNames.isSensitiveKey(key)
    }

    /// References (`References.isWhole`) and placeholders are shown: `${X}`, `$X`, `{{ x }}`, `<token>`,
    /// `%X%`, `*****`, `changeme`, `example`, `xxxxx`, booleans and null.
    static func isHarmless(_ value: Substring) -> Bool {
        var v = value.trimmingCharacters(in: .whitespaces)
        if v.count >= 2, let f = v.first, f == "\"" || f == "'", v.last == f { v = String(v.dropFirst().dropLast()) }
        if v.isEmpty { return true }
        if v.utf8.allSatisfy({ $0 == 42 }) { return true }
        if let first = v.utf8.first, [36, 37, 60, 123].contains(first) {         // $ % < {
            let isReference = Array(v.utf8).withUnsafeBufferPointer { v in
                References.isWhole(0..<v.count, v.baseAddress!) { isHarmless(Substring(String(decoding: v[$0], as: UTF8.self))) }
            }
            if isReference { return true }
        }
        let l = v.lowercased()
        if ["true", "false", "yes", "no", "on", "off", "null", "~", "none", "nil", "\"\"", "''", "[]", "{}"].contains(l) { return true }
        guard v.utf8.count >= 5 else { return false }
        return ["example", "placeholder", "changeme", "change-me", "change_me", "redacted", "your_", "your-",
                "xxxxx", "*****", "secretkeyref", "valuefrom"].contains { l.contains($0) }
    }

    /// True when the text names something sensitive at all (fast reject for big files).
    static func hasSensitiveMarker(_ text: String) -> Bool { markers.contains(text) }

    /// Every trigger syllable of `SecretNames` in lower case, upper case and capitalised
    /// (`password`, `DB_PASS`, `dbPassword`, `Authorization`, `pwd`, `cookie`, `--token`).
    /// Also what the value rules know without a name: `redis-cli -a`, Terraform's `"sensitive"`.
    static let markers = NeedleSet(SecretNames.triggerSyllables.flatMap { [$0, $0.uppercased(), $0.prefix(1).uppercased() + $0.dropFirst()] } + ["redis-cli", "\"sensitive\""])
}
