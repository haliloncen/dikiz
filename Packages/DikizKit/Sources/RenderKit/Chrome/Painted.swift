import AppKit

/// The drawn stand-in for glass, used offscreen (goldens, `dikiz-render`, site pictures). The same input
/// always gives the same pixels: one shadow, one fill, one gradient, one line.
public enum Painted {
    /// Space a view needs around the shape so the shadow is not cut off.
    public static let shadowMargin: CGFloat = DikizStyle.PaintedLook.shadowOffset + DikizStyle.PaintedLook.shadowBlur + 2

    /// Draws a floating surface into the current graphics context. `rect` is the shape itself; the shadow
    /// of a cluster falls up to `shadowMargin` outside it.
    public static func drawCluster(in rect: NSRect, shape: FloatingChrome.Shape = .capsule, appearance: NSAppearance, role: ChromeRole = .cluster) {
        guard let context = NSGraphicsContext.current, rect.width > 1, rect.height > 1 else { return }
        let look = DikizStyle.painted(for: appearance)
        let path = shape.path(in: rect)

        if role == .cluster {
            // Outside the shape only: the fill is slightly transparent and would show the shadow.
            context.saveGraphicsState()
            let outside = NSBezierPath(rect: rect.insetBy(dx: -2 * shadowMargin, dy: -2 * shadowMargin))
            outside.append(path)
            outside.windingRule = .evenOdd
            outside.addClip()
            let shadow = NSShadow()
            shadow.shadowColor = look.shadow
            shadow.shadowOffset = NSSize(width: 0, height: -DikizStyle.PaintedLook.shadowOffset)
            shadow.shadowBlurRadius = DikizStyle.PaintedLook.shadowBlur
            shadow.set()
            NSColor.black.setFill()
            path.fill()
            context.restoreGraphicsState()
        }

        let fill = role == .prominent ? DikizStyle.Context(appearance).resolve(DikizStyle.accent) : look.fill
        fill.setFill()
        path.fill()

        if let sheen = NSGradient(starting: DikizStyle.white(1, role == .prominent ? 0.18 : look.highlightAlpha), ending: DikizStyle.white(1, 0)) {
            context.saveGraphicsState()
            path.addClip()
            let top = context.isFlipped ? rect.minY : rect.maxY
            sheen.draw(from: NSPoint(x: rect.midX, y: top), to: NSPoint(x: rect.midX, y: rect.midY), options: [])
            context.restoreGraphicsState()
        }
        strokeEdge(of: rect, shape: shape, colour: look.edge, width: look.edgeWidth)
    }

    /// Opaque surface: the solid mode (the debug override `DIKIZ_CHROME=solid`).
    static func drawSolid(in rect: NSRect, shape: FloatingChrome.Shape, appearance: NSAppearance, role: ChromeRole) {
        let context = DikizStyle.Context(appearance)
        context.resolve(role == .prominent ? DikizStyle.accent : .windowBackgroundColor).setFill()
        shape.path(in: rect).fill()
        strokeEdge(of: rect, shape: shape, colour: context.resolve(DikizStyle.edge), width: DikizStyle.edgeWidth(for: appearance))
    }

    private static func strokeEdge(of rect: NSRect, shape: FloatingChrome.Shape, colour: NSColor, width: CGFloat) {
        let line = shape.path(in: rect.insetBy(dx: width / 2, dy: width / 2))
        line.lineWidth = width
        colour.setStroke()
        line.stroke()
    }
}
