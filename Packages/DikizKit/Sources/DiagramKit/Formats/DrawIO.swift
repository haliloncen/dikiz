import CoreGraphics
import Foundation
import RenderKit

/// draw.io / diagrams.net (`.drawio`, `.dio`): mxfile XML with one or more pages; a page is
/// either inline `<mxGraphModel>` or compressed text (base64 → raw DEFLATE → URI encoding).
/// Converted to a `DiagramScene` with our own renderer for the common shapes; stencils we do
/// not know are drawn as boxes and counted ("drawn approximately").
public enum DrawIO {
    public struct Page {
        public let name: String
        public let scene: DiagramScene
    }

    public enum DrawIOError: Error, CustomStringConvertible, Equatable {
        case notDrawIO, badCompressedPage, empty
        public var description: String {
            switch self {
            case .notDrawIO: return L10n.t("Not a draw.io file.")
            case .badCompressedPage: return "compressed page could not be decoded"
            case .empty: return "no pages"
            }
        }
    }

    public static let maxFileBytes: Int64 = 64 * 1024 * 1024
    static let maxInflated = 96 * 1024 * 1024

    public static func pages(from data: Data, deadline: Date? = nil) throws -> [Page] {
        let root = try MiniXML.parse(data, deadline: deadline)
        let pictures = PictureBudget()     // for all pages
        var out: [Page] = []
        switch root.name {
        case "mxfile":
            let diagrams = root.children("diagram")
            for (i, d) in diagrams.enumerated() {
                let name = d["name"] ?? "\(L10n.t("Page")) \(i + 1)"
                if let deadline, Date() > deadline, !out.isEmpty {
                    var first = out[0].scene
                    first.notes.append(L10n.n(diagrams.count - i, "%d pages not shown"))
                    out[0] = Page(name: out[0].name, scene: first)
                    break
                }
                let model: XMLNode
                if let m = d.child("mxGraphModel") {
                    model = m
                } else {
                    let text = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { out.append(Page(name: name, scene: DiagramScene())); continue }
                    model = try MiniXML.parse(try decodeCompressed(text), deadline: deadline)
                }
                out.append(Page(name: name, scene: scene(from: model, deadline: deadline, pictures: pictures)))
            }
        case "mxGraphModel":
            out.append(Page(name: "\(L10n.t("Page")) 1", scene: scene(from: root, deadline: deadline, pictures: pictures)))
        default:
            throw DrawIOError.notDrawIO
        }
        if out.isEmpty { throw DrawIOError.empty }
        return out
    }

    /// base64 → raw DEFLATE → decodeURIComponent (draw.io's `Graph.compress`). Plain XML text
    /// (escaped inline) is accepted too.
    static func decodeCompressed(_ text: String) throws -> Data {
        if text.hasPrefix("<") { return Data(text.utf8) }
        guard let raw = Data(base64Encoded: text, options: .ignoreUnknownCharacters), !raw.isEmpty else {
            throw DrawIOError.badCompressedPage
        }
        var inflated: Data
        do {
            inflated = try Inflate.raw(raw, maxOutput: maxInflated)
        } catch Inflate.InflateError.tooLarge {
            throw DrawIOError.badCompressedPage
        } catch {
            // Some writers used zlib framing: skip the 2-byte header.
            guard raw.count > 2, let z = try? Inflate.raw(raw.dropFirst(2), maxOutput: maxInflated) else { throw DrawIOError.badCompressedPage }
            inflated = z
        }
        let s = String(decoding: inflated, as: UTF8.self)
        if s.hasPrefix("<") { return inflated }
        guard let decoded = s.removingPercentEncoding else { throw DrawIOError.badCompressedPage }
        return Data(decoded.utf8)
    }

    // MARK: Style

    struct Style {
        var named: [String] = []
        var kv: [String: String] = [:]

        init(_ raw: String?) {
            for part in (raw ?? "").split(separator: ";") {
                let p = part.trimmingCharacters(in: .whitespaces)
                if p.isEmpty { continue }
                if let eq = p.firstIndex(of: "=") {
                    kv[String(p[..<eq])] = String(p[p.index(after: eq)...])
                } else {
                    named.append(p)
                }
            }
        }

