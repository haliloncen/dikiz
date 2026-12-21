import AppKit

/// Renders a preview view offscreen (no window) for golden tests and the headless
/// preview check. Works in `swift test` and in the e2e preview runner. Chrome is drawn in its
/// `painted` mode here, because glass does not draw into a bitmap.
public enum Offscreen {
    /// The bitmap's scale, fixed rather than read from the machine: a view without a window takes the main
    /// screen's backing scale from `bitmapImageRepForCachingDisplay(in:)`, which is 2 on a Retina Mac and 1 on
    /// GitHub's hosted runner (a 1024×768 screen at 1x), so the same view gave pictures of two sizes and every golden
    /// drawn on a Mac failed on the runner with "image size differs from golden". The goldens are 2x.
    public static let defaultScale: CGFloat = 2

    @MainActor
    public static func png(of view: NSView, size: CGSize = CGSize(width: 800, height: 600),
                           appearance: NSAppearance? = NSAppearance(named: .aqua),
                           scale: CGFloat = defaultScale) -> Data? {
        let wasOffscreen = ChromeEnvironment.isOffscreen
        ChromeEnvironment.isOffscreen = true
        defer { ChromeEnvironment.isOffscreen = wasOffscreen }
        view.appearance = appearance
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        guard let rep = bitmap(for: view, scale: scale) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// An empty bitmap for `view.cacheDisplay(in: view.bounds, to:)` at `scale` pixels per point, whatever the
    /// screens of this machine are; otherwise the one `bitmapImageRepForCachingDisplay(in:)` makes (8 bits, RGBA,
    /// Generic RGB, which does not depend on the screen either), so the goldens keep their colours.
    @MainActor
    public static func bitmap(for view: NSView, scale: CGFloat = defaultScale) -> NSBitmapImageRep? {
        let bounds = view.bounds
        let wide = Int((bounds.width * scale).rounded()), high = Int((bounds.height * scale).rounded())
        guard wide > 0, high > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = bounds.size
        return rep
    }
}
