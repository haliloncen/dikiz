import Foundation

/// Graphviz DOT language parser (graph/digraph/strict, node/edge/attr statements, subgraphs and
/// clusters, edge chains, quoted/HTML/numeral ids, comments). Graphviz itself (EPL-2.0) is not
/// used; layout is ours (`DOTLayout`). Parsing never executes anything from the file.
public struct DOTGraph {
    public struct Node {
        public let id: String
        public var attrs: [String: String]
        /// Innermost cluster index or nil (root).
        public var cluster: Int?
    }

    public struct Edge {
        public let from: Int
        public let to: Int
        public var attrs: [String: String]
    }

    public struct Cluster {
        public let name: String
        public var attrs: [String: String]
        public let parent: Int?
        public let depth: Int
    }

    public var directed = false
    public var strict = false
    public var name = ""
    public var attrs: [String: String] = [:]
    public var nodes: [Node] = []
    public var edges: [Edge] = []
    public var clusters: [Cluster] = []
    /// Groups from `rank=same|min|max|source|sink` subgraphs.
    public var rankGroups: [(kind: String, nodes: [Int])] = []
    var nodeIndex: [String: Int] = [:]
}

public enum DOTParser {
    public enum DOTError: Error, CustomStringConvertible, Equatable {
        case syntax(String, line: Int)
        case tooLarge
        case notDOT

        public var description: String {
            switch self {
            case .syntax(let m, let line): return "DOT syntax error on line \(line): \(m)"
            case .tooLarge: return "graph too large"
            case .notDOT: return L10n.t("Not a DOT graph.")
            }
        }
    }

    public static let maxNodes = 5_000
    /// Marks ids that were HTML strings (`<...>`), so labels can be treated as HTML.
    public static let htmlPrefix = "\u{1}html:"
    public static let maxEdges = 20_000

    public static func parse(_ text: String) throws -> DOTGraph {
        var p = Parser(tokens: try Lexer.tokens(text))
        return try p.parseGraph()
    }

    // MARK: Lexer

    enum Token: Equatable {
        case id(String, quoted: Bool)
        case punct(Character)        // { } [ ] = ; , :
        case edgeOp(directed: Bool)
        case eof
    }

    struct Lexer {
        static func tokens(_ text: String) throws -> [(Token, Int)] {
            let s = Array(text.unicodeScalars)
            var out: [(Token, Int)] = []
            var i = 0, line = 1
            var atLineStart = true
            func peek(_ k: Int) -> Unicode.Scalar? { i + k < s.count ? s[i + k] : nil }
            while i < s.count {
                let c = s[i]
                if c == "\n" { line += 1; i += 1; atLineStart = true; continue }
                if c == " " || c == "\t" || c == "\r" || c == "\u{FEFF}" || c == "\u{0B}" || c == "\u{0C}" { i += 1; continue }
                if c == "#" && atLineStart { while i < s.count && s[i] != "\n" { i += 1 }; continue }
                atLineStart = false
                if c == "/" && peek(1) == "/" { while i < s.count && s[i] != "\n" { i += 1 }; continue }
                if c == "/" && peek(1) == "*" {
                    i += 2
                    while i < s.count && !(s[i] == "*" && peek(1) == "/") { if s[i] == "\n" { line += 1 }; i += 1 }
                    i = min(s.count, i + 2)
                    continue
                }
                if "{}[]=;,:".unicodeScalars.contains(c) { out.append((.punct(Character(c)), line)); i += 1; continue }
                if c == "-" && (peek(1) == ">" || peek(1) == "-") {
                    out.append((.edgeOp(directed: peek(1) == ">"), line)); i += 2; continue
                }
                if c == "\"" {
                    var v = String.UnicodeScalarView()
                    i += 1
                    var closed = false
                    while i < s.count {
                        let d = s[i]
                        if d == "\\" && i + 1 < s.count {
                            let e = s[i + 1]
                            if e == "\"" { v.append("\""); i += 2; continue }
                            if e == "\n" { line += 1; i += 2; continue }
                            if e == "\r" { i += 2; if i < s.count && s[i] == "\n" { i += 1; line += 1 }; continue }
                            v.append(d); v.append(e); i += 2; continue
                        }
                        if d == "\"" { closed = true; i += 1; break }
                        if d == "\n" { line += 1 }
                        v.append(d)
                        i += 1
                    }
                    if !closed { throw DOTError.syntax("unterminated string", line: line) }
                    // "a" + "b" concatenation.
                    if case .id(let prev, quoted: true)? = out.last?.0, out.count >= 2, out[out.count - 2].0 == .punct("+") {
                        out.removeLast(2)
                        out.append((.id(prev + String(v), quoted: true), line))
                    } else {
                        out.append((.id(String(v), quoted: true), line))
                    }
                    continue
                }
                if c == "+" { out.append((.punct("+"), line)); i += 1; continue }
                if c == "<" {
                    var depth = 0
                    var v = String.UnicodeScalarView()
                    while i < s.count {
                        let d = s[i]
                        if d == "\n" { line += 1 }
                        if d == "<" { depth += 1; if depth == 1 { i += 1; continue } }
                        if d == ">" { depth -= 1; if depth == 0 { i += 1; break } }
                        v.append(d)
                        i += 1
                    }
                    if depth != 0 { throw DOTError.syntax("unterminated HTML label", line: line) }
                    out.append((.id(DOTParser.htmlPrefix + String(v), quoted: true), line))
                    continue
                }
                if c == "-" || c == "." || ("0"..."9").contains(c) {
                    var v = String.UnicodeScalarView()
                    if c == "-" { v.append(c); i += 1 }
                    while i < s.count, ("0"..."9").contains(s[i]) || s[i] == "." { v.append(s[i]); i += 1 }
                    if v.isEmpty || String(v) == "-" { throw DOTError.syntax("unexpected '-'", line: line) }
                    out.append((.id(String(v), quoted: false), line))
                    continue
                }
                if isIDStart(c) {
                    var v = String.UnicodeScalarView()
                    while i < s.count, isIDStart(s[i]) || ("0"..."9").contains(s[i]) { v.append(s[i]); i += 1 }
                    out.append((.id(String(v), quoted: false), line))
                    continue
                }
                throw DOTError.syntax("unexpected character '\(Character(c))'", line: line)
            }
            out.append((.eof, line))
            return out
        }

