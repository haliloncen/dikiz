// Draws the DMG window's background in Dikiz's look: the site's warm paper (site/src/styles/base.css, the light theme),
// the app icon's keyhole with its eye (App/Assets.xcassets/AppIcon), small and quiet at the top, and an amber arrow from
// the app to Applications. make-dmg.sh runs it: swift packaging/dmg/background.swift OUT.tiff (1x and 2x in one TIFF);
// --png OUT.png writes the 2x picture alone, to look at.
// Adapted from Zembil (preview/packaging/dmg/background.swift).
// The window is 660 x 400 pt; Finder puts Dikiz.app at (165, 190) and Applications at (495, 190), icons 128 pt
// (layout.applescript).
import AppKit

let size = CGSize(width: 660, height: 400)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha).cgColor
}

/// The icon's keyhole: a round head and a flared foot, with the eye looking out of the head.
func drawKeyhole(in ctx: CGContext, centre: CGPoint, radius r: CGFloat) {
    let head = CGPath(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r), transform: nil)
    let foot = CGMutablePath()
    foot.move(to: CGPoint(x: centre.x - r * 0.42, y: centre.y - r * 0.55))
    foot.addLine(to: CGPoint(x: centre.x + r * 0.42, y: centre.y - r * 0.55))
    foot.addLine(to: CGPoint(x: centre.x + r * 0.70, y: centre.y - r * 2.25))
    foot.addQuadCurve(to: CGPoint(x: centre.x - r * 0.70, y: centre.y - r * 2.25), control: CGPoint(x: centre.x, y: centre.y - r * 2.38))
    foot.closeSubpath()
    let keyhole = head.union(foot)

    // A soft amber halo behind it, the icon's glow.
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: r * 1.6, color: color(0xffb547, 0.55))
    ctx.addPath(keyhole)
    ctx.setFillColor(color(0x1b1838))
    ctx.fillPath()
    ctx.restoreGState()

    // The keyhole's navy, lighter towards the foot, as in the icon.
    ctx.saveGState()
    ctx.addPath(keyhole)
    ctx.clip()
    let navy = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0x141230), color(0x2c2b63)] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(navy, start: CGPoint(x: centre.x, y: centre.y + r), end: CGPoint(x: centre.x, y: centre.y - r * 2.4), options: [])
    ctx.restoreGState()

    // The eye: a white almond, a blue iris, a dark pupil and a glint.
    let w = r * 1.55, h = r * 0.62
    let eye = CGMutablePath()
    eye.move(to: CGPoint(x: centre.x - w / 2, y: centre.y))
    eye.addQuadCurve(to: CGPoint(x: centre.x + w / 2, y: centre.y), control: CGPoint(x: centre.x, y: centre.y + h * 1.25))
    eye.addQuadCurve(to: CGPoint(x: centre.x - w / 2, y: centre.y), control: CGPoint(x: centre.x, y: centre.y - h * 1.25))
    eye.closeSubpath()
    ctx.addPath(eye)
    ctx.setFillColor(color(0xf5f5fb))
    ctx.fillPath()
    ctx.saveGState()
    ctx.addPath(eye)
    ctx.clip()
    let iris = r * 0.36
    let blue = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0x39b1f0), color(0x0d5ea8)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(blue, startCenter: CGPoint(x: centre.x + iris * 0.2, y: centre.y + iris * 0.2), startRadius: 0,
                           endCenter: CGPoint(x: centre.x, y: centre.y), endRadius: iris, options: [])
    ctx.restoreGState()
    ctx.setFillColor(color(0x0a1a33))
    ctx.fillEllipse(in: CGRect(x: centre.x - iris * 0.42, y: centre.y - iris * 0.42, width: iris * 0.84, height: iris * 0.84))
    ctx.setFillColor(color(0xffffff, 0.9))
    ctx.fillEllipse(in: CGRect(x: centre.x - iris * 0.55, y: centre.y + iris * 0.18, width: iris * 0.42, height: iris * 0.42))
}

func draw(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // The site's light paper (#f7f3ea, #fffdf8): Finder writes the icon names in black on it.
    let paper = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0xfffdf8), color(0xf3ecdf)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(paper, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
    // A faint amber dawn behind the keyhole.
    let dawn = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0xffd98a, 0.45), color(0xffd98a, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(dawn, startCenter: CGPoint(x: size.width / 2, y: size.height - 46), startRadius: 0,
                           endCenter: CGPoint(x: size.width / 2, y: size.height - 46), endRadius: 150, options: [])

    drawKeyhole(in: ctx, centre: CGPoint(x: size.width / 2, y: size.height - 38), radius: 15)

    // The arrow between the icons (y 190 from the top is 210 from the bottom), the site's amber, darkened for the paper.
    let y: CGFloat = size.height - 190, from: CGFloat = 250, to: CGFloat = 410
    let amber = color(0xe8891c, 0.95)
    let shaft = CGMutablePath()
    shaft.move(to: CGPoint(x: from, y: y))
    shaft.addLine(to: CGPoint(x: to - 6, y: y))
    ctx.addPath(shaft)
    ctx.setStrokeColor(amber)
    ctx.setLineWidth(6)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [0.1, 13])
    ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])
    let head = CGMutablePath()
    head.move(to: CGPoint(x: to + 8, y: y))
    head.addLine(to: CGPoint(x: to - 12, y: y + 14))
    head.addQuadCurve(to: CGPoint(x: to - 12, y: y - 14), control: CGPoint(x: to - 6, y: y))
    head.closeSubpath()
    ctx.addPath(head)
    ctx.setFillColor(amber)
    ctx.fillPath()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

var arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--png", arguments.count == 2 {
    let out = URL(fileURLWithPath: arguments[1])
    try! draw(scale: 2).representation(using: .png, properties: [:])!.write(to: out)
    print(out.path)
} else {
    let out = URL(fileURLWithPath: arguments.first ?? "background.tiff")
    let data = NSBitmapImageRep.tiffRepresentationOfImageReps(in: [draw(scale: 1), draw(scale: 2)], using: .lzw, factor: 0)!
    try! data.write(to: out)
    print(out.path)
}
