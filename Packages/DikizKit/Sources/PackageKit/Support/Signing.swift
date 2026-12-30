import Foundation
import Security

/// Certificate and CMS helpers on the public Security API. Nothing here touches the network:
/// trust is not evaluated, the report only names the signer.
enum Certs {
    struct Summary: Equatable {
        var commonName: String
        var organisation: String?
        var unit: String?
        var notAfter: Date?
        var issuer: String?

        /// "Developer ID Application: Name (TEAMID)" style line.
        var line: String {
            var s = commonName
            if let unit, !commonName.contains(unit) { s += " · \(unit)" }
            return s
        }
    }

    static func summary(der: Data) -> Summary? {
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return nil }
        return summary(cert)
    }

    static func summary(_ cert: SecCertificate) -> Summary {
        var cn: CFString?
        SecCertificateCopyCommonName(cert, &cn)
        let name = (cn as String?) ?? (SecCertificateCopySubjectSummary(cert) as String?) ?? "?"
        var s = Summary(commonName: name)
        let keys = [kSecOIDX509V1SubjectName, kSecOIDX509V1ValidityNotAfter, kSecOIDX509V1IssuerName] as CFArray
        if let values = SecCertificateCopyValues(cert, keys, nil) as? [String: Any] {
            if let subject = values[kSecOIDX509V1SubjectName as String] as? [String: Any],
               let list = subject[kSecPropertyKeyValue as String] as? [[String: Any]] {
                for item in list {
                    let label = item[kSecPropertyKeyLabel as String] as? String
                    let value = item[kSecPropertyKeyValue as String] as? String
                    if label == (kSecOIDOrganizationName as String) { s.organisation = value }
                    if label == (kSecOIDOrganizationalUnitName as String) { s.unit = value }
                }
            }
            if let na = values[kSecOIDX509V1ValidityNotAfter as String] as? [String: Any],
               let n = na[kSecPropertyKeyValue as String] as? NSNumber {
                s.notAfter = Date(timeIntervalSinceReferenceDate: n.doubleValue)
            }
            if let issuer = values[kSecOIDX509V1IssuerName as String] as? [String: Any],
               let list = issuer[kSecPropertyKeyValue as String] as? [[String: Any]] {
                for item in list where (item[kSecPropertyKeyLabel as String] as? String) == (kSecOIDCommonName as String) {
                    s.issuer = item[kSecPropertyKeyValue as String] as? String
                }
            }
        }
        return s
    }
}

/// CMS (PKCS #7) SignedData: content and signer certificates.
struct CMSInfo {
    var content: Data?
    var certificates: [Certs.Summary] = []
    var signingTime: Date?

    /// Decodes a CMS blob. `detached` is the signed content for detached signatures.
    static func decode(_ der: Data, detached: Data? = nil) -> CMSInfo? {
        guard der.count > 16, der.count < 8 * 1024 * 1024 else { return nil }
        var decoderOut: CMSDecoder?
        guard CMSDecoderCreate(&decoderOut) == errSecSuccess, let decoder = decoderOut else { return nil }
        let status = der.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return errSecParam }
            return CMSDecoderUpdateMessage(decoder, base, der.count)
        }
        guard status == errSecSuccess else { return nil }
        if let detached { CMSDecoderSetDetachedContent(decoder, detached as CFData) }
        guard CMSDecoderFinalizeMessage(decoder) == errSecSuccess else { return nil }
        var info = CMSInfo()
        var content: CFData?
        if CMSDecoderCopyContent(decoder, &content) == errSecSuccess, let content { info.content = content as Data }
        var certs: CFArray?
        if CMSDecoderCopyAllCerts(decoder, &certs) == errSecSuccess, let list = certs as? [SecCertificate] {
            var leaf: SecCertificate?
            CMSDecoderCopySignerCert(decoder, 0, &leaf)
            info.certificates = chain(list.map { Certs.summary($0) }, leaf: leaf.map { Certs.summary($0) })
        }
        var time = CFAbsoluteTime()
        if CMSDecoderCopySignerSigningTime(decoder, 0, &time) == errSecSuccess {
            info.signingTime = Date(timeIntervalSinceReferenceDate: time)
        }
        return info
    }

    /// CMS stores certificates in arbitrary order: start at the signer and follow the issuers.
    static func chain(_ all: [Certs.Summary], leaf: Certs.Summary?) -> [Certs.Summary] {
        guard let leaf else { return all }
        var out = [leaf]
        while out.count < all.count, let issuer = out.last?.issuer, issuer != out.last?.commonName,
              let next = all.first(where: { $0.commonName == issuer && !out.contains($0) }) {
            out.append(next)
        }
        return out
    }

    /// The signer's own certificate.
    var signer: Certs.Summary? { certificates.first }
}

