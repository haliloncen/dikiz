import Core
import CoreGraphics
import CoreText
import Foundation

/// 2D vector drawing shared by the DXF and HP-GL readers and rendered with CoreGraphics
/// (thumbnails and previews; no GPU, no WebKit).
public struct VectorDrawing: Sendable {
    public enum Ink: Equatable, Sendable { case foreground, colour(RGBA) }
    public struct Stroke: Sendable {
        public var points: [CGPoint]
        public var closed: Bool
        public var ink: Ink
        public var filled: Bool
        public var width: CGFloat // drawing units; 0 = hairline
    }
    public struct Label: Sendable {
        public var position: CGPoint
        public var height: CGFloat
        public var rotation: CGFloat // radians
        public var text: String
        public var ink: Ink
        public var alignment: Int // 0 left, 1 centre, 2 right
    }

    public var strokes: [Stroke] = []
    public var labels: [Label] = []
    public var format: String
    public var sections: [InfoSection] = []
    public var notes: [String] = []
    public var segmentCount = 0
    public var partialReason: PartialReason?
    public var partial: Bool { partialReason != nil }

    public init(format: String) { self.format = format }

    public var isEmpty: Bool { strokes.isEmpty && labels.isEmpty }

    public var bounds: CGRect {
        var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for s in strokes { for p in s.points where p.x.isFinite && p.y.isFinite {
            minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y)
        } }
        for l in labels where l.position.x.isFinite && l.position.y.isFinite {
            minX = min(minX, l.position.x); maxX = max(maxX, l.position.x + l.height * CGFloat(min(l.text.count, 40)) * 0.6)
            minY = min(minY, l.position.y); maxY = max(maxY, l.position.y + l.height)
        }
        guard minX <= maxX else { return .null }
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 1e-6), height: max(maxY - minY, 1e-6))
    }

    @inline(__always) mutating func add(_ points: [CGPoint], closed: Bool = false, ink: Ink, filled: Bool = false, width: CGFloat = 0) {
        guard points.count >= (filled ? 3 : 1) else { return }
        segmentCount += max(1, points.count - 1)
        strokes.append(Stroke(points: points, closed: closed, ink: ink, filled: filled, width: width))
    }

    /// Polyline approximation of an arc (angles in radians, counter-clockwise from `a0` to `a1`).
    static func arc(centre c: CGPoint, radius r: CGFloat, from a0: CGFloat, to a1: CGFloat, maxStepDegrees: CGFloat = 6) -> [CGPoint] {
        guard r.isFinite, r > 0, a0.isFinite, a1.isFinite else { return [] }
        var sweep = a1 - a0
        if sweep <= 0 { sweep += 2 * .pi }
        let steps = max(2, min(360, Int(clamped: ceil(sweep / (maxStepDegrees * .pi / 180)))))
        return (0...steps).map { k in
            let a = a0 + sweep * CGFloat(k) / CGFloat(steps)
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
    }

    // MARK: - Rendering

    /// Draws the drawing fitted into `rect` (y up). `foreground` is used for ink `.foreground`.
    /// `lightBackground` darkens very light colours (yellow, white) so they stay visible.
    public func draw(in ctx: CGContext, rect: CGRect, foreground: CGColor, lightBackground: Bool,
                     viewBox: CGRect? = nil, lineWidth: CGFloat = 1, drawLabels: Bool = true) {
        let box = viewBox ?? bounds
        guard !box.isNull, box.width > 0, box.height > 0, rect.width > 2, rect.height > 2 else { return }
        let scale = min(rect.width / box.width, rect.height / box.height)
        let ox = rect.midX - box.midX * scale, oy = rect.midY - box.midY * scale
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        func colour(_ ink: Ink) -> CGColor {
            switch ink {
            case .foreground: return foreground
            case .colour(let c):
                guard lightBackground else { return c.cgColor }
                let lum = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
                return lum > 0.72 ? RGBA(c.r * 0.62, c.g * 0.62, c.b * 0.62).cgColor : c.cgColor
            }
        }
        // Batch strokes by ink for speed.
        var batches: [Ink: CGMutablePath] = [:]
        var fills: [Ink: CGMutablePath] = [:]
        var wide: [(CGPath, Ink, CGFloat)] = []
        for s in strokes {
            guard let first = s.points.first else { continue }
            let path = s.filled ? (fills[s.ink] ?? CGMutablePath()) : (s.width > 0 ? CGMutablePath() : (batches[s.ink] ?? CGMutablePath()))
            path.move(to: CGPoint(x: ox + first.x * scale, y: oy + first.y * scale))
            if s.points.count == 1 {
                path.addLine(to: CGPoint(x: ox + first.x * scale + 0.01, y: oy + first.y * scale))
            }
            for p in s.points.dropFirst() { path.addLine(to: CGPoint(x: ox + p.x * scale, y: oy + p.y * scale)) }
            if s.closed { path.closeSubpath() }
            if s.filled { fills[s.ink] = path }
            else if s.width > 0 { wide.append((path, s.ink, s.width * scale)) }
            else { batches[s.ink] = path }
        }
        for (ink, path) in fills { ctx.setFillColor(colour(ink)); ctx.addPath(path); ctx.fillPath() }
        ctx.setLineWidth(lineWidth)
        for (ink, path) in batches { ctx.setStrokeColor(colour(ink)); ctx.addPath(path); ctx.strokePath() }
        for (path, ink, w) in wide { ctx.setStrokeColor(colour(ink)); ctx.setLineWidth(max(lineWidth, w)); ctx.addPath(path); ctx.strokePath() }
        guard drawLabels else { return }
        ctx.textMatrix = .identity
        for l in labels.prefix(5000) {
            let size = l.height * scale
            guard size >= 3, size < 2000, !l.text.isEmpty else { continue }
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let attr = NSAttributedString(string: l.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour(l.ink),
            ])
            let line = CTLineCreateWithAttributedString(attr as CFAttributedString)
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.saveGState()
            ctx.translateBy(x: ox + l.position.x * scale, y: oy + l.position.y * scale)
            ctx.rotate(by: l.rotation)
            let dx: CGFloat = l.alignment == 1 ? -CGFloat(w) / 2 : l.alignment == 2 ? -CGFloat(w) : 0
            ctx.textPosition = CGPoint(x: dx, y: 0)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }
}

extension VectorDrawing.Ink: Hashable {
    public func hash(into h: inout Hasher) {
        switch self {
        case .foreground: h.combine(0)
        case .colour(let c): h.combine(1); h.combine(c)
        }
    }
}
