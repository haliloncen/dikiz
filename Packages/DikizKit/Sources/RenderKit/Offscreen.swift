import AppKit

/// Renders a preview view offscreen (no window) for golden tests and the headless
/// preview check. Works in `swift test` and in the e2e preview runner. Chrome is drawn in its
/// `painted` mode here, because glass does not draw into a bitmap.
public enum Offscreen {
    @MainActor
    public static func png(of view: NSView, size: CGSize = CGSize(width: 800, height: 600),
                           appearance: NSAppearance? = NSAppearance(named: .aqua)) -> Data? {
        let wasOffscreen = ChromeEnvironment.isOffscreen
        ChromeEnvironment.isOffscreen = true
        defer { ChromeEnvironment.isOffscreen = wasOffscreen }
        view.appearance = appearance
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
