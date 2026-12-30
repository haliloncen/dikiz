import Foundation

/// Credentials inside running text (owner rule, 2026-12-19: masking has no exceptions).
///
/// - `.formats` (style sheets, lock files): known token formats anywhere
///   (`ghp_…`, `github_pat_…`, `glpat-…`, `xoxb-…`, `sk_live_…`, `sk-proj-…`, `AKIA…`, `AIza…`,
///   `npm_…`, `GOCSPX-…`, `hvs.…`, `dckr_pat_…`, JWTs, Telegram bot tokens, ...), the secret part of
///   Slack and Discord webhook URLs, `AccountKey=` / `SharedAccessKey=` / `;Password=` of connection
///   strings and the password of `scheme://user:password@host`.
/// - `.data` (structured data, whose keys `ConfigMasking` and `XMLMasking` read): the formats, plus
///   the passwords of command lines and SQL statements (`curl -u user:password`, `IDENTIFIED BY '…'`).
/// - `.code` (source code): the formats, plus a string literal given to a sensitive name
///   (`SECRET_KEY = '…'`, `'PASSWORD': '…'`, `os.environ["API_KEY"] = "…"`, `password: "…"`,
///   `setenv("API_TOKEN", "…")`, `storePassword "…"`, `#define API_KEY "…"`), literals over several
///   lines, in parentheses or on the next line included, SQL passwords, and sensitive assignments
///   inside a string literal (`"--password=…"`, `"Authorization: Bearer …"`); expressions
///   (`password = request.form["password"]`) stay.
/// - `.assignments` (shell startup files, PowerShell, Makefiles, Dockerfiles, conf files): the
///   formats, plus the value of every `NAME=value`, `NAME: value`, `NAME := value`, `export` /
///   `setenv` / `set -x` / `setx` / `ENV` / fish `SETUVAR` assignment, `$env:NAME = value`,
///   `--name value` flag, `<name>value</name>`, `sshpass -p`, `curl -u user:password`, curlrc
///   `user = name:password`, `mysql -p…`, `security … -w`, `docker login -p`, a here-string or
///   `echo` given to a token flag and netrc-style `password value` whose NAME looks sensitive
///   (`SecretNames.isSensitiveVariable`), commented-out lines included.
/// - `.text` (plain text, logs, Markdown prose): the assignments, where `name = value` at the
///   start of a line runs to its end (`password = correct horse battery staple`) and a one-word
///   prose label hides a value with spaces only for a strong name (`Password: …`, not `Key: press
///   Enter`).
///
/// References (`$NAME`, `${NAME}`, `%NAME%`, `<placeholder>`, `%s`) stay readable: they are not the
/// secret. The value is replaced by the fixed-width mask, quotes stay; line breaks inside a masked
/// value are kept so line numbers still match. Pure, byte based, one pass per rule (previews run
/// it on megabytes).
public enum CredentialMasking {
    public enum Mode: Sendable { case assignments, formats, data, code, text }

    public static let mask = EnvMasking.mask
    static let maskBytes = Array(EnvMasking.mask.utf8)

    public struct Result: Equatable, Sendable {
        public var text: String
        public var maskedValues: Int
    }

    /// The text with every credential masked; `maskedValues == 0` (and the text unchanged) when
    /// nothing was found.
    /// `language`: some rules are only for shell scripts, others not for prose.
    public static func mask(_ text: String, mode: Mode, language: String = "") -> Result {
        let original = text
        var copy = text
        // Sensitive names are found case-insensitively in a lower-cased copy (the standard
        // library's ASCII fast path); every rule finds its candidates with memmem / memchr, so a
        // megabyte costs a few milliseconds even in a debug build.
        var lower = mode == .formats || mode == .data ? "" : text.lowercased()
        let found = copy.withUTF8 { bytes -> Result? in
            guard let base = bytes.baseAddress, !bytes.isEmpty else { return nil }
            var scanner = Scanner(b: base, n: bytes.count, mode: mode)
            scanner.isShell = language == "shell"
            scanner.isProse = ["plaintext", "log", "markdown"].contains(language)
            scanner.formatsAndURLs()
            scanner.commandsAndAssignments { scan in lower.withUTF8(scan) }
            guard !scanner.ranges.isEmpty else { return nil }
            let out = MaskedRanges.apply(scanner.ranges, to: base, count: bytes.count)
            return Result(text: out.text, maskedValues: out.count)
        }
        return found ?? Result(text: original, maskedValues: 0)
    }

