import Core
import Foundation

/// Secret-content sniffer. Plain, Code and PlainThumb call `check` first; on a
/// match they show only the "secret key file, content not shown" card and draw no thumbnail.
/// This cannot be switched off.
///
/// Rules (all on raw bytes, no decoding, nothing is executed or stored):
/// - **name**: `id_rsa`/`id_ed25519`/... (and variants like `id_rsa_work`, never `*.pub`),
///   anything named like a kubeconfig, `.htpasswd`, `.netrc`, `.pgpass`, `credentials`,
///   `.git-credentials`, `.pypirc`, `.dockercfg`, key-store extensions (`.p12`, `.pfx`, `.p8`,
///   `.ppk`, `.jks`, ...), key dumps (`*.keys`, not `.env.keys`).
/// - **location** (when a path is known): files inside `.ssh/` (except public keys,
///   `known_hosts`, `config`, `authorized_keys`), anything inside `.gnupg/`, `.kube/config`,
///   `.docker/config.json`.
/// - **content**: a PEM/OpenSSH/PGP/SSH2 private key block *with a body* (a header alone, as in
///   source code that looks for it, does not count; a body on the same line or split into quoted
///   strings does), a PuTTY key file header at a line start, kubeconfig credentials
///   (`client-key-data`, or `token`/`password` in a `kind: Config` document that has `users`),
///   AWS credentials (`[profile]` + `aws_secret_access_key = <value>`, or a value with the exact
///   shape of an AWS secret key), npm auth tokens in npmrc syntax, and a binary `.key` file (DER
///   private key). Documentation placeholders (`YOUR_TOKEN`, `<token>`, `${VAR}`) do not count:
///   the card hides the whole file and cannot be switched off, so the rules must not match
///   ordinary source code, manifests or READMEs.
/// UTF-16/32 text is scanned too (NUL bytes are dropped for a second pass).
public enum SecretSniff {
    public enum Verdict: Equatable, Sendable {
        case clean
        /// `reason` is a short, fixed code ("name", "pem-private-key", ...). It never contains
        /// the file name or any content, so it may be logged.
        case secret(reason: String)
        public var isSecret: Bool { if case .secret = self { return true } else { return false } }
    }

    /// Bytes a thumbnail-sized caller should pass as `prefix` at least.
    public static let sniffBytes = 16 * 1024
    /// Bytes `check(url:)` reads and scans: everything a preview may show (2 MB, Limits).
    public static let scanBytes = 2 * 1024 * 1024

    // MARK: - Public API