        subscript(_ k: String) -> String? { kv[k] }
        func has(_ name: String) -> Bool { named.contains(name) }
        func num(_ k: String, _ def: CGFloat) -> CGFloat {
            Num.parse(kv[k]) ?? def
        }
        /// Line width in scene units.
        func strokeWidth(_ def: CGFloat) -> CGFloat { Num.clamp(num("strokeWidth", def), Num.lineWidths) }
        func flag(_ k: String, _ def: Bool = false) -> Bool {
            guard let v = kv[k] else { return def }
            return v == "1" || v == "true"
        }
        /// "none" → nil, "default"/missing → `def`.
        func color(_ k: String, _ def: RGBA?) -> RGBA? {
            guard let v = kv[k] else { return def }
            if v == "default" || v == "inherit" { return def }
            if v == "none" { return nil }
            return RGBA.parse(v) ?? def
        }
        /// The shape name: `shape=` or a known bare style name.
        var shape: String {
            if let s = kv["shape"] { return s }
            for n in named where Style.bareShapes.contains(n) { return n }
            return "rect"
        }
        static let bareShapes: Set<String> = ["ellipse", "rhombus", "triangle", "swimlane", "text", "line", "image", "label",
                                              "edgeLabel", "group", "hexagon", "cylinder", "cloud", "actor", "doubleEllipse",
                                              "rounded", "icon", "arrow", "rhombusImage", "roundImage"]
    }

    // MARK: Model

    struct Geo {
        var x: CGFloat = 0, y: CGFloat = 0, w: CGFloat = 0, h: CGFloat = 0
        var relative = false
        var points: [CGPoint] = []
        var sourcePoint: CGPoint?
        var targetPoint: CGPoint?
        var offset: CGPoint?
    }

    struct Cell {
        var id: String
        var parent: String?
        var label: String
        var style: Style
        var vertex: Bool
        var edge: Bool
        var source: String?
        var target: String?
        var geo: Geo?
        var visible: Bool
        /// A closed container: its children are not drawn and edges end at its box.
        var collapsed: Bool
    }

    static func point(_ n: XMLNode) -> CGPoint {
        CGPoint(x: Num.parse(n["x"]) ?? 0, y: Num.parse(n["y"]) ?? 0)
    }

    static func geometry(_ n: XMLNode?) -> Geo? {
        guard let n else { return nil }
        var g = Geo()
        func v(_ k: String) -> CGFloat { Num.parse(n[k]) ?? 0 }
        g.x = v("x"); g.y = v("y"); g.w = max(0, v("width")); g.h = max(0, v("height"))
        g.relative = n["relative"] == "1"
        for c in n.children {
            switch (c.name, c["as"]) {
            case ("mxPoint", "sourcePoint"): g.sourcePoint = point(c)
            case ("mxPoint", "targetPoint"): g.targetPoint = point(c)
            case ("mxPoint", "offset"): g.offset = point(c)
            case ("Array", "points"): g.points = c.children("mxPoint").map(point)
            default: break
            }
        }
        return g
    }

    static func cells(in model: XMLNode) -> [Cell] {
        guard let root = model.child("root") else { return [] }
        var out: [Cell] = []
        for n in root.children {
            var cellNode = n
            var id = n["id"]
            var label = n["value"]
            if n.name == "UserObject" || n.name == "object" {
                guard let inner = n.child("mxCell") else { continue }
                cellNode = inner
                label = n["label"] ?? ""
                id = n["id"] ?? inner["id"]
            } else if n.name != "mxCell" {
                continue
            }
            guard let cid = id else { continue }
            out.append(Cell(id: cid, parent: cellNode["parent"], label: label ?? "", style: Style(cellNode["style"]),
                            vertex: cellNode["vertex"] == "1", edge: cellNode["edge"] == "1",
                            source: cellNode["source"], target: cellNode["target"],
                            geo: geometry(cellNode.child("mxGeometry")), visible: cellNode["visible"] != "0",
                            collapsed: cellNode["collapsed"] == "1" && cellNode["vertex"] == "1"))
        }
        return out
    }

    // MARK: Scene

    static func scene(from model: XMLNode, deadline: Date? = nil, pictures: PictureBudget = PictureBudget()) -> DiagramScene {
        var b = Builder(cells: cells(in: model), pictures: pictures)
        b.deadline = deadline
        var scene = DiagramScene()
        if let bg = model["background"], bg != "none", let c = RGBA.parse(bg) { scene.background = c }
        b.build(into: &scene)
        scene.elementCount = b.count
        if b.outOfTime { scene.notes.append(L10n.t("Only a part could be read in time")) }
        if b.approximate > 0 { scene.notes.append(L10n.n(b.approximate, "%d shapes drawn approximately")) }
        return scene
    }

    struct Builder {
        let cells: [Cell]
        var byID: [String: Int] = [:]
        var childrenOf: [String: [Int]] = [:]
        var originCache: [String: CGPoint] = [:]
        var routes: [String: [CGPoint]] = [:]
        var count = 0
        var approximate = 0
        var deadline: Date?
        let pictures: PictureBudget
        var outOfTime = false
        /// Parent chains longer than this are cycles or junk.
        static let maxNesting = 64

