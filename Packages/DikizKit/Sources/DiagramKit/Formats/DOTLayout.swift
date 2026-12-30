import CoreGraphics
import Foundation

/// Layered (Sugiyama-style) layout for DOT graphs, written from the textbook steps: cycle
/// breaking, longest-path ranking with tightening, dummy nodes for long edges, barycentre
/// ordering sweeps (clusters kept together), isotonic-regression coordinates, spline-ish
/// edges. Not Graphviz: results are similar in spirit, not identical.
public enum DOTLayout {
    public enum LayoutError: Error, CustomStringConvertible {
        case tooLarge(Int), timeLimit
        public var description: String {
            switch self {
            case .tooLarge(let n): return "graph too large to lay out (\(n) nodes)"
            case .timeLimit: return "layout took too long"
            }
        }
    }

    public static let maxLayoutNodes = 2_000
    public static let maxVirtualNodes = 40_000

    public struct Result {
        public var scene: DiagramScene
        /// Ordering stopped early because of the deadline.
        public var truncated: Bool
    }

    // MARK: Attributes

    static let x11Overrides: [String: RGBA] = [
        "gray": RGBA(0.745, 0.745, 0.745), "grey": RGBA(0.745, 0.745, 0.745), "green": RGBA(0, 1, 0),
        "maroon": RGBA(0.69, 0.188, 0.376), "purple": RGBA(0.627, 0.125, 0.941),
    ]

    static func color(_ s: String?) -> RGBA? {
        guard let s else { return nil }
        let key = s.lowercased().trimmingCharacters(in: .whitespaces)
        if let o = x11Overrides[key] { return o }
        return RGBA.parse(s)
    }

    /// A numeric attribute, limited to `range` (extreme values in a file must not reach the layout).
    static func number(_ s: String?, _ range: ClosedRange<CGFloat>) -> CGFloat? {
        Num.parse(s).map { Num.clamp($0, range) }
    }
    static func fontSize(_ s: String?) -> CGFloat? { number(s, Num.fontSizes) }
    static func penWidth(_ s: String?) -> CGFloat? { number(s, 0...200) }
    /// Inches, for `nodesep`, `width` and the like.
    static func inches(_ s: String?, _ range: ClosedRange<CGFloat> = 0...500) -> CGFloat? { number(s, range).map { $0 * 72 } }
    /// Ranks an edge may span by itself.
    static let maxMinlen = 1000

    static func font(_ name: String?) -> FontKind {
        guard let n = name?.lowercased() else { return .serif }
        if n.contains("courier") || n.contains("mono") { return .mono }
        if n.contains("helvetica") || n.contains("arial") || n.contains("sans") || n.contains("verdana") { return .sans }
        if n.contains("times") || n.contains("serif") { return .serif }
        return .named(name!)
    }

    /// Label text with DOT escapes applied; HTML labels flattened. `\\l` and `\\r` end a line and
    /// align it; one alignment is used for the whole text.
    static func labelText(_ raw: String?, nodeName: String, graphName: String, edgeName: String = "") -> (String, TextAlign) {
        guard let raw else { return (HTMLText.limited(nodeName), .center) }
        if raw.hasPrefix(DOTParser.htmlPrefix) { return (HTMLText.plain(String(raw.dropFirst(DOTParser.htmlPrefix.count))), .center) }
        let s = HTMLText.limited(raw)
        guard s.contains("\\") else { return (trimmingLastBreaks(s), .center) }
        var out = ""
        var align = TextAlign.center
        var escaped = false
        for ch in s {
            if out.utf8.count > 4 * HTMLText.maxLabel { break } // many \\N of a very long name
            if !escaped { if ch == "\\" { escaped = true } else { out.append(ch) }; continue }
            escaped = false
            switch ch {
            case "n": out.append("\n")
            case "l": out.append("\n"); align = .left
            case "r": out.append("\n"); if align == .center { align = .right }
            case "N": out += nodeName
            case "G": out += graphName
            case "E": out += edgeName
            default: out.append(ch)
            }
        }
        return (trimmingLastBreaks(out), align)
    }

    private static func trimmingLastBreaks(_ s: String) -> String {
        var s = Substring(s)
        while s.last == "\n" { s.removeLast() }
        return String(s)
    }

    /// HTML table labels lose their borders, colours and ports (the preview says so).
    static func hasHTMLTables(_ g: DOTGraph) -> Bool {
        func table(_ label: String?) -> Bool {
            guard let label, label.hasPrefix(DOTParser.htmlPrefix) else { return false }
            return label.range(of: "<table", options: .caseInsensitive) != nil
        }
        return g.nodes.contains { table($0.attrs["label"]) } || g.edges.contains { table($0.attrs["label"]) }
            || g.clusters.contains { table($0.attrs["label"]) } || table(g.attrs["label"])
    }

    // MARK: Layout

    struct LNode {
        var width: CGFloat      // along a layer (breadth)
        var depth: CGFloat      // across layers
        var rank = 0
        var order = 0
        var pos: CGFloat = 0    // breadth coordinate (centre)
        var isVirtual = false
        var cluster: Int?       // top-level cluster (for contiguity)
        var labelEdge: Int?     // virtual node carrying an edge label
    }

    struct LEdge {
        var from: Int
        var to: Int
        var reversed = false
        var original: Int        // index in DOTGraph.edges
        var minlen = 1
    }

