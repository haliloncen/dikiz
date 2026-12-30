import CoreGraphics
import Foundation
import RenderKit

/// Excalidraw (`.excalidraw`, JSON). Drawn with clean (not hand-drawn) strokes by our own
/// renderer: rectangles, ellipses, diamonds, arrows/lines with arrowheads, freedraw, text,
/// embedded images (data URLs in `files`), frames; embeds/iframes become placeholders.
public enum Excalidraw {
    public enum ExcalidrawError: Error, CustomStringConvertible, Equatable {
        case notExcalidraw
        public var description: String { "not an Excalidraw file" }
    }

    public static let maxFileBytes: Int64 = 64 * 1024 * 1024

    public static func scene(from data: Data, deadline: Date? = nil, decodeImages: Bool = true) throws -> DiagramScene {
        guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw ExcalidrawError.notExcalidraw
        }
        let root: [String: Any]
        if let dict = json as? [String: Any] { root = dict }
        else if let arr = json as? [Any] { root = ["elements": arr] }
        else { throw ExcalidrawError.notExcalidraw }
        if let type = root["type"] as? String, type != "excalidraw", type != "excalidraw/clipboard" {
            throw ExcalidrawError.notExcalidraw
        }
        guard let elements = (root["elements"] as? [Any])?.compactMap({ $0 as? [String: Any] }) else {
            throw ExcalidrawError.notExcalidraw
        }
        let appState = root["appState"] as? [String: Any] ?? [:]
        let files = root["files"] as? [String: Any] ?? [:]
        var scene = DiagramScene()
        if let bg = appState["viewBackgroundColor"] as? String {
            scene.background = RGBA.parse(bg) ?? .white
        }
        var imageCache: [String: CGImage?] = [:]
        let pictures = PictureBudget()
        for (i, e) in elements.enumerated() {
            if let deadline, i % 32 == 31, Date() > deadline {
                scene.notes.append(L10n.t("Only a part could be read in time"))
                break
            }
            if (e["isDeleted"] as? Bool) == true { continue }
            scene.elementCount += 1
            add(e, files: files, decodeImages: decodeImages, cache: &imageCache, budget: pictures, to: &scene)
        }
        return scene
    }

    // MARK: Elements

    static func num(_ v: Any?, _ def: CGFloat = 0) -> CGFloat {
        guard let d = (v as? NSNumber)?.doubleValue, !d.isNaN else { return def }
        return Num.coordinate(d)
    }

    static func points(_ v: Any?) -> [CGPoint] {
        guard let arr = v as? [Any] else { return [] }
        var out: [CGPoint] = []
        out.reserveCapacity(arr.count)
        for p in arr {
            guard let xy = p as? [Any], xy.count >= 2 else { continue }
            let x = num(xy[0]), y = num(xy[1])
            if abs(x) < 1e7, abs(y) < 1e7 { out.append(CGPoint(x: x, y: y)) }
        }
        return out
    }

    static func add(_ e: [String: Any], files: [String: Any], decodeImages: Bool, cache: inout [String: CGImage?], budget: PictureBudget, to scene: inout DiagramScene) {
        let type = e["type"] as? String ?? ""
        let x = num(e["x"]), y = num(e["y"])
        let w = abs(num(e["width"])), h = abs(num(e["height"]))
        guard abs(x) < 1e7, abs(y) < 1e7, w < 1e7, h < 1e7 else { return }
        let r = CGRect(x: x, y: y, width: w, height: h)
        let angle = num(e["angle"])
        let opacity = max(0, min(1, num(e["opacity"], 100) / 100))
        let strokeColor = RGBA.parse(e["strokeColor"] as? String ?? "#1e1e1e")
        let background = RGBA.parse(e["backgroundColor"] as? String ?? "transparent")
        let strokeWidth = Num.clamp(num(e["strokeWidth"], 2), 0.5...Num.lineWidths.upperBound)
        let fillStyle: FillStyle
        switch e["fillStyle"] as? String {
        case "solid": fillStyle = .solid
        case "cross-hatch": fillStyle = .crossHatch
        default: fillStyle = .hachure
        }
        var dash: [CGFloat] = []
        switch e["strokeStyle"] as? String {
        case "dashed": dash = [8, 8 + strokeWidth]
        case "dotted": dash = [1.5, 6 + strokeWidth]
        default: break
        }
        let center = CGPoint(x: r.midX, y: r.midY)

        func shape(_ path: CGPath, kind: String, fill: RGBA? = background) -> SceneShape {
            var s = SceneShape(kind: kind, path: Geometry.rotate(path, by: angle, around: center), fill: fill,
                               stroke: strokeColor, lineWidth: strokeWidth)
            s.fillStyle = fillStyle
            s.hatchGap = strokeWidth * 4 + 2
            s.dash = dash
            s.opacity = opacity
            s.roundCaps = dash.count == 2 && dash[0] < 2
            return s
        }

        switch type {
        case "rectangle":
            scene.add(shape(Geometry.rect(r, radius: cornerRadius(e, min(w, h))), kind: "rectangle"))
        case "ellipse":
            scene.add(shape(Geometry.ellipse(r), kind: "ellipse"))
        case "diamond":
            scene.add(shape(Geometry.diamond(r), kind: "diamond"))
        case "frame", "magicframe":
            var s = shape(Geometry.rect(r, radius: 8), kind: "frame", fill: nil)
            s.stroke = RGBA(0.6, 0.6, 0.62)
            s.lineWidth = 1
            s.dash = []
            scene.add(s)
            var t = SceneText(text: HTMLText.limited((e["name"] as? String) ?? L10n.t("Frame")), frame: CGRect(x: r.minX, y: r.minY - 20, width: max(r.width, 40), height: 18), fontSize: 12)
            t.align = .left; t.vAlign = .bottom; t.color = RGBA(0.45, 0.45, 0.47); t.opacity = opacity
            scene.add(t)
        case "embeddable", "iframe":
            var s = shape(Geometry.rect(r, radius: 6), kind: "embed", fill: RGBA(0.96, 0.96, 0.97))
            s.fillStyle = .solid
            scene.add(s)
            var t = SceneText(text: L10n.t("Embedded content (not loaded)"), frame: r.insetBy(dx: 8, dy: 8), fontSize: 14)
            t.wrap = true; t.color = RGBA(0.45, 0.45, 0.47); t.rotation = angle; t.opacity = opacity
            scene.add(t)
        case "line", "arrow":
            let pts = points(e["points"]).map { CGPoint(x: $0.x + x, y: $0.y + y) }
            guard pts.count >= 2 else { return }
            let rotated = pts.map { Geometry.rotate($0, by: angle, around: center) }
            let curved = e["roundness"] is [String: Any] && (e["elbowed"] as? Bool) != true
            let closed = type == "line" && pts.count > 2 && Geometry.distance(pts[0], pts[pts.count - 1]) < 1
            let path = curved ? Geometry.smooth(rotated, closed: false) : Geometry.polygon(rotated, closed: false)
            var line = SceneShape(kind: type, path: path, fill: closed ? background : nil, stroke: strokeColor, lineWidth: strokeWidth)
            line.dash = dash
            line.opacity = opacity
            line.fillStyle = fillStyle
            line.hatchGap = strokeWidth * 4 + 2
            line.roundCaps = true
            scene.add(line)
            if let color = strokeColor {
                let size = 18 + strokeWidth * 3
                for (key, tip, from) in [("endArrowhead", rotated[rotated.count - 1], rotated[rotated.count - 2]), ("startArrowhead", rotated[0], rotated[1])] {
                    let style = arrowhead(e[key] as? String, isArrow: type == "arrow" && key == "endArrowhead" && !(e.keys.contains(key)))
                    let segment = Geometry.distance(tip, from)
                    for var hs in Arrowheads.shapes(style, tip: tip, from: from, size: min(size, max(4, segment * 0.6)), color: color,
                                                    lineWidth: strokeWidth, background: scene.background ?? .white) {
                        hs.opacity = opacity
                        scene.add(hs)
                    }
                }
            }
        case "freedraw":
            let pts = points(e["points"]).map { Geometry.rotate(CGPoint(x: $0.x + x, y: $0.y + y), by: angle, around: center) }
            guard !pts.isEmpty else { return }
            let path: CGPath
            if pts.count == 1 {
                let d = strokeWidth * 2
                path = Geometry.ellipse(CGRect(x: pts[0].x - d / 2, y: pts[0].y - d / 2, width: d, height: d))
            } else {
                path = Geometry.smooth(simplify(pts), closed: false)
            }
            var s = SceneShape(kind: "freedraw", path: path, fill: pts.count == 1 ? strokeColor : nil, stroke: strokeColor, lineWidth: strokeWidth * 1.6)
            s.roundCaps = true
            s.opacity = opacity
            scene.add(s)
        case "text":
            let text = e["text"] as? String ?? ""
            guard !text.isEmpty else { return }
            let fontSize = Num.clamp(num(e["fontSize"], 20), Num.fontSizes)
            var t = SceneText(text: HTMLText.limited(text), frame: r, fontSize: fontSize)
            switch Num.int(num(e["fontFamily"], 1), in: 0...1000, or: 1) {
            case 1, 5, 8: t.font = .hand
            case 3: t.font = .mono
            default: t.font = .sans
            }
            t.color = strokeColor ?? .black
            t.align = TextAlign(rawValue: e["textAlign"] as? String ?? "left") ?? .left
            t.vAlign = TextVAlign(rawValue: e["verticalAlign"] as? String ?? "top") ?? .top
            t.lineHeight = Num.clamp(num(e["lineHeight"], 1.25), 0.1...20)
            t.rotation = angle
            t.opacity = opacity
            t.shrinkToFit = true
            scene.add(t)
        case "image":
            var cg: CGImage?
            if decodeImages, let fileId = e["fileId"] as? String {
                if let c = cache[fileId] { cg = c }
                else if let file = files[fileId] as? [String: Any], let url = file["dataURL"] as? String,
                        let data = ImageDecoding.dataURL(url) {
                    cg = ImageDecoding.cgImage(from: data, maxPixel: 2048, budget: budget)
                    cache[fileId] = .some(cg)
                }
            }
            var img = SceneImage(image: cg, frame: r, placeholder: L10n.t("Image"))
            img.rotation = angle
            img.opacity = opacity
            scene.add(img)
        default:
            break
        }
    }

    /// Excalidraw's corner radius rules (proportional 25% or adaptive with a 32 px cap).
    static func cornerRadius(_ e: [String: Any], _ side: CGFloat) -> CGFloat {
        guard let roundness = e["roundness"] as? [String: Any] else {
            return (e["strokeSharpness"] as? String) == "round" ? side * 0.25 : 0
        }
        let type = Num.int(num(roundness["type"], 3), in: 0...1000, or: 3)
        if type == 3 {
            let fixed = max(0, num(roundness["value"], 32))
            return side <= fixed / 0.25 ? side * 0.25 : fixed
        }
        return side * 0.25
    }

    static func arrowhead(_ name: String?, isArrow: Bool) -> Arrowheads.Style {
        switch name {
        case nil: return isArrow ? .open : .none
        case "arrow": return .open
        case "triangle": return .filled
        case "triangle_outline": return .emptyTriangle
        case "bar": return .bar
        case "dot", "circle": return .dot
        case "circle_outline": return .circle
        case "diamond": return .diamond
        case "diamond_outline": return .emptyDiamond
        case let n? where n.hasPrefix("crowfoot"): return .crow
        default: return .none
        }
    }

    /// Thins dense freedraw input (every point closer than 1 unit to the last kept is dropped).
    static func simplify(_ pts: [CGPoint]) -> [CGPoint] {
        guard pts.count > 64 else { return pts }
        var out = [pts[0]]
        for p in pts.dropFirst() where Geometry.distance(p, out[out.count - 1]) >= 1 { out.append(p) }
        if out.count < 2 { out.append(pts[pts.count - 1]) }
        return out
    }

    /// Light sniff for routing JSON files: `"type": "excalidraw"` near the start.
    public static func looksLikeExcalidraw(_ prefix: Data) -> Bool {
        let s = String(decoding: prefix.prefix(4096), as: UTF8.self)
        return s.contains("\"excalidraw\"") && s.contains("\"elements\"") || s.contains("\"type\": \"excalidraw\"") || s.contains("\"type\":\"excalidraw\"")
    }
}
