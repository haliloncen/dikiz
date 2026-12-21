import AppKit
import CoreGraphics
import Foundation

/// The app icon, drawn with CoreGraphics (original artwork: an eye peeking through a keyhole on
/// an amber glass tile). macOS 26 grid: 1024 canvas, 824-point tile with continuous ("smoothed")
/// corners, no baked drop shadow. It lives here, not in the app, because every preview draws it small in its bar
/// (`PreviewFooter`); the app's asset catalog parts (`slots`, `contentsJSON`) are DikizHost's, and
/// `dikiz-host-tool icon` writes App/Assets.xcassets/AppIcon.appiconset.
public enum AppIconArt {
    static let canvas: CGFloat = 1024
    static let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    static let cornerRadius: CGFloat = 185.4
    static let smoothing: CGFloat = 0.6

    /// Draws the tile alone (the canvas without its margin) into `rect`, in a y-up context: the small mark of the
    /// preview bar, where the grid's margin would only shrink it. Small sizes take the simpler drawing.
    /// The keyhole's shadow is scaled to the pixels drawn and kept inside the tile: CoreGraphics does not scale shadows
    /// with the transform, so a 14 pt mark would get the full-size icon's shadow.
    public static func drawTile(in ctx: CGContext, rect: CGRect, detailed: Bool = false) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / tile.width, y: rect.height / tile.height)
        ctx.translateBy(x: -tile.minX, y: -tile.minY)
        ctx.addPath(smoothRoundedRect(tile, radius: cornerRadius, smoothing: smoothing))
        ctx.clip()
        draw(in: ctx, detailed: detailed, shadowScale: abs(ctx.userSpaceToDeviceSpaceTransform.d))
        ctx.restoreGState()
    }

    /// PNG of the icon at `pixels` x `pixels`.
    public static func png(pixels: Int) -> Data? {
        guard let image = cgImage(pixels: pixels) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    public static func cgImage(pixels: Int) -> CGImage? {
        guard pixels > 0, pixels <= 4096,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        let scale = CGFloat(pixels) / canvas
        ctx.scaleBy(x: scale, y: scale)
        draw(in: ctx, detailed: pixels >= 64)
        return ctx.makeImage()
    }

    /// Draws in a 1024 x 1024 coordinate space (origin bottom-left). `shadowScale`: device pixels per canvas point for
    /// the keyhole's shadow (1 for the app icon, whose shadow is the same at every size).
    public static func draw(in ctx: CGContext, detailed: Bool = true, shadowScale: CGFloat = 1) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: space, components: [r, g, b, a])!
        }
        func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
            CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
        }

        let body = smoothRoundedRect(tile, radius: cornerRadius, smoothing: smoothing)

        // 1. Amber tile.
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        ctx.drawLinearGradient(gradient([(0, color(0.98, 0.47, 0.17)), (0.55, color(1.0, 0.66, 0.26)), (1, color(1.0, 0.82, 0.42))]),
                               start: CGPoint(x: 512, y: tile.minY), end: CGPoint(x: 512, y: tile.maxY), options: [])
        // Glass sheen: soft light from the top left.
        ctx.drawRadialGradient(gradient([(0, color(1, 1, 1, 0.42)), (1, color(1, 1, 1, 0))]),
                               startCenter: CGPoint(x: 330, y: 860), startRadius: 0,
                               endCenter: CGPoint(x: 330, y: 860), endRadius: 560, options: [])
        ctx.restoreGState()

        // 2. Keyhole (the dark "hole") with a soft shadow so it sits in the tile.
        let hole = keyholePath()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * shadowScale), blur: (detailed ? 28 : 8) * shadowScale, color: color(0.35, 0.12, 0.0, 0.45))
        ctx.addPath(hole)
        ctx.setFillColor(color(0.10, 0.11, 0.24))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(hole)
        ctx.clip()
        ctx.drawLinearGradient(gradient([(0, color(0.17, 0.19, 0.38)), (1, color(0.06, 0.07, 0.16))]),
                               start: CGPoint(x: 512, y: 240), end: CGPoint(x: 512, y: 770), options: [])

        // 3. The eye peeking through, clipped by the keyhole.
        let eyeCentre = CGPoint(x: 512, y: 598)
        let eye = almond(centre: eyeCentre, halfWidth: 150, lid: 128)
        ctx.addPath(eye)
        ctx.setFillColor(color(0.97, 0.97, 1.0))
        ctx.fillPath()
        ctx.saveGState()
        ctx.addPath(eye)
        ctx.clip()
        let iris = CGPoint(x: 540, y: 592)
        ctx.drawRadialGradient(gradient([(0, color(0.30, 0.90, 0.92)), (0.7, color(0.08, 0.55, 0.78)), (1, color(0.05, 0.32, 0.60))]),
                               startCenter: iris, startRadius: 0, endCenter: iris, endRadius: 66, options: [])
        ctx.setFillColor(color(0.03, 0.04, 0.10))
        ctx.fillEllipse(in: CGRect(x: iris.x - 30, y: iris.y - 30, width: 60, height: 60))
        if detailed {
            // Upper lid shade.
            ctx.drawLinearGradient(gradient([(0, color(0.10, 0.11, 0.24, 0)), (1, color(0.10, 0.11, 0.24, 0.28))]),
                                   start: CGPoint(x: 512, y: 600), end: CGPoint(x: 512, y: 662), options: [])
        }
        ctx.setFillColor(color(1, 1, 1, 0.95))
        ctx.fillEllipse(in: CGRect(x: iris.x - 34, y: iris.y + 8, width: 26, height: 26))
        if detailed { ctx.fillEllipse(in: CGRect(x: iris.x + 14, y: iris.y - 26, width: 11, height: 11)) }
        ctx.restoreGState()
        ctx.addPath(eye)
        ctx.setStrokeColor(color(0.05, 0.06, 0.14))
        ctx.setLineWidth(detailed ? 10 : 18)
        ctx.strokePath()
        ctx.restoreGState()

        // 4. Glass rim of the keyhole and the tile's top edge highlight.
        if detailed {
            ctx.saveGState()
            ctx.addPath(hole)
            ctx.setStrokeColor(color(1, 0.93, 0.80, 0.55))
            ctx.setLineWidth(6)
            ctx.strokePath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(body)
            ctx.clip()
            ctx.clip(to: CGRect(x: 0, y: 560, width: 1024, height: 464))
            ctx.addPath(body)
            ctx.setStrokeColor(color(1, 1, 1, 0.55))
            ctx.setLineWidth(8)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    /// Classic keyhole as one outline: a circle on top of a flared stem (one subpath, so the
    /// rim stroke has no seam where the two parts meet).
    static func keyholePath() -> CGPath {
        let p = CGMutablePath()
        let c = CGPoint(x: 512, y: 598)
        let r: CGFloat = 182
        let w: CGFloat = 92                       // stem half-width where it meets the circle
        let dy = (r * r - w * w).squareRoot()
        let left = atan2(-dy, -w), right = atan2(-dy, w)
        p.move(to: CGPoint(x: c.x - w, y: c.y - dy))
        p.addArc(center: c, radius: r, startAngle: left, endAngle: right, clockwise: true)
        p.addLine(to: CGPoint(x: c.x + 132, y: 236))
        p.addQuadCurve(to: CGPoint(x: c.x - 132, y: 236), control: CGPoint(x: c.x, y: 214))
        p.closeSubpath()
        return p
    }

    /// Almond-shaped eye: two quadratic lids meeting at the corners.
    static func almond(centre c: CGPoint, halfWidth w: CGFloat, lid h: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: c.x - w, y: c.y))
        p.addQuadCurve(to: CGPoint(x: c.x + w, y: c.y), control: CGPoint(x: c.x, y: c.y + h))
        p.addQuadCurve(to: CGPoint(x: c.x - w, y: c.y), control: CGPoint(x: c.x, y: c.y - h))
        p.closeSubpath()
        return p
    }

    /// Rounded rectangle with continuous-curvature corners: each corner is a cubic lead-in, a
    /// circular arc of 90°·(1−smoothing) and a cubic lead-out, spread over (1+smoothing)·radius
    /// of each edge (the corner-smoothing construction used by design tools).
    public static func smoothRoundedRect(_ rect: CGRect, radius: CGFloat, smoothing s: CGFloat) -> CGPath {
        let r = min(radius, min(rect.width, rect.height) / 2)
        let pLen = min((1 + s) * r, min(rect.width, rect.height) / 2)
        let rad = { (deg: CGFloat) in deg * .pi / 180 }
        let arcMeasure = 90 * (1 - s)
        let arcLen = sin(rad(arcMeasure / 2)) * r * sqrt(2)
        let alpha = (90 - arcMeasure) / 2
        let p3p4 = r * tan(rad(alpha / 2))
        let beta = 45 * s
        let c = p3p4 * cos(rad(beta))
        let d = c * tan(rad(beta))
        let b = (pLen - arcLen - c - d) / 3
        let a = 2 * b

        // Clockwise in y-up coordinates: top-right, bottom-right, bottom-left, top-left.
        let corners: [(k: CGPoint, e1: CGVector, e2: CGVector)] = [
            (CGPoint(x: rect.maxX, y: rect.maxY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -1)),
            (CGPoint(x: rect.maxX, y: rect.minY), CGVector(dx: 0, dy: -1), CGVector(dx: -1, dy: 0)),
            (CGPoint(x: rect.minX, y: rect.minY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: 1)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGVector(dx: 0, dy: 1), CGVector(dx: 1, dy: 0)),
        ]
        func pt(_ o: CGPoint, _ e1: CGVector, _ u: CGFloat, _ e2: CGVector, _ v: CGFloat) -> CGPoint {
            CGPoint(x: o.x + e1.dx * u + e2.dx * v, y: o.y + e1.dy * u + e2.dy * v)
        }
        let path = CGMutablePath()
        for (i, corner) in corners.enumerated() {
            let (k, e1, e2) = corner
            let start = pt(k, e1, -pLen, e2, 0)
            if i == 0 { path.move(to: start) } else { path.addLine(to: start) }
            let p1 = pt(start, e1, a + b + c, e2, d)
            path.addCurve(to: p1, control1: pt(start, e1, a, e2, 0), control2: pt(start, e1, a + b, e2, 0))
            let p2 = pt(p1, e1, arcLen, e2, arcLen)
            // Arc p1 -> p2 around the corner circle, as one cubic (k = 4/3·tan(φ/4)).
            let centre = pt(k, e1, -r, e2, r)
            let phi = rad(arcMeasure)
            let kk = 4.0 / 3.0 * tan(phi / 4) * r
            func tangent(_ q: CGPoint) -> CGVector {
                let n = CGVector(dx: q.x - centre.x, dy: q.y - centre.y)
                let len = max(hypot(n.dx, n.dy), 0.0001)
                var t = CGVector(dx: -n.dy / len, dy: n.dx / len)
                if t.dx * (p2.x - p1.x) + t.dy * (p2.y - p1.y) < 0 { t = CGVector(dx: -t.dx, dy: -t.dy) }
                return t
            }
            let t1 = tangent(p1), t2 = tangent(p2)
            path.addCurve(to: p2, control1: CGPoint(x: p1.x + t1.dx * kk, y: p1.y + t1.dy * kk),
                          control2: CGPoint(x: p2.x - t2.dx * kk, y: p2.y - t2.dy * kk))
            let end = pt(p2, e1, d, e2, a + b + c)
            path.addCurve(to: end, control1: pt(p2, e1, d, e2, c), control2: pt(p2, e1, d, e2, b + c))
        }
        path.closeSubpath()
        return path
    }
}