    public static func layout(_ g: DOTGraph, deadline: Date? = nil) throws -> Result {
        let n = g.nodes.count
        if n > maxLayoutNodes { throw LayoutError.tooLarge(n) }
        let rankdir = (g.attrs["rankdir"] ?? "TB").uppercased()
        let horizontal = rankdir == "LR" || rankdir == "RL"
        let nodesep = max(4, inches(g.attrs["nodesep"], 0...50) ?? 18)
        let ranksepBase = max(8, inches(g.attrs["ranksep"]?.split(separator: " ").first.map(String.init), 0...50) ?? 36)
        let graphFontSize = fontSize(g.attrs["fontsize"]) ?? 14
        func checkTime(_ i: Int) throws {
            if let deadline, i % 16 == 15, Date() > deadline { throw LayoutError.timeLimit }
        }
        let graphName = g.name.hasPrefix(DOTParser.htmlPrefix) ? "" : g.name

        // Node visuals and sizes.
        var visuals: [NodeVisual] = []
        visuals.reserveCapacity(n)
        for (i, node) in g.nodes.enumerated() {
            try checkTime(i)
            visuals.append(NodeVisual(node, graphName: graphName, horizontalLayout: horizontal))
        }

        func topCluster(_ c: Int?) -> Int? {
            var c = c
            while let x = c, let p = g.clusters[x].parent { c = p }
            return c
        }

        var nodes: [LNode] = visuals.enumerated().map { i, v in
            LNode(width: horizontal ? v.size.height : v.size.width, depth: horizontal ? v.size.width : v.size.height,
                  cluster: topCluster(g.nodes[i].cluster))
        }
        let anyLabels = g.edges.contains { $0.attrs["label"] != nil }
        let ranksep = ranksepBase

        // Layout edges (no self loops, no constraint=false).
        var edges: [LEdge] = []
        for (i, e) in g.edges.enumerated() where e.from != e.to && e.attrs["constraint"]?.lowercased() != "false" {
            var minlen = Num.int(Num.parse(e.attrs["minlen"]) ?? 1, in: 0...maxMinlen, or: 1)
            if anyLabels { minlen *= 2 }
            edges.append(LEdge(from: e.from, to: e.to, original: i, minlen: minlen))
        }
        breakCycles(&edges, nodeCount: n)
        assignRanks(&nodes, edges: edges, groups: g.rankGroups)
        // constraint=false edges do not affect ranks but are still routed around nodes.
        for (i, e) in g.edges.enumerated() where e.from != e.to && e.attrs["constraint"]?.lowercased() == "false" {
            let down = nodes[e.from].rank <= nodes[e.to].rank
            edges.append(LEdge(from: down ? e.from : e.to, to: down ? e.to : e.from, reversed: !down, original: i))
        }

        // Normalise: virtual nodes for edges spanning several ranks.
        var chains: [Int: [Int]] = [:]   // edge index (in `edges`) → node chain from tail to head (layout direction)
        var flat: [Int] = []
        for (ei, e) in edges.enumerated() {
            try checkTime(ei)
            let ru = nodes[e.from].rank, rv = nodes[e.to].rank
            if rv == ru { flat.append(ei); continue }
            var chain = [e.from]
            if rv - ru > 1 {
                let labelText = g.edges[e.original].attrs["label"]
                let mid = ru + (rv - ru) / 2
                for r in (ru + 1)..<rv {
                    if nodes.count >= maxVirtualNodes { throw LayoutError.tooLarge(n) }
                    var v = LNode(width: 2, depth: 0, rank: r, isVirtual: true)
                    if r == mid, let labelText {
                        let size = edgeLabelSize(labelText, attrs: g.edges[e.original].attrs, graphName: graphName)
                        v.width = (horizontal ? size.height : size.width) + 6
                        v.depth = horizontal ? size.width : size.height
                        v.labelEdge = e.original
                    }
                    let fromC = nodes[e.from].cluster, toC = nodes[e.to].cluster
                    if fromC == toC { v.cluster = fromC }
                    nodes.append(v)
                    chain.append(nodes.count - 1)
                }
            }
            chain.append(e.to)
            chains[ei] = chain
        }

        // Layers and adjacency between consecutive layers.
        let maxRank = nodes.map(\.rank).max() ?? 0
        var layers = Array(repeating: [Int](), count: maxRank + 1)
        var up = Array(repeating: [Int](), count: nodes.count)
        var down = Array(repeating: [Int](), count: nodes.count)
        for ei in edges.indices {   // edge order, not dictionary order: the layout must be deterministic
            guard let chain = chains[ei] else { continue }
            for k in 1..<chain.count { down[chain[k - 1]].append(chain[k]); up[chain[k]].append(chain[k - 1]) }
        }
        // Initial order: DFS from roots in declaration order.
        var visited = Array(repeating: false, count: nodes.count)
        var stack: [Int] = []
        for root in 0..<nodes.count where up[root].isEmpty || root < n {
            guard !visited[root] else { continue }
            stack.append(root)
            while let v = stack.popLast() {
                if visited[v] { continue }
                visited[v] = true
                layers[nodes[v].rank].append(v)
                for w in down[v].reversed() where !visited[w] { stack.append(w) }
            }
        }
        for v in 0..<nodes.count where !visited[v] { layers[nodes[v].rank].append(v) }
        func setOrder() { for layer in layers { for (i, v) in layer.enumerated() { nodes[v].order = i } } }
        setOrder()

        // Ordering sweeps.
        var truncated = false
        var best = layers
        var bestCrossings = crossings(layers, down: down, nodes: nodes)
        let iterations = nodes.count > 3000 ? 4 : 24
        if bestCrossings > 0 {
            for it in 0..<iterations {
                if let deadline, Date() > deadline { truncated = true; break }
                let downward = it % 2 == 0
                let range: [Int] = downward ? Array(stride(from: 1, to: layers.count, by: 1)) : Array(stride(from: layers.count - 2, through: 0, by: -1))
                for r in range {
                    let neighbours = downward ? up : down
                    var bary: [Int: Double] = [:]
                    for v in layers[r] {
                        let ns = neighbours[v]
                        if ns.isEmpty { bary[v] = Double(nodes[v].order) } else {
                            let positions = ns.map { Double(nodes[$0].order) }.sorted()
                            // Median (average of the two middles for even counts).
                            let m = positions.count / 2
                            bary[v] = positions.count % 2 == 1 ? positions[m] : (positions[m - 1] + positions[m]) / 2
                        }
                    }
                    // Keep clusters together: sort by (cluster mean, own value).
                    var clusterMean: [Int: Double] = [:]
                    var clusterCount: [Int: Int] = [:]
                    for v in layers[r] { if let c = nodes[v].cluster { clusterMean[c, default: 0] += bary[v]!; clusterCount[c, default: 0] += 1 } }
                    for (c, total) in clusterMean { clusterMean[c] = total / Double(clusterCount[c]!) }
                    layers[r].sort { a, b in
                        let ka = nodes[a].cluster.map { clusterMean[$0]! } ?? bary[a]!
                        let kb = nodes[b].cluster.map { clusterMean[$0]! } ?? bary[b]!
                        if ka != kb { return ka < kb }
                        if nodes[a].cluster != nodes[b].cluster { return (nodes[a].cluster ?? -1) < (nodes[b].cluster ?? -1) }
                        if bary[a]! != bary[b]! { return bary[a]! < bary[b]! }
                        return nodes[a].order < nodes[b].order
                    }
                    for (i, v) in layers[r].enumerated() { nodes[v].order = i }
                }
                let c = crossings(layers, down: down, nodes: nodes)
                if c < bestCrossings { bestCrossings = c; best = layers }
                if c == 0 { break }
            }
            layers = best
            setOrder()
        }

        // Breadth coordinates: pack, then several isotonic-regression passes towards neighbours.
        func gap(_ a: Int, _ b: Int) -> CGFloat {
            let sep = nodes[a].isVirtual || nodes[b].isVirtual ? nodesep / 2 : nodesep
            let clusterPad: CGFloat = nodes[a].cluster != nodes[b].cluster ? 16 : 0
            return (nodes[a].width + nodes[b].width) / 2 + sep + clusterPad
        }
        for layer in layers {
            var x: CGFloat = 0
            for (i, v) in layer.enumerated() {
                if i > 0 { x += gap(layer[i - 1], v) }
                nodes[v].pos = x
            }
        }
        for pass in 0..<8 {
            if let deadline, Date() > deadline { truncated = true; break }
            let useUp = pass % 2 == 0
            for layer in (useUp ? layers : layers.reversed()) where !layer.isEmpty {
                var desired: [CGFloat] = []
                var weights: [CGFloat] = []
                for v in layer {
                    let ns = pass >= 6 ? up[v] + down[v] : (useUp ? up[v] : down[v])
                    if ns.isEmpty { desired.append(nodes[v].pos); weights.append(0.2) } else {
                        desired.append(ns.map { nodes[$0].pos }.reduce(0, +) / CGFloat(ns.count))
                        weights.append(nodes[v].isVirtual ? 4 : 1)
                    }
                }
                var gaps: [CGFloat] = [0]
                for i in 1..<layer.count { gaps.append(gap(layer[i - 1], layer[i])) }
                let placed = isotonicPlace(desired: desired, weights: weights, gaps: gaps)
                for (i, v) in layer.enumerated() { nodes[v].pos = placed[i] }
            }
        }
        let minPos = nodes.indices.map { nodes[$0].pos - nodes[$0].width / 2 }.min() ?? 0
        for i in nodes.indices { nodes[i].pos -= minPos }

        // Depth coordinates per rank.
        var rankDepth = Array(repeating: CGFloat(0), count: layers.count)
        for v in nodes.indices { rankDepth[nodes[v].rank] = max(rankDepth[nodes[v].rank], nodes[v].depth) }
        var rankCentre = Array(repeating: CGFloat(0), count: layers.count)
        var d: CGFloat = 0
        for r in 0..<layers.count {
            if r > 0 { d += rankDepth[r - 1] / 2 + (anyLabels ? ranksep / 2 : ranksep) + rankDepth[r] / 2 } else { d = rankDepth[0] / 2 }
            rankCentre[r] = d
        }

        // Map (breadth, depth) to scene coordinates per rankdir.
        func point(_ breadth: CGFloat, _ depth: CGFloat) -> CGPoint {
            switch rankdir {
            case "LR": return CGPoint(x: depth, y: breadth)
            case "RL": return CGPoint(x: -depth, y: breadth)
            case "BT": return CGPoint(x: breadth, y: -depth)
            default: return CGPoint(x: breadth, y: depth)
            }
        }
        var centres: [CGPoint] = nodes.map { point($0.pos, rankCentre[$0.rank]) }

        var scene = DiagramScene()
        scene.background = color(g.attrs["bgcolor"]) ?? .white
        scene.elementCount = n

        // Clusters (outermost first).
        var clusterRects: [Int: CGRect] = [:]
        let clusterOrder = g.clusters.indices.sorted { g.clusters[$0].depth > g.clusters[$1].depth }
        for c in clusterOrder {
            var r = CGRect.null
            for (i, node) in g.nodes.enumerated() where node.cluster == c {
                let v = visuals[i]
                r = r.union(CGRect(x: centres[i].x - v.size.width / 2, y: centres[i].y - v.size.height / 2, width: v.size.width, height: v.size.height))
            }
            for (k, other) in g.clusters.enumerated() where other.parent == c { if let cr = clusterRects[k] { r = r.union(cr) } }
            guard !r.isNull else { continue }
            r = r.insetBy(dx: -8, dy: -8)
            if let label = g.clusters[c].attrs["label"], !label.isEmpty {
                let fs = fontSize(g.clusters[c].attrs["fontsize"]) ?? graphFontSize
                let (text, _) = labelText(label, nodeName: g.clusters[c].name, graphName: graphName)
                let size = SceneRenderer.measure(SceneText(text: text, frame: .zero, fontSize: fs), fontSize: fs, width: nil)
                r.origin.y -= size.height + 4
                r.size.height += size.height + 4
                r.size.width = max(r.width, size.width + 16)
            }
            clusterRects[c] = r
        }
        for c in clusterOrder.reversed() {
            guard let r = clusterRects[c] else { continue }
            let a = g.clusters[c].attrs
            let style = (a["style"] ?? "").lowercased()
            if style.contains("invis") { continue }
            let filled = style.contains("filled")
            let fill = filled ? (color(a["fillcolor"]) ?? color(a["color"]) ?? color(a["bgcolor"]) ?? RGBA(0.83, 0.83, 0.83)) : color(a["bgcolor"])
            var s = SceneShape(kind: "cluster", path: Geometry.rect(r, radius: style.contains("rounded") ? 8 : 0), fill: fill,
                               stroke: color(a["pencolor"]) ?? color(a["color"]) ?? .black, lineWidth: penWidth(a["penwidth"]) ?? 1)
            if style.contains("dashed") { s.dash = [5, 3] } else if style.contains("dotted") { s.dash = [1, 3]; s.roundCaps = true }
            scene.add(s)
            if let label = a["label"], !label.isEmpty {
                let fs = fontSize(a["fontsize"]) ?? graphFontSize
                let (text, _) = labelText(label, nodeName: g.clusters[c].name, graphName: graphName)
                var t = SceneText(text: text, frame: CGRect(x: r.minX + 4, y: r.minY + 2, width: r.width - 8, height: fs * 1.4), fontSize: fs)
                t.font = font(a["fontname"])
                t.color = color(a["fontcolor"]) ?? .black
                t.vAlign = .top
                switch (a["labeljust"] ?? "c").lowercased() {
                case "l": t.align = .left
                case "r": t.align = .right
                default: t.align = .center
                }
                scene.add(t)
            }
        }

        // Edges.
        var pairCount: [String: Int] = [:]
        var edgeRoutes: [Int: [CGPoint]] = [:]
        for (ei, e) in edges.enumerated() {
            guard let chain = chains[ei] else { continue }
            var pts: [CGPoint] = []
            for v in chain {
                if nodes[v].isVirtual, nodes[v].labelEdge != nil {
                    pts.append(point(nodes[v].pos - nodes[v].width / 2 + 3, rankCentre[nodes[v].rank]))
                } else {
                    pts.append(centres[v])
                }
            }
            if e.reversed { pts.reverse() }
            edgeRoutes[e.original] = pts
        }
        for ei in flat {
            let e = edges[ei]
            let a = centres[e.from], b = centres[e.to]
            var pts = [a, b]
            if abs(nodes[e.from].order - nodes[e.to].order) > 1 {
                // Arc over the nodes in between.
                let lift = rankDepth[nodes[e.from].rank] / 2 + ranksep / 3
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                pts = [a, horizontal ? CGPoint(x: mid.x + lift, y: mid.y) : CGPoint(x: mid.x, y: mid.y - lift), b]
            }
            if e.reversed { pts.reverse() }
            edgeRoutes[e.original] = pts
        }
        let defaultDir = g.directed ? "forward" : "none"
        for (i, e) in g.edges.enumerated() {
            try checkTime(i)
            let a = e.attrs
            let style = (a["style"] ?? "").lowercased()
            if style.contains("invis") { continue }
            var pts: [CGPoint]
            if e.from == e.to {
                let c = centres[e.from], v = visuals[e.from]
                let r = CGRect(x: c.x - v.size.width / 2, y: c.y - v.size.height / 2, width: v.size.width, height: v.size.height)
                let s = CGPoint(x: r.maxX - r.width * 0.15, y: r.minY + r.height * 0.25)
                let t = CGPoint(x: r.maxX - r.width * 0.15, y: r.maxY - r.height * 0.25)
                pts = [s, CGPoint(x: r.maxX + 18, y: r.minY + 2), CGPoint(x: r.maxX + 18, y: r.maxY - 2), t]
            } else if let route = edgeRoutes[i] {
                pts = route
            } else {
                pts = [centres[e.from], centres[e.to]]
            }
            // Parallel edges between the same pair bow out a little.
            let key = "\(min(e.from, e.to))-\(max(e.from, e.to))"
            let dup = pairCount[key, default: 0]
            pairCount[key] = dup + 1
            if dup > 0, pts.count == 2, e.from != e.to {
                let m = CGPoint(x: (pts[0].x + pts[1].x) / 2, y: (pts[0].y + pts[1].y) / 2)
                let dx = pts[1].x - pts[0].x, dy = pts[1].y - pts[0].y
                let len = max(1, hypot(dx, dy))
                let off = CGFloat((dup + 1) / 2) * 14 * (dup % 2 == 1 ? 1 : -1)
                pts.insert(CGPoint(x: m.x - dy / len * off, y: m.y + dx / len * off), at: 1)
            }
            if e.from != e.to {
                pts[0] = visuals[e.from].boundary(centre: centres[e.from], toward: pts[1])
                pts[pts.count - 1] = visuals[e.to].boundary(centre: centres[e.to], toward: pts[pts.count - 2])
            }
            let stroke = color(a["color"]) ?? .black
            let pen = penWidth(a["penwidth"]) ?? (style.contains("bold") ? 2 : 1)
            var line = SceneShape(kind: "edge", path: pts.count > 2 ? Geometry.smooth(pts) : Geometry.polygon(pts, closed: false),
                                  fill: nil, stroke: stroke, lineWidth: pen)
            if style.contains("dashed") { line.dash = [5, 3] } else if style.contains("dotted") { line.dash = [1, 3]; line.roundCaps = true }
            scene.add(line)
            let dir = (a["dir"] ?? defaultDir).lowercased()
            let arrowSize = 10 * (number(a["arrowsize"], 0...50) ?? 1)
            if (dir == "forward" || dir == "both"), pts.count >= 2 {
                for h in Arrowheads.shapes(arrow(a["arrowhead"] ?? "normal"), tip: pts[pts.count - 1], from: pts[pts.count - 2], size: arrowSize,
                                           color: stroke, lineWidth: pen, background: scene.background ?? .white) { scene.add(h) }
            }
            if (dir == "back" || dir == "both"), pts.count >= 2 {
                for h in Arrowheads.shapes(arrow(a["arrowtail"] ?? "normal"), tip: pts[0], from: pts[1], size: arrowSize,
                                           color: stroke, lineWidth: pen, background: scene.background ?? .white) { scene.add(h) }
            }
            let edgeName = "\(g.nodes[e.from].id)\(g.directed ? "->" : "--")\(g.nodes[e.to].id)"
            for (key, fraction) in [("label", CGFloat(0.5)), ("xlabel", 0.5), ("headlabel", 0.88), ("taillabel", 0.12)] {
                guard let raw = a[key], !raw.isEmpty else { continue }
                let (text, align) = labelText(raw, nodeName: edgeName, graphName: graphName, edgeName: edgeName)
                let fs = key.hasSuffix("label") && key != "label" && key != "xlabel" ? (fontSize(a["labelfontsize"]) ?? fontSize(a["fontsize"]) ?? 14) : (fontSize(a["fontsize"]) ?? 14)
                var t = SceneText(text: text, frame: .zero, fontSize: fs)
                t.font = font(a["fontname"])
                t.color = color(a[key == "label" || key == "xlabel" ? "fontcolor" : "labelfontcolor"]) ?? color(a["fontcolor"]) ?? .black
                t.align = align
                let size = SceneRenderer.measure(t, fontSize: fs, width: nil)
                let p = Geometry.pointAlong(pts, fraction: fraction)
                if key == "label" {
                    // Beside the edge (in the space reserved by the label node).
                    t.frame = horizontal ? CGRect(x: p.x - size.width / 2, y: p.y + 3, width: size.width, height: size.height)
                                         : CGRect(x: p.x + 4, y: p.y - size.height / 2, width: size.width, height: size.height)
                } else {
                    t.frame = CGRect(x: p.x + 3, y: p.y - size.height / 2, width: size.width, height: size.height)
                }
                scene.add(t)
            }
        }

        // Nodes.
        for (i, v) in visuals.enumerated() where !v.invisible {
            v.draw(at: centres[i], into: &scene)
        }

        // Graph label (bottom centre by default).
        if let raw = g.attrs["label"], !raw.isEmpty {
            let (text, align) = labelText(raw, nodeName: graphName, graphName: graphName)
            var t = SceneText(text: text, frame: .zero, fontSize: graphFontSize)
            t.font = font(g.attrs["fontname"])
            t.color = color(g.attrs["fontcolor"]) ?? .black
            t.align = align
            let size = SceneRenderer.measure(t, fontSize: graphFontSize, width: nil)
            let b = scene.bounds
            let top = (g.attrs["labelloc"] ?? "b").lowercased().hasPrefix("t")
            t.frame = CGRect(x: b.midX - max(size.width, b.width) / 2, y: top ? b.minY - size.height - 8 : b.maxY + 8,
                             width: max(size.width, b.width), height: size.height)
            scene.add(t)
        }
        centres.removeAll()
        return Result(scene: scene, truncated: truncated)
    }