        init(cells: [Cell], pictures: PictureBudget) {
            self.cells = cells
            self.pictures = pictures
            for (i, c) in cells.enumerated() where byID[c.id] == nil { byID[c.id] = i }
            for (i, c) in cells.enumerated() { if let p = c.parent { childrenOf[p, default: []].append(i) } }
        }

        func cell(_ id: String?) -> Cell? { id.flatMap { byID[$0] }.map { cells[$0] } }

        /// Absolute origin of a cell's coordinate space (sum of vertex ancestors' x/y).
        mutating func origin(of id: String?, depth: Int = 0) -> CGPoint {
            guard let id, let c = cell(id), depth < Self.maxNesting else { return .zero }
            if let o = originCache[id] { return o }
            var o = CGPoint.zero
            if c.vertex, let g = c.geo, !g.relative {
                let p = origin(of: c.parent, depth: depth + 1)
                o = CGPoint(x: p.x + g.x, y: p.y + g.y)
            } else if c.vertex || c.edge {
                o = origin(of: c.parent, depth: depth + 1)
            }
            originCache[id] = o
            return o
        }

        /// Box of a vertex in page coordinates; nil for broken parent chains (a cell inside itself).
        mutating func absRect(_ c: Cell, depth: Int = 0) -> CGRect? {
            guard let g = c.geo, depth < Self.maxNesting else { return nil }
            if g.relative, let parent = cell(c.parent), parent.edge, let route = routes[parent.id] {
                // Edge label: x in -1...1 along the edge, plus offset.
                let p = Geometry.pointAlong(route, fraction: (g.x + 1) / 2)
                let off = g.offset ?? .zero
                return CGRect(x: p.x + off.x - g.w / 2, y: p.y + off.y - g.h / 2, width: g.w, height: g.h)
            }
            if g.relative, let parent = cell(c.parent), parent.vertex, let pr = absRect(parent, depth: depth + 1) {
                let off = g.offset ?? .zero
                return CGRect(x: pr.minX + g.x * pr.width + off.x, y: pr.minY + g.y * pr.height + off.y, width: g.w, height: g.h)
            }
            let o = origin(of: c.parent)
            return CGRect(x: o.x + g.x, y: o.y + g.y, width: g.w, height: g.h)
        }

        mutating func build(into scene: inout DiagramScene) {
            // Roots: cells without a (known) parent. Their children are layers.
            let roots = cells.indices.filter { cells[$0].parent == nil || byID[cells[$0].parent!] == nil }
            var visited = Set<Int>()
            for r in roots { walk(r, into: &scene, visited: &visited, depth: 0) }
        }

        mutating func walk(_ index: Int, into scene: inout DiagramScene, visited: inout Set<Int>, depth: Int) {
            guard depth < Self.maxNesting, !outOfTime, visited.insert(index).inserted else { return }
            if let deadline, visited.count % 32 == 0, Date() > deadline { outOfTime = true; return }
            let c = cells[index]
            guard c.visible else { return }
            if c.edge { drawEdge(c, into: &scene) } else if c.vertex { drawVertex(c, into: &scene) }
            if c.collapsed { return }
            for child in childrenOf[c.id] ?? [] { walk(child, into: &scene, visited: &visited, depth: depth + 1) }
        }

        // MARK: Vertices

