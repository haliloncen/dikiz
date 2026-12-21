// The `live` command: the real settings window on screen for a short, bounded time, for a check by eye.
// Never run by a test.
import AppKit
import DikizHost
import Foundation

enum Live {
    /// The longest the window stays on screen.
    static let longest: TimeInterval = 60

    /// Shows the window with an accessory policy (no Dock icon, no menu bar), in-memory settings and window memory,
    /// `.inert()` maintenance and no App Group writes, at `topLeft` (screen points from the top left of the main display)
    /// for `seconds` (at most 60). `key`: the window takes the keyboard for the run (glass in a window that is not key is
    /// dull by design). `options.system`: nothing is forced, the window follows macOS's appearance, Increase Contrast,
    /// Reduce Transparency and accent live, as the app's does (to watch a change made in System Settings while it is
    /// open); otherwise the look is forced as in `shot`. Prints `rect X Y W H` in `screencapture` coordinates, then quits by
    /// itself.
    @MainActor
    static func run(_ options: ShotOptions, topLeft: CGPoint, seconds: TimeInterval, key: Bool) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        let models = SettingsWindowModels.inMemory(diagnostics: Shot.systemExtensionsOnly, notices: options.notices)
        let link = SettingsWindowLink(models: models)
        let controller = link.window()
        let view = controller.view
        if options.system {
            // The app's own window: no appearance set, no overrides (`effectiveAppearance` and the accessibility
            // notifications drive the look).
            controller.window.appearance = nil
        } else {
            if options.contrast { view.increaseContrastOverride = true }
            if options.solid { view.reduceTransparencyOverride = true }
            controller.window.appearance = NSAppearance(named: options.dark ? .darkAqua : .aqua)
        }
        if let file = options.file { link.open(.files([file])) }
        view.section = options.section
        controller.window.setContentSize(options.size)
        let screen = NSScreen.screens.first?.frame ?? .zero
        controller.window.setFrameTopLeftPoint(CGPoint(x: screen.minX + topLeft.x, y: screen.maxY - topLeft.y))
        if key {
            NSApp.activate()
            controller.window.makeKeyAndOrderFront(nil)
        } else {
            controller.window.orderFrontRegardless()
        }
        let frame = controller.window.frame
        print("rect \(Int(frame.minX - screen.minX)) \(Int(screen.maxY - frame.maxY)) \(Int(frame.width)) \(Int(frame.height))")
        fflush(stdout)
        let end = Date().addingTimeInterval(min(longest, max(1, seconds)))
        while Date() < end {
            RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.1)))
        }
        controller.window.orderOut(nil)
        exit(0)
    }
}