    static func arrow(_ name: String) -> Arrowheads.Style {
        let n = name.lowercased()
        if n == "none" { return .none }
        if n.contains("crow") || n.contains("inv") && !n.contains("dot") { return .crow }
        if n.contains("tee") { return .bar }
        if n.contains("vee") || n == "open" { return .open }
        if n.contains("halfopen") { return .halfOpen }
        if n.contains("diamond") { return n.hasPrefix("o") || n.hasPrefix("e") ? .emptyDiamond : .diamond }
        if n.contains("dot") { return n.hasPrefix("o") || n.contains("odot") ? .circle : .dot }
        if n.contains("box") { return n.hasPrefix("o") ? .emptyBox : .box }
        if n.contains("empty") || n.hasPrefix("o") { return .emptyTriangle }
        return .filled
    }

    static func edgeLabelSize(_ raw: String, attrs: [String: String], graphName: String) -> CGSize {
        let (text, _) = labelText(raw, nodeName: "", graphName: graphName)
        let fs = fontSize(attrs["fontsize"]) ?? 14
        var t = SceneText(text: text, frame: .zero, fontSize: fs)
        t.font = font(attrs["fontname"])
        return SceneRenderer.measure(t, fontSize: fs, width: nil)
    }

    // MARK: Steps

    /// DFS; edges to a node on the current stack are reversed.
    static func breakCycles(_ edges: inout [LEdge], nodeCount: Int) {
        var out = Array(repeating: [Int](), count: nodeCount)
        for (i, e) in edges.enumerated() { out[e.from].append(i) }
        var state = Array(repeating: 0, count: nodeCount) // 0 new, 1 on stack, 2 done
        for root in 0..<nodeCount where state[root] == 0 {
            var stack: [(Int, Int)] = [(root, 0)]
            state[root] = 1
            while !stack.isEmpty {
                let (v, k) = stack[stack.count - 1]
                if k < out[v].count {
                    stack[stack.count - 1].1 += 1
                    let ei = out[v][k]
                    let w = edges[ei].to
                    if state[w] == 1 { edges[ei].reversed = true } else if state[w] == 0 { state[w] = 1; stack.append((w, 0)) }
                } else {
                    state[v] = 2
                    stack.removeLast()
                }
            }
        }
        for i in edges.indices where edges[i].reversed { let f = edges[i].from; edges[i].from = edges[i].to; edges[i].to = f }
    }