        mutating func drawVertex(_ c: Cell, into scene: inout DiagramScene) {
            guard var r = absRect(c) else { return }
            let s = c.style
            count += 1
            let shape = s.shape
            let isText = shape == "text" || s.has("text") || shape == "edgeLabel" || s.has("edgeLabel")
            let isGroup = shape == "group" || s.has("group")
            let isImage = shape == "image" || s.has("image") || s.has("roundImage")
            let defaultFill: RGBA? = (isText || isGroup || isImage || shape == "line") ? nil : .white
            let defaultStroke: RGBA? = (isText || isGroup || isImage) ? nil : .black
            var fill = s.color("fillColor", defaultFill)
            var stroke = s.color("strokeColor", defaultStroke)
            let opacity = s.num("opacity", 100) / 100
            if let f = fill { fill = f.withAlpha(s.num("fillOpacity", 100) / 100) }
            if let st = stroke { stroke = st.withAlpha(s.num("strokeOpacity", 100) / 100) }
            let sw = s.strokeWidth(shape == "line" ? 4 : 1)
            let rotation = s.num("rotation", 0) * .pi / 180
            let center = CGPoint(x: r.midX, y: r.midY)

            func add(_ path: CGPath, kind: String, fill f: RGBA? = fill, stroke st: RGBA? = stroke) {
                var shp = SceneShape(kind: kind, path: Geometry.rotate(path, by: rotation, around: center), fill: f, stroke: st, lineWidth: sw)
                shp.opacity = opacity
                shp.shadow = s.flag("shadow")
                if s.flag("dashed") {
                    let pattern = (s["dashPattern"] ?? "3 3").split(separator: " ").prefix(16).compactMap { Num.parse(String($0)) }.map { $0 * max(1, sw) }
                    shp.dash = pattern.isEmpty || pattern.contains(where: { $0 <= 0 }) ? [3 * max(1, sw), 3 * max(1, sw)] : pattern
                }
                scene.add(shp)
            }

            var labelRect = r
            switch shape {
            case _ where isText || isGroup:
                break
            case _ where isImage:
                var img = SceneImage(image: DrawIO.image(fromStyleValue: s["image"], budget: pictures), frame: r, placeholder: L10n.t("Image"))
                img.rotation = rotation
                img.opacity = opacity
                scene.add(img)
            case "ellipse":
                add(Geometry.ellipse(r), kind: "ellipse")
            case "doubleEllipse":
                add(Geometry.ellipse(r), kind: "ellipse")
                let inset = min(r.width, r.height) * 0.08 + sw
                add(Geometry.ellipse(r.insetBy(dx: inset, dy: inset)), kind: "ellipse", fill: nil)
            case "rhombus":
                add(Geometry.diamond(r), kind: "rhombus")
            case "triangle":
                add(Geometry.polygon(DrawIO.triangle(r, direction: s["direction"])), kind: "triangle")
            case "hexagon":
                let d = r.width * 0.25
                add(Geometry.polygon([CGPoint(x: r.minX + d, y: r.minY), CGPoint(x: r.maxX - d, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
                                      CGPoint(x: r.maxX - d, y: r.maxY), CGPoint(x: r.minX + d, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]), kind: "hexagon")
            case "parallelogram":
                let d = r.width * 0.2
                add(Geometry.polygon([CGPoint(x: r.minX + d, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                                      CGPoint(x: r.maxX - d, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]), kind: "parallelogram")
            case "trapezoid":
                let d = r.width * 0.2
                add(Geometry.polygon([CGPoint(x: r.minX + d, y: r.minY), CGPoint(x: r.maxX - d, y: r.minY),
                                      CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]), kind: "trapezoid")
            case "cylinder", "cylinder3", "datastore", "mxgraph.flowchart.database":
                let ry = min(s.num("size", 15), r.height * 0.3)
                let body = CGMutablePath()
                body.move(to: CGPoint(x: r.minX, y: r.minY + ry))
                body.addLine(to: CGPoint(x: r.minX, y: r.maxY - ry))
                body.addCurve(to: CGPoint(x: r.maxX, y: r.maxY - ry), control1: CGPoint(x: r.minX, y: r.maxY + ry / 3),
                              control2: CGPoint(x: r.maxX, y: r.maxY + ry / 3))
                body.addLine(to: CGPoint(x: r.maxX, y: r.minY + ry))
                body.addCurve(to: CGPoint(x: r.minX, y: r.minY + ry), control1: CGPoint(x: r.maxX, y: r.minY - ry / 3),
                              control2: CGPoint(x: r.minX, y: r.minY - ry / 3))
                body.closeSubpath()
                add(body, kind: "cylinder")
                let lid = CGMutablePath()
                lid.move(to: CGPoint(x: r.minX, y: r.minY + ry))
                lid.addCurve(to: CGPoint(x: r.maxX, y: r.minY + ry), control1: CGPoint(x: r.minX, y: r.minY + ry * 7 / 3),
                             control2: CGPoint(x: r.maxX, y: r.minY + ry * 7 / 3))
                add(lid, kind: "cylinder-lid", fill: nil)
                labelRect = CGRect(x: r.minX, y: r.minY + 2 * ry, width: r.width, height: r.height - 2 * ry)
            case "cloud":
                add(DrawIO.cloud(r), kind: "cloud")
            case "document":
                let a = r.height * 0.1
                let p = CGMutablePath()
                p.move(to: CGPoint(x: r.minX, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - a))
                p.addCurve(to: CGPoint(x: r.minX, y: r.maxY - a), control1: CGPoint(x: r.maxX - r.width * 0.25, y: r.maxY - 3 * a),
                           control2: CGPoint(x: r.minX + r.width * 0.25, y: r.maxY + a))
                p.closeSubpath()
                add(p, kind: "document")
            case "note", "note2":
                let f = min(s.num("size", 30), r.width / 2, r.height / 2)
                add(Geometry.polygon([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX - f, y: r.minY), CGPoint(x: r.maxX, y: r.minY + f),
                                      CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]), kind: "note")
                add(Geometry.polygon([CGPoint(x: r.maxX - f, y: r.minY), CGPoint(x: r.maxX - f, y: r.minY + f), CGPoint(x: r.maxX, y: r.minY + f)], closed: false),
                    kind: "note-fold", fill: nil)
            case "card":
                let f = min(s.num("size", 30), r.width / 2, r.height / 2)
                add(Geometry.polygon([CGPoint(x: r.minX + f, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                                      CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY + f)]), kind: "card")
            case "step":
                let f = min(r.width * 0.2, r.height / 2)
                add(Geometry.polygon([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX - f, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
                                      CGPoint(x: r.maxX - f, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX + f, y: r.midY)]), kind: "step")
            case "process":
                add(Geometry.rect(r), kind: "process")
                let d = r.width * 0.1
                let p = CGMutablePath()
                p.move(to: CGPoint(x: r.minX + d, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + d, y: r.maxY))
                p.move(to: CGPoint(x: r.maxX - d, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - d, y: r.maxY))
                add(p, kind: "process-lines", fill: nil)
            case "actor", "umlActor":
                add(DrawIO.actor(r), kind: "actor", fill: fill)
                if s["verticalLabelPosition"] == nil { labelRect = CGRect(x: r.minX - 20, y: r.maxY, width: r.width + 40, height: 20) }
            case "line":
                let p = CGMutablePath()
                p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                add(p, kind: "line", fill: nil, stroke: stroke ?? fill ?? .black)
            case "swimlane", "table":
                let start = min(s.num("startSize", 23), s.flag("horizontal", true) ? r.height : r.width)
                let horizontal = s.flag("horizontal", true)
                let header = horizontal ? CGRect(x: r.minX, y: r.minY, width: r.width, height: start)
                                        : CGRect(x: r.minX, y: r.minY, width: start, height: r.height)
                let bodyFill = s.color("swimlaneFillColor", nil)
                add(Geometry.rect(r, radius: s.flag("rounded") ? 5 : 0), kind: "swimlane", fill: bodyFill)
                add(Geometry.rect(header), kind: "swimlane-header")
                labelRect = header
            case "partialRectangle":
                // Only the sides that are on.
                let p = CGMutablePath()
                if s.flag("top", true) { p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)) }
                if s.flag("right", true) { p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)) }
                if s.flag("bottom", true) { p.move(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)) }
                if s.flag("left", true) { p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)) }
                add(Geometry.rect(r), kind: "partial-fill", stroke: nil)
                add(p, kind: "partial-sides", fill: nil)
            case "singleArrow", "arrow", "flexArrow", "doubleArrow":
                add(Geometry.polygon(DrawIO.blockArrow(r, double: shape == "doubleArrow")), kind: "block-arrow")
            case "rect", "label", "rectangle", "tableRow", "rounded", "icon":
                let rounded = s.flag("rounded") || s.has("rounded")
                let radius = rounded ? (s.flag("absoluteArcSize") ? s.num("arcSize", 20) / 2 : min(r.width, r.height) * s.num("arcSize", 15) / 100) : 0
                add(Geometry.rect(r, radius: radius), kind: rounded ? "rounded-rect" : "rect")
            default:
                // Stencils (mxgraph.*), UML/BPMN shapes ...: a box in the shape's colours.
                approximate += 1
                let rounded = s.flag("rounded")
                add(Geometry.rect(r, radius: rounded ? min(r.width, r.height) * 0.15 : 0), kind: "approx:\(shape)")
            }
            // Label.
            let text = DrawIO.labelText(c)
            guard !text.isEmpty else { return }
            if let pos = s["labelPosition"] {
                if pos == "left" { labelRect.origin.x -= r.width } else if pos == "right" { labelRect.origin.x += r.width }
            }
            if let pos = s["verticalLabelPosition"] {
                if pos == "top" { labelRect.origin.y -= r.height } else if pos == "bottom" { labelRect.origin.y = r.maxY; labelRect.size.height = max(labelRect.height, 20) }
            }
            r = labelRect
            var label = DrawIO.label(text, in: r, style: s, isEdge: false, rotation: rotation, opacity: opacity,
                                     defaultVAlign: (isText || isGroup) && s["verticalAlign"] == nil ? (isGroup ? .top : .middle) : nil)
            if rotation != 0 { // the label turns with the shape, not around its own centre
                let at = CGPoint(x: label.frame.midX, y: label.frame.midY), to = Geometry.rotate(at, by: rotation, around: center)
                label.frame = label.frame.offsetBy(dx: to.x - at.x, dy: to.y - at.y)
            }
            scene.add(label)
        }

        // MARK: Edges

        /// The cell an edge really ends at: the outermost closed container around it, or itself.
        func visibleTerminal(_ id: String?) -> Cell? {
            guard let own = cell(id) else { return nil }
            var result = own, parent = cell(own.parent)
            for _ in 0..<Self.maxNesting {
                guard let p = parent else { break }
                if p.collapsed { result = p }
                parent = cell(p.parent)
            }
            return result
        }

        mutating func terminal(_ c: Cell?) -> (CGRect, Geometry.BoundaryShape)? {
            guard let c else { return nil }
            if c.edge {
                guard let route = routes[c.id] else { return nil }
                let p = Geometry.pointAlong(route, fraction: 0.5)
                return (CGRect(x: p.x, y: p.y, width: 0, height: 0), .point)
            }
            guard let r = absRect(c) else { return nil }
            switch c.style.shape {
            case "ellipse", "doubleEllipse", "cloud": return (r, .ellipse)
            case "rhombus": return (r, .diamond)
            default: return (r, .rect)
            }
        }

        mutating func drawEdge(_ c: Cell, into scene: inout DiagramScene) {
            count += 1
            let s = c.style
            let o = origin(of: c.parent)
            let g = c.geo ?? Geo()
            let from = visibleTerminal(c.source), to = visibleTerminal(c.target)
            // Both ends inside the same closed container: nothing to see.
            if let from, let to, from.id == to.id, from.collapsed, c.source != c.target { return }
            let src = terminal(from), dst = terminal(to)
            let waypoints = g.points.map { CGPoint(x: $0.x + o.x, y: $0.y + o.y) }
            let sp = g.sourcePoint.map { CGPoint(x: $0.x + o.x, y: $0.y + o.y) }
            let tp = g.targetPoint.map { CGPoint(x: $0.x + o.x, y: $0.y + o.y) }
            guard src != nil || sp != nil, dst != nil || tp != nil else { return }
            let srcCenter = src.map { CGPoint(x: $0.0.midX, y: $0.0.midY) } ?? sp!
            let dstCenter = dst.map { CGPoint(x: $0.0.midX, y: $0.0.midY) } ?? tp!
            let edgeStyle = s["edgeStyle"] ?? ""
            let orthogonal = ["orthogonalEdgeStyle", "elbowEdgeStyle", "entityRelationEdgeStyle", "segmentEdgeStyle", "isometricEdgeStyle"].contains(edgeStyle)
            let routing: DrawIORouter.Style = edgeStyle == "entityRelationEdgeStyle" ? .entityRelation
                : edgeStyle != "elbowEdgeStyle" ? .orthogonal : s["elbow"] == "vertical" ? .elbowVertical : .elbowHorizontal

            func fixed(_ t: (CGRect, Geometry.BoundaryShape)?, _ end: String) -> CGPoint? {
                guard let t, let fx = Num.parse(s[end + "X"]), let fy = Num.parse(s[end + "Y"]) else { return nil }
                return CGPoint(x: t.0.minX + fx * t.0.width + s.num(end + "Dx", 0), y: t.0.minY + fy * t.0.height + s.num(end + "Dy", 0))
            }
            var pts: [CGPoint]
            let start0 = fixed(src, "exit"), end0 = fixed(dst, "entry")
            if orthogonal && waypoints.isEmpty, let srcR = src?.0, let dstR = dst?.0, srcR.width > 0, dstR.width > 0 {
                pts = DrawIORouter.route(from: srcR, to: dstR, start: start0, end: end0, style: routing)
            } else if edgeStyle == "elbowEdgeStyle", start0 == nil, end0 == nil, let through = waypoints.first,
                      let srcR = src?.0, let dstR = dst?.0, srcR.width > 0, dstR.width > 0 {
                pts = DrawIORouter.elbow(from: srcR, to: dstR, through: through, vertical: routing == .elbowVertical)
            } else if orthogonal, let first = waypoints.first, let last = waypoints.last {
                func end(_ t: (CGRect, Geometry.BoundaryShape)?, _ point: CGPoint?, _ free: CGPoint?, _ toward: CGPoint, _ horizontal: Bool) -> (CGPoint, DrawIORouter.Side?) {
                    guard let r = t?.0, r.width > 0 else { return (free ?? toward, nil) }
                    if let point { return (point, DrawIORouter.side(of: point, on: r, horizontal: horizontal, toward: CGRect(origin: toward, size: .zero))) }
                    return DrawIORouter.attachment(of: r, toward: toward, horizontalFirst: horizontal)
                }
                let (start, startSide) = end(src, start0, sp ?? srcCenter, first, true)
                let (finish, endSide) = end(dst, end0, tp ?? dstCenter, last, false)
                pts = DrawIORouter.orthogonalize([start] + waypoints + [finish], startSide: startSide, endSide: endSide)
            } else {
                let firstToward = waypoints.first ?? end0 ?? dstCenter
                let lastToward = waypoints.last ?? start0 ?? srcCenter
                let start = start0 ?? src.map { Geometry.boundaryPoint(of: $0.0, shape: $0.1, toward: firstToward) } ?? sp!
                let end = end0 ?? dst.map { Geometry.boundaryPoint(of: $0.0, shape: $0.1, toward: lastToward) } ?? tp!
                pts = [start] + waypoints + [end]
                if orthogonal { pts = DrawIORouter.orthogonalize(pts) }
            }
            pts = pts.filter { $0.x.isFinite && $0.y.isFinite }
            guard pts.count >= 2 else { return }
            routes[c.id] = pts
            let stroke = s.color("strokeColor", .black)
            let sw = s.strokeWidth(1)
            let opacity = s.num("opacity", 100) / 100
            let path = s.flag("curved") && pts.count > 2 ? Geometry.smooth(pts) : Geometry.polygon(pts, closed: false)
            var line = SceneShape(kind: "edge", path: path, fill: nil, stroke: stroke, lineWidth: sw)
            line.opacity = opacity
            if s.flag("dashed") { line.dash = [3 * max(1, sw), 3 * max(1, sw)] }
            if s["shape"] == "flexArrow" || s["shape"] == "link" { line.lineWidth = max(sw, Num.clamp(s.num("width", 10), Num.lineWidths)) }
            scene.add(line)
            if let stroke {
                let endStyle = DrawIO.arrow(s["endArrow"] ?? "classic", fill: s.flag("endFill", true))
                let startStyle = DrawIO.arrow(s["startArrow"] ?? "none", fill: s.flag("startFill", true))
                let endSize = (s.num("endSize", 6) + 2) * 1.3 + sw
                let startSize = (s.num("startSize", 6) + 2) * 1.3 + sw
                for var h in Arrowheads.shapes(endStyle, tip: pts[pts.count - 1], from: pts[pts.count - 2], size: endSize, color: stroke, lineWidth: sw) {
                    h.opacity = opacity; scene.add(h)
                }
                for var h in Arrowheads.shapes(startStyle, tip: pts[0], from: pts[1], size: startSize, color: stroke, lineWidth: sw) {
                    h.opacity = opacity; scene.add(h)
                }
            }
            let text = DrawIO.labelText(c)
            if !text.isEmpty {
                var p = Geometry.pointAlong(pts, fraction: (g.relative || g.x != 0 ? (g.x + 1) / 2 : 0.5))
                if let off = g.offset { p.x += off.x; p.y += off.y }
                let box = CGRect(x: p.x - 100, y: p.y - 40, width: 200, height: 80)
                scene.add(DrawIO.label(text, in: box, style: s, isEdge: true, rotation: 0, opacity: opacity, defaultVAlign: nil))
            }
        }
    }

    // MARK: Helpers

    static func labelText(_ c: Cell) -> String {
        let raw = c.label
        if raw.isEmpty { return "" }
        if c.style.flag("html") || raw.contains("<br") || raw.contains("<div") { return HTMLText.plain(raw) }
        return HTMLText.decodeEntities(HTMLText.limited(raw))
    }

    static func label(_ text: String, in rect: CGRect, style s: Style, isEdge: Bool, rotation: CGFloat, opacity: CGFloat,
                      defaultVAlign: TextVAlign?) -> SceneText {
        // horizontal=0: the text runs from bottom to top. It is wrapped and aligned in a frame with
        // swapped sides, which then turns around the same centre.
        let upright = isEdge || s.flag("horizontal", true)
        let rect = upright ? rect : CGRect(x: rect.midX - rect.height / 2, y: rect.midY - rect.width / 2, width: rect.height, height: rect.width)
        var t = SceneText(text: text, frame: rect, fontSize: Num.clamp(s.num("fontSize", isEdge ? 11 : 12), Num.fontSizes))
        let fontStyle = Num.int(s.num("fontStyle", 0), in: 0...0xffff)
        t.bold = fontStyle & 1 != 0
        t.italic = fontStyle & 2 != 0
        t.underline = fontStyle & 4 != 0
        if let fam = s["fontFamily"], !fam.isEmpty {
            let lower = fam.lowercased()
            if lower.contains("courier") || lower.contains("mono") { t.font = .mono }
            else if lower.contains("times") || lower.contains("georgia") || lower.contains("serif") && !lower.contains("sans") { t.font = .serif }
            else if lower.contains("helvetica") || lower.contains("arial") || lower.contains("verdana") { t.font = .sans }
            else { t.font = .named(fam) }
        }
        t.color = s.color("fontColor", .black) ?? .black
        t.align = TextAlign(rawValue: s["align"] ?? "center") ?? .center
        t.vAlign = TextVAlign(rawValue: s["verticalAlign"] ?? "") ?? defaultVAlign ?? .middle
        t.wrap = s["whiteSpace"] == "wrap"
        let spacing = s.num("spacing", 2)
        var f = rect
        f.origin.x += spacing + s.num("spacingLeft", 0)
        f.origin.y += spacing + s.num("spacingTop", 0)
        f.size.width -= 2 * spacing + s.num("spacingLeft", 0) + s.num("spacingRight", 0)
        f.size.height -= 2 * spacing + s.num("spacingTop", 0) + s.num("spacingBottom", 0)
        if f.width < 1 { f.size.width = max(1, rect.width) }
        if f.height < 1 { f.size.height = max(1, rect.height) }
        t.frame = f
        t.rotation = upright ? rotation : rotation - .pi / 2
        if isEdge {
            t.wrap = false
            t.background = s.color("labelBackgroundColor", .white)
        } else if let bg = s.color("labelBackgroundColor", nil) {
            t.background = bg
        }
        t.opacity = opacity * s.num("textOpacity", 100) / 100
        return t
    }

    static func arrow(_ name: String, fill: Bool) -> Arrowheads.Style {
        switch name {
        case "none", "": return .none
        case "classic", "block", "classicThin", "blockThin": return fill ? .filled : .emptyTriangle
        case "open", "openThin", "openAsync": return .open
        case "async": return .halfOpen
        case "oval", "halfCircle": return fill ? .dot : .circle
        case "diamond", "diamondThin": return fill ? .diamond : .emptyDiamond
        case "box": return fill ? .box : .emptyBox
        case "ERmany", "ERoneToMany", "ERzeroToMany": return .crow
        case "ERone", "ERmandOne", "ERzeroToOne", "dash", "cross", "baseDash": return .bar
        case "doubleBlock": return fill ? .filled : .emptyTriangle
        default: return .filled
        }
    }

    static func triangle(_ r: CGRect, direction: String?) -> [CGPoint] {
        switch direction {
        case "north": return [CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)]
        case "south": return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.midX, y: r.maxY)]
        case "west": return [CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY)]
        default: return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.minX, y: r.maxY)]
        }
    }

    static func blockArrow(_ r: CGRect, double: Bool) -> [CGPoint] {
        let head = min(r.width * 0.3, r.height)
        let t = r.height * 0.3
        if double {
            return [CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.minX + head, y: r.minY), CGPoint(x: r.minX + head, y: r.minY + t),
                    CGPoint(x: r.maxX - head, y: r.minY + t), CGPoint(x: r.maxX - head, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
                    CGPoint(x: r.maxX - head, y: r.maxY), CGPoint(x: r.maxX - head, y: r.maxY - t), CGPoint(x: r.minX + head, y: r.maxY - t),
                    CGPoint(x: r.minX + head, y: r.maxY)]
        }
        return [CGPoint(x: r.minX, y: r.minY + t), CGPoint(x: r.maxX - head, y: r.minY + t), CGPoint(x: r.maxX - head, y: r.minY),
                CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX - head, y: r.maxY), CGPoint(x: r.maxX - head, y: r.maxY - t),
                CGPoint(x: r.minX, y: r.maxY - t)]
    }

    /// Seven round lobes on an ellipse.
    static func cloud(_ r: CGRect) -> CGPath {
        let lobes = 7
        func at(_ k: CGFloat, _ scale: CGFloat) -> CGPoint {
            let a = (k / CGFloat(lobes)) * 2 * .pi - .pi / 2 + .pi / CGFloat(lobes)
            return CGPoint(x: r.midX + cos(a) * r.width / 2 * scale, y: r.midY + sin(a) * r.height / 2 * scale)
        }
        let p = CGMutablePath()
        p.move(to: at(0, 0.78))
        for k in 0..<lobes {
            let i = CGFloat(k)
            p.addCurve(to: at(i + 1, 0.78), control1: at(i + 0.1, 1.2), control2: at(i + 0.9, 1.2))
        }
        p.closeSubpath()
        return p
    }

    static func actor(_ r: CGRect) -> CGPath {
        let p = CGMutablePath()
        let headD = min(r.width * 0.5, r.height * 0.25)
        p.addEllipse(in: CGRect(x: r.midX - headD / 2, y: r.minY, width: headD, height: headD))
        let neck = r.minY + headD, hip = r.minY + r.height * 0.6
        p.move(to: CGPoint(x: r.midX, y: neck)); p.addLine(to: CGPoint(x: r.midX, y: hip))
        p.move(to: CGPoint(x: r.minX, y: neck + r.height * 0.12)); p.addLine(to: CGPoint(x: r.maxX, y: neck + r.height * 0.12))
        p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.midX, y: hip)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }

    /// `image=data:image/png,BASE64` / `data:image/svg+xml;base64,...` (embedded only; URLs are never loaded).
    static func image(fromStyleValue value: String?, budget: PictureBudget = PictureBudget()) -> CGImage? {
        guard let v = value, let data = ImageDecoding.dataURL(v) else { return nil }
        return ImageDecoding.cgImage(from: data, maxPixel: 2048, budget: budget)
    }
}
