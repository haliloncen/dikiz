import AppKit

/// Shared look. Previews follow the system appearance; thumbnails always use `Theme.thumbnail`
/// (light, neutral: the thumbnail request carries no appearance and the result is cached).
public struct Theme: Sendable {
    public let background: NSColor
    public let foreground: NSColor
    public let secondary: NSColor
    public let accent: NSColor
    public let border: NSColor

    public static let light = Theme(
        background: NSColor(calibratedWhite: 1.0, alpha: 1), foreground: NSColor(calibratedWhite: 0.12, alpha: 1),
        secondary: NSColor(calibratedWhite: 0.45, alpha: 1), accent: NSColor(calibratedRed: 0.18, green: 0.42, blue: 0.85, alpha: 1),
        border: NSColor(calibratedWhite: 0.82, alpha: 1))
    public static let dark = Theme(
        background: NSColor(calibratedWhite: 0.12, alpha: 1), foreground: NSColor(calibratedWhite: 0.92, alpha: 1),
        secondary: NSColor(calibratedWhite: 0.62, alpha: 1), accent: NSColor(calibratedRed: 0.40, green: 0.62, blue: 1.0, alpha: 1),
        border: NSColor(calibratedWhite: 0.30, alpha: 1))
    /// Thumbnails: always light, like Apple's own text thumbnails.
    public static let thumbnail = light

    /// Theme for the current appearance of a view (previews).
    public static func current(for appearance: NSAppearance?) -> Theme {
        let match = (appearance ?? NSApp?.effectiveAppearance)?.bestMatch(from: [.aqua, .darkAqua])
        return match == .darkAqua ? .dark : .light
    }

    public static func monospacedFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