    /// Longest-path ranking, then sources pulled down towards their successors; rank groups.
    static func assignRanks(_ nodes: inout [LNode], edges: [LEdge], groups: [(kind: String, nodes: [Int])]) {
        let n = nodes.count
        var indeg = Array(repeating: 0, count: n)
        var out = Array(repeating: [Int](), count: n)
        var inc = Array(repeating: [Int](), count: n)
        for (i, e) in edges.enumerated() { indeg[e.to] += 1; out[e.from].append(i); inc[e.to].append(i) }
        var queue = (0..<n).filter { indeg[$0] == 0 }
        var topo: [Int] = []
        var head = 0
        while head < queue.count {
            let v = queue[head]; head += 1
            topo.append(v)
            for ei in out[v] {
                let w = edges[ei].to
                indeg[w] -= 1
                if indeg[w] == 0 { queue.append(w) }
            }
        }
        var rank = Array(repeating: 0, count: n)
        func forward() {
            for v in topo { for ei in out[v] { rank[edges[ei].to] = max(rank[edges[ei].to], rank[v] + edges[ei].minlen) } }
        }
        forward()
        // Tighten: nodes whose every edge goes down move as low as their successors allow.
        for v in topo.reversed() where !out[v].isEmpty {
            let limit = out[v].map { rank[edges[$0].to] - edges[$0].minlen }.min()!
            if inc[v].isEmpty { rank[v] = max(rank[v], limit) }
        }
        let maxRank0 = rank.max() ?? 0
        for group in groups where !group.nodes.isEmpty {
            switch group.kind.lowercased() {
            case "same":
                let r = group.nodes.map { rank[$0] }.max()!
                for v in group.nodes { rank[v] = r }
            case "min", "source":
                for v in group.nodes { rank[v] = 0 }
            case "max", "sink":
                for v in group.nodes { rank[v] = maxRank0 }
            default: break
            }
        }
        if !groups.isEmpty { forward() }
        let minRank = rank.min() ?? 0
        for v in 0..<n { nodes[v].rank = rank[v] - minRank }
    }

