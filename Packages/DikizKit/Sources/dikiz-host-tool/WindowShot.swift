// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/settings-demo/WindowDemo.swift (the picture composition). Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: only `bitmap(of:)` and the desktop composition; the plate is Dikiz's busy desktop with the part under
// the window blurred by the tool, and a caption that says it is an approximation.
import AppKit

enum WindowShot {
    /// The window's frame view (content, title bar and its buttons) drawn into a bitmap of twice the points, without the
    /// window server: the window is never ordered in.
    @MainActor
    static func bitmap(of view: NSView) -> NSBitmapImageRep? {
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// The window on a desktop, with the rounded corners and the shadow the window server would give it: `plate` is the
    /// whole desktop, `under` the part under the window as the blur would leave it. The window's wash lies over that.
    static func onDesktop(_ window: NSBitmapImageRep, plate: CGImage, under: CGImage, canvas: CGSize, frame: CGRect, dark: Bool,
                          caption: String) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * 2), pixelsHigh: Int(canvas.height * 2), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        // Points before the context is made: its scale comes from the size.
        rep.size = canvas
        guard let context = NSGraphicsContext(bitmapImageRep: rep), let windowImage = window.cgImage else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.draw(plate, in: CGRect(origin: .zero, size: canvas))
        let shape = NSBezierPath(roundedRect: frame, xRadius: 16, yRadius: 16)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(dark ? 0.55 : 0.3)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = CGSize(width: 0, height: -10)
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        cg.draw(under, in: frame)
        cg.draw(windowImage, in: frame)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(dark ? 0.16 : 0.5).setStroke()
        shape.lineWidth = 1
        shape.stroke()
        // The caption, so nobody takes the picture for a capture.
        let text = NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white])
        let box = CGRect(x: frame.minX, y: 10, width: text.size().width + 20, height: 24)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        text.draw(at: CGPoint(x: box.minX + 10, y: box.minY + 4))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