        static func isIDStart(_ c: Unicode.Scalar) -> Bool {
            ("a"..."z").contains(c) || ("A"..."Z").contains(c) || c == "_" || c.value >= 0x80
        }
    }

    // MARK: Parser

    struct Scope {
        var nodeDefaults: [String: String] = [:]
        var edgeDefaults: [String: String] = [:]
        var cluster: Int?
    }

    struct Parser {
        let tokens: [(Token, Int)]
        var pos = 0
        var g = DOTGraph()
        var scopes: [Scope] = [Scope()]
        /// Node members collected per open subgraph (innermost last).
        var members: [[Int]] = []
        var subgraphIsCluster: [Bool] = []
        var subgraphRank: [String?] = []
        var depth = 0
        var strictPairs = Set<[Int]>()

        init(tokens: [(Token, Int)]) { self.tokens = tokens }

        var tok: Token { tokens[pos].0 }
        var line: Int { tokens[pos].1 }
        mutating func next() { if pos < tokens.count - 1 { pos += 1 } }

        func keyword(_ t: Token, _ k: String) -> Bool {
            if case .id(let v, quoted: false) = t { return v.lowercased() == k }
            return false
        }

        mutating func expect(_ c: Character) throws {
            guard tok == .punct(c) else { throw DOTError.syntax("expected '\(c)'", line: line) }
            next()
        }

        mutating func parseGraph() throws -> DOTGraph {
            if keyword(tok, "strict") { g.strict = true; next() }
            if keyword(tok, "digraph") { g.directed = true } else if !keyword(tok, "graph") { throw DOTError.notDOT }
            next()
            if case .id(let name, _) = tok { g.name = name; next() }
            try expect("{")
            try stmtList()
            try expect("}")
            return g
        }

        mutating func stmtList() throws {
            while tok != .punct("}") && tok != .eof {
                try stmt()
                while tok == .punct(";") || tok == .punct(",") { next() }
            }
        }

        mutating func attrList() throws -> [String: String] {
            var attrs: [String: String] = [:]
            while tok == .punct("[") {
                next()
                while tok != .punct("]") {
                    guard case .id(let k, _) = tok else { throw DOTError.syntax("expected attribute name", line: line) }
                    next()
                    var v = "true"
                    if tok == .punct("=") {
                        next()
                        guard case .id(let value, _) = tok else { throw DOTError.syntax("expected attribute value", line: line) }
                        v = value
                        next()
                    }
                    attrs[k] = v
                    while tok == .punct(",") || tok == .punct(";") { next() }
                    if tok == .eof { throw DOTError.syntax("unterminated attribute list", line: line) }
                }
                next()
            }
            return attrs
        }

        mutating func node(_ id: String) throws -> Int {
            let scope = scopes[scopes.count - 1]
            let index: Int
            if let i = g.nodeIndex[id] {
                if let c = scope.cluster, isDeeper(c, than: g.nodes[i].cluster) { g.nodes[i].cluster = c }
                index = i
            } else {
                guard g.nodes.count < DOTParser.maxNodes else { throw DOTError.tooLarge }
                g.nodes.append(DOTGraph.Node(id: id, attrs: scope.nodeDefaults, cluster: scope.cluster))
                index = g.nodes.count - 1
                g.nodeIndex[id] = index
            }
            if !members.isEmpty { members[members.count - 1].append(index) }
            return index
        }

        func isDeeper(_ c: Int, than other: Int?) -> Bool {
            guard let other else { return true }
            var p: Int? = c
            while let q = p { if q == other { return c != other }; p = g.clusters[q].parent }
            return false
        }