    /// Name, location and content check. Reads at most `scanBytes` from the file.
    public static func check(url: URL) -> Verdict {
        let nameVerdict = checkName(url.lastPathComponent, path: url.path)
        if nameVerdict.isSecret { return nameVerdict }
        // stat first: opening a FIFO or a device would block (symlinks are followed).
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .clean }
        let handle = try? FileHandle(forReadingFrom: url)
        defer { try? handle?.close() }
        let data = (try? handle?.read(upToCount: scanBytes)) ?? nil
        return checkContent(data ?? Data(), fileName: url.lastPathComponent)
    }

    /// Name, location and content check on bytes the caller already read. Scan everything
    /// that will be shown.
    public static func check(url: URL, prefix: Data) -> Verdict {
        let nameVerdict = checkName(url.lastPathComponent, path: url.path)
        if nameVerdict.isSecret { return nameVerdict }
        return checkContent(prefix, fileName: url.lastPathComponent)
    }

    /// Name and content check (no location rules). Scans all of `prefix`.
    public static func check(fileName: String, prefix: Data) -> Verdict {
        let nameVerdict = checkName(fileName, path: nil)
        if nameVerdict.isSecret { return nameVerdict }
        return checkContent(prefix, fileName: fileName)
    }

    /// Window of the long-content scan; neighbouring windows overlap so a key cut by a window
    /// boundary is still whole in one of them.
    static let windowBytes = 1 << 20
    static let windowOverlap = 8 * 1024

    /// Name rules plus the content rules over ALL of `shown`, however long. Call it on exactly
    /// what a viewer displays (the decoded text, the tail of a log, an archive entry, decoded
    /// MIME parts), not on the file head: `check(url:)` sees only the first `scanBytes`.
    /// The first `scanBytes` are scanned as one piece (document rules such as kubeconfig need
    /// the whole head), the rest in overlapping windows (the binary key-store rule only applies
    /// at the real start of the data).
    public static func checkShown(_ shown: Data, fileName: String, path: String? = nil) -> Verdict {
        let nameVerdict = checkName(fileName, path: path)
        if nameVerdict.isSecret { return nameVerdict }
        // XML/HTML text (draw.io values, feeds, SVG) writes line breaks as `&#10;`: a viewer
        // shows them as real breaks, so scan that form too.
        if let decoded = withLineBreakEntitiesDecoded(shown) {
            let verdict = checkShownContent(decoded, fileName: fileName)
            if verdict.isSecret { return verdict }
        }
        return checkShownContent(shown, fileName: fileName)
    }

    static func checkShownContent(_ shown: Data, fileName: String) -> Verdict {
        let first = checkContent(shown.prefix(scanBytes), fileName: fileName)
        if first.isSecret || shown.count <= scanBytes { return first }
        var start = scanBytes - windowOverlap
        while start < shown.count {
            let lower = shown.startIndex + start
            let upper = shown.startIndex + min(shown.count, start + windowBytes)
            let part = Data(shown[lower..<upper])
            if let reason = scan(part, fileName: fileName) { return .secret(reason: reason) }
            if let stripped = withoutNULs(part), let reason = scan(stripped, fileName: fileName) { return .secret(reason: reason) }
            if upper == shown.endIndex { break }
            start += windowBytes - windowOverlap
        }
        return .clean
    }

    /// `data` with `&#10;`, `&#13;`, `&#xA;`, `&#xD;` (any case, optional leading zeros) turned
    /// into line breaks; nil when it has none.
    static func withLineBreakEntitiesDecoded(_ data: Data) -> Data? {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let base = raw.baseAddress, raw.count > 3 else { return nil }
            let b = raw.bindMemory(to: UInt8.self)
            var out = Data()
            var copied = 0, from = 0, changed = false
            // Jump from "&#" to "&#" with memmem; copy the bytes in between in one piece.
            while from < b.count, let hit = memmem(base + from, b.count - from, "&#", 2) {
                let i = UnsafeRawPointer(hit) - base
                var j = i + 2
                let hex = j < b.count && (b[j] == 120 || b[j] == 88)
                if hex { j += 1 }
                var value = 0, digits = 0
                while j < b.count, digits < 8 {
                    let c = b[j]
                    if c >= 48 && c <= 57 { value = value * (hex ? 16 : 10) + Int(c - 48) }
                    else if hex, (c | 0x20) >= 97, (c | 0x20) <= 102 { value = value * 16 + Int((c | 0x20) - 87) }
                    else { break }
                    j += 1; digits += 1
                }
                if digits > 0, j < b.count, b[j] == 59, value == 10 || value == 13 {
                    if !changed { out.reserveCapacity(b.count); changed = true }
                    out.append(b.baseAddress! + copied, count: i - copied)
                    out.append(10)
                    copied = j + 1
                    from = j + 1
                } else {
                    from = i + 2
                }
            }
            guard changed else { return nil }
            out.append(b.baseAddress! + copied, count: b.count - copied)
            return out
        }
    }

    /// `checkShown` on text (UTF-8 of what is displayed).
    public static func checkShown(text: String, fileName: String, path: String? = nil) -> Verdict {
        checkShown(Data(text.utf8), fileName: fileName, path: path)
    }

    /// Name and location rules only (no I/O).
    public static func checkName(_ fileName: String, path: String? = nil) -> Verdict {
        let lower = fileName.lowercased()
        if secretNames.contains(lower) { return .secret(reason: "name") }
        if isSSHPrivateKeyName(lower) { return .secret(reason: "name") }
        let ext = (lower as NSString).pathExtension
        // "prod.kubeconfig", "kubeconfig-staging.yaml"; not source files like kubeconfig_test.go.
        if lower.contains("kubeconfig"), ext.isEmpty || kubeconfigExtensions.contains(ext) { return .secret(reason: "name") }
        if !ext.isEmpty, secretExtensions.contains(ext) { return .secret(reason: "name") }
        // Key dumps (`prod.keys`, `title.keys`; Apple's thumbnail agent refuses `.keys` too).
        // `.env.keys` (dotenvx) is an env file: its values are masked instead.
        if ext == "keys", EnvMasking.dialect(forFileName: fileName) == nil { return .secret(reason: "name") }
        if let path { return checkLocation(path: path, lowerName: lower) }
        return .clean
    }

    /// Content rules on raw bytes. `fileName` only refines the binary `.key` rule.
    public static func checkContent(_ data: Data, fileName: String = "") -> Verdict {
        if data.isEmpty { return .clean }
        if isBinaryKeyStore(data) { return .secret(reason: "binary-key") }
        if let reason = scan(data, fileName: fileName) { return .secret(reason: reason) }
        if let stripped = withoutNULs(data) {
            // UTF-16/UTF-32 text: drop the NUL bytes and scan again (ASCII markers survive).
            if let reason = scan(stripped, fileName: fileName) { return .secret(reason: reason) }
            // A binary .key is a DER private key (Keynote files never reach us: they are packages).
            let ext = (fileName.lowercased() as NSString).pathExtension
            if ext == "key" { return .secret(reason: "binary-key") }
        }
        return .clean
    }

    // MARK: - Card text (English keys, translated through SecretStrings)

    /// Title of the card shown instead of the content.
    public static var cardTitle: String { SecretStrings.t("Secret key file") }
    public static var cardSubtitle: String { SecretStrings.t("Content is not shown.") }

    /// Human readable reason for the card ("Private key block").
    public static func describe(reason: String) -> String {
        switch reason {
        case "name": return SecretStrings.t("File name")
        case "location": return SecretStrings.t("Location")
        case "pem-private-key": return SecretStrings.t("Private key block")
        case "putty": return SecretStrings.t("PuTTY key file")
        case "kubeconfig": return SecretStrings.t("kubeconfig credentials")
        case "aws-credentials": return SecretStrings.t("AWS credentials")
        case "npm-token": return SecretStrings.t("npm auth token")
        case "binary-key": return SecretStrings.t("Binary key file")
        case "credentials": return SecretStrings.t("Credentials in the content")
        default: return reason
        }
    }

    // MARK: - Name and location rules

    static let secretNames: Set<String> = [
        "kubeconfig", ".htpasswd", "htpasswd", ".netrc", "_netrc", ".pgpass", "credentials",
        ".git-credentials", "secring.gpg", "secring.skr",
        ".pypirc", ".dockercfg", ".s3cfg", ".vault-token", ".authinfo",
    ]

    /// Extensions that are always key stores / private keys.
    static let secretExtensions: Set<String> = [
        "p12", "pfx", "p8", "ppk", "jks", "keystore", "bks", "keychain", "keychain-db", "kdbx",
    ]

    static let kubeconfigExtensions: Set<String> = ["kubeconfig", "yaml", "yml", "json", "conf", "config", "bak", "old", "txt"]

    static let sshKeyStems = ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "id_xmss"]
    /// Extensions people add to key copies; other extensions (id_rsa.go) are not key files by name.
    static let keyCopyExtensions: Set<String> = ["old", "bak", "backup", "orig", "copy", "save", "key", "pem", "txt", "priv", "private"]

    /// `id_rsa`, `id_ed25519_sk`, `id_rsa_work`, `id_rsa.old`; never `*.pub` / `*-cert.pub`.
    static func isSSHPrivateKeyName(_ lower: String) -> Bool {
        if lower == "identity" { return true }
        if lower.hasSuffix(".pub") { return false }
        guard sshKeyStems.contains(where: { lower.hasPrefix($0) }) else { return false }
        let ext = (lower as NSString).pathExtension
        return ext.isEmpty || keyCopyExtensions.contains(ext)
    }

    static let sshPublicNames: Set<String> = [
        "known_hosts", "known_hosts.old", "config", "authorized_keys", "authorized_keys2", "environment", "rc",
    ]

    static func checkLocation(path: String, lowerName: String) -> Verdict {
        let components = path.split(separator: "/").map { $0.lowercased() }
        guard components.count >= 2 else { return .clean }
        let parent = components[components.count - 2]
        if components.dropLast().contains(".gnupg") { return .secret(reason: "location") }
        if parent == ".ssh" {
            if lowerName.hasSuffix(".pub") || sshPublicNames.contains(lowerName) { return .clean }
            return .secret(reason: "location")
        }
        if parent == ".kube" && lowerName == "config" { return .secret(reason: "location") }
        if parent == ".docker" && lowerName == "config.json" { return .secret(reason: "location") }
        return .clean
    }

    // MARK: - Content scanning

    /// Binary key stores by structure, whatever the name: a DER private key (PKCS#1 RSA/DSA,
    /// PKCS#8, SEC1 EC: SEQUENCE, INTEGER version 0/1, then INTEGER/SEQUENCE/OCTET STRING;
    /// certificates and PKCS#12 never match), a macOS keychain (`kych`), a Java KeyStore
    /// (`FEEDFEED`) or JCEKS (`CECECECE`).
    static func isBinaryKeyStore(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(16))
        guard b.count >= 8 else { return false }
        if b[0] == 0x6B, b[1] == 0x79, b[2] == 0x63, b[3] == 0x68 { return true } // "kych"
        if b[0...3] == [0xFE, 0xED, 0xFE, 0xED] || b[0...3] == [0xCE, 0xCE, 0xCE, 0xCE] { return true }
        guard b[0] == 0x30 else { return false }
        var i = 1
        switch b[1] {
        case 0x81: i = 3
        case 0x82: i = 4
        case 0x83: i = 5
        case let n where n < 0x80: i = 2
        default: return false
        }
        guard i + 3 < b.count, b[i] == 0x02, b[i + 1] == 0x01, b[i + 2] == 0x00 || b[i + 2] == 0x01 else { return false }
        let next = b[i + 3]
        if b[i + 2] == 0x01 { return next == 0x04 } // SEC1 EC private key: version 1, OCTET STRING
        return next == 0x02 || next == 0x30           // PKCS#1 (INTEGER modulus) or PKCS#8 (AlgorithmIdentifier)
    }

    /// `data` without its NUL bytes, or nil when it has none (memchr, no per-byte Swift loop
    /// for the common case).
    static func withoutNULs(_ data: Data) -> Data? {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let base = raw.baseAddress, raw.count > 0, memchr(base, 0, raw.count) != nil else { return nil }
            var out = [UInt8](repeating: 0, count: raw.count)
            var n = 0
            var start = 0
            while start < raw.count {
                let rest = raw.count - start
                let hit = memchr(base + start, 0, rest)
                let end = hit.map { UnsafeRawPointer($0) - base } ?? raw.count
                if end > start {
                    out.withUnsafeMutableBytes { dst in
                        _ = memcpy(dst.baseAddress! + n, base + start, end - start)
                    }
                    n += end - start
                }
                start = end + 1
            }
            return Data(out.prefix(n))
        }
    }

    /// Returns a reason code or nil.
    static func scan(_ data: Data, fileName: String = "") -> String? {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> String? in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress, bytes.count > 0 else { return nil }
            let n = bytes.count
            if hasPEMPrivateKey(base, n) { return "pem-private-key" }
            if hasPuTTYHeader(base, n) { return "putty" }
            if hasKubeconfigSecret(base, n) { return "kubeconfig" }
            // Env files show their values masked, so one AWS value must not hide the whole file.
            let isEnv = EnvMasking.dialect(forFileName: fileName) != nil
            if hasAWSCredentials(base, n, needsSection: isEnv) { return "aws-credentials" }
            if hasNPMToken(base, n, isNPMRC: [".npmrc", "npmrc"].contains(fileName.lowercased())) { return "npm-token" }
            return nil
        }
    }

    /// All offsets of `needle` in the buffer (memmem, bounded).
    static func offsets(of needle: String, in base: UnsafePointer<UInt8>, _ n: Int, limit: Int = 4096) -> [Int] {
        let pattern = Array(needle.utf8)
        var result: [Int] = []
        var start = 0
        while start < n && result.count < limit {
            let found: Int? = pattern.withUnsafeBufferPointer { p -> Int? in
                guard let hit = memmem(base + start, n - start, p.baseAddress, p.count) else { return nil }
                return UnsafeRawPointer(hit) - UnsafeRawPointer(base)
            }
            guard let at = found else { break }
            result.append(at)
            start = at + 1
        }
        return result
    }

    static func isBase64(_ c: UInt8) -> Bool {
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 43 || c == 47 || c == 61
    }

    static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }

    /// Skips spaces, real line breaks and escaped line breaks (`\n`, `\r\n`, `\\n` in JSON/YAML).
    static func skipBreaks(_ base: UnsafePointer<UInt8>, _ n: Int, from: Int) -> (index: Int, sawBreak: Bool) {
        var i = from
        var saw = false
        while i < n {
            let c = base[i]
            if c == 10 || c == 13 { saw = true; i += 1; continue }
            if isSpace(c) || c == 34 || c == 39 { i += 1; continue } // spaces, quotes around a value
            if c == 92 { // backslash escapes: \n \r \\n
                var j = i
                while j < n && base[j] == 92 { j += 1 }
                if j < n && (base[j] == 110 || base[j] == 114) { saw = true; i = j + 1; continue }
            }
            break
        }
        return (i, saw)
    }

    /// Start of the data, after a line break, or after a byte order mark at the start of the data
    /// (the UTF-16 mark keeps its two bytes when the NUL bytes are dropped).
    static func isLineStart(_ base: UnsafePointer<UInt8>, _ at: Int) -> Bool {
        if at == 0 || base[at - 1] == 10 || base[at - 1] == 13 { return true }
        if at == 3 { return base[0] == 0xEF && base[1] == 0xBB && base[2] == 0xBF }
        if at == 2 { return (base[0] == 0xFF && base[1] == 0xFE) || (base[0] == 0xFE && base[1] == 0xFF) }
        return false
    }

    /// True when only spaces stand between the start of the line and `at`.
    static func startsLine(_ base: UnsafePointer<UInt8>, _ at: Int) -> Bool {
        var i = at
        while i > 0 && isSpace(base[i - 1]) { i -= 1 }
        return isLineStart(base, i)
    }

    /// Length of the base64 run starting at `i`.
    static func base64Run(_ base: UnsafePointer<UInt8>, _ n: Int, from i: Int) -> Int {
        var j = i
        while j < n && isBase64(base[j]) { j += 1 }
        return j - i
    }

    /// True when `i` is the end of a line: end of data, a line break (real or escaped), a quote,
    /// or trailing spaces before one of those. Distinguishes a key body line from an identifier.
    static func endsLine(_ base: UnsafePointer<UInt8>, _ n: Int, at start: Int) -> Bool {
        var i = start
        while i < n && isSpace(base[i]) { i += 1 }
        if i >= n { return true }
        let c = base[i]
        if c == 10 || c == 13 || c == 34 || c == 39 { return true }
        if c == 92 && i + 1 < n && (base[i + 1] == 110 || base[i + 1] == 114 || base[i + 1] == 92) { return true }
        return false
    }

    /// `-----BEGIN ... PRIVATE KEY-----` (PEM, OpenSSH, PKCS#8, encrypted), `-----BEGIN PGP
    /// PRIVATE KEY BLOCK-----` or `---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----`, followed (after
    /// optional armor/PEM headers) by a base64 body of at least 16 characters.
    static func hasPEMPrivateKey(_ base: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        for at in offsets(of: "PRIVATE KEY", in: base, n) {
            // "BEGIN " shortly before on the same line.
            let lookBack = max(0, at - 48)
            var hasBegin = false
            if at - lookBack >= 6 {
                var k = at - 6
                while k >= lookBack {
                    if base[k] == 10 || base[k] == 13 { break }
                    if base[k] == 66 && memcmp(base + k, "BEGIN ", 6) == 0 { hasBegin = true; break }
                    k -= 1
                }
            }
            guard hasBegin else { continue }
            // Skip " BLOCK" and the dashes after the label.
            var i = at + 11
            if i + 6 <= n && memcmp(base + i, " BLOCK", 6) == 0 { i += 6 }
            while i < n && (base[i] == 45 || isSpace(base[i])) { i += 1 }
            if hasSeparatedKeyBody(base, n, from: i) { return true }
            // Body: skip line breaks, then optional header lines ("Proc-Type:", "Comment:").
            var lines = 0
            while i < n && lines < 8 {
                let (next, sawBreak) = skipBreaks(base, n, from: i)
                i = next
                guard sawBreak || lines > 0 else { break }
                let run = base64Run(base, n, from: i)
                if run >= 16 && endsLine(base, n, at: i + run) { return true }
                // A header line "Key: value" (or a continuation): skip to the next line break.
                var j = i
                var colon = false
                while j < n && base[j] != 10 && base[j] != 13 && !(base[j] == 92 && j + 1 < n && (base[j + 1] == 110 || base[j + 1] == 114)) {
                    if base[j] == 58 { colon = true }
                    j += 1
                    if j - i > 256 { break }
                }
                if !colon || j == i { break }
                i = j
                lines += 1
            }
        }
        return false
    }

    /// A key whose body is not on its own plain lines: everything on one line with spaces, or an
    /// array / concatenation of quoted lines in source code. Skips the punctuation in between and
    /// then wants a long, mixed base64 run, so identifiers and prose do not match.
    static func hasSeparatedKeyBody(_ base: UnsafePointer<UInt8>, _ n: Int, from start: Int) -> Bool {
        var i = start
        let limit = min(n, start + 256)
        while i < limit {
            let c = base[i]
            let next: UInt8 = i + 1 < n ? base[i + 1] : 10
            let nextIsBreak = [9, 10, 13, 32, 34, 39].contains(next) // a separator, not part of a base64 line
            switch c {
            case 9, 10, 13, 32, 34, 39, 40, 44, 91, 96: i += 1             // space, quotes ( , [
            case 92: i += 2                                                // \n, \", line continuation
            case 35, 37, 42, 59, 62: i += 1                                // comment and quote marks # % * ; >
            case 43 where nextIsBreak, 45 where nextIsBreak: i += 1        // "..." + "...", list items
            case 47 where next == 47: i += 2                               // "//" comment
            case 45 where next == 45: i += 2                               // "--" comment (SQL, Lua, Haskell)
            case 64, 66, 76, 98, 102, 114, 117:                            // @"..", b"..", L"..", r".."
                guard next == 34 || next == 39 else { return isKeyBody(base, n, at: i) }
                i += 1
            default: return isKeyBody(base, n, at: i)
            }
        }
        return false
    }

    /// At least 40 base64 characters with upper case, lower case and digits, up to the end of the
    /// line, a space or the dashes of the END marker.
    static func isKeyBody(_ base: UnsafePointer<UInt8>, _ n: Int, at i: Int) -> Bool {
        let run = base64Run(base, n, from: i)
        guard run >= 40 else { return false }
        let after = i + run
        guard endsLine(base, n, at: after) || isSpace(base[after]) || base[after] == 45 else { return false }
        return isMixed(base, i..<after)
    }

    /// Upper case, lower case and digits: random key material, not an identifier or a word.
    static func isMixed(_ base: UnsafePointer<UInt8>, _ range: Range<Int>) -> Bool {
        var upper = false, lower = false, digit = false
        for i in range {
            switch base[i] {
            case 48...57: digit = true
            case 65...90: upper = true
            case 97...122: lower = true
            default: break
            }
            if upper && lower && digit { return true }
        }
        return false
    }

    /// `PuTTY-User-Key-File-<n>:` at the start of a line.
    static func hasPuTTYHeader(_ base: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        let marker = "PuTTY-User-Key-File-"
        for at in offsets(of: marker, in: base, n) {
            let after = at + marker.utf8.count
            if isLineStart(base, at), after + 1 < n, base[after] >= 48, base[after] <= 57, base[after + 1] == 58 { return true }
        }
        return false
    }

    /// Value after `key` + optional quote + `:`/`=` (+ optional opening quote): up to a space, a
    /// quote, `,`, `;`, a backslash or the end of the line. nil when there is none.
    static func value(_ base: UnsafePointer<UInt8>, _ n: Int, after keyEnd: Int, separators: Set<UInt8>) -> Range<Int>? {
        var i = keyEnd
        if i < n && (base[i] == 34 || base[i] == 39) { i += 1 } // closing quote of a JSON key
        while i < n && isSpace(base[i]) { i += 1 }
        guard i < n, separators.contains(base[i]) else { return nil }
        i += 1
        while i < n && (isSpace(base[i]) || base[i] == 34 || base[i] == 39) { i += 1 }
        var j = i
        while j < n, !isSpace(base[j]), ![10, 13, 34, 39, 44, 59, 92].contains(base[j]) { j += 1 }
        return j > i ? i..<j : nil
    }

    /// `$VAR`, `${VAR}`, `<token>`, `{{ value }}`, `%TOKEN%`, and what `kubectl config view` prints
    /// instead of credentials.
    static func isReference(_ base: UnsafePointer<UInt8>, _ value: Range<Int>) -> Bool {
        let first = base[value.lowerBound], second: UInt8 = value.count > 1 ? base[value.lowerBound + 1] : 0
        switch first {
        case 60, 123: return true                                                                  // < {
        case 36: return second == 123 || second == 40 || second == 95 || (second >= 65 && second <= 90) // ${ $( $_ $V
        case 37: return value.count == 2 || base[value.upperBound - 1] == 37                       // %s %TOKEN%
        default: break
        }
        let text = String(decoding: UnsafeBufferPointer(start: base + value.lowerBound, count: min(value.count, 64)), as: UTF8.self)
        return ["REDACTED", "DATA+OMITTED"].contains(text)
    }

    /// Sample values of documentation: references and `YOUR_TOKEN`, `xxxxx`, `npm_...`, `...EXAMPLEKEY`.
    /// The words are long enough that random key material does not contain them by chance.
    static func isPlaceholder(_ base: UnsafePointer<UInt8>, _ value: Range<Int>) -> Bool {
        if isReference(base, value) { return true }
        let text = String(decoding: UnsafeBufferPointer(start: base + value.lowerBound, count: min(value.count, 256)), as: UTF8.self).lowercased()
        return ["example", "placeholder", "changeme", "change-me", "change_me", "replace", "redacted",
                "your_", "your-", "yourtoken", "yourkey", "yoursecret", "youraccess", "yourpassword", "yournpm",
                "xxxxx", "*****", "...", "\u{2026}"].contains(where: text.contains)
    }

    /// A key of a YAML or JSON document: at a line start, after indentation, a quote, `{` or `,`.
    static func isKeyStart(_ base: UnsafePointer<UInt8>, _ at: Int) -> Bool {
        isLineStart(base, at) || isSpace(base[at - 1]) || [34, 39, 123, 44].contains(base[at - 1])
    }

    /// True when `name:` (or `"name":`) is a key somewhere in the document.
    static func hasKey(_ name: String, in base: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        offsets(of: name, in: base, n).contains { at in
            guard isKeyStart(base, at) else { return false }
            var i = at + name.utf8.count
            if i < n && (base[i] == 34 || base[i] == 39) { i += 1 }
            while i < n && isSpace(base[i]) { i += 1 }
            return i < n && base[i] == 58
        }
    }

    /// `kind: Config`, `"kind": "Config"`, ... with exactly `Config` as the value (a ConfigMap or a
    /// Configuration is not a kubeconfig).
    static func isConfigDocument(_ base: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        offsets(of: "kind", in: base, n).contains { at in
            guard isKeyStart(base, at), let v = value(base, n, after: at + 4, separators: [58]), v.count >= 6 else { return false }
            guard memcmp(base + v.lowerBound, "Config", 6) == 0 else { return false }
            return v.count == 6 || [125, 93].contains(base[v.lowerBound + 6]) // "kind":"Config"} without quotes
        }
    }

    /// kubeconfig: `client-key-data: <base64>` anywhere; `token`/`password`/`id-token` values
    /// only in a document that declares `kind: Config` and has the `users` of a kubeconfig.
    static func hasKubeconfigSecret(_ base: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        for at in offsets(of: "client-key-data", in: base, n) {
            if let v = value(base, n, after: at + 15, separators: [58]), v.count >= 16, !isReference(base, v) { return true }
        }
        guard isConfigDocument(base, n), hasKey("users", in: base, n) else { return false }
        for key in ["token", "password", "id-token", "refresh-token", "client-secret"] {
            for at in offsets(of: key, in: base, n) where isKeyStart(base, at) {
                if let v = value(base, n, after: at + key.utf8.count, separators: [58]), v.count >= 8, !isReference(base, v) { return true }
            }
        }
        return false
    }

    /// `[section]` alone on a line (a Markdown link at a line start is not a section).
    static func hasINISection(_ base: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        offsets(of: "[", in: base, n).contains { at in
            guard isLineStart(base, at) else { return false }
            var j = at + 1
            while j < n && base[j] != 10 && base[j] != 13 && base[j] != 93 { j += 1 }
            guard j < n, base[j] == 93, j > at + 1 else { return false }
            j += 1
            while j < n && isSpace(base[j]) { j += 1 }
            return j >= n || [10, 13, 35, 59].contains(base[j])
        }
    }

    /// `aws_secret_access_key = <value>` (any case) with a base64 value: exactly 40 random
    /// characters (the shape of an AWS secret key) anywhere, or 16+ under an INI `[section]`.
    static func hasAWSCredentials(_ base: UnsafePointer<UInt8>, _ n: Int, needsSection: Bool) -> Bool {
        var hits = offsets(of: "_secret_access_key", in: base, n) + offsets(of: "_SECRET_ACCESS_KEY", in: base, n)
        hits.sort()
        guard !hits.isEmpty else { return false }
        lazy var hasSection = hasINISection(base, n)
        for at in hits where at >= 3 {
            let a = base[at - 3] | 0x20, w = base[at - 2] | 0x20, s = base[at - 1] | 0x20
            guard a == 97, w == 119, s == 115, let v = value(base, n, after: at + 18, separators: [61, 58]) else { continue }
            guard v.count >= 16, base64Run(base, n, from: v.lowerBound) >= v.count, !isPlaceholder(base, v) else { continue }
            if v.count == 40, !needsSection, isMixed(base, v) { return true }
            if hasSection { return true }
        }
        return false
    }

    /// npmrc credentials. `//<registry>/:_authToken=<token>` (also `_auth`, `_password`) counts in
    /// any file. The bare keys at a line start count in an npmrc; elsewhere only `_authToken=` with
    /// a long token up to the end of the line, because `_password = password` is ordinary code.
    static func hasNPMToken(_ base: UnsafePointer<UInt8>, _ n: Int, isNPMRC: Bool) -> Bool {
        for key in ["_authToken", "_auth", "_password"] {
            for at in offsets(of: key, in: base, n) {
                let end = at + key.utf8.count
                guard let v = value(base, n, after: end, separators: [61]), v.count >= 8, !isPlaceholder(base, v) else { continue }
                if followsRegistry(base, at) { return true }
                guard startsLine(base, at) else { continue }
                if isNPMRC { return true }
                if key == "_authToken", v.lowerBound == end + 1, v.count >= 20, v.contains(where: { base[$0] >= 48 && base[$0] <= 57 }),
                   v.allSatisfy({ isBase64(base[$0]) || [45, 46, 95, 126].contains(base[$0]) }), endsLine(base, n, at: v.upperBound) { return true }
            }
        }
        return false
    }

    /// True when the text before `at` is `//host/path/:`.
    static func followsRegistry(_ base: UnsafePointer<UInt8>, _ at: Int) -> Bool {
        guard at >= 4, base[at - 1] == 58 else { return false }
        var i = at - 1
        while i > 0, at - i < 512, base[i - 1] > 32, base[i - 1] != 34, base[i - 1] != 39 { i -= 1 }
        return at - i > 3 && base[i] == 47 && base[i + 1] == 47
    }
}

/// UI language for user-visible strings of PlainKit and SecretSniff: one of `AppLanguages.all` (Core), from the user's preferred
/// languages unless a test pins one.
public struct DisplayLanguage: Equatable, Sendable {
    public let code: String

    public init(code: String) { self.code = UILanguage.normalise(code) }

    public static let english = DisplayLanguage(code: "en")
    public static let turkish = DisplayLanguage(code: "tr")

    /// Tests set this for deterministic golden output.
    nonisolated(unsafe) public static var override: DisplayLanguage?

    public static var current: DisplayLanguage { DisplayLanguage(code: UILanguage.current(forced: override?.code)) }
}

/// The card's words: English text as the key, the translations in `Resources/l10n/<language>.strings`.
enum SecretStrings {
    static let table = StringTable(module: "SecretSniff", bundle: .module)
    static func t(_ key: String) -> String { table.text(key, language: DisplayLanguage.current.code) }
}
