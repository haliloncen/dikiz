import Foundation
import SecretSniff

/// Secret masking shared by HAR, tfstate, profiles, VPN configs and table cells.
/// Names decide first, then the shape of the value, then credentials inside URLs and
/// `name=value` text. When in doubt a value is masked: too much is a nuisance, too little a leak.
public enum Masking {
    /// What a masked value is replaced with.
    public static let mask = "••••••"

    // MARK: Names

    /// URL parameters that carry a credential although the name alone would be harmless elsewhere
    /// (OAuth `code`, Google-style `key`, SAML and CAS messages, one-time codes in mail links).
    static let secretParameters: Set<String> = [
        "code", "key", "samlart", "assertion", "clientassertion", "ticket", "wresult", "authcode", "codeverifier", "devicecode",
        "usercode", "oobcode", "otc", "hmac", "verificationcode", "confirmationcode", "activationcode", "resetcode", "invitecode",
    ]

    /// Lower case without diacritics ("ŞİFRE" -> "sifre"); `SecretNames.fold`.
    static func fold(_ s: String) -> String { SecretNames.fold(s) }

    /// Folded name with letters and digits only ("X-Api-Key" -> "xapikey"); `SecretNames.normalise`.
    static func normalise(_ name: String) -> String { SecretNames.normalise(name) }

    /// True if a field/key/header name suggests a secret value. The rule lives in SecretSniff
    /// (`SecretNames`) so the text masks of property lists use exactly the same one.
    public static func isSecretName(_ name: String) -> Bool { SecretNames.isSecretName(name) }

    /// True if a URL or form parameter name suggests a secret value.
    public static func isSecretParameter(_ name: String) -> Bool {
        isSecretName(name) || secretParameters.contains(normalise(name))
    }

    /// Splits "PreSharedKey", "api_key", "x-api-key" into folded lower-case words; `SecretNames.words`.
    static func words(_ name: String) -> [String] { SecretNames.words(name) }

    /// Table columns whose cells are masked. Narrower than `isSecretName`, because "token", "session"
    /// or "pin" are ordinary column names in datasets; meant for password-manager and key exports.
    public static func isSecretColumn(_ header: String) -> Bool {
        let n = normalise(header)
        for f in ["password", "passwd", "passphrase", "passwort", "kennwort", "contrasena", "motdepasse", "sifre", "parola", "totp", "otpauth",
                  "clientsecret", "secretkey", "secretaccesskey", "apikey", "privatekey", "accesstoken", "refreshtoken", "authtoken",
                  "recoverycode", "backupcode", "seedphrase", "mnemonic"] where n.contains(f) { return true }
        // Whole words: "secretary" and "footprint" are ordinary columns.
        return words(header).contains { ["pwd", "pass", "secret", "secrets", "otp", "cvv", "cvc"].contains($0) }
    }

    // MARK: Values

    /// True if a value itself looks like a credential (PEM key, AWS key id, JWT, API token, long
    /// high-entropy string); `SecretValues.looksSecretValue`, shared with the text masks.
    public static func looksSecretValue(_ value: String) -> Bool { SecretValues.looksSecretValue(value) }

    /// Masked rendering that keeps a hint of the length.
    public static func masked(_ value: String) -> String {
        value.isEmpty ? "" : "\(mask) (\(value.count))"
    }

    /// Value shown for `name`: masked if the name or the value looks secret.
    public static func display(name: String, value: String) -> String {
        isSecretName(name) ? masked(value) : maskString(value)
    }

    /// Value shown for a URL or form parameter.
    public static func displayParameter(name: String, value: String) -> String {
        isSecretParameter(name) ? masked(value) : maskString(value)
    }

    /// Any free string (state output, profile value, header, database cell) with every credential we
    /// recognise masked: whole value, URL credentials, `password=...` pairs, key markers.
    /// Only the start of very long values is kept; views show far less than that.
    public static func maskString(_ value: String) -> String {
        if looksSecretValue(value) { return masked(value) }
        let s = DataFormat.clip(value, 20_000)
        if SecretGuard.containsSecret(s) { return masked(value) }
        return maskPairs(maskText(s))
    }

    // MARK: URLs

    /// Services whose webhook URL is itself the credential: everything after the prefix is masked.
    static let secretPaths: [(host: String, prefix: String)] = [
        ("hooks.slack.com", "/services/"), ("hooks.slack.com", "/workflows/"), ("hooks.slack.com", "/triggers/"),
        ("discord.com", "/api/webhooks/"), ("discordapp.com", "/api/webhooks/"), ("webhook.office.com", "/webhookb2/"),
        ("outlook.office.com", "/webhook/"), ("hooks.zapier.com", "/hooks/"), ("make.com", "/"), ("maker.ifttt.com", "/trigger/"),
        ("open.feishu.cn", "/open-apis/bot/"), ("open.larksuite.com", "/open-apis/bot/"), ("hc-ping.com", "/"),
        ("events.pagerduty.com", "/integration/"),
    ]

