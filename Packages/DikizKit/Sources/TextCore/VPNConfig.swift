import Foundation

/// VPN configurations with keys in them, found by content: WireGuard (`wg0.conf`, systemd
/// `.netdev`, NetworkManager) and OpenVPN static keys. Private and preshared keys are hidden;
/// public keys, addresses and everything else stay readable.
public enum VPNConfig {
    /// Fixed width, like `EnvMasking.mask` (SecretSniff): the length of a key does not show.
    public static let mask = "••••••"

    public enum Kind: String, Sendable { case wireGuard = "WireGuard", openVPN = "OpenVPN" }

    public struct Scan: Sendable {
        public var kind: Kind
        /// UTF-16 ranges to hide, ascending and disjoint.
        public var secrets: [NSRange]
    }

    /// nil when the text is not such a configuration.
    public static func scan(_ text: String) -> Scan? {
        guard mayHoldKeys(text) else { return nil }
        let ns = text as NSString
        var section = false, keyNames = false, staticKey = false, sawStaticKey = false
        var secrets: [NSRange] = []
        var location = 0
        forEachLine(text) { _, line in
            let length = line.utf16.count
            defer { location = startOfNextLine(ns, after: location + length) }
            let body = line.drop { $0 == " " || $0 == "\t" || $0 == "#" || $0 == ";" }
            let range = NSRange(location: location + length - body.utf16.count, length: body.utf16.count)
            guard let first = body.utf8.first else { return true }
            if first == 45, body.hasPrefix("-----") { // -----BEGIN OpenVPN Static key V1-----
                if body.hasPrefix("-----BEGIN OpenVPN") { staticKey = true; sawStaticKey = true } else if body.hasPrefix("-----END") { staticKey = false }
                return true
            }
            if staticKey { secrets.append(range); return true }
            if first == 91 { // [Interface], [Peer], [WireGuardPeer], [wireguard-peer.<public key>]
                let name = body.dropFirst().lowercased()
                section = section || name.hasPrefix("interface]") || name.hasPrefix("peer]") || name.hasPrefix("wireguard")
                return true
            }
            let name = first | 0x20 != 112 ? "" : body.prefix { $0 != "=" && $0 != " " && $0 != "\t" }.lowercased().filter { $0 != "-" && $0 != "_" }
            let isPublic = name == "publickey"
            if isPublic || name == "privatekey" || name == "presharedkey" { keyNames = true }
            // Everything after the `=` of a secret key; elsewhere anything shaped like a key
            // (`PostUp = wg set ...`, a key left in a comment). A public key keeps its own value.
            if !isPublic, name == "privatekey" || name == "presharedkey", let eq = body.firstIndex(of: "=") {
                let value = body[body.index(after: eq)...].drop { $0 == " " || $0 == "\t" }
                if !value.isEmpty { secrets.append(NSRange(location: NSMaxRange(range) - value.utf16.count, length: value.utf16.count)) }
            } else if body.utf8.count >= 43 {
                var keys = keyShape.matches(in: text, range: range).map(\.range)
                if isPublic, !keys.isEmpty { keys.removeFirst() }
                secrets += keys
            }
            return true
        }
        if section, keyNames { return Scan(kind: .wireGuard, secrets: secrets) }
        return sawStaticKey ? Scan(kind: .openVPN, secrets: secrets) : nil
    }

    /// A quick look at the first letters of every line: most .conf, .ini and .toml files end here.
    private static func mayHoldKeys(_ text: String) -> Bool {
        var section = false, keyName = false, staticKey = false
        forEachLineBytes(text) { _, line in
            guard let p = line.baseAddress else { return true }
            let n = line.count
            var i = 0
            while i < n, p[i] == 32 || p[i] == 9 || p[i] == 35 || p[i] == 59 { i += 1 }
            guard n - i >= 6 else { return true }
            switch p[i] {
            case 91: // [Interface] [Peer] [WireGuard...]
                let c = p[i + 1] | 0x20
                if c == 105 || c == 112 || c == 119 { section = true }
            case 80, 112: // PrivateKey PresharedKey PublicKey private-key
                let c = p[i + 1] | 0x20
                if c == 114 || c == 117 { keyName = true }
            case 45: staticKey = staticKey || line.from(i).hasPrefix("-----BEGIN OpenVPN")
            default: break
            }
            return !staticKey && !(section && keyName)
        }
        return staticKey || (section && keyName)
    }

    /// The text with every key replaced by `mask`; nil when it is no VPN configuration.
    public static func masked(_ text: String) -> (text: String, kind: Kind, count: Int)? {
        guard let s = scan(text) else { return nil }
        return (replacing(s.secrets, in: text as NSString), s.kind, s.secrets.count)
    }

    /// `ranges` ascending and disjoint. Built front to back: replacing in place would move the
    /// tail once per value (quadratic).
    private static func replacing(_ ranges: [NSRange], in ns: NSString) -> String {
        guard !ranges.isEmpty else { return ns as String }
        let maskUnits = Array(mask.utf16)
        let source = UnsafeMutablePointer<unichar>.allocate(capacity: ns.length)
        let out = UnsafeMutablePointer<unichar>.allocate(capacity: ns.length + ranges.count * maskUnits.count)
        defer { source.deallocate(); out.deallocate() }
        ns.getCharacters(source, range: NSRange(location: 0, length: ns.length))
        var last = 0, count = 0
        for r in ranges {
            (out + count).update(from: source + last, count: r.location - last)
            count += r.location - last
            (out + count).update(from: maskUnits, count: maskUnits.count)
            count += maskUnits.count
            last = NSMaxRange(r)
        }
        (out + count).update(from: source + last, count: ns.length - last)
        return String(decoding: UnsafeBufferPointer(start: out, count: count + ns.length - last), as: UTF16.self)
    }

    /// Index after the line break at `end` (LF, CRLF or CR).
    private static func startOfNextLine(_ ns: NSString, after end: Int) -> Int {
        guard end < ns.length else { return end }
        return end + (ns.character(at: end) == 13 && end + 1 < ns.length && ns.character(at: end + 1) == 10 ? 2 : 1)
    }

    /// A 32-byte key in base64: 43 characters and one `=`.
    private static let keyShape = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9+/=])[A-Za-z0-9+/]{43}="#)
}
