import Core
import Foundation
import SecretSniff
import Security

/// One node of a property-list tree (class: NSOutlineView needs stable object identity).
public final class PlistNode {
    public enum Kind: String, Sendable {
        case dictionary = "Dictionary", array = "Array", string = "String", number = "Number"
        case boolean = "Boolean", date = "Date", data = "Data", uid = "UID", unknown = "?"
    }

    public let key: String
    public let kind: Kind
    public let value: String
    public internal(set) var children: [PlistNode]
    public internal(set) var masked: Bool

    init(key: String, kind: Kind, value: String, children: [PlistNode] = [], masked: Bool = false) {
        self.key = key; self.kind = kind; self.value = value; self.children = children; self.masked = masked
    }

    public var typeLabel: String { L(kind.rawValue) }

    /// Indented text dump (golden tests).
    public func dump(indent: Int = 0, into out: inout String, maxLines: Int = .max) {
        if out.count > 4_000_000 { return }
        let pad = String(repeating: "  ", count: indent)
        out += "\(pad)\(key) [\(kind.rawValue)] \(value)\n"
        for c in children { c.dump(indent: indent + 1, into: &out, maxLines: maxLines) }
    }

    func find(_ path: [String]) -> PlistNode? {
        guard let first = path.first else { return self }
        return children.first { $0.key == first }?.find(Array(path.dropFirst()))
    }
}

/// A parsed property list with its format and (optionally) XML source.
public struct PlistDocument {
    public enum Format: String, Sendable { case xml = "XML", binary = "Binary", openStep = "OpenStep" }
    public let root: PlistNode
    public let format: Format
    public let isKeyedArchive: Bool
    public let nodeCount: Int
    public let truncated: Bool
    /// XML text: the file itself (XML) or a conversion (binary). Nil when too large, and always nil
    /// for masked documents: the source text would show what the tree hides.
    public let xmlSource: String?

    public var formatLabel: String {
        switch format {
        case .xml: return L("XML property list")
        case .binary: return L("Binary property list")
        case .openStep: return L("OpenStep property list")
        }
    }
}

public enum PlistError: Error, CustomStringConvertible {
    case notAPropertyList(String)
    public var description: String {
        switch self { case .notAPropertyList(let why): return "not a property list: \(why)" }
    }
}

/// Builds a display tree from PropertyListSerialization output. Never unarchives objects:
/// NSKeyedArchiver files are shown as their raw `$objects`/`$top` structure.
public enum PlistTreeBuilder {
    public static let maxNodes = 50_000
    public static let maxDepth = 64
    public static let maxSourceBytes = 2 * 1024 * 1024
    public static let maxFileBytes: Int64 = 64 * 1024 * 1024

    public static func load(_ url: URL, mask: Bool = false, deadline: Date = .distantFuture) throws -> PlistDocument {
        let data = try FileReading.mapped(url, maxBytes: maxFileBytes)
        return try parse(data, mask: mask, deadline: deadline)
    }

    public static func parse(_ data: Data, mask: Bool = false, rootKey: String? = nil, deadline: Date = .distantFuture) throws -> PlistDocument {
        let (object, format) = try decode(data)
        return document(object, format: format, data: data, mask: mask, rootKey: rootKey, deadline: deadline)
    }

