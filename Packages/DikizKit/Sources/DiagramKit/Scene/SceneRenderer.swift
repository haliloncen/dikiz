import AppKit
import CoreGraphics
import CoreText
import Foundation

/// Draws a `DiagramScene` with CoreGraphics/CoreText. Used by the preview view and by the
/// thumbnail hook (no WebKit, no JavaScript).
public enum SceneRenderer {
    /// Scale that fits `bounds` into `target` (keeps aspect), capped at `maxScale`.
    public static func fitScale(_ bounds: CGRect, into target: CGRect, maxScale: CGFloat = 4) -> CGFloat {
        guard bounds.width > 0, bounds.height > 0, target.width > 0, target.height > 0 else { return 1 }
        return min(maxScale, target.width / bounds.width, target.height / bounds.height)
    }

    /// Draws `scene` centred in `target` (context coordinates, y up).
    /// - fillBackground: paint the scene background over `fillRect` (defaults to `target`).
    /// - deadline: stop drawing items after this time (degraded but in budget).
    @discardableResult
    public static func draw(_ scene: DiagramScene, in ctx: CGContext, target: CGRect, maxScale: CGFloat = 4,
                            fillBackground: Bool = true, fillRect: CGRect? = nil, deadline: Date? = nil) -> Bool {
        let bounds = scene.bounds
        let scale = fitScale(bounds, into: target, maxScale: maxScale)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if fillBackground, let bg = scene.background {
            ctx.setFillColor(bg.cgColor)
            ctx.fill(fillRect ?? target)
        }
        ctx.translateBy(x: target.midX, y: target.midY)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -bounds.midX, y: -bounds.midY)
        return drawItems(scene.items, in: ctx, scale: scale, deadline: deadline)
    }

    /// Draws items in a context whose CTM already maps scene coordinates (y down). Returns false
    /// when it stopped at the deadline; one item can be slow (long text), so it looks every time.
    @discardableResult
    static func drawItems(_ items: [SceneItem], in ctx: CGContext, scale: CGFloat, deadline: Date?) -> Bool {
        for (index, item) in items.enumerated() {
            if let deadline, index > 0, Date() > deadline { return false }
            switch item {
            case .shape(let s): drawShape(s, in: ctx, scale: scale)
            case .text(let t): drawText(t, in: ctx)
            case .image(let i): drawImage(i, in: ctx)
            }
        }
        return true
    }

    // MARK: Shapes

    static func drawShape(_ s: SceneShape, in ctx: CGContext, scale: CGFloat) {
        guard s.opacity > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if s.opacity < 1 { ctx.setAlpha(s.opacity) }
        if s.shadow {
            ctx.setShadow(offset: CGSize(width: 2 * scale, height: -2 * scale), blur: 3 * scale,
                          color: CGColor(gray: 0, alpha: 0.25))
        }
        if let fill = s.fill, fill.a > 0 {
            switch s.fillStyle {
            case .solid:
                ctx.addPath(s.path)
                ctx.setFillColor(fill.cgColor)
                ctx.fillPath(using: .winding)
            case .hachure, .crossHatch:
                drawHatch(s, color: fill, in: ctx)
            }
        }
        if s.shadow { ctx.setShadow(offset: .zero, blur: 0, color: nil) }
        if let stroke = s.stroke, stroke.a > 0, s.lineWidth > 0 {
            ctx.addPath(s.path)
            ctx.setStrokeColor(stroke.cgColor)
            // Keep hairlines visible when the diagram is scaled down a lot.
            ctx.setLineWidth(max(s.lineWidth, 0.6 / max(scale, 0.0001)))
            ctx.setLineCap(s.roundCaps ? .round : .butt)
            ctx.setLineJoin(.round)
            if let dash = dashLengths(s) { ctx.setLineDash(phase: 0, lengths: dash) }
            ctx.strokePath()
        }
    }

    /// The dash pattern, or nil for a solid line: also when the pattern is unusable or so fine
    /// for this path that CoreGraphics would cut it into hundreds of thousands of pieces.
    static func dashLengths(_ s: SceneShape) -> [CGFloat]? {
        guard !s.dash.isEmpty, s.dash.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let period = s.dash.reduce(0, +)
        let b = s.path.boundingBoxOfPath
        guard period > 0, !b.isNull, (b.width + b.height) * 2 / period < 20_000 else { return nil }
        return s.dash
    }

    static func drawHatch(_ s: SceneShape, color: RGBA, in ctx: CGContext) {
        let b = s.path.boundingBoxOfPath
        guard !b.isNull, b.width > 0 || b.height > 0 else { return }
        let gap = max(2, s.hatchGap)
        let half = hypot(b.width, b.height) / 2 + gap
        guard gap.isFinite, half.isFinite else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.addPath(s.path)
        ctx.clip(using: .winding)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(max(0.5, s.lineWidth / 2))
        let centre = CGPoint(x: b.midX, y: b.midY)
        // Lines at -41 degrees (rough.js default), plus the mirrored set for cross-hatch.
        var angles: [CGFloat] = [-41 * .pi / 180]
        if s.fillStyle == .crossHatch { angles.append(41 * .pi / 180) }
        let count = Num.int(ceil(half / gap), in: 0...2000)
        for angle in angles {
            let d = CGPoint(x: cos(angle), y: sin(angle)), n = CGPoint(x: -d.y, y: d.x)
            for k in -count...count {
                let o = CGPoint(x: centre.x + n.x * CGFloat(k) * gap, y: centre.y + n.y * CGFloat(k) * gap)
                ctx.move(to: CGPoint(x: o.x - d.x * half, y: o.y - d.y * half))
                ctx.addLine(to: CGPoint(x: o.x + d.x * half, y: o.y + d.y * half))
            }
        }
        ctx.strokePath()
    }

    // MARK: Text

    static func ctFont(for t: SceneText, size: CGFloat) -> CTFont {
        let name: String
        switch t.font {
        case .sans: name = "Helvetica"
        case .serif: name = "Times New Roman"
        case .mono: name = "Menlo"
        case .hand: name = "Chalkboard SE"
        case .named(let n): name = n
        }
        let size = Num.clamp(size, Num.fontSizes, or: 12)
        var font = CTFontCreateWithName(name as CFString, size, nil)
        var traits: CTFontSymbolicTraits = []
        if t.bold { traits.insert(.traitBold) }
        if t.italic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let styled = CTFontCreateCopyWithSymbolicTraits(font, size, nil, traits, traits) { font = styled }
        return font
    }

    static func attributed(_ t: SceneText, fontSize: CGFloat) -> NSAttributedString {
        let font = ctFont(for: t, size: fontSize)
        var alignment: CTTextAlignment
        switch t.align {
        case .left: alignment = .left
        case .center: alignment = .center
        case .right: alignment = .right
        }
        var lineBreak: CTLineBreakMode = t.wrap ? .byWordWrapping : .byClipping
        var settings: [CTParagraphStyleSetting] = []
        withUnsafeBytes(of: &alignment) { settings.append(CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: $0.baseAddress!)) }
        withUnsafeBytes(of: &lineBreak) { settings.append(CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: MemoryLayout<CTLineBreakMode>.size, value: $0.baseAddress!)) }
        var lh = (t.lineHeight ?? 0) * fontSize
        if lh > 0 {
            withUnsafeBytes(of: &lh) {
                settings.append(CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: $0.baseAddress!))
                settings.append(CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: $0.baseAddress!))
            }
        }
        let paragraph = CTParagraphStyleCreate(settings, settings.count)
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): t.color.cgColor,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        if t.underline { attrs[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = CTUnderlineStyle.single.rawValue }
        return NSAttributedString(string: t.text, attributes: attrs)
    }

    /// Natural size of the text (unwrapped, or wrapped at `width`).
    static func measure(_ t: SceneText, fontSize: CGFloat, width: CGFloat?) -> CGSize {
        typeset(t, fontSize: fontSize, width: width).size
    }

    /// The text ready to draw, and its size: `measure` with the framesetter kept.
    private static func typeset(_ t: SceneText, fontSize: CGFloat, width: CGFloat?) -> (setter: CTFramesetter, size: CGSize) {
        let setter = CTFramesetterCreateWithAttributedString(attributed(t, fontSize: fontSize) as CFAttributedString)
        let constraint = CGSize(width: width ?? CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let s = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil, constraint, nil)
        return (setter, CGSize(width: ceil(s.width) + 1, height: ceil(s.height) + 1))
    }

    static func drawText(_ t: SceneText, in ctx: CGContext) {
        guard t.opacity > 0, t.fontSize > 0, !t.frame.isNull, t.frame.minX.isFinite, t.frame.minY.isFinite,
              t.frame.width.isFinite, t.frame.height.isFinite else { return }
        var fontSize = t.fontSize
        var (setter, natural) = typeset(t, fontSize: fontSize, width: t.wrap ? max(1, t.frame.width) : nil)
        if t.shrinkToFit, !t.wrap, t.frame.width > 0, natural.width > t.frame.width * 1.02 {
            fontSize = max(1, fontSize * t.frame.width / natural.width)
            (setter, natural) = typeset(t, fontSize: fontSize, width: nil)
        }
        let f = t.frame
        let boxW = t.wrap ? max(1, f.width) : max(f.width, natural.width)
        var x: CGFloat = 0
        if !t.wrap {
            switch t.align {
            case .left: x = 0
            case .center: x = (f.width - boxW) / 2
            case .right: x = f.width - boxW
            }
        }
        let h = natural.height
        var yUp: CGFloat
        switch t.vAlign {
        case .top: yUp = f.height - h
        case .middle: yUp = (f.height - h) / 2
        case .bottom: yUp = 0
        }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if t.opacity < 1 { ctx.setAlpha(t.opacity) }
        if t.rotation != 0 {
            ctx.translateBy(x: f.midX, y: f.midY)
            ctx.rotate(by: t.rotation)
            ctx.translateBy(x: -f.midX, y: -f.midY)
        }
        // Local y-up space with the origin at the frame's bottom-left.
        ctx.translateBy(x: f.minX, y: f.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        let box = CGRect(x: x, y: yUp, width: boxW, height: h)
        if let bg = t.background {
            let used = t.wrap ? box : CGRect(x: x + (boxW - natural.width) * (t.align == .center ? 0.5 : t.align == .right ? 1 : 0),
                                              y: yUp, width: natural.width, height: h)
            ctx.setFillColor(bg.cgColor)
            ctx.fill(used.insetBy(dx: -2, dy: -1))
        }
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: box, transform: nil), nil)
        CTFrameDraw(frame, ctx)
    }

    // MARK: Images

    static func drawImage(_ i: SceneImage, in ctx: CGContext) {
        let f = i.frame
        guard !f.isNull, f.width > 0, f.height > 0, f.width.isFinite, f.height.isFinite, f.minX.isFinite, f.minY.isFinite else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if i.opacity < 1 { ctx.setAlpha(i.opacity) }
        if i.rotation != 0 {
            ctx.translateBy(x: f.midX, y: f.midY)
            ctx.rotate(by: i.rotation)
            ctx.translateBy(x: -f.midX, y: -f.midY)
        }
        if let image = i.image {
            ctx.translateBy(x: f.minX, y: f.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(origin: .zero, size: f.size))
            return
        }
        ctx.setFillColor(RGBA(0.95, 0.95, 0.96).cgColor)
        ctx.fill(f)
        ctx.setStrokeColor(RGBA(0.7, 0.7, 0.72).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(f)
        ctx.setLineDash(phase: 0, lengths: [])
        var label = SceneText(text: i.placeholder, frame: f.insetBy(dx: 4, dy: 4), fontSize: max(6, min(12, f.height / 4)))
        label.color = RGBA(0.45, 0.45, 0.47)
        label.wrap = true
        drawText(label, in: ctx)
    }
}
