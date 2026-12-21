import CoreGraphics

/// Routes for draw.io edges that only have right angles. draw.io stores no path for them when
/// the user did not move the line, so the side each end leaves from has to be worked out: boxes
/// that share a horizontal or vertical range are joined through the gap between them, fixed
/// exit/entry points leave through the side they sit on.
enum DrawIORouter {
    enum Style { case orthogonal, elbowHorizontal, elbowVertical, entityRelation }

    enum Side {
        case left, right, top, bottom
        var isHorizontal: Bool { self == .left || self == .right }
        /// +1 when leaving through this side increases x (or y).
        var sign: CGFloat { self == .right || self == .bottom ? 1 : -1 }
        var transposed: Side {
            switch self {
            case .left: return .top
            case .top: return .left
            case .right: return .bottom
            case .bottom: return .right
            }
        }
    }

    /// How far a line runs out of a box before it may turn.
    static let stub: CGFloat = 20

    static func route(from a: CGRect, to b: CGRect, start: CGPoint? = nil, end: CGPoint? = nil, style: Style = .orthogonal) -> [CGPoint] {
        if a == b && start == nil && end == nil { // edge from a shape to itself: a loop on the right
            let d = a.height * 0.25
            return connect(CGPoint(x: a.maxX, y: a.midY - d), .right, CGPoint(x: a.maxX, y: a.midY + d), .right, a, b)
        }
        let x0 = max(a.minX, b.minX), x1 = min(a.maxX, b.maxX), y0 = max(a.minY, b.minY), y1 = min(a.maxY, b.maxY)
        let sharesX = x1 - x0 > 0.5, sharesY = y1 - y0 > 0.5
        if start == nil && end == nil {
            // draw.io's elbow styles: one straight line when it fits through the shared range.
            if style == .elbowHorizontal, sharesX, !sharesY {
                let x = (x0 + x1) / 2
                return b.midY >= a.midY ? [CGPoint(x: x, y: a.maxY), CGPoint(x: x, y: b.minY)] : [CGPoint(x: x, y: a.minY), CGPoint(x: x, y: b.maxY)]
            }
            if style == .elbowVertical, sharesY, !sharesX {
                let y = (y0 + y1) / 2
                return b.midX >= a.midX ? [CGPoint(x: a.maxX, y: y), CGPoint(x: b.minX, y: y)] : [CGPoint(x: a.minX, y: y), CGPoint(x: b.maxX, y: y)]
            }
        }
        let horizontal: Bool
        if sharesX != sharesY {
            horizontal = sharesY
        } else if !sharesX, (x0 - x1 < 1) != (y0 - y1 < 1) { // only touching: no room for a line in between
            horizontal = y0 - y1 < 1
        } else {
            switch style {
            case .elbowHorizontal: horizontal = true
            case .elbowVertical: horizontal = false
            default: horizontal = abs(b.midX - a.midX) >= abs(b.midY - a.midY)
            }
        }
        var ds = start.map { side(of: $0, on: a, horizontal: horizontal, toward: b) } ?? facing(a, b, horizontal)
        var de = end.map { side(of: $0, on: b, horizontal: horizontal, toward: a) } ?? facing(b, a, horizontal)
        if style == .entityRelation { // table rows are always joined on their left or right
            if start == nil { ds = b.maxX < a.minX ? .left : .right }
            if end == nil { de = a.maxX < b.minX ? .left : .right }
        } else if !sharesX && !sharesY {
            // One fixed end: prefer a single bend when the free end can be reached that way.
            if let end, start == nil, let s = single(from: end, de, to: a) { ds = s }
            if let start, end == nil, let s = single(from: start, ds, to: b) { de = s }
        }
        return connect(start ?? centre(of: ds, a), ds, end ?? centre(of: de, b), de, a, b)
    }

    /// Elbow edge whose middle segment the user dragged to `p`: the segment runs through `p`.
    static func elbow(from a: CGRect, to b: CGRect, through p: CGPoint, vertical: Bool) -> [CGPoint] {
        let all = a.union(b)
        let outsideX = p.x < all.minX || p.x > all.maxX, outsideY = p.y < all.minY || p.y > all.maxY
        if !outsideX && (outsideY || vertical) { return dragged(transposed(a), transposed(b), transposed(p)).map(transposed) }
        return dragged(a, b, p)
    }

    private static func dragged(_ a: CGRect, _ b: CGRect, _ p: CGPoint) -> [CGPoint] {
        func level(_ r: CGRect) -> CGFloat { p.y >= r.minY && p.y <= r.maxY ? p.y : r.midY }
        func inside(_ q: CGPoint, _ r: CGRect) -> Bool { q.x >= r.minX && q.x <= r.maxX && q.y >= r.minY && q.y <= r.maxY }
        let bends = [CGPoint(x: p.x, y: level(a)), CGPoint(x: p.x, y: level(b))].filter { !inside($0, a) && !inside($0, b) }
        let first = bends.first ?? CGPoint(x: p.x, y: b.midY), last = bends.last ?? CGPoint(x: p.x, y: a.midY)
        return [attachment(of: a, toward: first, horizontalFirst: true).0] + bends + [attachment(of: b, toward: last, horizontalFirst: true).0]
    }

