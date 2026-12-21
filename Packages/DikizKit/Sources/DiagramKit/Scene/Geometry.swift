import CoreGraphics
import Foundation

/// Path builders shared by the draw.io, Excalidraw and Graphviz converters.
enum Geometry {
    static func rect(_ r: CGRect, radius: CGFloat = 0) -> CGPath {
        let rad = max(0, min(radius, r.width / 2, r.height / 2))
        if rad <= 0 { return CGPath(rect: r, transform: nil) }
        return CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
    }

    static func ellipse(_ r: CGRect) -> CGPath { CGPath(ellipseIn: r, transform: nil) }

    static func polygon(_ points: [CGPoint], closed: Bool = true) -> CGPath {
        let p = CGMutablePath()
        guard let first = points.first else { return p }
        p.move(to: first)
        for q in points.dropFirst() { p.addLine(to: q) }
        if closed { p.closeSubpath() }
        return p
    }

    static func diamond(_ r: CGRect) -> CGPath {
        polygon([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
                 CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)])
    }

    /// Smooth curve through the points (Catmull-Rom converted to cubic Béziers).
    static func smooth(_ pts: [CGPoint], closed: Bool = false) -> CGPath {
        let p = CGMutablePath()
        guard pts.count > 2 else { return polygon(pts, closed: closed) }
        p.move(to: pts[0])
        let n = pts.count
        for i in 0..<(closed ? n : n - 1) {
            let p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
            let a = closed || i > 0 ? p0 : p1
            let d = closed || i + 2 < n ? p3 : p2
            let c1 = CGPoint(x: p1.x + (p2.x - a.x) / 6, y: p1.y + (p2.y - a.y) / 6)
            let c2 = CGPoint(x: p2.x - (d.x - p1.x) / 6, y: p2.y - (d.y - p1.y) / 6)
            p.addCurve(to: p2, control1: c1, control2: c2)
        }
        if closed { p.closeSubpath() }
        return p
    }

    static func rotate(_ path: CGPath, by angle: CGFloat, around c: CGPoint) -> CGPath {
        guard angle != 0 else { return path }
        var t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle).translatedBy(x: -c.x, y: -c.y)
        return path.copy(using: &t) ?? path
    }

    static func rotate(_ p: CGPoint, by angle: CGFloat, around c: CGPoint) -> CGPoint {
        guard angle != 0 else { return p }
        let s = sin(angle), co = cos(angle)
        let dx = p.x - c.x, dy = p.y - c.y
        return CGPoint(x: c.x + dx * co - dy * s, y: c.y + dx * s + dy * co)
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    /// Point at fraction `t` (0...1) of the polyline's length, and the direction there.
    static func pointAlong(_ pts: [CGPoint], fraction t: CGFloat) -> CGPoint {
        guard pts.count > 1 else { return pts.first ?? .zero }
        var total: CGFloat = 0
        for i in 1..<pts.count { total += distance(pts[i - 1], pts[i]) }
        var target = max(0, min(1, t)) * total
        for i in 1..<pts.count {
            let seg = distance(pts[i - 1], pts[i])
            if target <= seg || i == pts.count - 1 {
                let f = seg > 0 ? min(1, target / seg) : 0
                return CGPoint(x: pts[i - 1].x + (pts[i].x - pts[i - 1].x) * f, y: pts[i - 1].y + (pts[i].y - pts[i - 1].y) * f)
            }
            target -= seg
        }
        return pts.last!
    }

    /// Where the ray from the centre of `r` towards `toward` leaves the shape.
    static func boundaryPoint(of r: CGRect, shape: BoundaryShape, toward: CGPoint) -> CGPoint {
        let c = CGPoint(x: r.midX, y: r.midY)
        let dx = toward.x - c.x, dy = toward.y - c.y
        guard dx != 0 || dy != 0, r.width > 0, r.height > 0 else { return c }
        switch shape {
        case .ellipse:
            let a = r.width / 2, b = r.height / 2
            let t = 1 / sqrt((dx * dx) / (a * a) + (dy * dy) / (b * b))
            return CGPoint(x: c.x + dx * t, y: c.y + dy * t)
        case .diamond:
            let a = r.width / 2, b = r.height / 2
            let t = 1 / (abs(dx) / a + abs(dy) / b)
            return CGPoint(x: c.x + dx * t, y: c.y + dy * t)
        case .rect:
            let tx = dx != 0 ? (r.width / 2) / abs(dx) : .greatestFiniteMagnitude
            let ty = dy != 0 ? (r.height / 2) / abs(dy) : .greatestFiniteMagnitude
            let t = min(tx, ty)
            return CGPoint(x: c.x + dx * t, y: c.y + dy * t)
        case .point:
            return c
        }
    }

    enum BoundaryShape { case rect, ellipse, diamond, point }
}

