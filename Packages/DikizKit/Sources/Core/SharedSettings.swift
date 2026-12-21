import Foundation

/// Settings shared by the host app and every extension through the App Group.
/// Extensions must call `SharedSettings.load()` on EVERY request: their processes live for days.
public struct SharedSettings: Equatable, Sendable {
    public enum Theme: String, Sendable, CaseIterable { case system, light, dark }

    /// Families switched off in the app (values are `Appex.family`). Off = decline the request.
    public var disabledFamilies: Set<String> = []
    /// PlainThumb starts enabled.
    public var plainThumbnailsEnabled = true
    /// `.env` values masked by default.
    public var maskEnvValues = true
    public var theme: Theme = .system
    public var codeFontSize: Double = 12
    public var showLineNumbers = true
    /// The Dikiz bar under every preview (RenderKit `PreviewFooter`). On by default; a settings dictionary written before the
    /// switch existed has no key for it and reads as on.
    public var showPreviewFooter = true

    public init() {}

    public enum Key {
        public static let disabledFamilies = "disabledFamilies"
        public static let plainThumbnailsEnabled = "plainThumbnailsEnabled"
        public static let maskEnvValues = "maskEnvValues"
        public static let theme = "theme"
        public static let codeFontSize = "codeFontSize"
        public static let showLineNumbers = "showLineNumbers"
        public static let showPreviewFooter = "showPreviewFooter"
    }

    /// The App Group defaults. Non-nil for any process, entitled or not: it does not prove that the
    /// App Group is available (`DikizHost.AppGroupAccess` checks that).
    public static func defaults() -> UserDefaults? {
        UserDefaults(suiteName: Brand.appGroup)
    }

    public static func load(from defaults: UserDefaults? = SharedSettings.defaults()) -> SharedSettings {
        var s = SharedSettings()
        guard let d = defaults else { return s }
        if let list = d.array(forKey: Key.disabledFamilies) as? [String] { s.disabledFamilies = Set(list) }
        if d.object(forKey: Key.plainThumbnailsEnabled) != nil { s.plainThumbnailsEnabled = d.bool(forKey: Key.plainThumbnailsEnabled) }
        if d.object(forKey: Key.maskEnvValues) != nil { s.maskEnvValues = d.bool(forKey: Key.maskEnvValues) }
        if let t = d.string(forKey: Key.theme), let theme = Theme(rawValue: t) { s.theme = theme }
        if d.object(forKey: Key.codeFontSize) != nil { s.codeFontSize = d.double(forKey: Key.codeFontSize) }
        if d.object(forKey: Key.showLineNumbers) != nil { s.showLineNumbers = d.bool(forKey: Key.showLineNumbers) }
        if d.object(forKey: Key.showPreviewFooter) != nil { s.showPreviewFooter = d.bool(forKey: Key.showPreviewFooter) }
        return s
    }

    public func save(to defaults: UserDefaults? = SharedSettings.defaults()) {
        guard let d = defaults else { return }
        d.set(Array(disabledFamilies).sorted(), forKey: Key.disabledFamilies)
        d.set(plainThumbnailsEnabled, forKey: Key.plainThumbnailsEnabled)
        d.set(maskEnvValues, forKey: Key.maskEnvValues)
        d.set(theme.rawValue, forKey: Key.theme)
        d.set(codeFontSize, forKey: Key.codeFontSize)
        d.set(showLineNumbers, forKey: Key.showLineNumbers)
        d.set(showPreviewFooter, forKey: Key.showPreviewFooter)
    }

    public func isEnabled(_ appex: Appex) -> Bool {
        if appex == .plainThumbnail && !plainThumbnailsEnabled { return false }
        return !disabledFamilies.contains(appex.family)
    }

    /// For thumbnails: one appex draws several families (MediaThumbnail also design, ebook, package,
    /// archive, data and diagram files), so the switch of the file's own catalog family counts too.
    public func isEnabled(_ appex: Appex, catalogFamily: String?) -> Bool {
        isEnabled(appex) && !(catalogFamily.map(disabledFamilies.contains) ?? false)
    }
}