    /// Number of crossings between consecutive layers (inversion count).
    static func crossings(_ layers: [[Int]], down: [[Int]], nodes: [LNode]) -> Int {
        var total = 0
        for r in 0..<max(0, layers.count - 1) {
            var pairs: [(Int, Int)] = []
            for v in layers[r] { for w in down[v] where nodes[w].rank == r + 1 { pairs.append((nodes[v].order, nodes[w].order)) } }
            pairs.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            var seq = pairs.map { $0.1 }
            total += inversions(&seq)
            if total > 10_000_000 { return total }
        }
        return total
    }

    static func inversions(_ a: inout [Int]) -> Int {
        guard a.count > 1 else { return 0 }
        var tmp = a
        func sort(_ lo: Int, _ hi: Int) -> Int {
            if hi - lo < 2 { return 0 }
            let mid = (lo + hi) / 2
            var count = sort(lo, mid) + sort(mid, hi)
            var i = lo, j = mid, k = lo
            while i < mid && j < hi {
                if a[i] <= a[j] { tmp[k] = a[i]; i += 1 } else { tmp[k] = a[j]; j += 1; count += mid - i }
                k += 1
            }
            while i < mid { tmp[k] = a[i]; i += 1; k += 1 }
            while j < hi { tmp[k] = a[j]; j += 1; k += 1 }
            for x in lo..<hi { a[x] = tmp[x] }
            return count
        }
        return sort(0, a.count)
    }

