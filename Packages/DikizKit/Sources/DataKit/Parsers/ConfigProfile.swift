import Core
import Foundation
import SecretSniff
import Security

/// An Apple configuration profile (.mobileconfig), signed or not, with secrets masked.
public struct ConfigProfile {
    public struct Payload: Sendable {
        public let type: String
        public let friendlyType: String
        public let displayName: String
        public let identifier: String
        public let detail: String
    }

    public var signed: Bool
    public var signers: [String]
    public var signatureStatus: String?
    public var displayName: String
    public var organization: String
    public var identifier: String
    public var profileDescription: String
    public var scope: String
    public var removalDisallowed: Bool
    public var hasRemovalPassword: Bool
    public var payloads: [Payload]
    public var encryptedContent: Bool
    public var tree: PlistDocument

    public func describe() -> String {
        var out = "signed=\(signed) signers=\(signers.joined(separator: ";")) status=\(signatureStatus ?? "-")\n"
        out += "name=\(displayName) org=\(organization) id=\(identifier) scope=\(scope) removal_disallowed=\(removalDisallowed) removal_password=\(hasRemovalPassword) encrypted=\(encryptedContent)\n"
        for p in payloads { out += "payload \(p.type) (\(p.friendlyType)) \(p.displayName) \(p.identifier) \(p.detail)\n" }
        var dump = ""
        tree.root.dump(into: &dump)
        return out + dump
    }
}

public enum ConfigProfileError: Error, CustomStringConvertible {
    case cms(String)
    case notAProfile(String)
    public var description: String {
        switch self {
        case .cms(let m): return "signed profile could not be decoded: \(m)"
        case .notAProfile(let m): return m
        }
    }
}

public enum ConfigProfileReader {
    public static let maxBytes: Int64 = 16 * 1024 * 1024

    public static func load(_ url: URL, deadline: Date = .distantFuture) throws -> ConfigProfile {
        try parse(try FileReading.mapped(url, maxBytes: maxBytes), deadline: deadline)
    }

    public static func parse(_ data: Data, deadline: Date = .distantFuture) throws -> ConfigProfile {
        var content = data
        var signed = false
        var signers: [String] = []
        var status: String?
        // 0x30 is the ASN.1 SEQUENCE tag every CMS message starts with, whatever its length form (DER or
        // BER) and digest; no plist starts with it.
        if data.first == 0x30 {
            (content, signers, status) = try unwrapCMS(data)
            signed = true
        }
        let object: Any, format: PlistDocument.Format
        do { (object, format) = try PlistTreeBuilder.decode(content) } catch {
            throw ConfigProfileError.notAProfile(String(describing: error))
        }
        guard let root = object as? [String: Any] else { throw ConfigProfileError.notAProfile("top level is not a dictionary") }
        let tree = PlistTreeBuilder.document(object, format: format, data: content, mask: true, rootKey: L("Configuration profile"), deadline: deadline)
        func text(_ d: [String: Any], _ key: String) -> String { (d[key] as? String).map(ProfileMasking.string) ?? "" }
        var payloads: [ConfigProfile.Payload] = []
        for raw in (root["PayloadContent"] as? [Any] ?? []).prefix(500) {
            guard let p = raw as? [String: Any] else { continue }
            let type = p["PayloadType"] as? String ?? "?"
            payloads.append(.init(type: type, friendlyType: friendlyName(type), displayName: text(p, "PayloadDisplayName"),
                                  identifier: text(p, "PayloadIdentifier"), detail: ProfileMasking.string(detail(type: type, p))))
        }
        return ConfigProfile(
            signed: signed, signers: signers, signatureStatus: status,
            displayName: text(root, "PayloadDisplayName"),
            organization: text(root, "PayloadOrganization"),
            identifier: text(root, "PayloadIdentifier"),
            profileDescription: text(root, "PayloadDescription"),
            scope: text(root, "PayloadScope"),
            removalDisallowed: root["PayloadRemovalDisallowed"] as? Bool ?? false,
            hasRemovalPassword: payloads.contains { $0.type == "com.apple.profileRemovalPassword" } || root["RemovalPassword"] != nil,
            payloads: payloads,
            encryptedContent: root["EncryptedPayloadContent"] != nil,
            tree: tree)
    }

