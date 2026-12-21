import Foundation

/// Tiny DOM over Foundation's XMLParser. External entities are never resolved and documents
/// that declare entities are refused outright (no billion-laughs expansion).
final class XMLNode {
    let name: String
    let attributes: [String: String]
    var children: [XMLNode] = []
    var text = ""
    weak var parent: XMLNode?

    init(name: String, attributes: [String: String]) { self.name = name; self.attributes = attributes }

    subscript(_ key: String) -> String? { attributes[key] }

    func child(_ name: String) -> XMLNode? { children.first { $0.name == name } }
    func children(_ name: String) -> [XMLNode] { children.filter { $0.name == name } }
}

enum MiniXML {
    enum XMLError: Error, CustomStringConvertible {
        case entitiesDeclared, malformed(String), tooDeep, tooManyNodes, timeLimit
        var description: String {
            switch self {
            case .entitiesDeclared: return L10n.t("XML entity declarations are not allowed.")
            case .malformed(let m): return "malformed XML: \(m)"
            case .tooDeep: return "XML nesting too deep"
            case .tooManyNodes: return "too many XML elements"
            case .timeLimit: return "reading the file took too long"
            }
        }
    }

    static let maxDepth = 256
    static let maxNodes = 400_000

    static func parse(_ data: Data, deadline: Date? = nil) throws -> XMLNode {
        // Refuse DTD entity declarations (internal or external) before libxml2 sees them.
        if data.range(of: Data("<!ENTITY".utf8)) != nil { throw XMLError.entitiesDeclared }
        let delegate = Builder()
        delegate.deadline = deadline
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        let ok = parser.parse()
        if let e = delegate.failure { throw e }
        guard ok, let root = delegate.root else {
            throw XMLError.malformed(parser.parserError.map { "\(($0 as NSError).code)" } ?? "no root")
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []
        var count = 0
        var failure: XMLError?
        var deadline: Date?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            count += 1
            if count > MiniXML.maxNodes { failure = .tooManyNodes; parser.abortParsing(); return }
            if count % 1024 == 0, let deadline, Date() > deadline { failure = .timeLimit; parser.abortParsing(); return }
            if stack.count >= MiniXML.maxDepth { failure = .tooDeep; parser.abortParsing(); return }
            let node = XMLNode(name: elementName, attributes: attributeDict)
            node.parent = stack.last
            if let top = stack.last { top.children.append(node) } else { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            stack.last?.text += String(decoding: CDATABlock, as: UTF8.self)
        }

        func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { nil }

        func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) {}

        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
            failure = .entitiesDeclared; parser.abortParsing()
        }

        func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
            failure = .entitiesDeclared; parser.abortParsing()
        }
    }
}

/// Text helpers for labels that arrive as HTML (draw.io `html=1`, Graphviz HTML labels).
enum HTMLText {
    /// Labels longer than this are cut: nobody reads them in a box, and text layout is slow.
    static let maxLabel = 20_000

    static func limited(_ s: String) -> String {
        // UTF-8 length first: counting characters walks the whole string.
        guard s.utf8.count > maxLabel, let end = s.index(s.startIndex, offsetBy: maxLabel, limitedBy: s.endIndex), end < s.endIndex else { return s }
        return String(s[..<end]) + "…"
    }

    /// Strips tags, turns block/line-break tags into newlines and decodes common entities.
    /// Linear in the input (a "<" without any ">" after it is plain text, looked up once) and
    /// limited to `maxLabel` characters of output.
    static func plain(_ html: String) -> String {
        var out = ""
        var length = 0
        var i = html.startIndex
        var moreTags = true
        while i < html.endIndex {
            if length >= maxLabel { out.append("…"); break }
            let c = html[i]
            // "<" followed by a space or a digit is text ("a < b"), not a tag.
            let next = html.index(after: i)
            let startsTag = c == "<" && moreTags && next < html.endIndex && (html[next].isLetter || "/!?".contains(html[next]))
            if startsTag, let close = html[next...].firstIndex(of: ">") {
                let tag = html[next..<close].lowercased()
                let name = tag.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).split(whereSeparator: { $0 == " " || $0 == "/" }).first.map(String.init) ?? ""
                if name == "br" {
                    out.append("\n")
                } else if ["div", "p", "tr", "li", "h1", "h2", "h3", "h4", "h5", "h6", "hr"].contains(name) {
                    if !out.isEmpty && !out.hasSuffix("\n") { out.append("\n") }
                } else if name == "td" || name == "th", !tag.hasPrefix("/"), !out.isEmpty, !out.hasSuffix("\n") {
                    out.append(" ")
                }
                i = html.index(after: close)
                continue
            }
            if startsTag { moreTags = false }
            out.append(c)
            length += 1
            i = next
        }
        return decodeEntities(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].prefix(12).firstIndex(of: ";") {
                let name = String(s[s.index(after: i)..<semi])
                var rep: String?
                switch name {
                case "amp": rep = "&"
                case "lt": rep = "<"
                case "gt": rep = ">"
                case "quot": rep = "\""
                case "apos", "#39": rep = "'"
                case "nbsp": rep = "\u{00A0}"
                default:
                    if name.hasPrefix("#x") || name.hasPrefix("#X"), let v = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                    else if name.hasPrefix("#"), let v = UInt32(name.dropFirst()), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                }
                if let rep { out += rep; i = s.index(after: semi); continue }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out.replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}
