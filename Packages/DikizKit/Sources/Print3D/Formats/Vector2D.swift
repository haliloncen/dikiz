import Core
import CoreGraphics
import CoreText
import Foundation

/// 2D vector drawing shared by the DXF and HP-GL readers and rendered with CoreGraphics
/// (thumbnails and previews; no GPU, no WebKit).
public struct VectorDrawing: Sendable {
    public enum Ink: Equatable, Sendable { case foreground, colour(RGBA) }
    public struct Stroke: Sendable {
        public var points: ArraySlice<CGPoint>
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

    /// The strokes, stored without an allocation of their own: large drawings have millions of short ones.
    public struct Strokes: RandomAccessCollection, Sendable {
        private struct Record { var start: UInt32; var count: UInt32; var ink: UInt32; var closed: Bool; var filled: Bool; var width: CGFloat }
        private var points: [CGPoint] = []
        private var records: [Record] = []
        private var inks: [Ink] = []
        private var inkIndex: [Ink: UInt32] = [:]

        public var startIndex: Int { 0 }
        public var endIndex: Int { records.count }
        public subscript(i: Int) -> Stroke {
            let r = records[i]
            return Stroke(points: points[Int(r.start)..<Int(r.start + r.count)], closed: r.closed, ink: inks[Int(r.ink)], filled: r.filled, width: r.width)
        }

        mutating func append(_ new: some Collection<CGPoint>, closed: Bool, ink: Ink, filled: Bool, width: CGFloat) {
            var index = inkIndex[ink]
            if index == nil {
                index = UInt32(inks.count)
                inkIndex[ink] = index
                inks.append(ink)
            }
            records.append(Record(start: UInt32(points.count), count: UInt32(new.count), ink: index!, closed: closed, filled: filled, width: width))
            points.append(contentsOf: new)
        }
    }

    public private(set) var strokes = Strokes()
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

    @inline(__always) mutating func add(_ points: some Collection<CGPoint>, closed: Bool = false, ink: Ink, filled: Bool = false, width: CGFloat = 0) {
        guard points.count >= (filled ? 3 : 1) else { return }
        segmentCount += max(1, points.count - 1)
        strokes.append(points, closed: closed, ink: ink, filled: filled, width: width)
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

    /// Points stroked at once. Core Graphics needs several times the memory of a path to stroke it.
    static let batchPoints = 1_000_000
    /// Pixels of line drawn per image, hidden ones included (a few seconds). Normal drawings need a
    /// small part of it; after that the same pixels have been covered again and again, and the rest
    /// of the lines is left out. Only what is inside the visible part counts.
    static let maxLinePixels: CGFloat = 25_000_000

    /// Draws the drawing fitted into `rect` (y up). `foreground` is used for ink `.foreground`.
    /// `lightBackground` darkens very light colours (yellow, white) so they stay visible.
    public func draw(in ctx: CGContext, rect: CGRect, foreground: CGColor, lightBackground: Bool,
                     viewBox: CGRect? = nil, lineWidth: CGFloat = 1, drawLabels: Bool = true) {
        draw(in: ctx, rect: rect, foreground: foreground, lightBackground: lightBackground, viewBox: viewBox, lineWidth: lineWidth,
             drawLabels: drawLabels, linePixels: Self.maxLinePixels)
    }

    func draw(in ctx: CGContext, rect: CGRect, foreground: CGColor, lightBackground: Bool, viewBox: CGRect? = nil,
              lineWidth: CGFloat = 1, drawLabels: Bool = true, linePixels: CGFloat) {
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
        var batches: [Ink: (path: CGMutablePath, points: Int)] = [:]
        var fills: [Ink: CGMutablePath] = [:]
        var wide: [(CGPath, Ink, CGFloat)] = []
        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: ox + p.x * scale, y: oy + p.y * scale) }
        for s in strokes where s.filled {
            guard let first = s.points.first else { continue }
            let path = fills[s.ink] ?? CGMutablePath()
            path.move(to: place(first))
            for p in s.points.dropFirst() { path.addLine(to: place(p)) }
            if s.closed { path.closeSubpath() }
            fills[s.ink] = path
        }
        for (ink, path) in fills { ctx.setFillColor(colour(ink)); ctx.addPath(path); ctx.fillPath() }
        fills = [:]
        ctx.setLineWidth(lineWidth)
        func stroke(_ path: CGPath, _ ink: Ink) { ctx.setStrokeColor(colour(ink)); ctx.addPath(path); ctx.strokePath() }
        let visible = ctx.boundingBoxOfClipPath, unit = ctx.convertToDeviceSpace(CGSize(width: 1, height: 0))
        let longest = visible.width + visible.height, pixel = hypot(unit.width, unit.height)
        var left = linePixels
        func charge(_ a: CGPoint, _ b: CGPoint) {
            guard a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite,
                  max(a.x, b.x) >= visible.minX, min(a.x, b.x) <= visible.maxX, max(a.y, b.y) >= visible.minY, min(a.y, b.y) <= visible.maxY else { return }
            left -= min(abs(a.x - b.x) + abs(a.y - b.y), longest) * pixel
        }
        for s in strokes where !s.filled && left > 0 {
            guard let first = s.points.first else { continue }
            var (path, points) = s.width > 0 ? (CGMutablePath(), 0) : batches[s.ink] ?? (CGMutablePath(), 0)
            var last = place(first)
            path.move(to: last)
            if s.points.count == 1 {
                path.addLine(to: CGPoint(x: ox + first.x * scale + 0.01, y: oy + first.y * scale))
            }
            var pieces = false
            for p in s.points.dropFirst() where left > 0 {
                let next = place(p)
                path.addLine(to: next)
                charge(last, next)
                last = next
                points += 1
                if points >= Self.batchPoints, s.width == 0 {
                    // Very long: drawn in pieces, each starting where the last one ended.
                    stroke(path, s.ink)
                    path = CGMutablePath()
                    path.move(to: last)
                    points = 0
                    pieces = true
                }
            }
            if s.closed, left > 0 {
                if pieces { path.addLine(to: place(first)) } else { path.closeSubpath() }
            }
            if s.width > 0 { wide.append((path, s.ink, s.width * scale)) } else { batches[s.ink] = (path, points + 1) }
        }
        for (ink, batch) in batches { stroke(batch.path, ink) }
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