    /// Weighted isotonic regression (pool adjacent violators): positions as close as possible to
    /// `desired` with x[i] - x[i-1] >= gaps[i].
    static func isotonicPlace(desired: [CGFloat], weights: [CGFloat], gaps: [CGFloat]) -> [CGFloat] {
        let n = desired.count
        guard n > 0 else { return [] }
        var offset = Array(repeating: CGFloat(0), count: n)
        for i in 1..<max(1, n) { offset[i] = offset[i - 1] + gaps[i] }
        // y_i = x_i - offset_i must be non-decreasing.
        var blocks: [(value: CGFloat, weight: CGFloat, count: Int)] = []
        for i in 0..<n {
            blocks.append((desired[i] - offset[i], max(weights[i], 0.0001), 1))
            while blocks.count > 1 && blocks[blocks.count - 2].value > blocks[blocks.count - 1].value {
                let b = blocks.removeLast(), a = blocks.removeLast()
                let w = a.weight + b.weight
                blocks.append(((a.value * a.weight + b.value * b.weight) / w, w, a.count + b.count))
            }
        }
        var out: [CGFloat] = []
        out.reserveCapacity(n)
        var i = 0
        for b in blocks { for _ in 0..<b.count { out.append(b.value + offset[i]); i += 1 } }
        return out
    }
}

