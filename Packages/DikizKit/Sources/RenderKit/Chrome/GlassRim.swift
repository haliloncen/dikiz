// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Look.swift (Rim) and preview/Sources/SettingsKit/Controls/Animated.swift (GlassDrop).
// Copyright 2026 Halil Öncen. Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: AppKit drawing for the preview clusters' glass and SegmentRail's lens; light and Increase
// Contrast from the view's appearance; `FloatingChrome.Shape` paths.
import AppKit

/// The settings window's glass language for AppKit chrome: Zembil's rim (light from the top left, a bright
/// stroke that fades along the edge and comes back at the bottom right, and in light a faint dark band where
/// the light leaves) and its lens (a white glaze capsule with that rim and a soft shadow). Only the live glass
/// mode uses them; the painted stand-in (every golden) does not change.
enum GlassRim {
    /// One light along the edge: where (0 top left … 1 bottom right) and how bright.
    typealias Light = [(at: CGFloat, alpha: CGFloat)]

    /// Zembil's `Rim` stops: white light from the top left; in light a faint dark band after it.
    static func stops(dark: Bool) -> (white: Light, black: Light) {
        if dark { return (darkWhite, []) }
        return (lightWhite, lightBlack)
    }

    private static let darkWhite: Light = [(0, 0.62), (0.32, 0.18), (0.62, 0.06), (1, 0.34)]
    private static let lightWhite: Light = [(0, 0.95), (0.4, 0.5), (0.55, 0.2), (0.7, 0), (0.85, 0.4), (1, 0.8)]
    private static let lightBlack: Light = [(0.45, 0), (0.7, 0.10), (0.95, 0)]

    /// 1 pt, 1.5 pt under Increase Contrast.
    static func lineWidth(contrast: Bool) -> CGFloat { contrast ? 1.5 : 1 }

    /// A floating cluster's rim strength: the floating sidebar card's (Zembil: 0.7 over its glass).
    static let clusterStrength: CGFloat = 0.7

    /// Strokes the rim inside `shape` in `rect` into the current graphics context.
    static func stroke(_ shape: FloatingChrome.Shape, in rect: NSRect, dark: Bool, contrast: Bool, strength: CGFloat, flipped: Bool) {
        guard let context = NSGraphicsContext.current, rect.width > 1, rect.height > 1 else { return }
        let width = lineWidth(contrast: contrast)
        // Inside the shape, as SwiftUI's strokeBorder: the line's centre half a line in.
        let line = shape.path(in: rect.insetBy(dx: width / 2, dy: width / 2))
        let outline = NSBezierPath(cgPath: line.cgPath.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .round, miterLimit: 10))
        let stops = stops(dark: dark)
        for (light, white) in [(stops.white, CGFloat(1)), (stops.black, 0)] where !light.isEmpty {
            guard let gradient = NSGradient(colors: light.map { NSColor(white: white, alpha: min(1, $0.alpha * strength)) },
                                            atLocations: light.map(\.at), colorSpace: .sRGB) else { continue }
            context.saveGraphicsState()
            outline.addClip()
            let top = flipped ? rect.minY : rect.maxY, bottom = flipped ? rect.maxY : rect.minY
            gradient.draw(from: NSPoint(x: rect.minX, y: top), to: NSPoint(x: rect.maxX, y: bottom),
                          options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
            context.restoreGraphicsState()
        }
    }

    // MARK: Lens

    /// Zembil's lens at rest (`LensSegments`): white glaze 0.17 in dark, 0.85 in light.
    static func lensGlaze(dark: Bool) -> CGFloat { dark ? 0.17 : 0.85 }

    /// Zembil's `GlassDrop` edge on a light look (a white lens over a pale track has nothing else to tell it apart):
    /// black at this alpha times the glaze; more with Increase Contrast. Dark: none.
    static func lensEdge(contrast: Bool) -> CGFloat { contrast ? 0.7 : 0.53 }

    /// The chosen segment of a `SegmentRail` in the glass mode: a white glaze capsule (lighter at the top), its
    /// rim, a grey edge in light and a soft shadow under it. `rect` is the capsule itself; the shadow falls up to
    /// 3.5 pt outside it, so the caller leaves room or accepts the cut.
    static func drawLens(in rect: NSRect, dark: Bool, contrast: Bool, flipped: Bool) {
        guard let context = NSGraphicsContext.current, rect.width > 1, rect.height > 1 else { return }
        let glaze = lensGlaze(dark: dark)
        let capsule = FloatingChrome.Shape.capsule.path(in: rect)
        // Soft shadow, outside the capsule only (the glaze is translucent): GlassDrop's 0.34 / 3.5 / 1.5 in dark,
        // its outlined 0.2 + 0.14 × glaze / 2 / 1 in light.
        context.saveGraphicsState()
        let outside = NSBezierPath(rect: rect.insetBy(dx: -12, dy: -12))
        outside.append(capsule)
        outside.windingRule = .evenOdd
        outside.addClip()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: dark ? 0.34 : 0.2 + 0.14 * glaze)
        shadow.shadowBlurRadius = dark ? 3.5 : 2
        shadow.shadowOffset = NSSize(width: 0, height: (dark ? -1.5 : -1) * (flipped ? -1 : 1))
        shadow.set()
        NSColor.black.setFill()
        capsule.fill()
        context.restoreGraphicsState()

        if let body = NSGradient(starting: NSColor(white: 1, alpha: glaze), ending: NSColor(white: 1, alpha: glaze * 0.82)) {
            body.draw(in: capsule, angle: flipped ? 90 : -90)
        }
        stroke(.capsule, in: rect, dark: dark, contrast: contrast, strength: 1 - glaze * 0.55, flipped: flipped)
        if !dark {
            let edge = FloatingChrome.Shape.capsule.path(in: rect.insetBy(dx: 0.5, dy: 0.5))
            edge.lineWidth = 1
            NSColor(white: 0, alpha: lensEdge(contrast: contrast) * glaze).setStroke()
            edge.stroke()
        }
    }
}

/// `GlassRim` as a view over a floating cluster's glass. It draws only when its size, appearance or the
/// contrast changes; moving it redraws nothing.
final class GlassRimView: NSView {
    var shape: FloatingChrome.Shape = .capsule { didSet { if shape != oldValue { needsDisplay = true } } }
    var strength: CGFloat = GlassRim.clusterStrength { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        ChromeEnvironment.observe(self, #selector(contrastMayHaveChanged))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func contrastMayHaveChanged() { needsDisplay = true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsDisplay = true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let context = DikizStyle.Context(effectiveAppearance)
        GlassRim.stroke(shape, in: bounds, dark: context.dark, contrast: context.contrast, strength: strength, flipped: isFlipped)
    }
}
