import AppKit

/// Opens System Settings > General > Login Items & Extensions at the Quick Look extensions.
/// `NSWorkspace.open` only reports that System Settings took the URL, not which page it shows, so
/// a list of fallbacks would never get past its first entry.
public enum SystemSettingsLink {
    public static let quickLookExtensions =
        URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.quicklook.preview")!

    @MainActor
    public static func openQuickLookExtensions() { NSWorkspace.shared.open(quickLookExtensions) }
}