    static func decode(_ data: Data) throws -> (Any, PlistDocument.Format) {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        } catch {
            throw PlistError.notAPropertyList((error as NSError).localizedDescription)
        }
        // The OpenStep parser accepts any bare word ("bplist00garbage"), so a scalar root there means
        // the file is not a property list.
        if format == .openStep, !(object is [String: Any]), !(object is [Any]) {
            throw PlistError.notAPropertyList("no dictionary or array")
        }
        return (object, format == .binary ? .binary : (format == .openStep ? .openStep : .xml))
    }

    static func document(_ object: Any, format: PlistDocument.Format, data: Data, mask: Bool, rootKey: String?, deadline: Date) -> PlistDocument {
        var build = Build(mask: mask, deadline: deadline)
        let root = node(key: rootKey ?? L("Root"), object, depth: 0, &build, parentSecret: false)
        var keyed = false
        if let dict = object as? [String: Any], let archiver = dict["$archiver"] as? String,
           archiver.contains("KeyedArchiver"), dict["$objects"] != nil {
            keyed = true
        }
        var source: String?
        if !mask, data.count <= maxSourceBytes {
            if format == .xml {
                source = (String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)).map(maskedSource)
            } else if build.canContinue, !build.cutByDepth, build.scalarBytes <= maxSourceBytes,
                      let xml = try? PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0),
                      xml.count <= maxSourceBytes {
                // Only after the whole tree fitted the budget: a tiny binary plist that references the
                // same objects over and over would expand without limit here.
                source = String(data: xml, encoding: .utf8).map(maskedSource)
            }
        }
        return PlistDocument(root: root, format: format, isKeyedArchive: keyed, nodeCount: maxNodes - build.budget,
                             truncated: !build.canContinue, xmlSource: source)
    }

    /// The XML source tab hides what the tree hides: the text mask every viewer uses for a
    /// property list (`TextMasking`, values under secret keys and credential-shaped strings).
    static func maskedSource(_ xml: String) -> String {
        TextMasking.mask(xml, fileName: "source.plist", languageID: "xml")?.text ?? xml
    }

    /// Limits shared by the whole tree.
    struct Build {
        let mask: Bool
        let deadline: Date
        var budget = maxNodes
        var outOfTime = false
        var cutByDepth = false
        var scalarBytes = 0
        var canContinue: Bool { budget > 0 && !outOfTime }
    }

    static func node(key: String, _ object: Any, depth: Int, _ build: inout Build, parentSecret: Bool) -> PlistNode {
        build.budget -= 1
        if build.budget & 255 == 0 && Date() > build.deadline { build.outOfTime = true }
        let mask = build.mask
        // Values under a secret key are hidden in every plist (owner rule 2026-12-19: masking has
        // no exceptions; a LaunchAgent's `DB_PASSWORD` too), not only in configuration profiles.
        let secret = parentSecret || ProfileMasking.isSecretKey(key)
        switch object {
        case let dict as [String: Any]:
            let n = PlistNode(key: key, kind: .dictionary, value: LF("%@ items", DataFormat.count(dict.count)))
            if depth < maxDepth {
                for k in dict.keys.sorted() where build.canContinue {
                    n.children.append(node(key: k, dict[k]!, depth: depth + 1, &build, parentSecret: secret))
                }
            } else { build.cutByDepth = true }
            return n
        case let array as [Any]:
            let n = PlistNode(key: key, kind: .array, value: LF("%@ items", DataFormat.count(array.count)))
            if depth < maxDepth {
                for (i, v) in array.enumerated() where build.canContinue {
                    n.children.append(node(key: "\(i)", v, depth: depth + 1, &build, parentSecret: secret))
                }
            } else { build.cutByDepth = true }
            return n
        case let text as NSString:
            // Cut long strings first: thousands of nodes may reference the same megabyte.
            let length = text.length
            build.scalarBytes += length
            let s = length > 20_000 ? text.substring(to: 20_000) : text as String
            if secret { return PlistNode(key: key, kind: .string, value: s.isEmpty ? "" : "\(Masking.mask) (\(length))", masked: true) }
            // Credentials inside a harmless key's value, as the source tab and the thumbnail mask them
            // (`TextMasking`): the password of `scheme://user:password@host`, token formats, webhook URLs.
            let credentials = CredentialMasking.mask(s, mode: .formats)
            let shown = mask ? ProfileMasking.string(credentials.text) : SecretGuard.cell(DataFormat.cell(credentials.text, max: 2000))
            return PlistNode(key: key, kind: .string, value: DataFormat.cell(shown, max: 2000),
                             masked: credentials.maskedValues > 0 || (mask && shown.hasPrefix(Masking.mask)))
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return PlistNode(key: key, kind: .boolean, value: n.boolValue ? "YES" : "NO")
            }
            if secret { return PlistNode(key: key, kind: .number, value: Masking.mask, masked: true) }
            return PlistNode(key: key, kind: .number, value: numberText(n))
        case let d as Date:
            return PlistNode(key: key, kind: .date, value: DataFormat.date(d))
        case let d as Data:
            build.scalarBytes += d.count
            if mask {
                // Certificates are public: show their subject. Anything else (PKCS#12, keys,
                // encrypted payloads) is masked in profiles.
                if !secret, let cert = SecCertificateCreateWithData(nil, d as CFData) {
                    let subject = (SecCertificateCopySubjectSummary(cert) as String?) ?? "?"
                    return PlistNode(key: key, kind: .data, value: "\(L("certificate")) · \(subject) · \(DataFormat.bytes(d.count))")
                }
                return PlistNode(key: key, kind: .data, value: "\(Masking.mask) (\(DataFormat.bytes(d.count)))", masked: true)
            }
            if secret { return PlistNode(key: key, kind: .data, value: "\(Masking.mask) (\(DataFormat.bytes(d.count)))", masked: true) }
            return PlistNode(key: key, kind: .data, value: dataSummary(d))
        default:
            // CFKeyedArchiverUID and anything else PropertyListSerialization may hand back.
            let text = String(describing: object)
            if let r = text.range(of: "value = ") {
                let digits = text[r.upperBound...].prefix { $0.isNumber }
                return PlistNode(key: key, kind: .uid, value: "UID \(digits)")
            }
            return PlistNode(key: key, kind: .unknown, value: "")
        }
    }

    static func numberText(_ n: NSNumber) -> String {
        let type = String(cString: n.objCType)
        if type == "d" || type == "f" {
            let d = n.doubleValue
            if d.isFinite && d == d.rounded() && abs(d) < 1e15 { return String(format: "%.1f", d) }
            return "\(d)"
        }
        return n.stringValue
    }

    static func dataSummary(_ d: Data) -> String {
        var kind = ""
        if d.starts(with: Array("bplist00".utf8)) { kind = "binary plist · " }
        else if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) { kind = "PNG · " }
        else if d.starts(with: [0xFF, 0xD8, 0xFF]) { kind = "JPEG · " }
        else if d.starts(with: [0x30, 0x82]) { kind = "DER · " }
        return "\(kind)\(DataFormat.bytes(d.count)) · \(DataFormat.hexPreview(d, max: 12))"
    }
}