    /// Path segments that announce a one-time code in the next segment.
    static let linkWords: Set<String> = ["reset", "resetpassword", "verify", "verifyemail", "confirm", "activate", "invite", "invitation", "magic", "magiclink", "unsubscribe"]

    /// Masks credentials inside a URL (absolute or relative): `user:password@`, secret-named or
    /// secret-looking query and fragment parameters, webhook paths, secret-looking path segments.
    /// With `passkeys`, long hex path segments (private tracker passkeys) are masked too.
    public static func maskURL(_ url: String, passkeys: Bool = false) -> String {
        maskURL(url, passkeys: passkeys, depth: 0)
    }

    private static func maskURL(_ url: String, passkeys: Bool, depth: Int) -> String {
        var head = maskUserinfo(url), query: String?, fragment: String?
        if let hash = head.firstIndex(of: "#") { fragment = String(head[head.index(after: hash)...]); head = String(head[..<hash]) }
        if let q = head.firstIndex(of: "?") { query = String(head[head.index(after: q)...]); head = String(head[..<q]) }
        var authority = ""
        var path = head
        if let scheme = head.range(of: "://") {
            let end = head[scheme.upperBound...].firstIndex(of: "/") ?? head.endIndex
            authority = String(head[..<end])
            path = maskWebhook(host: host(ofAuthority: head[scheme.upperBound..<end]), path: String(head[end...]))
        }
        if path.utf8.count >= 16 || path.utf8.contains(UInt8(ascii: ";")) {
            var announced = false // "/reset/<token>", "/invite/<code>"
            path = path.split(separator: "/", omittingEmptySubsequences: false).map { part -> String in
                let segment = String(part)
                let follows = announced && segment.utf8.count >= 12 && segment.contains { $0.isNumber || $0.isUppercase }
                announced = linkWords.contains(normalise(segment)) || isSecretName(segment)
                return follows ? mask : maskSegment(segment, passkeys: passkeys)
            }.joined(separator: "/")
        }
        var out = authority + path
        if let q = query { out += "?" + maskParameters(q, passkeys: passkeys, depth: depth) }
        if let f = fragment {
            if let q = f.firstIndex(of: "?") {
                // Single-page apps: "#/callback?code=...".
                out += "#" + f[...q] + maskParameters(String(f[f.index(after: q)...]), passkeys: passkeys, depth: depth)
            } else if f.contains("=") {
                out += "#" + maskParameters(f, passkeys: passkeys, depth: depth)
            } else {
                out += "#" + (looksSecretValue(f) ? mask : f)
            }
        }
        return out
    }

    /// "api.example.com" from "user:pw@api.example.com:8443".
    static func host(ofAuthority authority: Substring) -> String {
        var host = authority
        if let at = host.lastIndex(of: "@") { host = host[host.index(after: at)...] }
        if !host.hasPrefix("["), let colon = host.lastIndex(of: ":") { host = host[..<colon] }
        return host.lowercased()
    }

    private static func maskWebhook(host: String, path: String) -> String {
        guard let first = secretPaths.first(where: { rule in
            (host == rule.host || host.hasSuffix("." + rule.host)) && path.hasPrefix(rule.prefix) && path.utf8.count > rule.prefix.utf8.count
        }) else {
            // Discord also serves /api/v10/webhooks/<id>/<token>.
            if host.hasSuffix("discord.com") || host.hasSuffix("discordapp.com"), let r = path.range(of: "/webhooks/") { return path[..<r.upperBound] + mask }
            return path
        }
        // "www.make.com/..." is a website; only hook.<zone>.make.com takes webhooks.
        if first.host == "make.com", !host.hasPrefix("hook.") { return path }
        return first.prefix + mask
    }

    private static func maskSegment(_ segment: String, passkeys: Bool) -> String {
        if segment.contains(";") && segment.contains("=") {
            // Matrix parameters: "app;jsessionid=...".
            return segment.split(separator: ";", omittingEmptySubsequences: false).map { part -> String in
                guard let eq = part.firstIndex(of: "=") else { return maskSegment(String(part), passkeys: passkeys) }
                let value = String(part[part.index(after: eq)...])
                return isSecretParameter(String(part[..<eq])) || looksSecretValue(value) ? part[...eq] + mask : String(part)
            }.joined(separator: ";")
        }
        if segment.utf8.count < 16 { return segment }
        if passkeys && segment.utf8.count >= 32 && segment.allSatisfy(\.isHexDigit) { return mask }
        return looksSecretValue(segment.removingPercentEncoding ?? segment) ? mask : segment
    }