    /// Decodes CMS SignedData (DER or BER) with CMSDecoder. No trust evaluation (it could go to the network).
    static func unwrapCMS(_ data: Data) throws -> (Data, [String], String?) {
        var decoderRef: CMSDecoder?
        guard CMSDecoderCreate(&decoderRef) == errSecSuccess, let decoder = decoderRef else { throw ConfigProfileError.cms("CMSDecoderCreate") }
        let rc = data.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return errSecParam }
            return CMSDecoderUpdateMessage(decoder, base, raw.count)
        }
        guard rc == errSecSuccess else { throw ConfigProfileError.cms("update \(rc)") }
        let fin = CMSDecoderFinalizeMessage(decoder)
        guard fin == errSecSuccess else { throw ConfigProfileError.cms("finalize \(fin)") }
        var contentRef: CFData?
        guard CMSDecoderCopyContent(decoder, &contentRef) == errSecSuccess, let content = contentRef as Data?, !content.isEmpty else {
            throw ConfigProfileError.cms("no content")
        }
        var signerCount = 0
        CMSDecoderGetNumSigners(decoder, &signerCount)
        var names: [String] = []
        var status: String?
        for i in 0..<min(signerCount, 8) {
            var certRef: SecCertificate?
            if CMSDecoderCopySignerCert(decoder, i, &certRef) == errSecSuccess, let cert = certRef {
                names.append((SecCertificateCopySubjectSummary(cert) as String?) ?? "?")
            }
            if i == 0 {
                var signerStatus = CMSSignerStatus.unsigned
                let policy = SecPolicyCreateBasicX509()
                if CMSDecoderCopySignerStatus(decoder, 0, policy, false, &signerStatus, nil, nil) == errSecSuccess {
                    switch signerStatus {
                    case .valid: status = L("signature valid (certificate trust not checked)")
                    case .needsDetachedContent: status = L("signature not checked")
                    case .invalidSignature, .invalidCert, .invalidIndex: status = L("signature invalid")
                    default: status = nil
                    }
                }
            }
        }
        return (content, names, status)
    }

    /// English names of the payload types; `friendlyName` looks them up in the string tables.
    static let friendlyNames: [String: String] = [
        "com.apple.wifi.managed": "Wi-Fi",
        "com.apple.vpn.managed": "VPN",
        "com.apple.vpn.managed.applayer": "Per-app VPN",
        "com.apple.security.pkcs12": "Certificate (PKCS#12)",
        "com.apple.security.pkcs1": "Certificate",
        "com.apple.security.pem": "Certificate (PEM)",
        "com.apple.security.root": "Root certificate",
        "com.apple.security.scep": "SCEP",
        "com.apple.security.acme": "ACME certificate",
        "com.apple.mdm": "MDM",
        "com.apple.applicationaccess": "Restrictions",
        "com.apple.mail.managed": "Mail",
        "com.apple.eas.account": "Exchange ActiveSync",
        "com.apple.ews.account": "Exchange Web Services",
        "com.apple.caldav.account": "CalDAV",
        "com.apple.carddav.account": "CardDAV",
        "com.apple.ldap.account": "LDAP",
        "com.apple.webClip.managed": "Web clip",
        "com.apple.dnsSettings.managed": "DNS settings",
        "com.apple.dnsProxy.managed": "DNS proxy",
        "com.apple.webcontent-filter": "Content filter",
        "com.apple.ManagedClient.preferences": "Custom settings",
        "com.apple.TCC.configuration-profile-policy": "Privacy preferences (PPPC)",
        "com.apple.system-extension-policy": "System extensions",
        "com.apple.syspolicy.kernel-extension-policy": "Kernel extensions",
        "com.apple.notificationsettings": "Notifications",
        "com.apple.loginitems.managed": "Login items",
        "com.apple.servicemanagement": "Managed login items",
        "com.apple.security.firewall": "Firewall",
        "com.apple.MCX.FileVault2": "FileVault",
        "com.apple.SoftwareUpdate": "Software Update",
        "com.apple.profileRemovalPassword": "Removal password",
        "com.apple.proxy.http.global": "Global HTTP proxy",
        "com.apple.font": "Font",
        "com.apple.airprint": "AirPrint",
        "com.apple.extensiblesso": "Single sign-on extension",
        "com.apple.relay.managed": "Relay",
        "com.apple.cellular": "Cellular",
        "com.apple.screensaver": "Screen saver",
        "com.apple.dock": "Dock",
    ]

    static func friendlyName(_ type: String) -> String {
        friendlyNames[type].map(L) ?? type.split(separator: ".").last.map(String.init) ?? type
    }

    /// One harmless line per payload (never a password, key or certificate body).
    static func detail(type: String, _ p: [String: Any]) -> String {
        switch type {
        case "com.apple.wifi.managed":
            let ssid = p["SSID_STR"] as? String ?? ""
            let enc = p["EncryptionType"] as? String ?? ""
            return [ssid.isEmpty ? nil : "SSID \(ssid)", enc.isEmpty ? nil : enc].compactMap { $0 }.joined(separator: " · ")
        case "com.apple.vpn.managed":
            let vpnType = p["VPNType"] as? String ?? ""
            var server = ""
            for k in ["IKEv2", "PPP", "IPSec", "VPN"] {
                if let d = p[k] as? [String: Any], let s = (d["RemoteAddress"] ?? d["CommRemoteAddress"]) as? String { server = s; break }
            }
            return [vpnType, server].filter { !$0.isEmpty }.joined(separator: " · ")
        case "com.apple.security.pkcs1", "com.apple.security.root", "com.apple.security.pem":
            if let d = p["PayloadContent"] as? Data, let cert = SecCertificateCreateWithData(nil, d as CFData) ?? pemCertificate(d) {
                return (SecCertificateCopySubjectSummary(cert) as String?) ?? ""
            }
            return p["PayloadCertificateFileName"] as? String ?? ""
        case "com.apple.security.pkcs12":
            let size = (p["PayloadContent"] as? Data)?.count ?? 0
            return "\(p["PayloadCertificateFileName"] as? String ?? "") · \(Masking.mask) \(DataFormat.bytes(size))"
        case "com.apple.mdm":
            return p["ServerURL"] as? String ?? ""
        case "com.apple.webClip.managed":
            return p["URL"] as? String ?? ""
        default:
            return ""
        }
    }

    static func pemCertificate(_ d: Data) -> SecCertificate? {
        guard let text = String(data: d, encoding: .ascii), let start = text.range(of: "-----BEGIN CERTIFICATE-----"),
              let end = text.range(of: "-----END CERTIFICATE-----"), start.upperBound < end.lowerBound else { return nil }
        let b64 = text[start.upperBound..<end.lowerBound].filter { !$0.isWhitespace }
        guard let der = Data(base64Encoded: String(b64)) else { return nil }
        return SecCertificateCreateWithData(nil, der as CFData)
    }
}