/// Arrowheads shared by the converters. Each returns shapes to append after the line.
enum Arrowheads {
    enum Style: Equatable {
        case none, open, filled, emptyTriangle, bar, dot, circle, diamond, emptyDiamond, crow, box, emptyBox, halfOpen
    }

    /// `tip` is where the line ends, `from` a point before it on the line.
    static func shapes(_ style: Style, tip: CGPoint, from: CGPoint, size: CGFloat, color: RGBA, lineWidth: CGFloat,
                       background: RGBA = .white) -> [SceneShape] {
        let len = Geometry.distance(tip, from)
        guard style != .none, len > 0, size > 0 else { return [] }
        let ux = (tip.x - from.x) / len, uy = (tip.y - from.y) / len
        let nx = -uy, ny = ux
        func pt(_ back: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: tip.x - ux * back + nx * side, y: tip.y - uy * back + ny * side)
        }
        let w = size * 0.42
        func shape(_ path: CGPath, fill: RGBA?, kind: String = "arrowhead") -> SceneShape {
            var s = SceneShape(kind: kind, path: path, fill: fill, stroke: color, lineWidth: lineWidth)
            s.roundCaps = true
            return s
        }
        switch style {
        case .none: return []
        case .open:
            let p = CGMutablePath()
            p.move(to: pt(size, w)); p.addLine(to: tip); p.addLine(to: pt(size, -w))
            return [shape(p, fill: nil)]
        case .halfOpen:
            let p = CGMutablePath()
            p.move(to: pt(size, w)); p.addLine(to: tip)
            return [shape(p, fill: nil)]
        case .filled:
            return [shape(Geometry.polygon([tip, pt(size, w), pt(size, -w)]), fill: color)]
        case .emptyTriangle:
            return [shape(Geometry.polygon([tip, pt(size, w), pt(size, -w)]), fill: background)]
        case .bar:
            let p = CGMutablePath()
            p.move(to: pt(0, w)); p.addLine(to: pt(0, -w))
            return [shape(p, fill: nil)]
        case .dot, .circle:
            let r = size * 0.3
            let c = pt(r, 0)
            return [shape(Geometry.ellipse(CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                          fill: style == .dot ? color : background)]
        case .diamond, .emptyDiamond:
            let d = Geometry.polygon([tip, pt(size * 0.6, w * 0.8), pt(size * 1.2, 0), pt(size * 0.6, -w * 0.8)])
            return [shape(d, fill: style == .diamond ? color : background)]
        case .crow:
            let p = CGMutablePath()
            p.move(to: pt(0, w)); p.addLine(to: pt(size, 0)); p.addLine(to: pt(0, -w))
            p.move(to: pt(0, 0)); p.addLine(to: pt(size, 0))
            return [shape(p, fill: nil)]
        case .box, .emptyBox:
            let s2 = size * 0.5
            let b = Geometry.polygon([pt(0, s2 / 2), pt(s2, s2 / 2), pt(s2, -s2 / 2), pt(0, -s2 / 2)])
            return [shape(b, fill: style == .box ? color : background)]
        }
    }
}