    /// The byte ranges of `bytes` that `mask(_:mode:)` hides, sorted and merged (a hex dump hides
    /// them byte for byte). `bytes` should be ASCII: offsets are those of the input.
    public static func ranges(in bytes: [UInt8], mode: Mode) -> [Range<Int>] {
        guard !bytes.isEmpty else { return [] }
        let lower = bytes.map { $0 >= 65 && $0 <= 90 ? $0 | 0x20 : $0 }
        return bytes.withUnsafeBufferPointer { buf -> [Range<Int>] in
            var scanner = Scanner(b: buf.baseAddress!, n: buf.count, mode: mode)
            scanner.formatsAndURLs()
            scanner.commandsAndAssignments { scan in lower.withUnsafeBufferPointer(scan) }
            var merged: [Range<Int>] = []
            for r in scanner.ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) where !r.isEmpty {
                if let last = merged.last, r.lowerBound <= last.upperBound {
                    merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
                } else {
                    merged.append(r)
                }
            }
            return merged
        }
    }

    // MARK: - Token formats

    /// Prefix, shortest body, body may hold dots, body must mix letters and digits.
    struct Format {
        let prefix: [UInt8]
        let minBody: Int
        let dots: Bool
        let mixed: Bool
        /// The body may hold "=" (Atlassian tokens end in `=<checksum>`).
        let equals: Bool
        /// SendGrid keys: `SG.<id>.<secret>`.
        let needsDot: Bool
        init(_ prefix: String, _ minBody: Int, dots: Bool = false, mixed: Bool = false, equals: Bool = false) {
            self.prefix = Array(prefix.utf8); self.minBody = minBody; self.dots = dots; self.mixed = mixed; self.equals = equals
            needsDot = prefix == "SG."
        }
    }

    static let formats: [Format] = [
        Format("ghp_", 20), Format("gho_", 20), Format("ghu_", 20), Format("ghs_", 20), Format("ghr_", 20), Format("github_pat_", 20),
        Format("glpat-", 16), Format("glsa_", 16), Format("gldt-", 16), Format("glrt-", 16),
        Format("xoxb-", 10), Format("xoxp-", 10), Format("xoxa-", 10), Format("xoxr-", 10), Format("xoxs-", 10), Format("xapp-", 10),
        Format("xoxe.", 10, dots: true), Format("xoxe-", 10),
        Format("sk_live_", 10), Format("sk_test_", 10), Format("rk_live_", 10), Format("rk_test_", 10), Format("whsec_", 16),
        Format("sk-ant-", 20), Format("sk-proj-", 20), Format("sk-", 32, mixed: true),
        Format("AIza", 30), Format("ya29.", 20, dots: true), Format("npm_", 30), Format("pypi-", 30), Format("hf_", 30, mixed: true),
        Format("dop_v1_", 30), Format("doo_v1_", 30), Format("dor_v1_", 30), Format("shpat_", 20), Format("shpss_", 20), Format("shpca_", 20),
        Format("SG.", 20, dots: true), Format("AGE-SECRET-KEY-1", 20), Format("sq0atp-", 16), Format("sq0csp-", 16),
        // Google OAuth client secrets, Vault (service, batch, recovery), Docker Hub, Linear, Notion,
        // Supabase, Postman, RubyGems, Pulumi, Atlassian.
        Format("GOCSPX-", 24), Format("hvs.", 20, dots: true), Format("hvb.", 20, dots: true), Format("hvr.", 20, dots: true),
        Format("dckr_pat_", 20), Format("lin_api_", 30), Format("ntn_", 30), Format("secret_", 40, mixed: true), Format("sbp_", 32),
        Format("PMAK-", 20), Format("rubygems_", 40), Format("pul-", 32), Format("ATATT3", 20, equals: true),
    ]

    /// After the format prefixes: AWS access key ids, JWTs, webhook URLs whose last segment is the
    /// secret, connection-string keys (found in one go).
    static let extraNeedles = ["AKIA", "ASIA", "eyJ",
                               "hooks.slack.com/services/", "discord.com/api/webhooks/", "discordapp.com/api/webhooks/",
                               "AccountKey=", "SharedAccessKey=", ";Password=", ";password=", ";PASSWORD=", ";Pwd=", ";pwd=", ";PWD="]
    static let formatNeedles = NeedleSet(formats.map { String(decoding: $0.prefix, as: UTF8.self) } + extraNeedles)
    static let needleLengths = formats.map(\.prefix.count) + extraNeedles.map(\.utf8.count)
    static let triggers = NeedleSet(SecretNames.triggerSyllables)
    static let kScheme = Array("://".utf8)
    static let kTelegram = Array(":AA".utf8)

    static let kLaunchctl = Array("launchctl ".utf8), kSetenv = Array("setenv ".utf8), kSet = Array("set ".utf8), kSetx = Array("setx ".utf8)
    static let kEnv = Array("ENV ".utf8), kExport = Array("--export ".utf8)
    /// fish's universal variables file (`fish_variables`): `SETUVAR --export NAME:value`.
    static let fishWords = ["SETUVAR ", "SET_EXPORT ", "SET "].map { Array($0.utf8) }
    static let kMachine = Array("machine ".utf8), kDefault = Array("default ".utf8), kLogin = Array(" login ".utf8)
    static let kPassword = Array("password ".utf8), kPasswd = Array("passwd ".utf8)
    static let netrcWords = [" password ", " passwd ", " account "].map { Array($0.utf8) }
    static let leadingWords = ["export ", "declare ", "typeset ", "readonly ", "local ", "env "].map { Array($0.utf8) }
    static let authSchemes = ["bearer ", "basic ", "token ", "digest "].map { Array($0.utf8) }
    static let kSshpass = Array("sshpass -p ".utf8), kCurlUser = Array(" -u ".utf8), kCurlLongUser = Array(" --user ".utf8)
    static let mysqlWords = ["mysql", "mariadb"].map { Array($0.utf8) }
    static let kAttachedP = Array(" -p".utf8), kSpacedP = Array(" -p ".utf8), kSpacedW = Array(" -w ".utf8)
    static let kSecurityAdd = Array("security add-".utf8)
    static let kRedis = Array("redis-cli ".utf8), kSpacedA = Array(" -a ".utf8)
    /// redis.conf: `requirepass value`, `masterauth value`.
    static let redisWords = ["requirepass", "masterauth", "sentinel auth-pass", "sentinel sentinel-pass"].map { Array($0.utf8) }
    /// Terraform blocks and the argument that holds the value.
    static let terraformBlocks = [("variable \"", "default"), ("output \"", "value")].map { (Array($0.0.utf8), Array($0.1.utf8)) }
    /// Registry logins whose `-p` is the password.
    static let loginTools = ["docker", "podman", "helm", "buildah", "skopeo", "nerdctl", "oras", "crane", "regctl"].map { Array($0.utf8) }
    static let kHereString = Array("<<<".utf8), kStdin = Array("-stdin".utf8), kEcho = Array("echo ".utf8), kFlag = Array(" --".utf8)
    static let kUser = Array("user".utf8), kName = Array("name".utf8), kValue = Array("value".utf8)
    /// SQL: `CREATE USER a IDENTIFIED BY 'x'`, `ALTER ROLE a WITH PASSWORD 'x'`.
    static let sqlIdentified = ["IDENTIFIED ", "identified ", "Identified ", "IDENTIFIED\n", "identified\n"].map { Array($0.utf8) }
    static let sqlPassword = ["PASSWORD '", "password '", "Password '", "PASSWORD('", "password('", "PASSWORD ('", "PASSWORD E'", "password E'"].map { Array($0.utf8) }
    static let sqlPasswordEnds = ["PASSWORD\n", "password\n"].map { Array($0.utf8) }
    static let sqlWords = ["values", "externally", "random", "password"].map { Array($0.utf8) }
    /// Every word that is looked for in the whole text. One pass finds them all (`Scanner.everywhere`):
    /// a search through a megabyte for each of them costs more than the rest of the masking.
    static let words = [kSshpass, kCurlUser, kCurlLongUser, kSecurityAdd, kLogin, kRedis, kHereString, kStdin, kValue]
        + mysqlWords + sqlIdentified + sqlPassword + sqlPasswordEnds + terraformBlocks.map { $0.0 }
    static let wordSet = NeedleSet(words.map { String(decoding: $0, as: UTF8.self) })
    static let wordIndex = Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, $0) })
    static let harmlessValues: Set<String> = ["yes", "no", "true", "false", "on", "off", "none", "null", "nil"]

    // MARK: - Scanner

    /// How a value ends.
    enum ValueStyle {
        /// A shell word: up to a space, `;`, `&`, `|`, `)`, `<` or the quote around the pair.
        case word
        /// After a quoted name with no space (`"password":123`): a word that also ends at `,` `}` `]`.
        case json
        /// `Name: value`: up to the end of the line (or the quote around the pair); the scheme word
        /// of `Authorization: Bearer x` stays.
        case colon
        /// `name = value` at the start of a line of plain text or a conf file: up to the line end.
        case line
    }

    /// The last few names looked up and their answers: an endless line repeats a name or two, a
    /// file a few, and a lookup costs a string.
    final class Memo {
        var names: [[UInt8]] = []
        var results: [Bool] = []
        var next = 0
        func answer(_ buf: UnsafeBufferPointer<UInt8>, _ compute: () -> Bool) -> Bool {
            for k in names.indices where names[k].count == buf.count && names[k].withUnsafeBufferPointer({ memcmp($0.baseAddress!, buf.baseAddress!, buf.count) == 0 }) {
                return results[k]
            }
            let result = compute()
            if names.count < 8 { names.append(Array(buf)); results.append(result) }
            else { names[next] = Array(buf); results[next] = result; next = (next + 1) % 8 }
            return result
        }
    }

    struct Scanner {
        let b: UnsafePointer<UInt8>
        let n: Int
        let mode: Mode
        var isShell = false, isProse = false
        /// Byte ranges to hide, in any order (merged by `MaskedRanges`).
        var ranges: [Range<Int>] = []
        let variableMemo = Memo(), keyMemo = Memo(), elementMemo = Memo()
        /// Offsets of each of `CredentialMasking.words`.
        var wordPositions: [[Int]] = []
        /// The name whose literal goes on in the next line.
        var openName = 0..<0
        /// Where the last hidden heredoc ends; its lines are not read again.
        var heredocEnd = 0

        init(b: UnsafePointer<UInt8>, n: Int, mode: Mode) { self.b = b; self.n = n; self.mode = mode }

        /// Adds a range unless it is empty or already the mask (a second pass over masked text).
        mutating func add(_ r: Range<Int>) {
            guard !r.isEmpty, !isMask(r) else { return }
            ranges.append(r)
        }

        // MARK: Formats and URLs

        mutating func formatsAndURLs() {
            let formats = CredentialMasking.formats
            let lengths = CredentialMasking.needleLengths
            var found: [Range<Int>] = []
            // Per needle, where its last body scan ended: a hit inside it gives the same answer
            // (a suffix of a body that failed fails too; one that matched is masked already), so
            // `sk-sk-sk-…` in one endless line stays linear.
            var scanned = [Int](repeating: -1, count: lengths.count)
            CredentialMasking.formatNeedles.forEach(in: b, count: n) { index, start in
                guard start >= scanned[index] else { return true }
                let extra = index - formats.count
                // Token formats, AWS key ids and JWTs start a word.
                if extra < 3, start > 0, isWordByte(b[start - 1]) { return true }
                if extra < 0 {
                    let result = token(formats[index], at: start)
                    scanned[index] = result.scannedTo
                    if let end = result.end { found.append(start..<end) }
                } else if extra < 2 {
                    // AWS access key ids: exactly 16 upper-case letters and digits after the prefix.
                    guard start + 20 <= n else { return true }
                    var j = start + 4
                    while j < start + 20, (b[j] >= 65 && b[j] <= 90) || (b[j] >= 48 && b[j] <= 57) { j += 1 }
                    if j == start + 20, j == n || !isWordByte(b[j]) { found.append(start..<j) }
                } else if extra == 2 {
                    let result = jwt(start)
                    scanned[index] = result.firstSegmentEnd
                    if let end = result.end { found.append(start..<end) }
                } else if extra < 6 {
                    let result = webhookSecret(start + lengths[index])
                    scanned[index] = result.scannedTo
                    if let r = result.range { found.append(r) }
                } else {
                    let result = connectionValue(start + lengths[index])
                    scanned[index] = result.scannedTo
                    if let r = result.range { found.append(r) }
                }
                return true
            }
            for r in found { add(r) }
            telegram()
            urls()
        }

        /// The last path segment of a Slack or Discord webhook URL (the part after the ids).
        func webhookSecret(_ from: Int) -> (range: Range<Int>?, scannedTo: Int) {
            var end = from
            let limit = min(n, from + 256)
            while end < limit, !isURLStop(b[end]), b[end] != 63, b[end] != 35 { end += 1 }
            guard let slash = lastIndex(of: 47, from, end), end - slash - 1 >= 8 else { return (nil, end) }
            return (slash + 1..<end, end)
        }

        /// The value after `AccountKey=`, `SharedAccessKey=`, `;Password=` in a connection string.
        func connectionValue(_ from: Int) -> (range: Range<Int>?, scannedTo: Int) {
            var end = from
            let limit = min(n, from + 512)
            while end < limit, b[end] != 59, b[end] != 34, b[end] != 39, b[end] != 10, b[end] != 13, b[end] != 60, !isSpace(b[end]) { end += 1 }
            guard end > from, !isReference(from..<end) else { return (nil, end) }
            return (from..<end, end)
        }

        /// Telegram bot tokens, `123456789:AA<33 characters>`: the part after the colon.
        mutating func telegram() {
            for at in offsets(CredentialMasking.kTelegram) {
                var d = at
                while d > 0, at - d <= 10, b[d - 1] >= 48 && b[d - 1] <= 57 { d -= 1 }
                guard at - d >= 8, at - d <= 10, d == 0 || !isWordByte(b[d - 1]) else { continue }
                var j = at + 1
                while j < n, j - at <= 36, isWordByte(b[j]) || b[j] == 45 { j += 1 }
                guard j - at - 1 == 35 else { continue }
                add(at + 1..<j)
            }
        }

        /// Every "@" that ends the user part of a `scheme://` authority. Linear: an "@" in the same
        /// word as the one before it (`a@b@c`, one endless line) only looks at the bytes in between.
        mutating func urls() {
            var from = 0
            var previousAt = -2, wordStart = 0, scheme: Int?
            var lastURL = -1
            while from < n, let hit = memchr(b + from, 64, n - from) {
                let at = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
                from = at + 1
                var start = at
                while start > 0, start - 1 != previousAt, at - start < 512, !isURLStop(b[start - 1]) { start -= 1 }
                var searchFrom = start
                if start > 0, start - 1 == previousAt {
                    searchFrom = max(wordStart, previousAt - 2)                // same word: only the new bytes
                } else {
                    wordStart = start
                    scheme = nil
                }
                previousAt = at
                if scheme == nil, at - searchFrom >= 3, let found = memmem(b + searchFrom, at - searchFrom, CredentialMasking.kScheme, 3) {
                    scheme = UnsafeRawPointer(found) - UnsafeRawPointer(b)
                }
                guard let q = scheme, q != lastURL else { continue }
                lastURL = q
                url(at: q)
            }
        }

        /// End of the token `format` that starts at `at` (nil when it is none) and where the body
        /// scan stopped.
        func token(_ format: Format, at: Int) -> (end: Int?, scannedTo: Int) {
            let p = format.prefix
            var j = at + p.count
            var hasDot = false
            while j < n, isWordByte(b[j]) || b[j] == 45 || (format.equals && b[j] == 61)
                    || (format.dots && b[j] == 46 && j + 1 < n && isWordByte(b[j + 1])) {
                if b[j] == 46 { hasDot = true }
                j += 1
            }
            guard j - at - p.count >= format.minBody else { return (nil, j) }
            if format.needsDot, !hasDot { return (nil, j) }
            if format.mixed, !isMixed(at + p.count, j) { return (nil, j) }
            return (j, j)
        }

        /// Three base64url segments, the first one a JSON object (`eyJ`); also where the first
        /// segment ended.
        func jwt(_ at: Int) -> (end: Int?, firstSegmentEnd: Int) {
            var j = at
            var firstEnd = at
            for segment in 0..<3 {
                let start = j
                while j < n, isWordByte(b[j]) || b[j] == 45 { j += 1 }
                if segment == 0 { firstEnd = j }
                guard j - start >= (segment == 0 ? 10 : 4) else { return (nil, firstEnd) }
                if segment < 2 {
                    guard j < n, b[j] == 46 else { return (nil, firstEnd) }
                    j += 1
                }
            }
            return (j, firstEnd)
        }

        /// `scheme://user:password@host`: the password (a reference such as `${DB_PASSWORD}` stays);
        /// a long user part without a password is a token (`https://<token>@host`).
        mutating func url(at q: Int) {
            let a = q + 3
            guard a < n, let firstAt = firstIndex(of: 64, a, min(n, a + 512)) else { return }
            // The authority: up to the first stop byte, "/", "?" or "#".
            var stop = a
            while stop < firstAt, !isURLStop(b[stop]), b[stop] != 47, b[stop] != 63, b[stop] != 35 { stop += 1 }
            var at: Int?
            if stop == firstAt {
                at = firstAt                                                   // the last "@" of the authority
                var j = firstAt + 1
                while j < n, !isURLStop(b[j]), b[j] != 47, b[j] != 63, b[j] != 35 { if b[j] == 64 { at = j }; j += 1 }
            } else if !isURLStop(b[stop]), let colon = firstIndex(of: 58, a, stop), colon + 1 < stop,
                      !(colon + 1..<stop).allSatisfy({ b[$0] >= 48 && b[$0] <= 57 }) {
                // An unescaped "/", "?" or "#" in the password ("postgres://u:pa/ss@db").
                var word = stop
                while word < n, !isURLStop(b[word]) { word += 1 }
                at = lastIndex(of: 64, a, word)
            }
            guard let at, at > a else { return }
            if let colon = firstIndex(of: 58, a, at) {
                let password = colon + 1..<at
                if !password.isEmpty, !isReference(password) { add(password) }
            } else if at - a >= 12, isMixed(a, at), !isReference(a..<at) {
                add(a..<at)
            }
        }

        // MARK: Assignments

        /// The rules on top of the formats. `lower` hands over the lower-cased text.
        mutating func commandsAndAssignments(_ lower: ((UnsafeBufferPointer<UInt8>) -> Void) -> Void) {
            guard mode != .formats else { return }
            var found = [[Int]](repeating: [], count: CredentialMasking.words.count)
            CredentialMasking.wordSet.forEach(in: b, count: n) { word, at in found[word].append(at); return true }
            wordPositions = found
            commandLineCredentials()
            sqlPasswords()
            var defaults: [Range<Int>] = []
            References.defaults(b, n, isCode: mode == .code, isShell: isShell, isSensitive: isSensitiveKey) { defaults.append($0) }
            for r in defaults where !isReference(r) && !(mode == .data && ConfigMasking.isHarmless(Substring(String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self)))) { add(r) }
            guard mode != .data else { return }
            terraformBlocks()
            namedValues()
            var scanner = self
            lower { scanner.assignments(lower: $0) }
            self = scanner
        }

        /// Lines that hold a trigger syllable (`SecretNames.triggerSyllables`, found in `lower`, the
        /// lower-cased text) are scanned for assignments; a quoted value left open (or a value that
        /// ends in a backslash) goes on into the lines after it. Lower-casing can move byte offsets
        /// but never line breaks, so lines are matched by number.
        mutating func assignments(lower: UnsafeBufferPointer<UInt8>) {
            guard let lb = lower.baseAddress, !lower.isEmpty else { return }
            var hits: [Int] = []
            CredentialMasking.triggers.forEach(in: lb, count: lower.count) { _, at in hits.append(at); return true }
            guard !hits.isEmpty else { return }
            hits.sort()
            var lines: [Int] = []
            var number = 0, pos = 0
            for hit in hits {
                while pos < hit, let nl = memchr(lb + pos, 10, hit - pos) {
                    number += 1
                    pos = UnsafeRawPointer(nl) - UnsafeRawPointer(lb) + 1
                }
                pos = max(pos, hit)
                if lines.last != number { lines.append(number) }
            }
            // The same lines in the text itself.
            var current = 0, s = 0, next = 0
            var open: UInt8 = 0 // a value that goes on in the next line (`line`)
            while next < lines.count || open != 0 {
                let target = open != 0 ? current : lines[next]
                while current < target {
                    guard let nl = memchr(b + s, 10, n - s) else { return }
                    s = UnsafeRawPointer(nl) - UnsafeRawPointer(b) + 1
                    current += 1
                }
                let e: Int
                if s < n, let nl = memchr(b + s, 10, n - s) { e = UnsafeRawPointer(nl) - UnsafeRawPointer(b) } else { e = n }
                var lineEnd = e
                if lineEnd > s, b[lineEnd - 1] == 13 { lineEnd -= 1 }
                open = s < n && s >= heredocEnd ? line(s, lineEnd, open: open) : 0
                while next < lines.count, lines[next] <= current { next += 1 }
                guard e < n else { return }
                s = e + 1
                current += 1
            }
        }

        /// A literal in triple quotes that is still open, and a literal that may start on the next
        /// line (`password = (`).
        static let tripleDouble: UInt8 = 1, tripleSingle: UInt8 = 2, nextLiteral: UInt8 = 3

        /// One line; returns the quote that is still open at its end (92: a value continued with a
        /// backslash; `tripleDouble`, `tripleSingle`, `nextLiteral`; 0 for none).
        mutating func line(_ s: Int, _ e: Int, open: UInt8) -> UInt8 {
            var i = s
            if open == 92 {
                // `export TOKEN=abc\` + newline: the value goes on with this line's first word.
                let v = skipSpaces(s, e)
                var j = v
                while j < e, !isSpace(b[j]) { j += 1 }
                if j > v { add(v..<j) }
                if j == e, j > v, b[e - 1] == 92 { return 92 }
                i = j
            } else if open == Self.nextLiteral {
                var p = skipSpaces(s, e)
                if p < e, b[p] == 40 { p = skipSpaces(p + 1, e) }
                if startsLiteral(p, e), let found = literals(from: p, e, name: openName), !(skipSpaces(found.next, e) < e && b[skipSpaces(found.next, e)] == 44) {
                    for r in found.ranges { add(r) }
                    if found.open != 0 { return found.open }
                    // `"abc"` alone on its line: the next line may go on with it.
                    if skipSpaces(found.next, e) == e { return open }
                    i = found.next
                }
            } else if open == Self.tripleDouble || open == Self.tripleSingle {
                guard let close = closingTriple(open == Self.tripleDouble ? 34 : 39, s, e) else { if e > s { add(s..<e) }; return open }
                if close > s { add(s..<close) }
                i = close + 3
            } else if open != 0 {
                guard let close = closing(open, s, e) else { if e > s { add(s..<e) }; return open }
                if close > s { add(s..<close) }
                i = close + 1
            }
            let start = firstWord(s, e)
            guard start < e else { return 0 }
            if mode != .code {
                if let value = keywordValue(start, e) {
                    // `setenv NAME value`, `set -gx NAME value`, `launchctl setenv NAME value`, `setx`, `ENV`, `SETUVAR`.
                    add(value)
                    return 0
                }
                netrc(start, e)
                redis(start, e)
            }
            var quote: UInt8 = 0
            var quoteStart = s
            while i < e {
                let c = b[i]
                switch c {
                case 92:
                    i += 2
                    continue
                case 34, 39, 96:
                    if quote == 0 {
                        if mode == .code, c != 96, let name = nameBeforeLiteral(i, s), let found = literals(from: i, e, name: name), found.ranges.allSatisfy({ $0.count > 3 }) {
                            for r in found.ranges { add(r) }
                            if found.open != 0 { openName = name; return found.open }
                            i = max(i + 1, found.next)
                            continue
                        }
                        quote = c; quoteStart = i
                    }
                    else if quote == c {
                        quote = 0
                        if let next = pairValue(name: quoteStart + 1..<i, after: i + 1, e) { i = next; continue }
                    }
                case 61, 58:
                    let isColon = c == 58
                    var arrow = false
                    var spacedValue = false
                    if isColon {
                        // "::", "://", "a:b"; `:=` is an assignment, handled at its "=".
                        var k = i + 1
                        if mode == .text { while k < e, b[k] == 42 { k += 1 } }                // `**Password:** value`
                        spacedValue = k < e && isSpace(b[k])
                        if !spacedValue { guard k < e, b[k] != 58, b[k] != 47, b[k] != 61 else { break } }
                    } else {
                        if i + 1 < e, b[i + 1] == 62 { arrow = true }                         // `secret => "x"`, PHP, Ruby
                        else if i + 1 < e, b[i + 1] == 61 || b[i + 1] == 126 { i += 2; continue } // "==", "=~"
                        else if i > s, b[i - 1] == 33 || b[i - 1] == 60 || b[i - 1] == 62 || b[i - 1] == 61 { break } // "!=", "<=", ">="
                    }
                    // Source code: only a string literal is a value; it is looked at before the name.
                    let literalFollows = mode == .code && quote == 0 && literalMayFollow(arrow ? i + 2 : i + 1, e)
                    if mode == .code, quote == 0, !literalFollows, !startsLiteral(arrow ? i + 2 : i + 1, e), !startsHeredoc(i + 1, e) { break }
                    let anywhere = arrow || (mode == .code && quote == 0)
                    // Prose: `the db password = x` counts for a strong name anywhere in the line.
                    guard var name = nameBefore(i, s, e, lineStart: start, anywhere: anywhere)
                            ?? (mode == .text && !isColon ? nameBefore(i, s, e, lineStart: start, anywhere: true).flatMap({ isStrong($0) ? $0 : nil }) : nil)
                    else { break }
                    if !isSensitiveName(name) {
                        // `let password: String = "x"`: the name before the type.
                        guard mode == .code, !isColon, let typed = typedName(name, s, e), isSensitiveName(typed) else { break }
                        name = typed
                    }
                    // `"name":` (JSON in a log, a dictionary in code): a key, so `"key":` alone is none.
                    let quotedName = name.upperBound < e && (b[name.upperBound] == 34 || b[name.upperBound] == 39)
                    if quotedName, !isSensitiveKey(name) { break }
                    let opEnd = arrow ? i + 2 : i + 1
                    if !isColon, quote == 0, mode != .code || endsInSecretWord(name), let r = heredoc(skipSpaces(opEnd, e), min(n, opEnd + 65_536)) {
                        if !isReference(r) { add(r) }
                        heredocEnd = r.upperBound
                        return 0
                    }
                    if mode == .code, quote == 0 {
                        // Source code: only a string literal is a value.
                        if literalFollows { openName = name; return Self.nextLiteral }
                        guard let found = literals(from: opEnd, e, name: name) else { break }
                        for r in found.ranges { add(r) }
                        if found.open != 0 { openName = name; return found.open }
                        let value = skipSpaces(opEnd, e)
                        if value < e, b[value] == 40, !found.ranges.isEmpty, skipSpaces(found.next, e) == e { openName = name; return Self.nextLiteral }
                        i = max(i + 1, found.next)
                        continue
                    }
                    // `${TOKEN: -4}`, `${TOKEN:-x}`: `References.defaults` looks at these.
                    if isColon, name.lowerBound >= s + 2, b[name.lowerBound - 1] == 123, b[name.lowerBound - 2] == 36 { break }
                    if isColon, !spacedValue, !quotedName {
                        // `passwd:x` without a space: only strong names (`host:port`, `a:b` stay), not in a URL.
                        guard isStrong(name), !(name.lowerBound >= s + 3 && b[name.lowerBound - 1] == 47 && b[name.lowerBound - 2] == 47) else { break }
                    }
                    // `-H "Authorization: Bearer x"`: the value ends at the quote that opened the pair.
                    var around = quote
                    if !quotedName, name.lowerBound > s, b[name.lowerBound - 1] == 34 || b[name.lowerBound - 1] == 39 {
                        around = b[name.lowerBound - 1]
                    }
                    let style: ValueStyle
                    if isColon {
                        style = spacedValue ? .colon : (quotedName ? .json : .word)
                    } else if mode == .text, !arrow, i > s, isSpace(b[i - 1]), startsLine(name, start) {
                        style = .line
                    } else {
                        style = .word
                    }
                    let proseLabel = mode == .text && style == .colon && isProseLabel(name)
                    let result = value(after: opEnd + (isColon ? starsAfter(i + 1, e) : 0), e, outerQuote: around, style: style, strongOnly: proseLabel ? name : nil)
                    if let r = result.range { add(r) }
                    if result.open != 0 { return result.open }
                    i = max(i + 1, result.next)
                    continue
                case 40, 124, 63:                                             // setPassword("x")   env.TOKEN || "x"   env.TOKEN ?? "x"
                    guard mode == .code, quote == 0, c == 40 || (i + 1 < e && b[i + 1] == c),
                          let name = nameBeforeOperator(i, s, isSetter: c == 40), let found = literals(from: i + (c == 40 ? 1 : 2), e, name: name) else { break }
                    // `set_auth("name", "x")`: the first of several is not the secret.
                    if c == 40, !isStrong(name), skipSpaces(found.next, e) < e, b[skipSpaces(found.next, e)] == 44 { break }
                    for r in found.ranges where r.count > 3 { add(r) }
                    if found.open != 0 { openName = name; return found.open }
                    i = max(i + 1, found.next)
                    continue
                case 45:
                    if mode == .code, quote == 0 { break }
                    if i + 1 < e, b[i + 1] == 45, i == s || isSpace(b[i - 1]) || (quote != 0 && b[i - 1] == quote) {
                        i = flag(i, e, outerQuote: quote)
                        continue
                    }
                case 60:
                    if mode != .code, let next = element(i, e) { i = next; continue }
                default: break
                }
                i += 1
            }
            return 0
        }

        func isSensitive(_ r: Range<Int>) -> Bool {
            let buf = UnsafeBufferPointer(start: b + r.lowerBound, count: r.count)
            return variableMemo.answer(buf) { SecretNames.isSensitiveVariable(bytes: buf) }
        }

        /// `SecretNames.isSensitiveKey` on bytes: `key`, `api`, `session` alone are no secret.
        func isSensitiveKey(_ r: Range<Int>) -> Bool {
            let buf = UnsafeBufferPointer(start: b + r.lowerBound, count: r.count)
            return keyMemo.answer(buf) {
                buf.count >= 3 && buf.count <= 128 && SecretNames.mayBeSensitive(buf) && SecretNames.isSensitiveKey(String(decoding: buf, as: UTF8.self))
            }
        }

        /// A name whose value is hidden: a variable name, or in source code a key name.
        func isSensitiveName(_ r: Range<Int>) -> Bool {
            mode == .code ? isSensitiveKey(r) : isSensitive(r)
        }

        func isStrong(_ r: Range<Int>) -> Bool {
            SecretNames.isStrongSecretName(String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self))
        }

        /// A one-word name (`Key`, `Session`, `Password`) of a prose label.
        func isProseLabel(_ r: Range<Int>) -> Bool {
            SecretNames.variableParts(String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self)).count == 1
        }

        /// The name (with its dashes and quotes) is the first word of the line.
        func startsLine(_ name: Range<Int>, _ lineStart: Int) -> Bool {
            var p = name.lowerBound
            while p > lineStart, b[p - 1] == 45 || b[p - 1] == 34 || b[p - 1] == 39 { p -= 1 }
            return p == lineStart
        }

        /// Closing emphasis after a label's colon (`**Password:** value`, Markdown prose).
        func starsAfter(_ i: Int, _ e: Int) -> Int {
            guard mode == .text else { return 0 }
            var k = i
            while k < e, b[k] == 42 { k += 1 }
            return k - i
        }

        /// The name that ends at `sep` (`NAME=`, `NAME +=`, `NAME :=`, `NAME ?=`, `"name":`,
        /// `["NAME"] =`, `NAME =` at the start of a line or after `$env:`), or nil when there is
        /// none or it does not start a word. `anywhere`: a spaced `NAME = ` counts in any place
        /// (`=>`, source code).
        func nameBefore(_ sep: Int, _ s: Int, _ e: Int, lineStart: Int, anywhere: Bool) -> Range<Int>? {
            var end = sep
            if b[sep] == 61 {
                var k = 0                                                     // += := ?= ::=
                while end > s, k < 3, b[end - 1] == 43 || b[end - 1] == 58 || b[end - 1] == 63 { end -= 1; k += 1 }
            }
            var spaced = false
            while end > s, isSpace(b[end - 1]) { end -= 1; spaced = true }
            if spaced, b[sep] == 58 { return nil }                            // "a ? b : c", "x : y"
            if mode == .text { while end > s, b[end - 1] == 42 { end -= 1 } }  // `**Password**:`
            if end - 2 > s, b[end - 1] == 93, b[end - 2] == 34 || b[end - 2] == 39 { end -= 1 } // `ENV["TOKEN"] =`
            var quote: UInt8 = 0
            if end > s, b[end - 1] == 34 || b[end - 1] == 39 { quote = b[end - 1]; end -= 1 }
            var start = end
            while start > s, end - start <= 128, isNameByte(b[start - 1]) { start -= 1 }
            guard start < end, end - start <= 128 else { return nil }
            var outer = start                                                // with its opening quote
            if quote != 0 { guard start > s, b[start - 1] == quote else { return nil }; outer = start - 1 }
            if outer > s, !isBoundary(b[outer - 1]) { return nil }
            var first = start
            while first < end, b[first] == 45 { first += 1 }                  // --password=
            guard first < end else { return nil }
            // "x = y" counts only as the first word of a line (ini, csh `set x = y`, PowerShell
            // `$env:X = y`) and in a map (`{ x = "y" }`), not in prose.
            if spaced, !anywhere {
                var p = outer
                while p > s, isSpace(b[p - 1]) { p -= 1 }
                guard p <= lineStart || previousWordIsSet(p, s) || isVariablePrefix(lineStart, p)
                        || ((b[p - 1] == 123 || b[p - 1] == 44) && skipSpaces(sep + 1, e) < e && b[skipSpaces(sep + 1, e)] == 34) else { return nil }
            }
            return first..<end
        }

        /// `$` or `$env:` / `$global:` from the start of the line up to `p` (PowerShell).
        func isVariablePrefix(_ lineStart: Int, _ p: Int) -> Bool {
            guard lineStart < p, b[lineStart] == 36 else { return false }
            if p == lineStart + 1 { return true }
            guard b[p - 1] == 58 else { return false }
            return (lineStart + 1..<p - 1).allSatisfy { isWordByte(b[$0]) }
        }

        /// Source code `password: String = "x"`: the name before the type `word`.
        func typedName(_ word: Range<Int>, _ s: Int, _ e: Int) -> Range<Int>? {
            var p = word.lowerBound
            while p > s, isSpace(b[p - 1]) { p -= 1 }
            guard p > s + 1, b[p - 1] == 58 else { return nil }
            return nameBefore(p - 1, s, e, lineStart: s, anywhere: true)
        }

        /// Skips spaces, an opening parenthesis and the prefix of a literal (`f"…"`, `r'…'`, SQL `N'…'`, `@"…"`,
        /// `$"…"`, Swift and Rust raw strings `#"…"#`).
        func literalStart(_ from: Int, _ e: Int) -> Int {
            var p = skipSpaces(from, e)
            if p < e, b[p] == 40 { p = skipSpaces(p + 1, e) }
            var k = 0
            while p < e, k < 3, [102, 70, 114, 82, 98, 66, 117, 85, 78, 64, 36, 35].contains(b[p]) { p += 1; k += 1 }
            return p
        }

        /// A string literal at `from`.
        func startsLiteral(_ from: Int, _ e: Int) -> Bool {
            let p = literalStart(from, e)
            return p < e && (b[p] == 34 || b[p] == 39 || b[p] == 96)
        }

        /// Nothing but `(` or a backslash after the operator: the literal is on the next line.
        func literalMayFollow(_ from: Int, _ e: Int) -> Bool {
            var p = skipSpaces(from, e)
            if p < e, b[p] == 40 || b[p] == 92 { p = skipSpaces(p + 1, e) }
            return p == e
        }

        /// Source code: the string literal at `from` (after an assignment operator: `= "…"`, `: '…'`,
        /// `=> "…"`) and those joined to it (`"a" + "b"`, `"a" "b"`); nil when the value is no literal.
        /// `open`: the literal goes on in the next line (triple quotes, a template in backticks). Any
        /// other literal left open hides the rest of the line and ends its scan.
        func literals(from: Int, _ e: Int, name: Range<Int>) -> (ranges: [Range<Int>], next: Int, open: UInt8)? {
            guard let found = joinedLiterals(from: from, e, name: name) else { return nil }
            // `("a", "b")` is a list of something, `("a" "b")` a literal in parentheses.
            let p = skipSpaces(from, e), after = skipSpaces(found.next, e)
            if p < e, b[p] == 40, found.open == 0, after < e, b[after] == 44 { return ([], found.next, 0) }
            return found
        }

        private func joinedLiterals(from: Int, _ e: Int, name: Range<Int>) -> (ranges: [Range<Int>], next: Int, open: UInt8)? {
            var out: [Range<Int>] = []
            var p = literalStart(from, e)
            guard p < e, b[p] == 34 || b[p] == 39 || b[p] == 96 else { return nil }
            while true {
                let quote = b[p]
                let isTriple = quote != 96 && p + 2 < e && b[p + 1] == quote && b[p + 2] == quote
                let start = p + (isTriple ? 3 : 1)
                guard let close = isTriple ? closingTriple(quote, start, e) : closing(quote, start, e) else {
                    if isTriple || quote == 96 {
                        // A text over several lines is the secret only when the name says so with
                        // its last word (`password`, `API_KEY`; not `token_help`, `AUTH_QUERY`).
                        guard endsInSecretWord(name) else { return (out, e, 0) }
                        if let r = checked(start..<e) { out.append(r) }
                        return (out, e, isTriple ? (quote == 34 ? Self.tripleDouble : Self.tripleSingle) : 96)
                    }
                    if let r = literalValue(start..<e, name: name) { out.append(r) }
                    return (out, e, 0)
                }
                if let r = literalValue(start..<close, name: name) { out.append(r) }
                let next = close + (isTriple ? 3 : 1)
                // Joined literals, once the first one is a secret.
                var k = skipSpaces(next, e)
                if k < e, b[k] == 35 { k += 1; k = skipSpaces(k, e) }                // the end of `#"…"#`
                if k < e, b[k] == 43 || b[k] == 46 || b[k] == 38 { k = skipSpaces(k + 1, e) } // + . &
                guard !out.isEmpty, k < e, b[k] == 34 || b[k] == 39 else { return (out, next, 0) }
                p = k
            }
        }

        /// `storePassword "x"` (Gradle), `#define API_KEY "x"`: the name right before a literal. One
        /// word counts only when it is strong (`password "x"`; not `pass "test name"`).
        func nameBeforeLiteral(_ quote: Int, _ s: Int) -> Range<Int>? {
            var end = quote
            while end > s, isSpace(b[end - 1]) { end -= 1 }
            guard end < quote, end > s, isNameByte(b[end - 1]) else { return nil }
            var start = end
            while start > s, end - start <= 128, isNameByte(b[start - 1]) { start -= 1 }
            guard start == s || isSpace(b[start - 1]) || b[start - 1] == 46, end - start >= 3 else { return nil }
            let name = start..<end
            guard isSensitiveKey(name), isStrong(name) || !isProseLabel(name) else { return nil }
            return name
        }

        /// `setPassword` before "(", `process.env.TOKEN` before `||` and `??`.
        func nameBeforeOperator(_ at: Int, _ s: Int, isSetter: Bool) -> Range<Int>? {
            var end = at
            while !isSetter, end > s, isSpace(b[end - 1]) || b[end - 1] == 33 { end -= 1 } // TypeScript's `env.TOKEN!`
            if !isSetter, end - 2 > s, b[end - 1] == 93, b[end - 2] == 34 || b[end - 2] == 39 { end -= 2 } // env["TOKEN"]
            var start = end
            while start > s, end - start <= 128, isWordByte(b[start - 1]) { start -= 1 }
            guard end - start >= 3, end - start <= 128 else { return nil }
            if isSetter {
                guard end - start > 6, b[start] | 0x20 == 115, b[start + 1] == 101, b[start + 2] == 116 else { return nil } // set
                start += 3
            }
            let name = start..<end
            return isSensitiveKey(name) && (isStrong(name) || !isProseLabel(name)) && endsInSecretWord(name) ? name : nil
        }

        func endsInSecretWord(_ name: Range<Int>) -> Bool {
            let word = SecretNames.variableParts(String(decoding: UnsafeBufferPointer(start: b + name.lowerBound, count: name.count), as: UTF8.self)).last ?? ""
            return SecretNames.variableWords.contains(word) || SecretNames.variableEndings.contains { word.hasSuffix($0) }
        }

        func closingTriple(_ quote: UInt8, _ from: Int, _ e: Int) -> Int? {
            var i = from
            while i + 2 < e {
                if b[i] == 92 { i += 2; continue }
                if b[i] == quote, b[i + 1] == quote, b[i + 2] == quote { return i }
                i += 1
            }
            return nil
        }

        /// A literal's content unless it is no secret: empty, a reference, the name itself
        /// (`case apiKey = "api_key"`), another name (`tokenKey = "auth_token"`) or a scheme alone.
        func literalValue(_ r: Range<Int>, name: Range<Int>) -> Range<Int>? {
            let v = skipScheme(r.lowerBound, r.upperBound)
            guard let r = checked(v..<r.upperBound) else { return nil }
            if sameLetters(r, name) { return nil }
            if r.allSatisfy({ (b[$0] | 0x20 >= 97 && b[$0] | 0x20 <= 122) || b[$0] == 95 || b[$0] == 45 || b[$0] == 46 || b[$0] == TurkishNames.mark }), isSensitive(r) { return nil }
            return r
        }

        /// The same letters and digits, case and separators aside (`apiKey`, `api_key`).
        func sameLetters(_ x: Range<Int>, _ y: Range<Int>) -> Bool {
            var i = x.lowerBound, j = y.lowerBound
            while true {
                while i < x.upperBound, !isAlphanumeric(b[i]) { i += 1 }
                while j < y.upperBound, !isAlphanumeric(b[j]) { j += 1 }
                if i == x.upperBound || j == y.upperBound { return i == x.upperBound && j == y.upperBound }
                if b[i] | 0x20 != b[j] | 0x20 { return false }
                i += 1; j += 1
            }
        }

        /// `("API_TOKEN", "value")`, `["--password", "value"]`,
        /// `[Environment]::SetEnvironmentVariable("OPENAI_API_KEY", "value", "User")`: the string after
        /// a quoted sensitive name and a comma. Only names that look like a variable, a flag or a
        /// header (`_`, `-`, `.`, upper case, `Authorization`), so `("Password", "Parola")` stays.
        mutating func pairValue(name r: Range<Int>, after: Int, _ e: Int) -> Int? {
            guard r.count >= 3, r.count <= 128 else { return nil }
            var p = skipSpaces(after, e)
            guard p < e, b[p] == 44 else { return nil }
            p = skipSpaces(p + 1, e)
            guard p < e, b[p] == 34 || b[p] == 39 else { return nil }
            guard r.allSatisfy({ isNameByte(b[$0]) }) else { return nil }
            var first = r.lowerBound
            while first < r.upperBound, b[first] == 45 { first += 1 }
            let name = first..<r.upperBound
            guard !name.isEmpty else { return nil }
            let looksLikeName = first > r.lowerBound || name.contains { b[$0] == 95 || b[$0] == 45 || b[$0] == 46 }
                || name.allSatisfy { !(b[$0] >= 97 && b[$0] <= 122) }
                || (name.count == 13 && hasPrefix(Array("authorization".utf8), at: first, r.upperBound, caseInsensitive: true))
            guard looksLikeName, isSensitiveName(name) else { return nil }
            guard let close = closing(b[p], p + 1, e) else { return nil }
            if let value = literalValue(p + 1..<close, name: name) { add(value) }
            return close + 1
        }

        /// `<password>value</password>` in a log or plain text: the element's text, for the names
        /// `XMLMasking` hides. Returns where scanning goes on.
        mutating func element(_ lt: Int, _ e: Int) -> Int? {
            guard lt + 1 < e, (b[lt + 1] | 0x20) >= 97, (b[lt + 1] | 0x20) <= 122 else { return nil }
            var j = lt + 1
            while j < e, j - lt <= 64, isNameByte(b[j]) || b[j] == 58 { j += 1 }
            guard j > lt + 1, j < e, b[j] == 62 else { return nil }
            let buf = UnsafeBufferPointer(start: b + lt + 1, count: j - lt - 1)
            guard elementMemo.answer(buf, { SecretNames.isSecretName(String(decoding: buf, as: UTF8.self)) }) else { return nil }
            let name = String(decoding: buf, as: UTF8.self)
            let content = j + 1
            let closeTag = Array("</\(name)>".utf8)
            let limit = min(e, content + 1024)
            guard content < limit, let hit = memmem(b + content, limit - content, closeTag, closeTag.count) else { return nil }
            let close = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
            let r = content..<close
            if !r.allSatisfy({ isSpace(b[$0]) }), let r = checked(r) { add(r) }
            return close + closeTag.count
        }

        /// The password of a `name:password` value that starts after `from` (quoted or not).
        mutating func userPassword(_ from: Int, _ e: Int) {
            var v = skipSpaces(from, e)
            if v < e, b[v] == 34 || b[v] == 39 { v += 1 }
            var j = v
            while j < e, !isSpace(b[j]), b[j] != 34, b[j] != 39 { j += 1 }
            if let colon = firstIndex(of: 58, v, j), colon + 1 < j, !isReference(colon + 1..<j) { add(colon + 1..<j) }
        }

        /// Range of the value that starts at `from`; `next` is where scanning goes on; `open` is a
        /// quote that is not closed on this line (92: an unquoted value continued with a backslash).
        /// `strongOnly`: a prose label whose value has a space is hidden only for a strong name.
        func value(after from: Int, _ e: Int, outerQuote: UInt8, style: ValueStyle, strongOnly: Range<Int>? = nil) -> (range: Range<Int>?, next: Int, open: UInt8) {
            var v = from
            while v < e, isSpace(b[v]) { v += 1 }
            guard v < e else { return (nil, v, 0) }
            let c = b[v]
            if c == 34 || c == 39 || (c == 96 && style != .colon) {
                if c == outerQuote { return (nil, v, 0) }                      // 'KEY=' : empty value, the quote closes
                guard let close = closing(c, v + 1, e) else { return (v + 1..<e, e, c) }
                return (checked(v + 1..<close), close + 1, 0)
            }
            if style == .colon || style == .line {
                // "Authorization: Bearer xyz", "password: xyz", "password = a b c": up to the end of
                // the line or the quote that closes the string around the pair. The scheme word stays.
                let start = skipScheme(v, e)
                var end = start
                while end < e, outerQuote == 0 || b[end] != outerQuote { end += 1 }
                end = trimEnd(start, end)
                if let name = strongOnly, (start..<end).contains(where: { isSpace(b[$0]) }), !isStrong(name) {
                    return (nil, end, 0)                                       // `Key: press Enter to continue`
                }
                return (checked(start..<end), end, 0)
            }
            if c == 36, v + 1 < e, b[v + 1] == 40 {                         // $( ... )
                var depth = 0, j = v + 1
                while j < e {
                    if b[j] == 40 { depth += 1 } else if b[j] == 41 { depth -= 1; if depth == 0 { return (v..<j + 1, j + 1, 0) } }
                    j += 1
                }
                return (v..<e, e, 0)
            }
            v = skipScheme(v, e)                                               // `Authorization=Bearer x`
            var j = v
            var depth = 0
            while j < e {
                let d = b[j]
                if isSpace(d) || d == 59 || d == 38 || d == 124 || d == 41 || d == 60 { break }
                if style == .json, d == 44 || d == 125 || d == 93 { break }
                if d == 123 || d == 91 { depth += 1 } else if d == 125 || d == 93 { if depth == 0 { break }; depth -= 1 }
                if d == 92 {
                    if j + 1 == e, style == .word { return (checked(v..<e), e, 92) } // goes on in the next line
                    j += 2; continue
                }
                if d == 34 || d == 39 || d == 96 {
                    if d == outerQuote { break }                               // alias x='... KEY=value'
                    guard let close = closing(d, j + 1, e) else { j = e; break }
                    j = close + 1
                    continue
                }
                j += 1
            }
            j = min(j, e)
            return (checked(v..<j), j, 0)
        }

        /// After `Bearer `, `Basic `, `Token `, `Digest ` (the scheme word stays readable).
        func skipScheme(_ v: Int, _ e: Int) -> Int {
            for scheme in CredentialMasking.authSchemes where hasPrefix(scheme, at: v, e, caseInsensitive: true) {
                return skipSpaces(v + scheme.count, e)
            }
            return v
        }

        /// The range, unless it is empty, a reference, the mask already or a yes/no word.
        func checked(_ r: Range<Int>) -> Range<Int>? {
            guard !r.isEmpty, !isReference(r), !isMask(r) else { return nil }
            if r.count <= 5, CredentialMasking.harmlessValues.contains(String(decoding: UnsafeBufferPointer(start: b + r.lowerBound, count: r.count), as: UTF8.self).lowercased()) {
                return nil
            }
            return r
        }

        func isMask(_ r: Range<Int>) -> Bool {
            let m = CredentialMasking.maskBytes
            return r.count == m.count && memcmp(b + r.lowerBound, m, m.count) == 0
        }

        /// `--password value`, `--api-key value` (the `=` form is an assignment): the next word when
        /// the flag name is sensitive. Returns where scanning goes on.
        mutating func flag(_ i: Int, _ e: Int, outerQuote: UInt8) -> Int {
            var j = i + 2
            while j < e, isNameByte(b[j]) { j += 1 }
            guard j > i + 2, j < e, isSpace(b[j]), isSensitive(i + 2..<j) else { return j }
            let v = skipSpaces(j, e)
            guard v < e, b[v] != 45 else { return v }
            let result = value(after: v, e, outerQuote: outerQuote, style: .word)
            if let r = result.range { add(r) }
            return max(v + 1, result.next)
        }

        /// Command lines anywhere: `sshpass -p value`, `curl -u user:password` / `--user`,
        /// `mysql -pvalue`, `security add-generic-password … -w value`, `docker login … -p value`,
        /// `gh auth login --with-token <<< value`, `echo value | docker login --password-stdin`.
        /// Each line is looked at once per rule, so an endless line stays linear.
        mutating func commandLineCredentials() {
            for at in everywhere(CredentialMasking.kSshpass) {
                let v = skipSpaces(at + CredentialMasking.kSshpass.count, n)
                var j = v
                while j < n, !isSpace(b[j]), b[j] != 10, b[j] != 13 { j += 1 }
                if j > v, !isReference(v..<j) { add(v..<j) }
            }
            for flag in [CredentialMasking.kCurlUser, CredentialMasking.kCurlLongUser] {
                for at in everywhere(flag) {
                    var v = skipSpaces(at + flag.count, n)
                    if v < n, b[v] == 34 || b[v] == 39 { v += 1 }
                    var j = v
                    while j < n, !isSpace(b[j]), b[j] != 10, b[j] != 13, b[j] != 34, b[j] != 39 { j += 1 }
                    guard let colon = firstIndex(of: 58, v, j), colon + 1 < j, !isReference(colon + 1..<j) else { continue }
                    // `docker run -u 1000:1000` names a user and a group.
                    if !(v..<j).allSatisfy({ $0 == colon || (b[$0] >= 48 && b[$0] <= 57) }) { add(colon + 1..<j) }
                }
            }
            // `mysql -uroot -pSECRET`: the password glued to -p (`-p name` names a database).
            for word in CredentialMasking.mysqlWords {
                for line in lines(containing: word) {
                    for at in offsets(CredentialMasking.kAttachedP, line.lowerBound, line.upperBound) {
                        let v = at + 3
                        guard v < line.upperBound, !isSpace(b[v]) else { continue }
                        add(wordRange(v, line.upperBound))
                    }
                }
            }
            for line in lines(containing: CredentialMasking.kSecurityAdd) {
                for at in offsets(CredentialMasking.kSpacedW, line.lowerBound, line.upperBound) { nextWord(at + 4, line.upperBound) }
            }
            for line in lines(containing: CredentialMasking.kLogin) where CredentialMasking.loginTools.contains(where: { !offsets($0, line.lowerBound, line.upperBound).isEmpty }) {
                for at in offsets(CredentialMasking.kSpacedP, line.lowerBound, line.upperBound) { nextWord(at + 4, line.upperBound) }
            }
            for line in lines(containing: CredentialMasking.kRedis) {
                for at in offsets(CredentialMasking.kSpacedA, line.lowerBound, line.upperBound) { nextWord(at + 4, line.upperBound) }
            }
            for line in lines(containing: CredentialMasking.kHereString) where hasSensitiveFlag(line) {
                for at in offsets(CredentialMasking.kHereString, line.lowerBound, line.upperBound) { nextWord(at + 3, line.upperBound) }
            }
            for line in lines(containing: CredentialMasking.kStdin) where hasSensitiveFlag(line) {
                let start = skipSpaces(line.lowerBound, line.upperBound)
                if hasPrefix(CredentialMasking.kEcho, at: start, line.upperBound, caseInsensitive: false) { nextWord(start + 5, line.upperBound) }
            }
            guard mode != .code, mode != .data else { return }
            // curl's config file: `user = name:password` (the line holds no sensitive name).
            for line in lines(containing: CredentialMasking.kUser) {
                var p = skipSpaces(line.lowerBound, line.upperBound)
                while p < line.upperBound, b[p] == 45 { p += 1 }
                if hasPrefix(Array("proxy-".utf8), at: p, line.upperBound, caseInsensitive: false) { p += 6 }
                guard hasPrefix(CredentialMasking.kUser, at: p, line.upperBound, caseInsensitive: false), p + 4 < line.upperBound else { continue }
                let c = b[p + 4]
                guard isSpace(c) || c == 61 || c == 58 else { continue }
                var v = skipSpaces(p + 4, line.upperBound)
                if v < line.upperBound, b[v] == 61 || b[v] == 58 { v += 1 }
                userPassword(v, line.upperBound)
            }
        }

        /// SQL: `IDENTIFIED BY 'x'`, `IDENTIFIED WITH plugin BY 'x'`, `IDENTIFIED BY x` (Oracle),
        /// `PASSWORD 'x'`, `PASSWORD('x')`.
        mutating func sqlPasswords() {
            for word in CredentialMasking.sqlIdentified {
                for at in everywhere(word) {
                    let limit = min(n, at + 128)
                    var p = at + word.count
                    // Up to the word BY; a statement ends before it.
                    var found = false
                    while p < limit, b[p] != 59 {
                        while p < limit, isSpace(b[p]) || b[p] == 10 { p += 1 }
                        let start = p
                        while p < limit, isWordByte(b[p]) { p += 1 }
                        if p == start { break }
                        if p - start == 2, b[start] | 0x20 == 98, b[start + 1] | 0x20 == 121 { found = true; break }
                    }
                    guard found else { continue }
                    while p < n, isSpace(b[p]) || b[p] == 10 { p += 1 }
                    if hasPrefix(CredentialMasking.kPassword, at: p, n, caseInsensitive: true) { p = skipSpaces(p + 9, n) }
                    guard p < n else { continue }
                    let end = endOfValueLine(p)
                    if b[p] == 34 || b[p] == 39 {
                        if let r = checked(p + 1..<(closing(b[p], p + 1, end) ?? end)) { add(r) }
                    } else if isUserStatement(before: at), !CredentialMasking.sqlWords.contains(where: { hasPrefix($0, at: p, n, caseInsensitive: true) }) {
                        add(wordRange(p, end))                                 // not "a request identified by its id"
                    }
                }
            }
            for word in CredentialMasking.sqlPassword {
                for at in everywhere(word) where at == 0 || !isNameByte(b[at - 1]) {
                    let v = at + word.count, end = endOfValueLine(v)
                    if let r = checked(v..<(closing(39, v, end) ?? end)) { add(r) }
                }
            }
            sqlPasswordOnNextLine()
        }

        /// `PASSWORD` at the end of a line, the literal on the next one.
        private mutating func sqlPasswordOnNextLine() {
            for word in CredentialMasking.sqlPasswordEnds {
                for at in everywhere(word) where at == 0 || !isNameByte(b[at - 1]) {
                    let v = skipSpaces(at + word.count, n)
                    guard v < n, b[v] == 39 else { continue }
                    let end = endOfValueLine(v + 1)
                    if let r = checked(v + 1..<(closing(39, v + 1, end) ?? end)) { add(r) }
                }
            }
        }

        /// End of the line, or of the first 4 KB of an endless one.
        private func endOfValueLine(_ p: Int) -> Int {
            let limit = min(n, p + 4096)
            return firstIndex(of: 10, p, limit) ?? limit
        }

        /// `CREATE USER name `, `ALTER ROLE name ` right before `at`.
        func isUserStatement(before at: Int) -> Bool {
            var p = at
            func word() -> Range<Int> {
                while p > 0, isSpace(b[p - 1]) || b[p - 1] == 10 { p -= 1 }
                let end = p
                while p > 0, at - p < 200, !isSpace(b[p - 1]), b[p - 1] != 10 { p -= 1 }
                return p..<end
            }
            _ = word()                                                         // the name
            let kind = word()
            return ["user", "role"].contains { kind.count == 4 && hasPrefix(Array($0.utf8), at: kind.lowerBound, n, caseInsensitive: true) }
        }

        /// The lines (without the line break) that contain `needle`, each once.
        func lines(containing needle: [UInt8]) -> [Range<Int>] {
            var out: [Range<Int>] = []
            var done = 0
            for at in everywhere(needle) where at >= done {
                var s = at
                while s > done, b[s - 1] != 10 { s -= 1 }
                let nl = firstIndex(of: 10, at, n) ?? n
                var e = nl
                if e > s, b[e - 1] == 13 { e -= 1 }
                out.append(s..<e)
                done = nl + 1
            }
            return out
        }

        /// A `--flag` on the line whose name is sensitive (`--with-token`, `--password-stdin`).
        func hasSensitiveFlag(_ line: Range<Int>) -> Bool {
            offsets(CredentialMasking.kFlag, line.lowerBound, line.upperBound).contains { at in
                var j = at + 3
                while j < line.upperBound, isNameByte(b[j]) { j += 1 }
                return j > at + 3 && isSensitive(at + 3..<j)
            }
        }

        /// Hides the word (or quoted string) after `from` unless it is a flag or a reference.
        mutating func nextWord(_ from: Int, _ e: Int) {
            let v = skipSpaces(from, e)
            guard v < e, b[v] != 45 else { return }
            if b[v] == 34 || b[v] == 39 {
                guard let close = closing(b[v], v + 1, e) else { add(v + 1..<e); return }
                if let r = checked(v + 1..<close) { add(r) }
                return
            }
            add(wordRange(v, e))
        }

        /// The unquoted word at `v` (up to a space, quote, `;`, `|`, `&`, `)`), unless it is a reference.
        func wordRange(_ v: Int, _ e: Int) -> Range<Int> {
            var j = v
            while j < e, !isSpace(b[j]), b[j] != 34, b[j] != 39, b[j] != 59, b[j] != 124, b[j] != 38, b[j] != 41 { j += 1 }
            return checked(v..<j) ?? v..<v
        }

        /// netrc syntax: `password <value>` (also `passwd`, `account`) on a line that names a
        /// `machine`, `default` or `login`, or as a line of its own (`password <value>`).
        mutating func netrc(_ start: Int, _ e: Int) {
            let c = b[start]
            guard c == 112 || c == 109 || c == 100 || memchr(b + start, 108, e - start) != nil else { return } // p m d, or an "l"
            for word in [CredentialMasking.kPassword, CredentialMasking.kPasswd] where hasPrefix(word, at: start, e, caseInsensitive: false) {
                let v = skipSpaces(start + word.count, e)
                var j = v
                while j < e, !isSpace(b[j]) { j += 1 }
                if j > v, skipSpaces(j, e) == e { add(v..<j) }
                return
            }
            guard hasPrefix(CredentialMasking.kMachine, at: start, e, caseInsensitive: false)
                    || hasPrefix(CredentialMasking.kDefault, at: start, e, caseInsensitive: false)
                    || !offsets(CredentialMasking.kLogin, start, e).isEmpty else { return }
            for word in CredentialMasking.netrcWords {
                for at in offsets(word, start, e) {
                    let v = skipSpaces(at + word.count, e)
                    var j = v
                    while j < e, !isSpace(b[j]) { j += 1 }
                    if j > v { add(v..<j) }
                }
            }
        }

        /// redis.conf: `requirepass value`, `masterauth value`, `sentinel auth-pass name value` as the
        /// whole line, so a sentence about the setting stays.
        mutating func redis(_ start: Int, _ e: Int) {
            guard !isProse, [114, 109, 115].contains(b[start] | 0x20),
                  let word = CredentialMasking.redisWords.first(where: { hasPrefix($0, at: start, e, caseInsensitive: true) }) else { return }
            var v = skipSpaces(start + word.count, e)
            guard v > start + word.count else { return }
            if word.count == 18 { while v < e, !isSpace(b[v]) { v += 1 }; v = skipSpaces(v, e) } // the name of the master
            var j = v
            while j < e, !isSpace(b[j]) { j += 1 }
            guard j > v, skipSpaces(j, e) == e else { return }
            if j - v >= 2, b[v] == 34 || b[v] == 39, b[j - 1] == b[v] { v += 1; j -= 1 }
            if let r = checked(v..<j) { add(r) }
        }

        /// Terraform: `variable "db_password" { default = "x" }`, `output "db_password" { value = "x" }`.
        /// The name is on another line than the value.
        mutating func terraformBlocks() {
            for (word, argument) in CredentialMasking.terraformBlocks {
                for at in everywhere(word) {
                    let name = at + word.count..<(firstIndex(of: 34, at + word.count, min(n, at + word.count + 128)) ?? at + word.count)
                    guard !name.isEmpty, isSensitiveKey(name) else { continue }
                    var p = name.upperBound + 1
                    let limit = min(n, p + 4096)
                    while p < limit, isSpace(b[p]) || b[p] == 10 { p += 1 }
                    guard p < limit, b[p] == 123 else { continue }
                    var depth = 0
                    while p < limit {
                        switch b[p] {
                        case 34: p = (closing(34, p + 1, limit) ?? limit) + 1; continue
                        case 35: p = firstIndex(of: 10, p, limit) ?? limit; continue
                        case 123: depth += 1
                        case 125: depth -= 1
                        case argument[0] where depth == 1 && !isNameByte(b[p - 1]) && hasPrefix(argument, at: p, limit, caseInsensitive: false):
                            var v = skipSpaces(p + argument.count, limit)
                            guard v < limit, b[v] == 61 else { break }
                            v = skipSpaces(v + 1, limit)
                            if v < limit, b[v] == 34 {
                                let end = closing(34, v + 1, limit) ?? limit
                                if let r = checked(v + 1..<end) { add(r) }
                                p = v
                                continue
                            }
                            if let r = heredoc(v, limit) { add(r); p = r.upperBound; continue }
                        default: break
                        }
                        if depth == 0 { break }
                        p += 1
                    }
                }
            }
        }

        func startsHeredoc(_ from: Int, _ e: Int) -> Bool {
            let p = skipSpaces(from, e)
            return p + 2 < e && b[p] == 60 && b[p + 1] == 60
        }

        /// Terraform: `{ name = "DB_PASSWORD", value = "x" }`, Helm's `set { name = "auth.password" … value = "x" }`.
        mutating func namedValues() {
            for at in everywhere(CredentialMasking.kValue) where at > 0 && !isNameByte(b[at - 1]) {
                var v = skipSpaces(at + CredentialMasking.kValue.count, n)
                guard v < n, b[v] == 61 else { continue }
                v = skipSpaces(v + 1, n)
                guard v < n, b[v] == 34 else { continue }
                // Back over `name = "…"`, a comma and a line break.
                let first = max(0, at - 256)
                var p = at
                while p > first, isSpace(b[p - 1]) || b[p - 1] == 10 || b[p - 1] == 44 { p -= 1 }
                guard p > first, b[p - 1] == 34, let open = lastIndex(of: 34, first, p - 1), isSensitiveKey(open + 1..<p - 1) else { continue }
                p = open
                while p > first, isSpace(b[p - 1]) { p -= 1 }
                guard p > first, b[p - 1] == 61 else { continue }
                p -= 1
                while p > first, isSpace(b[p - 1]) { p -= 1 }
                guard p - 4 >= first, hasPrefix(CredentialMasking.kName, at: p - 4, n, caseInsensitive: false), p - 4 == 0 || !isNameByte(b[p - 5]) else { continue }
                if let r = checked(v + 1..<(closing(34, v + 1, endOfValueLine(v)) ?? endOfValueLine(v))) { add(r) }
            }
        }

        /// The lines of a heredoc that starts at `v` (`<<EOF`, `<<-EOF`, `<<~EOF`, PHP's `<<<EOF`), up to
        /// its end word. The whole rest when the end is missing.
        func heredoc(_ v: Int, _ e: Int) -> Range<Int>? {
            guard v + 3 < e, b[v] == 60, b[v + 1] == 60 else { return nil }
            var p = v + 2
            while p < e, [60, 45, 126, 34, 39].contains(b[p]) { p += 1 }
            let word = p
            while p < e, isWordByte(b[p]) { p += 1 }
            guard p > word, !isDigit(b[word]), let nl = firstIndex(of: 10, p, e) else { return nil }
            let end = Array(UnsafeBufferPointer(start: b + word, count: p - word))
            var line = nl + 1
            while line < e {
                let start = skipSpaces(line, e)
                if hasPrefix(end, at: start, e, caseInsensitive: false), start + end.count == e || !isWordByte(b[start + end.count]) { break }
                guard let next = firstIndex(of: 10, line, e) else { line = e; break }
                line = next + 1
            }
            let last = min(line, e)
            guard last > nl + 1 else { return nil }
            return nl + 1..<(b[last - 1] == 10 ? last - 1 : last)
        }

        func isDigit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }

        /// Assignments without "=", NAME sensitive, at the start of a line: `setenv NAME value`,
        /// `set [-opts] NAME value` (fish, csh), `launchctl setenv NAME value`, Windows
        /// `setx NAME value`, Dockerfile `ENV NAME value`, fish's `SETUVAR [--export] NAME:value`.
        func keywordValue(_ start: Int, _ e: Int) -> Range<Int>? {
            var p = start
            switch b[p] {
            case 83, 69:                                                       // S E
                if let r = fishUniversal(p, e) { return r }
                guard hasPrefix(CredentialMasking.kEnv, at: p, e, caseInsensitive: false) else {
                    return hasPrefix(CredentialMasking.kSetx, at: p, e, caseInsensitive: true) ? setx(p, e) : nil
                }
                p = skipSpaces(p + 4, e)
                let nameStart = p
                while p < e, isNameByte(b[p]) { p += 1 }
                guard p > nameStart, p < e, isSpace(b[p]), isSensitive(nameStart..<p) else { return nil }
                let v = skipSpaces(p, e)
                guard v < e else { return nil }
                return checked(v..<trimEnd(v, e))
            case 108, 115:                                                     // l s
                if hasPrefix(CredentialMasking.kSetx, at: p, e, caseInsensitive: false) { return setx(p, e) }
                if hasPrefix(CredentialMasking.kLaunchctl, at: p, e, caseInsensitive: false) { p = skipSpaces(p + 10, e) }
                if hasPrefix(CredentialMasking.kSetenv, at: p, e, caseInsensitive: false) { p = skipSpaces(p + 7, e) }
                else if hasPrefix(CredentialMasking.kSet, at: p, e, caseInsensitive: false) {
                    p = skipSpaces(p + 4, e)
                    while p < e, b[p] == 45 { while p < e, !isSpace(b[p]) { p += 1 }; p = skipSpaces(p, e) }
                } else { return nil }
            default:
                return nil
            }
            let nameStart = p
            while p < e, isNameByte(b[p]) { p += 1 }
            guard p > nameStart, p < e, isSpace(b[p]) else { return nil }
            let v = skipSpaces(p, e)
            guard v < e, b[v] != 61 else { return nil }                            // csh `set name = value`: an assignment
            let end = trimEnd(v, e)
            guard end > v, isSensitive(nameStart..<p), !isReference(v..<end) else { return nil }
            return v..<end
        }

        /// `setx NAME value [/M]` (quoted or not).
        func setx(_ start: Int, _ e: Int) -> Range<Int>? {
            var p = skipSpaces(start + 5, e)
            while p < e, b[p] == 47 { while p < e, !isSpace(b[p]) { p += 1 }; p = skipSpaces(p, e) }
            let nameStart = p
            while p < e, isNameByte(b[p]) { p += 1 }
            guard p > nameStart, p < e, isSpace(b[p]), isSensitive(nameStart..<p) else { return nil }
            return value(after: p, e, outerQuote: 0, style: .word).range
        }

        /// fish_variables: `SETUVAR [--export] NAME:value`, `SET NAME:value`, `SET_EXPORT NAME:value`;
        /// the value runs to the end of the line (fish escapes its spaces).
        func fishUniversal(_ start: Int, _ e: Int) -> Range<Int>? {
            guard let word = CredentialMasking.fishWords.first(where: { hasPrefix($0, at: start, e, caseInsensitive: false) }) else { return nil }
            var p = start + word.count
            if hasPrefix(CredentialMasking.kExport, at: p, e, caseInsensitive: false) { p += CredentialMasking.kExport.count }
            let nameStart = p
            while p < e, isWordByte(b[p]) { p += 1 }
            guard p > nameStart, p < e, b[p] == 58, isSensitive(nameStart..<p) else { return nil }
            return checked(p + 1..<trimEnd(p + 1, e))
        }

        // MARK: Bytes

        /// Where one of `CredentialMasking.words` (or any other word) stands in the text, in order.
        func everywhere(_ word: [UInt8]) -> [Int] {
            if !wordPositions.isEmpty, let k = CredentialMasking.wordIndex[word] { return wordPositions[k] }
            return offsets(word)
        }

        func offsets(_ needle: [UInt8], _ from: Int = 0, _ to: Int? = nil) -> [Int] {
            let end = to ?? n
            var result: [Int] = []
            var start = from
            needle.withUnsafeBufferPointer { p in
                while start < end, let hit = memmem(b + start, end - start, p.baseAddress, p.count) {
                    let at = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
                    result.append(at)
                    start = at + 1
                }
            }
            return result
        }

        func firstIndex(of c: UInt8, _ s: Int, _ e: Int) -> Int? {
            guard s < e, let hit = memchr(b + s, Int32(c), e - s) else { return nil }
            return UnsafeRawPointer(hit) - UnsafeRawPointer(b)
        }

        func lastIndex(of c: UInt8, _ s: Int, _ e: Int) -> Int? {
            var i = e
            while i > s { i -= 1; if b[i] == c { return i } }
            return nil
        }

        /// Next unescaped `quote` from `from` on the line (a backslash escapes nothing in single quotes).
        func closing(_ quote: UInt8, _ from: Int, _ e: Int) -> Int? {
            var i = from
            while i < e {
                if b[i] == 92, quote != 39 { i += 2; continue }
                if b[i] == quote { return i }
                i += 1
            }
            return nil
        }

        /// First byte of the line after indentation, comment marks and `export`/`declare`/... words.
        func firstWord(_ s: Int, _ e: Int) -> Int {
            var p = s
            while p < e {
                if isSpace(b[p]) || b[p] == 35 || b[p] == 59 { p += 1; continue }
                if b[p] == 47, p + 1 < e, b[p + 1] == 47 { p += 2; continue }
                break
            }
            guard p < e, b[p] == 101 || b[p] == 100 || b[p] == 116 || b[p] == 114 || b[p] == 108 else { return p } // e d t r l
            for word in CredentialMasking.leadingWords where hasPrefix(word, at: p, e, caseInsensitive: false) {
                p = skipSpaces(p + word.count, e)
                while p < e, b[p] == 45 { while p < e, !isSpace(b[p]) { p += 1 }; p = skipSpaces(p, e) }
                break
            }
            return p
        }

        /// True when the word before `p` is `set` (csh `set name = value`).
        func previousWordIsSet(_ p: Int, _ s: Int) -> Bool {
            var end = p
            while end > s, isSpace(b[end - 1]) { end -= 1 }
            guard end - s >= 3, b[end - 3] == 115, b[end - 2] == 101, b[end - 1] == 116 else { return false }
            return end - 3 == s || isSpace(b[end - 4])
        }

        func hasPrefix(_ t: [UInt8], at p: Int, _ e: Int, caseInsensitive: Bool) -> Bool {
            guard p + t.count <= e else { return false }
            for k in 0..<t.count {
                let c = b[p + k]
                if c != t[k], !(caseInsensitive && c | 0x20 == t[k]) { return false }
            }
            return true
        }

        /// `$NAME`, `${NAME}`, `%NAME%`, `<placeholder>`, `{{ value }}`, `{name}`, `%s`: not a secret.
        func isReference(_ r: Range<Int>) -> Bool {
            guard r.count >= 2 else { return false }
            let first = b[r.lowerBound], last = b[r.upperBound - 1]
            if first == 36 {
                let second = b[r.lowerBound + 1]
                if second == 123 { return References.isWhole(r, b, isHarmless: isReference) }
                if second == 36, r.count > 2, b[r.lowerBound + 2] != 36 { return isReference(r.lowerBound + 1..<r.upperBound) } // compose writes `$$NAME`
                return !(second >= 48 && second <= 57) && (r.lowerBound + 1..<r.upperBound).allSatisfy { isWordByte(b[$0]) }
            }
            if first == 60, last == 62 { return true }
            if first == 123, r.count >= 4, b[r.lowerBound + 1] == 123, last == 125 { return References.isWhole(r, b, isHarmless: isReference) }
            if first == 123, last == 125, r.count >= 3, (r.lowerBound + 1..<r.upperBound - 1).allSatisfy({ isNameByte(b[$0]) || b[$0] == 58 }) { return true }
            if first == 37 {
                if last == 37, r.count >= 3, (r.lowerBound + 1..<r.upperBound - 1).allSatisfy({ isWordByte(b[$0]) }) { return true } // %DB_PASSWORD%
                // printf conversions: %s, %@, %d, %1$s, %lu.
                guard r.count <= 5, (last | 0x20 >= 97 && last | 0x20 <= 122) || last == 64 else { return false }
                return (r.lowerBound + 1..<r.upperBound - 1).allSatisfy { let c = b[$0]; return (c >= 48 && c <= 57) || c == 36 || c == 46 || c == 108 || c == 104 || c == 113 || c == 122 || c == 45 }
            }
            return false
        }

        func trimEnd(_ s: Int, _ e: Int) -> Int {
            var end = e
            while end > s, isSpace(b[end - 1]) || b[end - 1] == 59 || b[end - 1] == 44 { end -= 1 }
            return end
        }

        func skipSpaces(_ i: Int, _ e: Int) -> Int {
            var p = i
            while p < e, isSpace(b[p]) { p += 1 }
            return p
        }

        func isMixed(_ s: Int, _ e: Int) -> Bool {
            var letter = false, digit = false
            var i = s
            while i < e {
                let c = b[i]
                if c >= 48 && c <= 57 { digit = true } else if (c | 0x20) >= 97 && (c | 0x20) <= 122 { letter = true }
                if letter && digit { return true }
                i += 1
            }
            return false
        }

        @inline(__always) func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }
        @inline(__always) func isWordByte(_ c: UInt8) -> Bool { (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 }
        @inline(__always) func isNameByte(_ c: UInt8) -> Bool { isWordByte(c) || c == 45 || c == 46 || c == TurkishNames.mark }
        @inline(__always) func isAlphanumeric(_ c: UInt8) -> Bool { (c >= 48 && c <= 57) || (c | 0x20 >= 97 && c | 0x20 <= 122) }
        /// What may stand before a name: start of a word, shell punctuation, quotes, `//` of an
        /// npmrc, `>` of a tag, `?` of a query string, `*` of Markdown emphasis.
        func isBoundary(_ c: UInt8) -> Bool {
            switch c {
            case 32, 9, 59, 38, 124, 40, 123, 91, 44, 34, 39, 96, 35, 58, 47, 36, 62, 63, 42: return true
            default: return false
            }
        }
        func isURLStop(_ c: UInt8) -> Bool { c <= 32 || c == 34 || c == 39 || c == 60 || c == 62 || c == 96 || c == 92 || c == 41 }
    }
}