/// Masking rules for the free-form values of a configuration profile.
enum ProfileMasking {
    /// `Masking.isSecretName` plus payload keys that hold a secret although the name is harmless
    /// elsewhere (SCEP `Challenge`). `SecretNames.isProfileSecretKey`: the text mask of a
    /// `.mobileconfig` (TextMasking, used by the thumbnails) applies exactly this rule.
    static func isSecretKey(_ key: String) -> Bool { SecretNames.isProfileSecretKey(key) }

    /// A profile string that is safe to show. App-specific VPN payloads carry whole config files
    /// (WireGuard's `WgQuickConfig`, OpenVPN's inline options), so those go through the VPN parser.
    static func string(_ s: String) -> String {
        if s.utf8.count < 3 { return s }
        if hasPrivateBlock(s) { return Masking.masked(s) }
        let lower = s.lowercased()
        if lower.contains("privatekey") || lower.contains("presharedkey") || VPNConfigParser.isWireGuard(s) {
            return VPNConfigParser.parseWireGuard(s).maskedText
        }
        if s.contains(where: \.isNewline), VPNConfigParser.looksLikeOpenVPN(lower) { return VPNConfigParser.parseOpenVPN(s).maskedText }
        return Masking.maskString(s)
    }

    /// True for a `-----BEGIN ...-----` block that is not a public certificate, request or key.
    static func hasPrivateBlock(_ s: String) -> Bool {
        var rest = Substring(s)
        while let begin = rest.range(of: "-----BEGIN ") {
            let label = rest[begin.upperBound...].prefix(60)
            if !["CERTIFICATE", "TRUSTED CERTIFICATE", "X509 ", "PUBLIC KEY", "RSA PUBLIC KEY", "PKCS7", "CMS", "NEW CERTIFICATE"].contains(where: label.hasPrefix) { return true }
            rest = rest[begin.upperBound...]
        }
        return false
    }
}