        /// One operand of an edge statement: a node id (with optional port) or a subgraph.
        mutating func operand() throws -> [Int] {
            if keyword(tok, "subgraph") || tok == .punct("{") { return try subgraph() }
            guard case .id(let id, _) = tok else { throw DOTError.syntax("expected node id", line: line) }
            next()
            if tok == .punct(":") { // port[:compass]
                next(); if case .id = tok { next() }
                if tok == .punct(":") { next(); if case .id = tok { next() } }
            }
            return [try node(id)]
        }

        mutating func stmt() throws {
            depth += 1
            defer { depth -= 1 }
            if depth > 200 { throw DOTError.syntax("nesting too deep", line: line) }
            if keyword(tok, "graph") || keyword(tok, "node") || keyword(tok, "edge"), pos + 1 < tokens.count, tokens[pos + 1].0 == .punct("[") {
                var which = ""
                if case .id(let v, _) = tok { which = v.lowercased() }
                next()
                let attrs = try attrList()
                switch which {
                case "node": scopes[scopes.count - 1].nodeDefaults.merge(attrs) { $1 }
                case "edge": scopes[scopes.count - 1].edgeDefaults.merge(attrs) { $1 }
                default: setGraphAttrs(attrs)
                }
                return
            }
            if case .id(let k, _) = tok, pos + 1 < tokens.count, tokens[pos + 1].0 == .punct("=") {
                next(); next()
                guard case .id(let v, _) = tok else { throw DOTError.syntax("expected value", line: line) }
                next()
                setGraphAttrs([k: v])
                return
            }
            var operands: [[Int]] = [try operand()]
            while case .edgeOp = tok {
                next()
                operands.append(try operand())
            }
            if operands.count == 1 {
                let attrs = try attrList()
                if !attrs.isEmpty { for n in operands[0] { g.nodes[n].attrs.merge(attrs) { $1 } } }
                return
            }
            let attrs = scopes[scopes.count - 1].edgeDefaults.merging(try attrList()) { $1 }
            for k in 0..<(operands.count - 1) {
                for a in operands[k] {
                    for b in operands[k + 1] {
                        guard g.edges.count < DOTParser.maxEdges else { throw DOTError.tooLarge }
                        // strict: one edge per pair (and direction).
                        if g.strict, !strictPairs.insert(g.directed || a <= b ? [a, b] : [b, a]).inserted { continue }
                        g.edges.append(DOTGraph.Edge(from: a, to: b, attrs: attrs))
                    }
                }
            }
        }

        mutating func setGraphAttrs(_ attrs: [String: String]) {
            if scopes.count == 1 { g.attrs.merge(attrs) { $1 }; return }
            if subgraphIsCluster.last == true, let c = scopes[scopes.count - 1].cluster {
                g.clusters[c].attrs.merge(attrs) { $1 }
            }
            if let rank = attrs["rank"], !subgraphRank.isEmpty { subgraphRank[subgraphRank.count - 1] = rank }
        }

        mutating func subgraph() throws -> [Int] {
            var name = ""
            if keyword(tok, "subgraph") {
                next()
                if case .id(let n, _) = tok { name = n; next() }
            }
            guard tok == .punct("{") else { return [] } // "subgraph name" reference without a body
            next()
            var scope = scopes[scopes.count - 1]
            let isCluster = name.lowercased().hasPrefix("cluster")
            if isCluster {
                let parent = scope.cluster
                let d = parent.map { g.clusters[$0].depth + 1 } ?? 0
                g.clusters.append(DOTGraph.Cluster(name: name, attrs: [:], parent: parent, depth: d))
                scope.cluster = g.clusters.count - 1
            }
            scopes.append(scope)
            subgraphIsCluster.append(isCluster)
            subgraphRank.append(nil)
            members.append([])
            try stmtList()
            try expect("}")
            let mine = members.removeLast()
            if let rank = subgraphRank.removeLast(), !mine.isEmpty { g.rankGroups.append((kind: rank, nodes: mine)) }
            subgraphIsCluster.removeLast()
            scopes.removeLast()
            if !members.isEmpty { members[members.count - 1].append(contentsOf: mine) }
            var seen = Set<Int>()
            return mine.filter { seen.insert($0).inserted }
        }
    }

    /// Heuristic for routing `.dot`/`.gv` content: starts with (strict) (di)graph.
    public static func looksLikeDOT(_ text: String) -> Bool {
        var scanner = text.prefix(4096)[...]
        while true {
            scanner = scanner.drop(while: { $0.isWhitespace })
            if scanner.hasPrefix("//") || scanner.hasPrefix("#") {
                scanner = scanner.drop(while: { $0 != "\n" }); continue
            }
            if scanner.hasPrefix("/*"), let end = scanner.range(of: "*/") {
                scanner = scanner[end.upperBound...]; continue
            }
            break
        }
        let lower = scanner.prefix(64).lowercased()
        return lower.hasPrefix("digraph") || lower.hasPrefix("graph") || lower.hasPrefix("strict ")
    }
}
