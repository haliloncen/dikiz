import Foundation

/// Which names mark a value as secret. One rule set for every viewer: DataKit's tables, HAR,
/// profiles and plists use `isSecretName`/`isProfileSecretKey`; the text masks (`TextMasking`)
/// use the same rules for property lists and `isSensitiveVariable` for `NAME=value` lines.
public enum SecretNames {
    // MARK: Keys of structured data (DataKit's rule; moved here so text masks use the same)

    /// Normalised fragments that mark a key/header/field name as secret.
    static let secretFragments: [String] = [
        "password", "passwd", "passphrase", "secret", "token", "apikey", "privatekey", "presharedkey",
        "sharedsecret", "credential", "authorization", "cookie", "accesskey", "signingkey",
        "encryptionkey", "sessionid", "sessionkey", "clientsecret", "bearer", "xsrf", "csrf",
        "connectionstring", "masterkey", "privkey", "passkey", "samlresponse", "samlrequest",
        "parola", "sifre", "passwort", "kennwort", "contrasena", "motdepasse",
    ]

    /// Whole words (after splitting camelCase / separators) that mark a name as secret.
    static let secretWords: Set<String> = ["pwd", "pass", "psk", "auth", "sig", "signature", "jwt", "otp", "totp", "pin", "session", "sid", "key"]

    private static let secretFragmentBytes = secretFragments.map { Array($0.utf8) }
    private static let secretWordBytes = secretWords.map { Array($0.utf8) }

    /// Words that make "key" harmless ("PayloadKey" is not, "PrivateKey" already matched above).
    static let harmlessKeyNames: Set<String> = ["key", "keys", "publickey", "keyid", "keyname", "keytype", "keysize", "keyalgorithm", "keyusage", "keyalg", "primarykey", "foreignkey", "hotkey", "sortkey", "partitionkey", "keypath"]

    /// Configuration-profile keys that hold a secret although the name is harmless elsewhere (SCEP `Challenge`).
    public static let profileSecretKeys: Set<String> = ["challenge", "sharedkey", "escrowkey", "pairingkey"]

    /// Lower case without diacritics ("ŞİFRE" -> "sifre"), independent of the user's locale.
    public static func fold(_ s: String) -> String {
        if s.utf8.allSatisfy({ $0 < 0x80 }) { return s.lowercased() }
        return s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            // l10n-scan: off (Turkish secret words (detection data))
            .replacingOccurrences(of: "ı", with: "i")
            // l10n-scan: on
    }

    /// Folded name with letters and digits only ("X-Api-Key" -> "xapikey").
    public static func normalise(_ name: String) -> String {
        if let ascii = asciiAlphanumerics(name) { return String(decoding: ascii, as: UTF8.self) }
        return unicodeNormalise(name)
    }