/// How one DOT node looks (shape, colours, label, size).
struct NodeVisual {
    var shape: String
    var size: CGSize
    var label: String
    var align: TextAlign
    var record: RecordField?
    var fill: RGBA?
    var stroke: RGBA?
    var penwidth: CGFloat
    var dash: [CGFloat] = []
    var rounded = false
    var fontSize: CGFloat
    var font: FontKind
    var fontColor: RGBA
    var invisible = false

    init(_ node: DOTGraph.Node, graphName: String, horizontalLayout: Bool = false) {
        let a = node.attrs
        shape = (a["shape"] ?? "ellipse").lowercased()
        let style = (a["style"] ?? "").lowercased()
        invisible = style.contains("invis")
        rounded = style.contains("rounded") || shape == "mrecord"
        let (text, al) = DOTLayout.labelText(a["label"], nodeName: node.id, graphName: graphName)
        label = text
        align = al
        fontSize = DOTLayout.fontSize(a["fontsize"]) ?? 14
        font = DOTLayout.font(a["fontname"])
        fontColor = DOTLayout.color(a["fontcolor"]) ?? .black
        stroke = DOTLayout.color(a["color"]) ?? .black
        if style.contains("filled") || shape == "point" {
            fill = DOTLayout.color(a["fillcolor"]) ?? DOTLayout.color(a["color"]) ?? (shape == "point" ? .black : RGBA(0.83, 0.83, 0.83))
        }
        penwidth = DOTLayout.penWidth(a["penwidth"]) ?? (style.contains("bold") ? 2 : 1)
        if style.contains("dashed") { dash = [5, 3] } else if style.contains("dotted") { dash = [1, 3] }
        if shape == "record" || shape == "mrecord" {
            let raw = HTMLText.limited(a["label"] ?? node.id)
            record = raw.hasPrefix(DOTParser.htmlPrefix) ? RecordField(text: text)
                : RecordField.parse(raw, stacked: horizontalLayout, nodeName: node.id, graphName: graphName)
            label = ""
        }
        var t = SceneText(text: label.isEmpty ? " " : label, frame: .zero, fontSize: fontSize)
        t.font = font
        var textSize = SceneRenderer.measure(t, fontSize: fontSize, width: nil)
        if var r = record {
            let base = t, fs = fontSize
            var sizes: [String: CGSize] = [:]     // a label can hold thousands of cells, many of them alike
            r.measure { field in
                if let known = sizes[field.text] { return known }
                var ft = base
                ft.text = field.text.isEmpty ? " " : field.text
                let size = SceneRenderer.measure(ft, fontSize: fs, width: nil)
                sizes[field.text] = size
                return size
            }
            record = r
            textSize = CGSize(width: r.size.width - 16, height: r.size.height - 8) // margins are added below
        }
        let minW = DOTLayout.inches(a["width"]) ?? 54
        let minH = DOTLayout.inches(a["height"]) ?? 36
        let fixed = (a["fixedsize"] ?? "").lowercased() == "true"
        var w = textSize.width + 16, h = textSize.height + 8
        switch shape {
        case "ellipse", "oval", "egg": w *= 1.3; h *= 1.35
        case "circle", "doublecircle", "mcircle":
            let d = max(w, h) * 1.15
            w = d; h = d
        case "diamond", "mdiamond": w *= 1.6; h *= 1.6
        case "point": w = 7; h = 7
        case "cylinder": h += 14
        case "plaintext", "plain", "none", "underline": break
        case "triangle", "invtriangle": w *= 1.8; h *= 1.8
        case "hexagon", "octagon", "doubleoctagon", "tripleoctagon", "house", "invhouse", "parallelogram", "trapezium", "invtrapezium":
            w *= 1.3; h *= 1.2
        default: break
        }
        if fixed { w = minW; h = minH } else if shape != "point" && shape != "plain" {
            w = max(w, minW); h = max(h, minH)
            if shape == "circle" || shape == "doublecircle" || shape == "mcircle" { let d = max(w, h); w = d; h = d }
        }
        size = CGSize(width: w, height: h)
    }

    func boundary(centre c: CGPoint, toward p: CGPoint) -> CGPoint {
        let r = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
        switch shape {
        case "ellipse", "oval", "circle", "doublecircle", "point", "egg", "mcircle": return Geometry.boundaryPoint(of: r, shape: .ellipse, toward: p)
        case "diamond", "mdiamond": return Geometry.boundaryPoint(of: r, shape: .diamond, toward: p)
        case "plaintext", "plain", "none": return Geometry.boundaryPoint(of: r.insetBy(dx: 4, dy: 4), shape: .rect, toward: p)
        default: return Geometry.boundaryPoint(of: r, shape: .rect, toward: p)
        }
    }