    /// Where a line coming from waypoint `p` meets the box at a right angle.
    static func attachment(of r: CGRect, toward p: CGPoint, horizontalFirst: Bool) -> (CGPoint, Side) {
        if p.x >= r.minX && p.x <= r.maxX { return p.y < r.midY ? (CGPoint(x: p.x, y: r.minY), .top) : (CGPoint(x: p.x, y: r.maxY), .bottom) }
        if p.y >= r.minY && p.y <= r.maxY { return p.x < r.midX ? (CGPoint(x: r.minX, y: p.y), .left) : (CGPoint(x: r.maxX, y: p.y), .right) }
        let s: Side = horizontalFirst ? (p.x < r.midX ? .left : .right) : (p.y < r.midY ? .top : .bottom)
        return (centre(of: s, r), s)
    }

    /// Adds elbows so every segment is horizontal or vertical. The first and last bend respect
    /// the side the line leaves from and arrives at.
    static func orthogonalize(_ pts: [CGPoint], startSide: Side? = nil, endSide: Side? = nil) -> [CGPoint] {
        guard pts.count >= 2 else { return pts }
        var out = [pts[0]]
        for (i, p) in pts.enumerated().dropFirst() {
            let q = out[out.count - 1]
            if abs(q.x - p.x) > 0.5 && abs(q.y - p.y) > 0.5 {
                var horizontalFirst = true
                if i == pts.count - 1, let endSide { horizontalFirst = !endSide.isHorizontal }
                if i == 1, let startSide { horizontalFirst = startSide.isHorizontal }
                out.append(horizontalFirst ? CGPoint(x: p.x, y: q.y) : CGPoint(x: q.x, y: p.y))
            }
            out.append(p)
        }
        return out
    }

    static func centre(of s: Side, _ r: CGRect) -> CGPoint {
        switch s {
        case .left: return CGPoint(x: r.minX, y: r.midY)
        case .right: return CGPoint(x: r.maxX, y: r.midY)
        case .top: return CGPoint(x: r.midX, y: r.minY)
        case .bottom: return CGPoint(x: r.midX, y: r.maxY)
        }
    }

    private static func facing(_ a: CGRect, _ b: CGRect, _ horizontal: Bool) -> Side {
        horizontal ? (b.midX >= a.midX ? .right : .left) : (b.midY >= a.midY ? .bottom : .top)
    }

    /// The side a fixed point sits on; corners and inner points follow the preferred axis.
    static func side(of p: CGPoint, on r: CGRect, horizontal: Bool, toward other: CGRect) -> Side {
        let distances: [(Side, CGFloat)] = [(.left, abs(p.x - r.minX)), (.right, abs(r.maxX - p.x)), (.top, abs(p.y - r.minY)), (.bottom, abs(r.maxY - p.y))]
        let nearest = distances.map(\.1).min() ?? 0
        let candidates = distances.filter { $0.1 <= nearest + 0.5 }.map(\.0)
        if candidates.count == 1 { return candidates[0] }
        let wanted = facing(r, other, horizontal)
        return candidates.contains(wanted) ? wanted : (candidates.first { $0.isHorizontal == horizontal } ?? candidates[0])
    }

    /// Side of the free box `r` from which one bend reaches the fixed end `p` on side `s`.
    private static func single(from p: CGPoint, _ s: Side, to r: CGRect) -> Side? {
        if s.isHorizontal {
            guard (r.midX - p.x) * s.sign > 0, p.y < r.minY || p.y > r.maxY else { return nil }
            return p.y < r.minY ? .top : .bottom
        }
        guard (r.midY - p.y) * s.sign > 0, p.x < r.minX || p.x > r.maxX else { return nil }
        return p.x < r.minX ? .left : .right
    }

    private static func transposed(_ p: CGPoint) -> CGPoint { CGPoint(x: p.y, y: p.x) }
    private static func transposed(_ r: CGRect) -> CGRect { CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) }

    private static func connect(_ s: CGPoint, _ ds: Side, _ e: CGPoint, _ de: Side, _ a: CGRect, _ b: CGRect) -> [CGPoint] {
        if !ds.isHorizontal {
            return connect(transposed(s), ds.transposed, transposed(e), de.transposed, transposed(a), transposed(b)).map(transposed)
        }
        // From here the line starts horizontally.
        if de.isHorizontal {
            if ds == de {
                let x = ds.sign > 0 ? max(s.x, e.x, a.maxX, b.maxX) + stub : min(s.x, e.x, a.minX, b.minX) - stub
                return [s, CGPoint(x: x, y: s.y), CGPoint(x: x, y: e.y), e]
            }
            if (e.x - s.x) * ds.sign >= 0 {
                if abs(s.y - e.y) < 0.5 { return [s, e] }
                let x = (s.x + e.x) / 2
                return [s, CGPoint(x: x, y: s.y), CGPoint(x: x, y: e.y), e]
            }
            let xs = s.x + ds.sign * stub, xe = e.x + de.sign * stub
            let y = a.maxY < b.minY ? (a.maxY + b.minY) / 2 : b.maxY < a.minY ? (b.maxY + a.minY) / 2 : max(a.maxY, b.maxY) + stub
            return [s, CGPoint(x: xs, y: s.y), CGPoint(x: xs, y: y), CGPoint(x: xe, y: y), CGPoint(x: xe, y: e.y), e]
        }
        if (e.x - s.x) * ds.sign >= 0 && (s.y - e.y) * de.sign >= 0 { return [s, CGPoint(x: e.x, y: s.y), e] }
        let xs = s.x + ds.sign * stub
        // Stay inside the gap between the boxes when it is narrower than the stub.
        let gap = de.sign > 0 ? a.minY - b.maxY : b.minY - a.maxY
        let ye = e.y + de.sign * (gap > 0 ? min(stub, gap / 2) : stub)
        return [s, CGPoint(x: xs, y: s.y), CGPoint(x: xs, y: ye), CGPoint(x: e.x, y: ye), e]
    }
}