    /// Lower-case letters and digits of an ASCII name; nil when the name has other characters.
    private static func asciiAlphanumerics(_ name: String) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(name.utf8.count)
        for b in name.utf8 {
            switch b {
            case 48...57, 97...122: out.append(b)
            case 65...90: out.append(b | 0x20)
            case 0x80...: return nil
            default: break
            }
        }
        return out
    }

    private static func unicodeNormalise(_ name: String) -> String {
        String(String.UnicodeScalarView(fold(name).unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }))
    }

    /// True if a field/key/header name suggests a secret value.
    public static func isSecretName(_ name: String) -> Bool {
        // Called for every word of a VPN config and every header: bytes, not Characters.
        let bytes = asciiAlphanumerics(name) ?? Array(unicodeNormalise(name).utf8)
        if bytes.count < 3 { return false }
        let hit = bytes.withUnsafeBytes { hay in
            secretFragmentBytes.contains { $0.count <= hay.count && memmem(hay.baseAddress!, hay.count, $0, $0.count) != nil }
        }
        // Without a fragment only a short word can still match; skip the splitting when there is none.
        if !hit && !secretWordBytes.contains(where: { w in bytes.withUnsafeBytes { memmem($0.baseAddress!, $0.count, w, w.count) != nil } }) { return false }
        let normalised = String(decoding: bytes, as: UTF8.self)
        if harmlessKeyNames.contains(normalised) || normalised.hasPrefix("public") { return false }
        if hit { return true }
        let ws = words(name)
        for w in ws where secretWords.contains(w) {
            // "key" alone only counts with a qualifying neighbour (api key, access key, secret key ...).
            if w == "key" {
                if ws.count == 1 { continue }
                let qualifiers: Set<String> = ["api", "access", "secret", "private", "shared", "pre", "signing", "encryption", "master", "client", "license", "account", "storage", "subscription"]
                if ws.contains(where: { qualifiers.contains($0) }) { return true }
                continue
            }
            return true
        }
        return false
    }

    /// A configuration-profile (and property-list) key whose value is masked.
    public static func isProfileSecretKey(_ key: String) -> Bool {
        isSecretName(key) || profileSecretKeys.contains(normalise(key))
    }

    /// Splits "PreSharedKey", "api_key", "x-api-key" into folded lower-case words.
    public static func words(_ name: String) -> [String] {
        var out: [String] = []
        var current = ""
        var prevLower = false
        for ch in name {
            if ch == "\u{7F}" { continue }                                    // `TurkishNames.mark`
            if ch.isLetter || ch.isNumber {
                if ch.isUppercase && prevLower && !current.isEmpty { out.append(fold(current)); current = "" }
                current.append(ch)
                prevLower = ch.isLowercase || ch.isNumber
            } else {
                if !current.isEmpty { out.append(fold(current)); current = "" }
                prevLower = false
            }
        }
        if !current.isEmpty { out.append(fold(current)) }
        return out
    }

    // MARK: Variables (NAME=value in shell startup files, plain text, logs, conf files)

    /// Word parts that make a variable sensitive on their own (`API_KEY`, `GITHUB_TOKEN`, `DB_PASS`,
    /// `SESSION_SECRET`, `X_AUTH`, `PRIVATE_PEM`, `GH_PAT`).
    static let variableWords: Set<String> = [
        "key", "keys", "token", "tokens", "secret", "secrets", "password", "passwords", "passwd", "pass", "pwd",
        "auth", "authorization", "credential", "credentials", "creds", "cred", "private", "api", "session", "cookie", "cookies",
        "passphrase", "pat", "apikey", "apitoken", "authtoken", "accesskey", "secretkey", "privatekey", "passkey",
        "passcode", "salt", "hmac",
        "parola", "parolasi", "parolalar", "parolalari", "parolam", "parolaniz", "parolamiz",
        "sifre", "sifresi", "sifreler", "sifreleri", "sifrem", "sifreniz", "sifremiz",
    ]

    /// Endings that make a single word part sensitive (`PGPASSWORD`, `GHTOKEN`, `MYSECRET`, `OPENAIAPIKEY`,
    /// git's `smtppass`). Prefixes do not count: `TOKENIZERS_PARALLELISM` and `KEYTIMEOUT` are settings.
    static let variableEndings = [
        "password", "passwd", "passphrase", "secret", "secrets", "token", "apikey", "accesskey", "secretkey", "privatekey",
        "credential", "credentials", "cookie", "pass", "passcode", "hmac", "parola", "parolasi", "sifre", "sifresi",
    ]

    /// Words with such an ending that are no password (`SSH_ASKPASS` names a program; Turkish `deşifre`: deciphered).
    static let passWords: Set<String> = ["askpass", "bypass", "compass", "encompass", "overpass", "underpass", "surpass", "trespass", "sudoaskpass", "desifre"]

    /// A last word part that says the value is a location or a setting, not the secret itself
    /// (`SSH_AUTH_SOCK`, `PASSWORD_STORE_DIR`, `PRIVATE_KEY_PATH`, `TOKEN_TYPE`, `SESSION_TIMEOUT`,
    /// Docker's `credsStore`, `PRIVATE_REGISTRY`, `SESSION_MANAGER`, `PASSWORD_PROMPT`).
    static let harmlessLastWords: Set<String> = [
        "path", "paths", "dir", "dirs", "directory", "file", "files", "script", "sock", "socket", "home", "url", "uri", "host",
        "hostname", "port", "timeout", "ttl", "expiry", "expires", "length", "size", "type", "mode", "method", "enabled",
        "disabled", "version", "region", "user", "username", "name", "id",
        "store", "helper", "helpers", "registry", "manager", "server", "domain", "endpoint", "provider", "ref", "env",
        "field", "prefix", "format", "algorithm", "count", "limit", "policy", "scope", "scopes", "issuer", "audience",
        "prompt", "label", "title", "message", "hint", "placeholder", "description", "pattern", "regex",
        // Turkish: length, policy, lifetime, file, path, kind, count, name, label, title, message, hint,
        // resetting, changing, renewing, rules, description, field.
        "uzunlugu", "politikasi", "suresi", "dosyasi", "yolu", "turu", "sayisi", "adi", "etiketi", "basligi", "mesaji", "ipucu",
        "sifirlama", "degistirme", "yenileme", "kurallari", "aciklamasi", "alani",
        // Texts of an app: wrong, invalid, required, forgot, enter, change, reset, show, hide, does not match, create.
        "hatali", "yanlis", "gecersiz", "gerekli", "zorunlu", "unuttum", "unuttunuz", "giriniz", "girin", "degistir", "sifirla", "goster",
        "gizle", "eslesmiyor", "olustur",
    ]

    /// Last words that are harmless after other words but name a credential after `secret`
    /// (Vault AppRole's `SECRET_ID`).
    static let secretQualifiedWords: Set<String> = ["id"]

    /// Names that only look sensitive: the shell's working directories.
    static let harmlessVariables: Set<String> = ["pwd", "oldpwd"]

    /// True when the value of variable `name` must be masked. Case-insensitive and word-part
    /// aware: `OPENAI_API_KEY`, `GITHUB_TOKEN`, `db_password`, `apiKey`, `PGPASSWORD`, `--password`
    /// are; `PATH`, `HOME`, `PWD`, `OLDPWD`, `KEYTIMEOUT`, `TOKENIZERS_PARALLELISM`, `SSH_AUTH_SOCK`,
    /// `PASSWORD_STORE_DIR` are not.
    public static func isSensitiveVariable<S: StringProtocol>(_ name: S) -> Bool {
        if let base = unnumbered(name) { return isSensitiveVariable(base) }
        let parts = variableParts(name)
        guard let last = parts.last else { return false }
        if parts.count == 1, harmlessVariables.contains(last) { return false }
        // `MAX_TOKENS`, `prompt_tokens`: a count.
        if parts.count > 1, last == "tokens" { return false }
        if parts.count > 1, harmlessLastWords.contains(last) {
            // `VAULT_SECRET_ID`, `SECRET_ID`: the AppRole secret itself.
            guard secretQualifiedWords.contains(last), ["secret", "secrets"].contains(parts[parts.count - 2]) else { return false }
        }
        // `PublicKey`, `PUBLIC_KEY`, `NEXT_PUBLIC_API_URL`: published on purpose.
        if parts.contains("public"), !parts.contains(where: publicExceptions.contains) { return false }
        return parts.contains { part in
            variableWords.contains(part)
                || variableEndings.contains { part.count > $0.count && part.hasSuffix($0) && !passWords.contains(part) }
        }
    }

    /// Words that alone are no evidence in a key of structured data or a name in code (a
    /// toleration's `key:`, `"api": {…}`, `private: true`, `sessionAffinity`, `apiGroups`); "pat"
    /// and "tokens" (a count: `max_tokens`) only as the whole name.
    static let weakKeyWords: Set<String> = ["key", "keys", "api", "private", "session"]
    static let weakAloneWords: Set<String> = ["pat", "tokens"]

    /// Words before a last "key" that make it a structural key, not a secret (`sortKey`,
    /// `primary_key`, `cacheKey`, `routingKey`, an S3 object key).
    static let structuralKeyQualifiers: Set<String> = [
        "sort", "primary", "foreign", "partition", "cache", "routing", "hot", "i18n", "translation", "lookup", "idempotency",
        "dedup", "dedupe", "group", "label", "map", "row", "index", "unique", "composite", "shard", "range", "order", "object",
        "s3", "file", "path", "public", "item", "entry", "column", "field", "table", "message", "event", "dict", "hash", "react",
        "list", "localization", "string", "metadata", "query", "search", "state", "component", "shortcut",
    ]

    /// A key of structured data (YAML, JSON, TOML, INI) or a name in source code whose value is
    /// masked: a sensitive variable (`password`, `pwd`, `pass`, `cookie`, `credentials`,
    /// `Authorization`, `DB_PASS`, `client_secret`, `auth`) or a "key" after a word that is no
    /// structure (`api_key`, `privateKey`, `OPENAI_KEY`, `x-api-key`; not `sortKey`, `cacheKey`,
    /// `key`, `apiGroups`, `sessionAffinity`).
    public static func isSensitiveKey<S: StringProtocol>(_ name: S) -> Bool {
        if let base = unnumbered(name) { return isSensitiveKey(base) }
        let parts = variableParts(name)
        if parts == ["pwd"] { return true }                                  // a key, not the shell's working directory
        guard isSensitiveVariable(name) else { return false }
        if parts.count == 1, weakAloneWords.contains(parts[0]) { return false }
        let strong = parts.contains { part in
            (variableWords.contains(part) && !weakKeyWords.contains(part))
                || variableEndings.contains { part.count > $0.count && part.hasSuffix($0) && !passWords.contains(part) }
        }
        if strong { return true }
        guard parts.count > 1, let last = parts.last, last == "key" || last == "keys" else { return false }
        return !structuralKeyQualifiers.contains(parts[parts.count - 2])
    }

    /// Names that are a secret even as a one-word label in prose (`Password: …`, `Token: …`);
    /// `Key: press Enter`, `API: see the docs`, `Pass: 3 of 5`, `Session: Morning` are prose.
    static let strongWords: Set<String> = [
        "password", "passwords", "passwd", "passphrase", "passcode", "secret", "secrets", "token", "tokens", "apikey", "apitoken",
        "credential", "credentials", "parola", "parolasi", "sifre", "sifresi",
    ]

    static let strongEndings = ["password", "passwd", "passphrase", "secret", "token", "apikey", "parola", "sifre"]

    /// True for a name that holds a strong word (`Password`, `API token`, `db-password`).
    public static func isStrongSecretName<S: StringProtocol>(_ name: S) -> Bool {
        variableParts(name).contains(where: isStrongPart)
    }

    private static func isStrongPart(_ part: String) -> Bool {
        strongWords.contains(part) || strongEndings.contains { part.hasSuffix($0) } && !passWords.contains(part)
    }

    /// `api_key` of `api_key_2`, `apiKey2`, `ACCESS_KEY1`: a name of several words without its number of one
    /// or two digits. One word keeps it (`key1`, `pass2`, `auth0`).
    private static func unnumbered<S: StringProtocol>(_ name: S) -> String? {
        let digits = name.reversed().prefix { $0 >= "0" && $0 <= "9" }.count
        guard digits == 1 || digits == 2 else { return nil }
        let base = String(name.dropLast(digits)).trimmingCharacters(in: CharacterSet(charactersIn: "_-. "))
        return !base.isEmpty && variableParts(base).count > 1 ? base : nil
    }

    /// `password2`, `dbsecret1`: the strong word without its number. Others keep it (`key1`, `s3`, `sha256`).
    private static func withoutNumber(_ part: String) -> String {
        let word = String(part.reversed().drop { $0.isNumber }.reversed())
        return isStrongPart(word) || word == "pwd" ? word : part
    }

    static let publicExceptions: Set<String> = ["secret", "secrets", "password", "passwd", "private", "token", "tokens", "parola", "sifre"]

    /// `isSensitiveVariable` on the bytes of a name, with a fast reject: most names in a log or a
    /// config file contain none of the trigger syllables, and those cost no allocation.
    public static func isSensitiveVariable(bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        guard bytes.count >= 3, bytes.count <= 128, mayBeSensitive(bytes) else { return false }
        return isSensitiveVariable(String(decoding: bytes, as: UTF8.self))
    }

    /// Lower-case three-letter syllables: every sensitive word and ending holds one of them
    /// (`CredentialMasking` looks only at lines that contain one).
    static let triggerSyllables = ["key", "tok", "sec", "pas", "pwd", "aut", "cre", "pri", "api", "ses", "coo", "pat", "sal", "hma", "aro", "fre"]
    private static let triggers: [(UInt8, UInt8, UInt8)] = triggerSyllables.map { let a = Array($0.utf8); return (a[0], a[1], a[2]) }

    public static func mayBeSensitive(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        guard bytes.count >= 3 else { return false }
        var i = 0
        while i + 2 < bytes.count {
            let a = bytes[i] | 0x20, b = bytes[i + 1] | 0x20, c = bytes[i + 2] | 0x20
            for t in triggers where t.0 == a && t.1 == b && t.2 == c { return true }
            i += 1
        }
        return false
    }

    /// Lower-case word parts of a name: split at `_ - . :` and at lower-to-upper case changes. Turkish
    /// letters count as the plain ones, every other letter outside ASCII separates.
    static func variableParts<S: StringProtocol>(_ name: S) -> [String] {
        var parts: [String] = []
        var current: [UInt8] = []
        var previousLower = false
        var lead: UInt8 = 0
        func flush() {
            guard let last = current.last else { return }
            let part = String(decoding: current, as: UTF8.self)
            parts.append(last < 58 ? withoutNumber(part) : part)
            current = []
        }
        for byte in name.utf8 {
            if byte >= 0xC3, byte <= 0xC5 { lead = byte; continue }
            let b = lead == 0 ? byte : TurkishNames.plain(lead, byte) ?? byte
            lead = 0
            switch b {
            case TurkishNames.mark: break
            case 65...90:
                if previousLower { flush() }
                current.append(b | 0x20)
                previousLower = false
            case 97...122, 48...57:
                current.append(b)
                previousLower = true
            default:
                flush()
                previousLower = false
            }
        }
        flush()
        return parts
    }
}