/// Apple code-signature SuperBlob (embedded in Mach-O LC_CODE_SIGNATURE and in UDIF images).
struct CodeSignatureInfo: Equatable {
    var identifier: String?
    var teamID: String?
    var flags: UInt32 = 0
    var hashType: String?
    var codeDirectoryVersion: UInt32 = 0
    var entitlements: [String] = []
    var hasCMS = false
    var signerChain: [Certs.Summary] = []
    var signingTime: Date?

    var isAdHoc: Bool { flags & 0x2 != 0 }
    var hardenedRuntime: Bool { flags & 0x10000 != 0 }
    var linkerSigned: Bool { flags & 0x20000 != 0 }

    var flagNames: [String] {
        let names: [(UInt32, String)] = [(0x2, "adhoc"), (0x4, "get-task-allow"), (0x100, "hard"), (0x200, "kill"),
                                         (0x400, "expires"), (0x800, "restrict"), (0x1000, "enforcement"),
                                         (0x2000, "library-validation"), (0x10000, "runtime"), (0x20000, "linker-signed")]
        return names.filter { flags & $0.0 != 0 }.map(\.1)
    }

    static func parse(_ blob: Data) throws -> CodeSignatureInfo {
        let r = ByteReader(blob)
        guard try r.u32be(0) == 0xFADE0CC0 else { throw ParseError.invalid("superblob magic") }
        let count = Int(try r.u32be(8))
        guard count <= 64 else { throw ParseError.invalid("too many blobs") }
        var info = CodeSignatureInfo()
        for i in 0..<count {
            let type = try r.u32be(12 + i * 8)
            let offset = Int(try r.u32be(16 + i * 8))
            guard offset + 8 <= blob.count else { continue }
            let magic = try r.u32be(offset)
            let length = Int(try r.u32be(offset + 4))
            guard length >= 8, offset + length <= blob.count else { continue }
            switch magic {
            case 0xFADE0C02 where type == 0:
                try parseCodeDirectory(r, at: offset, length: length, into: &info)
            case 0xFADE7171:
                let xml = try r.bytes(offset + 8, length - 8)
                info.entitlements = Entitlements.lines(fromPlist: xml)
            case 0xFADE0B01:
                if length > 8 {
                    info.hasCMS = true
                    if let cms = CMSInfo.decode(try r.bytes(offset + 8, length - 8)) {
                        info.signerChain = cms.certificates
                        info.signingTime = cms.signingTime
                    }
                }
            default: break
            }
        }
        return info
    }

    private static func parseCodeDirectory(_ r: ByteReader, at o: Int, length: Int, into info: inout CodeSignatureInfo) throws {
        info.codeDirectoryVersion = try r.u32be(o + 8)
        info.flags = try r.u32be(o + 12)
        let identOffset = Int(try r.u32be(o + 20))
        if identOffset > 0 && identOffset < length { info.identifier = Fmt.clean(try r.cString(o + identOffset, max: 512)) }
        let hashType = try r.u8(o + 37)
        info.hashType = [1: "SHA-1", 2: "SHA-256", 3: "SHA-256 (truncated)", 4: "SHA-384"][hashType] ?? "type \(hashType)"
        if info.codeDirectoryVersion >= 0x20200, length >= 52 {
            let teamOffset = Int(try r.u32be(o + 48))
            if teamOffset > 0 && teamOffset < length { info.teamID = Fmt.clean(try r.cString(o + teamOffset, max: 64)) }
        }
    }

