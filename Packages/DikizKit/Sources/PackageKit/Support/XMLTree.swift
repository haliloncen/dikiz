import Foundation

/// Tiny DOM over Foundation's XMLParser. External entities and DTDs are never resolved
/// (`shouldResolveExternalEntities = false`), node count and depth are capped.
final class XMLNode {
    let name: String
    let attributes: [String: String]
    var children: [XMLNode] = []
    var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// Local name without a namespace prefix ("ovf:Info" -> "Info").
    var localName: String { name.split(separator: ":").last.map(String.init) ?? name }

    func attr(_ key: String) -> String? {
        if let v = attributes[key] { return v }
        for (k, v) in attributes where k.split(separator: ":").last.map(String.init) == key { return v }
        return nil
    }

    func child(_ local: String) -> XMLNode? { children.first { $0.localName == local } }
    func all(_ local: String) -> [XMLNode] { children.filter { $0.localName == local } }

    /// Depth-first search for every descendant with this local name.
    func descendants(_ local: String, limit: Int = 100_000) -> [XMLNode] {
        var out: [XMLNode] = []
        var stack: [XMLNode] = [self]
        while let n = stack.popLast(), out.count < limit {
            for c in n.children.reversed() { stack.append(c) }
            if n !== self && n.localName == local { out.append(n) }
        }
        return out
    }

    func first(_ local: String) -> XMLNode? { descendants(local, limit: 1).first }

    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Text of a direct child element.
    func value(_ local: String) -> String? {
        guard let t = child(local)?.trimmedText, !t.isEmpty else { return nil }
        return t
    }

    static func parse(_ data: Data, maxNodes: Int = 400_000) throws -> XMLNode {
        // Entity declarations are never needed by the formats we read; refusing them rules out
        // entity-expansion bombs as well as external entities.
        if data.prefix(256 * 1024).range(of: Data("<!ENTITY".utf8)) != nil { throw ParseError.unsupported("xml entities") }
        let builder = Builder(maxNodes: maxNodes)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.delegate = builder
        _ = parser.parse()
        // A partial tree (truncated or malformed document) is still worth showing.
        if let root = builder.root { return root }
        throw ParseError.invalid("xml")
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []
        var nodes = 0
        let maxNodes: Int
        var aborted = false
        init(maxNodes: Int) { self.maxNodes = maxNodes }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            nodes += 1
            if nodes > maxNodes || stack.count > 256 { aborted = true; parser.abortParsing(); return }
            let node = XMLNode(name: elementName, attributes: attributeDict)
            if let parent = stack.last { parent.children.append(node) } else if root == nil { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard let n = stack.last, n.text.utf8.count < 1_000_000 else { return }
            n.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard let n = stack.last, n.text.utf8.count < 1_000_000 else { return }
            n.text += String(decoding: CDATABlock, as: UTF8.self)
        }

        func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { nil }
    }
}