    private static func maskParameters(_ list: String, passkeys: Bool, depth: Int) -> String {
        list.split(separator: "&", omittingEmptySubsequences: false).map { part -> String in
            if part.utf8.contains(UInt8(ascii: ";")) {
                // ";" is the older parameter separator ("a=1;token=...").
                return part.split(separator: ";", omittingEmptySubsequences: false)
                    .map { maskParameters(String($0), passkeys: passkeys, depth: depth) }.joined(separator: ";")
            }
            guard let eq = part.firstIndex(of: "=") else {
                return looksSecretValue(String(part)) ? mask : String(part)
            }
            let name = String(part[..<eq]), value = String(part[part.index(after: eq)...])
            if value.isEmpty { return String(part) }
            if isSecretParameter(name.removingPercentEncoding ?? name) { return "\(name)=\(mask)" }
            let decoded = value.removingPercentEncoding ?? value
            if looksSecretValue(decoded) { return "\(name)=\(mask)" }
            // A URL inside the URL (redirect_uri=https%3A%2F%2F...%3Ftoken%3D...).
            if decoded.contains("://") || decoded.contains("?") || decoded.contains("#") {
                if depth >= 4 { return "\(name)=\(mask)" }
                let inner = maskURL(decoded, passkeys: passkeys, depth: depth + 1)
                if inner != decoded { return "\(name)=\(inner)" }
            }
            return String(part)
        }.joined(separator: "&")
    }