/// OpenVPN (.ovpn) and WireGuard configs, with every key masked.
public struct VPNConfig: Sendable {
    public enum Kind: String, Sendable { case openVPN = "OpenVPN", wireGuard = "WireGuard" }

    public struct Block: Sendable {
        public let tag: String
        public let lines: Int
        public let masked: Bool
        public let summary: String
    }

    public var kind: Kind
    /// Ordered key/value summary (remote, proto, dev, cipher ... or Address, DNS, peers ...).
    public var summary: [(String, String)]
    public var blocks: [Block]
    /// The file with secrets replaced: safe to show.
    public var maskedText: String
    /// True when the file is longer than what is shown.
    public var truncated = false

    public func describe() -> String {
        var out = "kind=\(kind.rawValue)\n"
        for (k, v) in summary { out += "\(k)=\(v)\n" }
        for b in blocks { out += "block \(b.tag) lines=\(b.lines) masked=\(b.masked) \(b.summary)\n" }
        return out + "---\n" + maskedText
    }
}

public enum VPNConfigParser {
    /// Real configs are a few kilobytes; with inline certificates rarely more than 50.
    public static let maxBytes = 512 * 1024
    /// Directives with a secret-sounding name whose arguments are algorithms, numbers or modes.
    static let plainDirectives: Set<String> = [
        "auth", "auth-nocache", "auth-retry", "auth-user-pass-verify", "auth-user-pass-optional", "auth-gen-token",
        "key-direction", "key-method", "keysize", "session-timeout",
    ]
    /// Directives whose argument should be a file name. People also write the password itself there,
    /// so an argument is shown only when it looks like a file.
    static let fileDirectives: Set<String> = [
        "auth-user-pass", "askpass", "http-proxy-user-pass", "secret", "key", "pkcs12", "tls-auth", "tls-crypt", "tls-crypt-v2",
    ]
    /// Inline blocks with public certificates; every other block except <connection> is masked.
    static let certificateBlocks: Set<String> = ["ca", "cert", "extra-certs"]
    static let wireGuardSecretKeys: Set<String> = ["privatekey", "presharedkey"]

    public static func load(_ url: URL) throws -> VPNConfig {
        let data = try FileReading.prefix(of: url, maxBytes: maxBytes)
        var config = parse(String(decoding: data, as: UTF8.self))
        config.truncated = data.count == maxBytes && (FileReading.size(of: url) ?? 0) > Int64(maxBytes)
        return config
    }

    public static func isWireGuard(_ text: String) -> Bool {
        text.range(of: "[Interface]", options: .caseInsensitive) != nil && text.range(of: "PrivateKey", options: .caseInsensitive) != nil
            || text.range(of: "[Peer]", options: .caseInsensitive) != nil && text.range(of: "PublicKey", options: .caseInsensitive) != nil
    }

    public static func parse(_ text: String) -> VPNConfig {
        isWireGuard(text) ? parseWireGuard(text) : parseOpenVPN(text)
    }

    /// OpenVPN options inside another file (lower-cased text).
    static func looksLikeOpenVPN(_ lower: String) -> Bool {
        ["<key>", "<secret>", "<tls-", "<auth-user-pass>", "<pkcs12>", "auth-user-pass", "openvpn"].contains(where: lower.contains)
            || lower.hasPrefix("remote ") || lower.contains("\nremote ")
    }