/// Values that are credentials by their shape, whatever their name (DataKit's rule; moved here so
/// text masks use the same).
public enum SecretValues {
    static let tokenPrefixes = [
        "AKIA", "ASIA", "ghp_", "gho_", "ghu_", "ghs_", "github_pat_", "glpat-", "xoxb-", "xoxp-", "xoxa-", "xoxs-", "sk-", "sk_live_",
        "rk_live_", "AIza", "ya29.", "npm_", "pypi-", "hf_",
    ]

    /// True if a value itself looks like a credential (PEM key, AWS key id, JWT, API token,
    /// long high-entropy string). Hex digests, UUIDs, paths and resource names are not flagged.
    public static func looksSecretValue(_ value: String) -> Bool {
        if value.utf8.count < 16 { return false }
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.utf8.count < 16 { return false }
        if v.contains("PRIVATE KEY-----") || v.contains("PuTTY-User-Key-File") { return true }
        let hasSpace = v.utf8.contains(0x20)
        for p in tokenPrefixes where v.hasPrefix(p) && !hasSpace { return true }
        if v.hasPrefix("eyJ"), !hasSpace, v.split(separator: ".").count == 3 { return true }
        let lower = v.prefix(8).lowercased()
        if lower.hasPrefix("bearer ") || lower.hasPrefix("basic ") { return true }
        if hasSpace { return false }
        // Generic token: no spaces, token alphabet, letters + digits, entropy above pure hex.
        // No upper length limit: SAML messages and long session blobs run to many kilobytes.
        let bytes = withoutUUIDs(Array(v.utf8))
        guard bytes.count >= 32, let shape = TokenShape(bytes[...]) else { return false }
        if shape.colons > 0 {
            // "id:token" pairs (Telegram bot tokens, push registrations), not URLs, ARNs or image names.
            if v.contains("://") || v.hasPrefix("arn:") || v.hasPrefix("urn:") { return false }
            return bytes.split(separator: UInt8(ascii: ":")).contains { part in
                guard let s = TokenShape(part), s.dots == 0, s.slashes == 0 || s.base64Signs > 0 else { return false }
                return s.isToken
            }
        }
        if shape.base64Signs == 0 && (shape.slashes > 2 || shape.dots > 1 && shape.uppercase == 0) {
            // A path or a host name: judge its segments, not the whole
            // ("projects/p-1/locations/europe-west1", "db.c9akciq3.eu-west-1.rds.amazonaws.com").
            return bytes.split { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: ".") }.contains { TokenShape($0)?.isToken == true }
        }
        return shape.isToken
    }

    /// `bytes` without 8-4-4-4-12 UUIDs, which are identifiers ("com.apple.wifi.managed.<UUID>").
    private static func withoutUUIDs(_ bytes: [UInt8]) -> [UInt8] {
        guard bytes.count >= 36, bytes.lazy.filter({ $0 == UInt8(ascii: "-") }).count >= 4 else { return bytes }
        func isUUID(at start: Int) -> Bool {
            guard start + 36 <= bytes.count else { return false }
            for (k, b) in bytes[start..<start + 36].enumerated() {
                if k == 8 || k == 13 || k == 18 || k == 23 {
                    if b != UInt8(ascii: "-") { return false }
                } else if !((48...57).contains(b) || (65...70).contains(b) || (97...102).contains(b)) { return false }
            }
            return true
        }
        var out: [UInt8] = []
        var i = 0
        while i < bytes.count {
            if isUUID(at: i) { i += 36 } else { out.append(bytes[i]); i += 1 }
        }
        return out
    }

    /// Character statistics of a possible token; nil when a byte is outside the token alphabet.
    private struct TokenShape {
        var letters = 0, uppercase = 0, digits = 0, colons = 0, slashes = 0, dots = 0, base64Signs = 0
        let entropy: Double
        let length: Int

        var isToken: Bool { length >= 32 && letters > 0 && digits > 0 && entropy > 4.2 }

        init?(_ bytes: ArraySlice<UInt8>) {
            for b in bytes {
                switch b {
                case UInt8(ascii: "a")...UInt8(ascii: "z"): letters += 1
                case UInt8(ascii: "A")...UInt8(ascii: "Z"): letters += 1; uppercase += 1
                case UInt8(ascii: "0")...UInt8(ascii: "9"): digits += 1
                case UInt8(ascii: ":"): colons += 1
                case UInt8(ascii: "/"): slashes += 1
                case UInt8(ascii: "."): dots += 1
                case UInt8(ascii: "+"), UInt8(ascii: "="): base64Signs += 1
                case UInt8(ascii: "_"), UInt8(ascii: "-"): break
                default: return nil
                }
            }
            length = bytes.count
            var counts = [Int](repeating: 0, count: 128)
            for b in bytes { counts[Int(b)] += 1 }
            var h = 0.0
            for c in counts where c > 0 {
                let p = Double(c) / Double(max(1, bytes.count))
                h -= p * log2(p)
            }
            entropy = h
        }
    }
}