    /// Rows for a report section. The hardened runtime exists on macOS only.
    func rows(isMac: Bool = true) -> [Report.Row] {
        var rows: [Report.Row] = []
        if let identifier { rows.append(.init(L("Identifier"), identifier)) }
        if isAdHoc {
            rows.append(.init(L("Signed by"), L("Ad-hoc signature")))
        } else if let leaf = signerChain.first {
            rows.append(.init(L("Signed by"), leaf.line))
            rows.append(.init(L("Signature check"), L("signer as stated in the file, not verified")))
        } else if hasCMS {
            rows.append(.init(L("Signed by"), "CMS"))
        }
        if let teamID, !teamID.isEmpty { rows.append(.init(L("Team"), teamID)) }
        if isMac { rows.append(.init(L("Hardened runtime"), Loc.yesNo(hardenedRuntime))) }
        if let signingTime { rows.append(.init(L("Signing time"), Fmt.date(signingTime))) }
        if let hashType {
            let parts = ["v\(String(codeDirectoryVersion, radix: 16))", hashType, flagNames.joined(separator: ", ")]
            rows.append(.init("CodeDirectory", parts.filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        return rows
    }
}

enum Entitlements {
    /// "key = value" lines from an entitlements plist (XML or binary). Values are summarised.
    static func lines(fromPlist data: Data) -> [String] {
        guard let dict = (try? Plist.parse(data)) as? [String: Any] else { return [] }
        return lines(dict)
    }

    static func lines(_ dict: [String: Any]) -> [String] {
        dict.keys.sorted().prefix(400).map { "\(Fmt.clean($0, max: 200)) = \(Plist.summary(dict[$0]!))" }
    }
}

/// Safe property-list parsing (no entity declarations, size-capped).
enum Plist {
    static func parse(_ data: Data) throws -> Any {
        guard data.count <= 32 * 1024 * 1024 else { throw ParseError.tooLarge("plist") }
        if data.prefix(64 * 1024).range(of: Data("<!ENTITY".utf8)) != nil { throw ParseError.unsupported("xml entities") }
        return try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    }

    static func dict(_ data: Data) -> [String: Any]? { (try? parse(data)) as? [String: Any] }

    static func dict(at url: URL, maxBytes: Int = 8 * 1024 * 1024) -> [String: Any]? {
        guard let d = try? FileWindow(url).head(maxBytes) else { return nil }
        return dict(d)
    }

    /// Larger dictionaries are only counted by `summary`.
    static let maxKeys = 10_000

    /// Compact one-line description of a plist value.
    static func summary(_ v: Any, depth: Int = 0) -> String {
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        }
        switch v {
        case let s as String: return Fmt.clean(s, max: 160)
        case let d as Date: return Fmt.date(d)
        case let d as Data: return "<\(d.count) bytes>"
        case let a as [Any]:
            if depth > 1 { return "[\(a.count)]" }
            let parts = a.prefix(8).map { summary($0, depth: depth + 1) }
            return "[" + parts.joined(separator: ", ") + (a.count > 8 ? ", …" : "") + "]"
        case let d as NSDictionary:       // not bridged as a whole: lists may hold the same large one many times
            if depth > 1 || d.count > maxKeys { return "{\(d.count)}" }
            guard let d = d as? [String: Any] else { return "\(d)" }
            let parts = d.keys.sorted().prefix(6).map { "\($0): \(Secrets.isSensitive(key: $0) ? Secrets.mask : summary(d[$0]!, depth: depth + 1))" }
            return "{" + parts.joined(separator: ", ") + (d.count > 6 ? ", …" : "") + "}"
        default: return "\(v)"
        }
    }
}