    static func parseOpenVPN(_ text: String) -> VPNConfig {
        var out: [String] = []
        var summary: [(String, String)] = []
        var blocks: [VPNConfig.Block] = []
        var remotes: [String] = []
        var inBlock: String?
        var blockLines: [String] = []
        let interesting = ["proto", "dev", "cipher", "data-ciphers", "auth", "tls-version-min", "verify-x509-name", "auth-user-pass", "redirect-gateway", "compress", "comp-lzo"]
        var seen: [String: String] = [:]
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let tag = inBlock {
                if trimmed.lowercased() == "</\(tag)>" {
                    var masked = false
                    var summaryText = ""
                    if certificateBlocks.contains(tag) {
                        let subjects = certificateSubjects(blockLines.joined(separator: "\n"))
                        summaryText = subjects.joined(separator: "; ")
                        out.append("  [\(L("certificate")) · \(LF("%@ lines", String(blockLines.count)))\(subjects.isEmpty ? "" : ": " + summaryText)]")
                    } else if tag == "connection" {
                        out.append(contentsOf: blockLines.map(maskLine))
                    } else {
                        // Keys, static secrets, inline credentials, and any block we do not know.
                        masked = true
                        out.append("  \(Masking.mask) (\(L("masked")), \(LF("%@ lines", String(blockLines.count))))")
                    }
                    blocks.append(.init(tag: tag, lines: blockLines.count, masked: masked, summary: summaryText))
                    out.append(line)
                    inBlock = nil
                    blockLines = []
                } else {
                    blockLines.append(line)
                }
                continue
            }
            if trimmed.hasPrefix("<"), !trimmed.hasPrefix("</") {
                let tag = trimmed.dropFirst().prefix { $0 != ">" }.lowercased()
                if trimmed.count == tag.count + 2, trimmed.hasSuffix(">") {
                    inBlock = tag
                    out.append(line)
                } else {
                    out.append("<\(tag)> \(Masking.mask)") // content on the tag line: not valid, never shown
                }
                continue
            }
            if trimmed.hasPrefix("#") || trimmed.hasPrefix(";") || trimmed.isEmpty { out.append(maskLine(line)); continue }
            // The summary is built from the masked line, never from the file's own text.
            let safe = maskLine(line)
            out.append(safe)
            let parts = safe.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let directive = parts.first?.lowercased() else { continue }
            let args = parts.dropFirst().joined(separator: " ")
            if directive == "remote" { remotes.append(args) }
            if interesting.contains(directive), seen[directive] == nil { seen[directive] = args.isEmpty ? "✓" : args }
        }
        if let tag = inBlock {
            // Unterminated block: mask it whatever it is.
            out.append("  \(Masking.mask) (\(L("masked")), \(LF("%@ lines", String(blockLines.count))))")
            blocks.append(.init(tag: tag, lines: blockLines.count, masked: true, summary: ""))
        }
        if !remotes.isEmpty { summary.append((L("Remote"), remotes.joined(separator: ", "))) }
        for key in interesting { if let v = seen[key] { summary.append((key, v)) } }
        return VPNConfig(kind: .openVPN, summary: summary, blocks: blocks, maskedText: out.joined(separator: "\n"))
    }

    /// One line outside a block, commented out or not, with any credential masked:
    /// `name value`, `name = value`, `name: value`, `setenv NAME value`, and a secret word
    /// anywhere else on the line (`# username ada password ...`, `curl -H "Authorization: ..."`).
    static func maskLine(_ line: String) -> String {
        let start = line.firstIndex { !$0.isWhitespace && $0 != "#" && $0 != ";" } ?? line.endIndex
        let body = line[start...]
        let isSeparator: (Character) -> Bool = { $0.isWhitespace || $0 == "=" || $0 == ":" }
        guard let nameEnd = body.firstIndex(where: isSeparator) else {
            return Masking.looksSecretValue(String(body)) ? line[..<start] + Masking.mask : SecretGuard.cell(line)
        }
        let name = String(body[..<nameEnd])
        let valueStart = body[nameEnd...].firstIndex { !isSeparator($0) } ?? line.endIndex
        guard valueStart < line.endIndex else { return line }
        let kept = String(line[..<valueStart])
        let lower = name.lowercased()
        let words = line[valueStart...].split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if lower.hasPrefix("setenv") { return kept + maskLine(String(line[valueStart...])) }
        if fileDirectives.contains(lower) {
            let shown = words.prefix { $0.isEmpty || isFileArgument($0) }
            return kept + (shown + (shown.count < words.count ? [Masking.mask] : [])).joined(separator: " ")
        }
        if Masking.isSecretName(name), !plainDirectives.contains(lower) { return kept + Masking.mask }
        var value: [String] = []
        for (i, w) in words.enumerated() {
            if w.contains("://") { value.append(Masking.maskURL(w)); continue }
            if lower != "publickey" && Masking.looksSecretValue(w) { value.append(Masking.mask); continue }
            if isSecretWord(w) {
                // Everything after the word: "password is hunter2" must not show its last word.
                // "password=hunter2" is one word, so it loses its value too.
                value.append(Masking.maskPairs(w))
                if words[(i + 1)...].contains(where: { !$0.isEmpty }) { value.append(Masking.mask) }
                break
            }
            value.append(w)
        }
        return SecretGuard.cell(kept + value.joined(separator: " "))
    }

    /// True for an argument that is a path, a file name, `stdin`, `[inline]` or a key direction.
    static func isFileArgument(_ raw: String) -> Bool {
        let arg = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if ["0", "1", "stdin", "[inline]", "bidirectional"].contains(arg) { return true }
        if arg.hasPrefix("/") || arg.hasPrefix("./") || arg.hasPrefix("../") || arg.hasPrefix("~/") || arg.dropFirst().hasPrefix(":\\") { return true }
        let extensions: Set<String> = ["txt", "key", "pem", "crt", "cer", "p12", "pfx", "conf", "cfg", "ini", "pass", "pwd", "auth", "login", "up", "cred",
                                       "creds", "file", "secret", "psk", "tkey", "tlsauth", "ovpn", "dat"]
        return extensions.contains((arg as NSString).pathExtension.lowercased()) && !(arg as NSString).deletingPathExtension.isEmpty
    }

    /// True for a word in running text that announces a credential. Option names such as `tls-auth`
    /// or `key-direction` and the bare words "auth", "key" and "session" do not.
    static func isSecretWord(_ word: String) -> Bool {
        let bare = word.prefix { $0 != "=" }.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`()<>[]{},.;:-$%"))
        let lower = bare.lowercased()
        if lower.isEmpty || plainDirectives.contains(lower) || fileDirectives.contains(lower) && lower != "secret" { return false }
        if ["auth", "key", "session", "signature", "sig", "sid"].contains(lower) { return false }
        return Masking.isSecretName(bare)
    }

    static func parseWireGuard(_ text: String) -> VPNConfig {
        var out: [String] = []
        var summary: [(String, String)] = []
        var section = ""
        var peers = 0
        var endpoints: [String] = []
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                section = trimmed.lowercased()
                if section == "[peer]" { peers += 1 }
                out.append(line)
                continue
            }
            guard let eq = trimmed.firstIndex(of: "="), !trimmed.hasPrefix("#") else { out.append(maskLine(line)); continue }
            let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
            let value = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let lower = key.lowercased()
            if wireGuardSecretKeys.contains(lower) || Masking.isSecretName(key) && lower != "publickey" {
                out.append("\(key) = \(Masking.mask)")
                continue
            }
            if section == "[interface]" && ["address", "dns", "listenport", "mtu"].contains(lower) { summary.append((key, Masking.maskString(value))) }
            if lower == "endpoint" { endpoints.append(Masking.maskString(value)) }
            out.append(maskLine(line))
        }
        summary.append((L("Peers"), String(peers)))
        if !endpoints.isEmpty { summary.append(("Endpoint", endpoints.joined(separator: ", "))) }
        return VPNConfig(kind: .wireGuard, summary: summary, blocks: [], maskedText: out.joined(separator: "\n"))
    }

    /// Subject summaries of PEM certificates (public data).
    static func certificateSubjects(_ pem: String) -> [String] {
        var out: [String] = []
        var rest = Substring(pem)
        while let start = rest.range(of: "-----BEGIN CERTIFICATE-----"), let end = rest.range(of: "-----END CERTIFICATE-----", range: start.upperBound..<rest.endIndex) {
            let b64 = rest[start.upperBound..<end.lowerBound].filter { !$0.isWhitespace }
            if let der = Data(base64Encoded: String(b64)), let cert = SecCertificateCreateWithData(nil, der as CFData),
               let s = SecCertificateCopySubjectSummary(cert) as String? {
                out.append(s)
            }
            rest = rest[end.upperBound...]
            if out.count >= 8 { break }
        }
        return out
    }
}