    /// Replaces `user:password@` after every `scheme://` in `text`. Passwords with an unescaped
    /// "/", "?" or "#" are invalid in a URL but common in connection strings, so they count too.
    static func maskUserinfo(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "@")), text.contains("://") else { return text }
        var out = ""
        var rest = Substring(text)
        while let scheme = rest.range(of: "://") {
            out += rest[..<scheme.upperBound]
            rest = rest[scheme.upperBound...]
            var word = rest[..<(rest.firstIndex { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "<" || $0 == ">" } ?? rest.endIndex)]
            if let next = word.range(of: "://") { word = word[..<next.lowerBound] }
            let authority = word[..<(word.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? word.endIndex)]
            var at = authority.lastIndex(of: "@")
            if at == nil, !authority.hasPrefix("["), let colon = authority.firstIndex(of: ":"),
               !authority[authority.index(after: colon)...].allSatisfy(\.isNumber) {
                at = word.lastIndex(of: "@")
            }
            if let at {
                out += mask
                rest = rest[at...]
            }
        }
        return out + rest
    }

    /// Masks every URL (absolute, or relative with a query or fragment) inside running text:
    /// `Location`, `Link`, `Content-Security-Policy`, notes and comments.
    public static func maskText(_ text: String, passkeys: Bool = false) -> String {
        guard text.utf8.contains(where: { $0 == UInt8(ascii: "?") || $0 == UInt8(ascii: "#") || $0 == UInt8(ascii: ":") }) else { return text }
        var out = ""
        var word = ""
        func flush() {
            if word.isEmpty { return }
            if let dsn = word.range(of: "@tcp(") ?? word.range(of: "@unix("), word[..<dsn.lowerBound].contains(":") {
                // Go-style DSN: user:password@tcp(host:3306)/db
                out += mask + word[dsn.lowerBound...]
            } else if word.contains("://") || word.contains("?") || word.contains("#") {
                out += maskURL(word, passkeys: passkeys)
            } else {
                out += word
            }
            word = ""
        }
        for ch in text {
            if ch.isWhitespace || ch == "<" || ch == ">" || ch == "\"" || ch == "'" || ch == "`" { flush(); out.append(ch) } else { word.append(ch) }
        }
        flush()
        return out
    }

    // MARK: name=value text

    /// Masks the value of `name=value` and `name: value` pairs with a secret name inside running text
    /// (`Server=db;Password=...;`, `host=db password=...`, `"token": "..."`, YAML and INI lines).
    public static func maskPairs(_ text: String) -> String {
        let b = Array(text.utf8)
        let equals = UInt8(ascii: "="), colon = UInt8(ascii: ":"), semicolon = UInt8(ascii: ";")
        guard b.contains(where: { $0 == equals || $0 == colon }) else { return text }
        func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 }
        func isQuote(_ c: UInt8) -> Bool { c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") }
        func isNewline(_ c: UInt8) -> Bool { c == 10 || c == 13 }
        func isName(_ c: UInt8) -> Bool {
            c >= 0x80 || c == UInt8(ascii: "_") || c == UInt8(ascii: "-") || c == UInt8(ascii: ".")
                || (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c)
        }
        let maskBytes = Array(mask.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            let c = b[i]
            out.append(c)
            i += 1
            guard c == equals || c == colon else { continue }
            var nameEnd = i - 1
            while nameEnd > 0, isSpace(b[nameEnd - 1]) || isQuote(b[nameEnd - 1]) { nameEnd -= 1 }
            var nameStart = nameEnd
            while nameStart > 0, nameEnd - nameStart < 128, isName(b[nameStart - 1]) { nameStart -= 1 }
            guard nameStart < nameEnd, isSecretName(String(decoding: b[nameStart..<nameEnd], as: UTF8.self)) else { continue }
            var start = i
            while start < b.count, isSpace(b[start]) { start += 1 }
            guard start < b.count, !isNewline(b[start]), b[start] != UInt8(ascii: "{"), b[start] != UInt8(ascii: "["),
                  !b[start...].starts(with: maskBytes), !(c == colon && b[start] == UInt8(ascii: "/")) else { continue }
            var end = start
            if isQuote(b[start]) {
                end = start + 1
                while end < b.count, b[end] != b[start] { end += b[end] == UInt8(ascii: "\\") ? 2 : 1 }
                end = min(end, b.count)
                out.append(contentsOf: b[i...start])
            } else {
                let lineEnd = b[start...].firstIndex(where: isNewline) ?? b.count
                let quoted = nameStart > 0 && isQuote(b[nameStart - 1]) && !isQuote(b[nameEnd])
                if quoted, let close = b[start..<lineEnd].firstIndex(of: b[nameStart - 1]) {
                    end = close // the quotes enclose the pair: "Authorization: Bearer ..."
                } else if let semi = b[start..<lineEnd].firstIndex(of: semicolon) {
                    end = semi
                } else if b[start..<lineEnd].contains(where: { $0 == equals || $0 == colon }) {
                    // More pairs on the line: the value ends at white space, "&" or a quote.
                    func word() { while end < lineEnd, !isSpace(b[end]), b[end] != UInt8(ascii: "&"), !isQuote(b[end]) { end += 1 } }
                    word()
                    if ["bearer", "basic", "token", "digest"].contains(String(decoding: b[start..<end], as: UTF8.self).lowercased()) {
                        while end < lineEnd, isSpace(b[end]) { end += 1 }
                        word()
                    }
                } else {
                    end = lineEnd
                    while end > start, isQuote(b[end - 1]) || b[end - 1] == UInt8(ascii: "}") || b[end - 1] == UInt8(ascii: ")") { end -= 1 }
                }
                out.append(contentsOf: b[i..<start])
            }
            out.append(contentsOf: maskBytes)
            i = end
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// Last line of defence before text reaches the screen: runs `SecretSniff` over the text we are
/// about to show (not just the file head), window by window.
public enum SecretGuard {
    /// True when the file itself is a secret file (name or content marker in its head).
    public static func fileIsSecret(_ url: URL) -> Bool {
        SecretSniff.check(url: url).isSecret
    }

    /// True when `text` contains a secret marker anywhere. Stricter than `SecretSniff`, which wants a
    /// key body after the marker (source code names the marker): here the text is data, and the body
    /// may be in the next cell.
    public static func containsSecret(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        if ["PRIVATE KEY-----", "PuTTY-User-Key-File"].contains(where: { contains(bytes, $0) }) { return true }
        let window = SecretSniff.sniffBytes
        var start = 0
        repeat {
            let end = min(bytes.count, start + window)
            if SecretSniff.check(fileName: "", prefix: Data(bytes[start..<end])).isSecret { return true }
            if end == bytes.count { break }
            start = end - 256 // overlap so a marker split by the window is still seen
        } while start < bytes.count
        return false
    }

    private static func contains(_ bytes: [UInt8], _ needle: String) -> Bool {
        bytes.withUnsafeBytes { b in b.baseAddress.map { memmem($0, b.count, needle, needle.utf8.count) != nil } ?? false }
    }

    /// `value` unchanged, or masked when it carries a secret marker.
    public static func cell(_ value: String) -> String {
        if value.utf8.count >= 16, containsSecret(value) { return Masking.masked(value) }
        return value
    }
}
