import Foundation
import SecretSniff

/// What must never reach the screen although it sits in a file we describe: private keys in shown
/// text, passwords and tokens inside URLs, values stored under a secret-looking name.
enum Secrets {
    static let mask = "•••"

    // MARK: Private keys in text

    /// SecretSniff looks at `sniffBytes` at a time; text that is shown is checked to its end, in
    /// overlapping windows so a marker on a window border is still found.
    static func containsKey(_ text: Data, name: String) -> Bool {
        let overlap = 512
        var start = text.startIndex
        repeat {
            let end = min(text.endIndex, start + SecretSniff.sniffBytes)
            if SecretSniff.check(fileName: name, prefix: text[start..<end]).isSecret { return true }
            if end == text.endIndex { return false }
            start = end - overlap
        } while true
    }

    // MARK: URLs

    /// "https://user:token@host/x?token=abc" -> "https://•••@host/x?token=•••". The user `git`
    /// alone (ssh remotes) is no secret and stays.
    static func maskURLs(_ s: String) -> String {
        guard s.contains("://") else { return s }
        var out = replace(userInfo, in: s) { m in m[2] == "git" ? nil : m[1] + mask + "@" }
        out = replace(queryValue, in: out) { m in m[1] + mask }
        return out
    }

    // Greedy up to the last "@" before the path: an unescaped "@" in a password stays hidden too.
    // Both patterns look at a long run of letters once: the name of the scheme does not matter, so the
    // first starts at "://", and a query name is only searched when a value follows.
    private static let userInfo = regex(#"(://)([^/\s?#"'<>\\]*)@"#)
    private static let queryValue = regex(#"([?&;](?=[A-Za-z0-9_.\-]*+=[^&;\s"'<>#])[A-Za-z0-9_.\-]*(?:password|passwd|pwd|parola|sifre|şifre|secret|token|api[_\-]?key|access[_\-]?key|signature)[A-Za-z0-9_.\-]*=)[^&;\s"'<>#]+"#)

    private static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }

    private static func replace(_ r: NSRegularExpression, in s: String, _ f: ([String]) -> String?) -> String {
        let ns = s as NSString
        var out = "", last = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            guard let new = f(groups) else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + new
            last = m.range.location + m.range.length
        }
        return last == 0 ? s : out + ns.substring(from: last)
    }

    // MARK: Values under a secret-looking name

    /// "Db-Password", "API_KEY", "clientSecret", "GitHub Token".
    static func isSensitive(key: String) -> Bool {
        let k = SecretNames.normalise(key)
        return ["password", "passwd", "passphrase", "secret", "token", "apikey", "accesskey", "privatekey", "credential", "parola", "sifre"].contains { k.contains($0) }
    }

    /// Row for a key that comes from the file (manifests, Info.plist keys, version resources).
    static func row(_ key: String, _ value: String) -> Report.Row {
        .init(Fmt.clean(key, max: 80), isSensitive(key: key) && !value.isEmpty ? mask : Fmt.clean(value))
    }
}