    func draw(at c: CGPoint, into scene: inout DiagramScene) {
        let r = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
        func add(_ path: CGPath, kind: String, fill f: RGBA? = fill) {
            var s = SceneShape(kind: kind, path: path, fill: f, stroke: stroke, lineWidth: penwidth)
            s.dash = dash
            scene.add(s)
        }
        func poly(_ pts: [(CGFloat, CGFloat)]) -> CGPath {
            Geometry.polygon(pts.map { CGPoint(x: r.minX + $0.0 * r.width, y: r.minY + $0.1 * r.height) })
        }
        switch shape {
        case "ellipse", "oval", "egg": add(Geometry.ellipse(r), kind: "node-ellipse")
        case "circle": add(Geometry.ellipse(r), kind: "node-circle")
        case "doublecircle", "mcircle":
            add(Geometry.ellipse(r), kind: "node-circle")
            add(Geometry.ellipse(r.insetBy(dx: 4, dy: 4)), kind: "node-circle-inner", fill: nil)
        case "point": add(Geometry.ellipse(r), kind: "node-point")
        case "diamond", "mdiamond": add(Geometry.diamond(r), kind: "node-diamond")
        case "plaintext", "plain", "none": break
        case "underline":
            let p = CGMutablePath(); p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            add(p, kind: "node-underline", fill: nil)
        case "triangle": add(poly([(0.5, 0), (1, 1), (0, 1)]), kind: "node-triangle")
        case "invtriangle": add(poly([(0, 0), (1, 0), (0.5, 1)]), kind: "node-triangle")
        case "hexagon": add(poly([(0.25, 0), (0.75, 0), (1, 0.5), (0.75, 1), (0.25, 1), (0, 0.5)]), kind: "node-hexagon")
        case "octagon", "doubleoctagon", "tripleoctagon":
            add(poly([(0.3, 0), (0.7, 0), (1, 0.3), (1, 0.7), (0.7, 1), (0.3, 1), (0, 0.7), (0, 0.3)]), kind: "node-octagon")
        case "house": add(poly([(0.5, 0), (1, 0.35), (1, 1), (0, 1), (0, 0.35)]), kind: "node-house")
        case "invhouse": add(poly([(0, 0), (1, 0), (1, 0.65), (0.5, 1), (0, 0.65)]), kind: "node-house")
        case "parallelogram": add(poly([(0.2, 0), (1, 0), (0.8, 1), (0, 1)]), kind: "node-parallelogram")
        case "trapezium": add(poly([(0.2, 0), (0.8, 0), (1, 1), (0, 1)]), kind: "node-trapezium")
        case "invtrapezium": add(poly([(0, 0), (1, 0), (0.8, 1), (0.2, 1)]), kind: "node-trapezium")
        case "cylinder":
            let ry = min(8, r.height * 0.15)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: r.minX, y: r.minY + ry)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - ry))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.maxY - ry), control1: CGPoint(x: r.minX, y: r.maxY + ry / 3), control2: CGPoint(x: r.maxX, y: r.maxY + ry / 3))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + ry))
            p.addCurve(to: CGPoint(x: r.minX, y: r.minY + ry), control1: CGPoint(x: r.maxX, y: r.minY - ry / 3), control2: CGPoint(x: r.minX, y: r.minY - ry / 3))
            p.closeSubpath()
            add(p, kind: "node-cylinder")
            let lid = CGMutablePath()
            lid.move(to: CGPoint(x: r.minX, y: r.minY + ry))
            lid.addCurve(to: CGPoint(x: r.maxX, y: r.minY + ry), control1: CGPoint(x: r.minX, y: r.minY + ry * 7 / 3), control2: CGPoint(x: r.maxX, y: r.minY + ry * 7 / 3))
            add(lid, kind: "node-cylinder-lid", fill: nil)
        case "note":
            add(poly([(0, 0), (0.85, 0), (1, 0.25), (1, 1), (0, 1)]), kind: "node-note")
        case "folder", "tab":
            add(poly([(0, 0.15), (0.05, 0), (0.4, 0), (0.45, 0.15), (1, 0.15), (1, 1), (0, 1)]), kind: "node-folder")
        case "star":
            var pts: [CGPoint] = []
            for k in 0..<10 {
                let ang = -CGFloat.pi / 2 + CGFloat(k) * .pi / 5
                let rad: CGFloat = k % 2 == 0 ? 0.5 : 0.22
                pts.append(CGPoint(x: r.midX + cos(ang) * r.width * rad, y: r.midY + sin(ang) * r.height * rad))
            }
            add(Geometry.polygon(pts), kind: "node-star")
        case "record", "mrecord":
            add(Geometry.rect(r, radius: rounded ? 6 : 0), kind: "node-record")
            let p = CGMutablePath()
            var texts: [SceneText] = []
            record?.place(in: r, divider: { from, to in p.move(to: from); p.addLine(to: to) }, text: { field, cell in
                var t = text(field.text, in: cell.insetBy(dx: min(4, cell.width / 4), dy: 0))
                t.align = field.align
                texts.append(t)
            })
            if !p.isEmpty { add(p, kind: "node-record-fields", fill: nil) }
            for t in texts { scene.add(t) }
            return
        default:
            add(Geometry.rect(r, radius: rounded ? min(8, r.height / 4) : 0), kind: "node-box")
        }
        // The cylinder's label sits below its lid.
        let lid: CGFloat = shape == "cylinder" ? min(8, r.height * 0.15) * 1.5 : 0
        let labelRect = CGRect(x: r.minX, y: r.minY + lid, width: r.width, height: r.height - lid)
        if !label.isEmpty && shape != "point" { scene.add(text(label, in: labelRect)) }
    }

    func text(_ s: String, in r: CGRect) -> SceneText {
        let inset = r.width > 8 && r.height > 4 ? r.insetBy(dx: 4, dy: 2) : r
        var t = SceneText(text: s, frame: inset, fontSize: fontSize)
        t.font = font
        t.color = fontColor
        t.align = align
        t.vAlign = .middle
        return t
    }
}
