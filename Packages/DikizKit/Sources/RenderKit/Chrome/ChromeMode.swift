import AppKit
import Core

/// How custom chrome (floating clusters, header buttons) is drawn. Views never call a glass API
/// themselves: they use the types in this folder, which follow the resolved mode.
public enum ChromeMode: String, Sendable, CaseIterable {
    /// System Liquid Glass: the live look (macOS 26 is the floor). The system frosts it under Reduce
    /// Transparency by itself.
    case glass
    /// Opaque fill with a fine edge: only the debug override (`DIKIZ_CHROME=solid`, or the App Group key), to see
    /// the opaque look on screen. The settings window does not use `ChromeMode`: under Reduce Transparency it draws
    /// its own opaque look (`Look.reducedTransparency` in DikizHost/Chrome/Kit).
    case solid
    /// Drawn stand-in for offscreen rendering, where glass does not draw.
    case painted
}

/// What a piece of chrome is for.
public enum ChromeRole: String, Sendable, CaseIterable {
    /// A floating group of controls over a canvas, or the round play button.
    case cluster
    /// The one tinted action of a screen. Use it at most once.
    case prominent
    /// One small button inside a header that is not glass itself.
    case inlineControl
}

/// Decides the `ChromeMode` and tells chrome views when to re-read it.
public enum ChromeEnvironment {
    /// Posted on the main thread when the mode or the contrast may have changed: the user changed an
    /// accessibility display option, or offscreen rendering started or ended.
    public static let didChange = Notification.Name("works.halil.dikiz.chromeEnvironmentDidChange")

    /// Debug override: `DIKIZ_CHROME=glass|solid|painted`.
    public static let overrideVariable = "DIKIZ_CHROME"
    /// Debug override in the App Group defaults, e.g. `solid` to see the opaque look on screen. There is no
    /// setting for it in the app. A value that is not a mode (the retired `material`) is ignored.
    public static let overrideDefaultsKey = "debug.chromeMode"

    /// True while a view is rendered into a bitmap. `Offscreen.png(of:)` sets it for the duration of the
    /// call, `dikiz-render` for its whole life. Setting it posts `didChange`, so views that already
    /// exist switch to the painted look and back.
    @MainActor public static var isOffscreen = false {
        didSet { if isOffscreen != oldValue { NotificationCenter.default.post(name: didChange, object: nil) } }
    }

    /// The debug override: the environment variable first, then the App Group defaults (not under XCTest:
    /// a key the owner left on must not change what the tests lay out or draw).
    public static func override() -> ChromeMode? { override(variable: variable(), defaults: isTesting ? nil : groupDefaults) }

    static func override(variable: String?, defaults: UserDefaults?) -> ChromeMode? {
        variable.flatMap(ChromeMode.init(rawValue:))
            ?? defaults?.string(forKey: overrideDefaultsKey).flatMap(ChromeMode.init(rawValue:))
    }

    /// The order: override, painted when offscreen, else glass. Reduce Transparency does not count: the system
    /// frosts its glass by itself there, so the clusters stay glass (a live check that finds a frosted cluster
    /// unreadable would add the setting here and return `solid`).
    public static func resolve(offscreen: Bool, override: ChromeMode?) -> ChromeMode {
        if let override { return override }
        if offscreen { return .painted }
        return .glass
    }

    /// The mode right now. Offscreen, the override in the defaults does not count: a debug switch left on
    /// must not change goldens or site pictures (the environment variable still works there).
    @MainActor public static var current: ChromeMode {
        observeAccessibility()
        return resolve(offscreen: isOffscreen, override: override(variable: variable(), defaults: isOffscreen || isTesting ? nil : groupDefaults))
    }

    /// True in a test run (XCTest is loaded): only the environment variable overrides the mode there.
    static let isTesting = NSClassFromString("XCTestCase") != nil

    /// Increase Contrast for `appearance`. Tests set `contrastOverride`.
    public static func increasesContrast(_ appearance: NSAppearance) -> Bool {
        if let contrastOverride { return contrastOverride }
        let names: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
        let match = appearance.bestMatch(from: names)
        return match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    nonisolated(unsafe) static var contrastOverride: Bool?

    public static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// `view` gets `selector` on every `didChange`, for as long as it lives.
    @MainActor static func observe(_ view: NSView, _ selector: Selector) {
        observeAccessibility()
        NotificationCenter.default.addObserver(view, selector: selector, name: didChange, object: nil)
    }

    private static let groupDefaults = SharedSettings.defaults()

    private static func variable() -> String? { getenv(overrideVariable).map { String(cString: $0) } }

    /// Forwards the system's accessibility notification, once per process.
    @MainActor private static func observeAccessibility() { _ = accessibilityObserver }

    @MainActor private static let accessibilityObserver: NSObjectProtocol = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
            NotificationCenter.default.post(name: didChange, object: nil)
        }
}
