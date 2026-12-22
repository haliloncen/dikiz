import AppKit
import SwiftHighlight
import TextCore

/// Colours and fonts for code: a light/dark pair of SwiftHighlight themes (GitHub) plus Dikiz's
/// own scopes (log levels, masked values), ANSI colours and diff line tints.
/// `.adaptive` builds dynamic NSColors that follow the view's appearance (previews);
/// `.light` is used for thumbnails, `.dark` when the user forces it.
public final class CodePalette: @unchecked Sendable {
    public enum Mode: Sendable { case adaptive, light, dark }

    public let mode: Mode
    public let font: NSFont
    let lightTheme: SwiftHighlight.Theme
    let darkTheme: SwiftHighlight.Theme
    /// CoreText attribute keys instead of AppKit ones (thumbnails drawn with CTLine).
    let coreText: Bool
    private var cache: [Scope: [NSAttributedString.Key: Any]] = [:]
    private let lock = NSLock()
    private lazy var boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
    private lazy var italicFont: NSFont = {
        let d = font.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: d, size: font.pointSize) ?? font
    }()

    static let extraLight: [(Scope, Style)] = [
        (.logError, Style("#CF222E", bold: true)), (.logWarning, Style("#9A6700", bold: true)),
        (.logInfo, Style("#1A7F37")), (.logDebug, Style("#6E7781")), (.logTime, Style("#6E7781")),
        (.masked, Style("#8C959F")), (.heading, Style("#0550AE", bold: true)), (.label, Style("#953800")),
        (.attribute, Style("#8250DF")), (.variableBuiltin, Style("#0550AE")), (.inserted, Style("#116329")),
        (.deleted, Style("#82071E")), (.diffHeader, Style("#1F2328", bold: true)), (.diffRange, Style("#8250DF")),
        (.stringSpecial, Style("#0A3069")),
    ]
    static let extraDark: [(Scope, Style)] = [
        (.logError, Style("#FF7B72", bold: true)), (.logWarning, Style("#D29922", bold: true)),
        (.logInfo, Style("#3FB950")), (.logDebug, Style("#8B949E")), (.logTime, Style("#8B949E")),
        (.masked, Style("#6E7681")), (.heading, Style("#79C0FF", bold: true)), (.label, Style("#FFA657")),
        (.attribute, Style("#D2A8FF")), (.variableBuiltin, Style("#79C0FF")), (.inserted, Style("#7EE787")),
        (.deleted, Style("#FFA198")), (.diffHeader, Style("#E6EDF3", bold: true)), (.diffRange, Style("#D2A8FF")),
        (.stringSpecial, Style("#A5D6FF")),
    ]

    public init(mode: Mode, fontSize: CGFloat = 12, coreText: Bool = false) {
        self.mode = mode
        self.coreText = coreText
        self.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        var l = SwiftHighlight.Theme.githubLight
        for (s, st) in Self.extraLight { l = l.setting(s, st) }
        var d = SwiftHighlight.Theme.githubDark
        for (s, st) in Self.extraDark { d = d.setting(s, st) }
        lightTheme = l
        darkTheme = d
    }

    // MARK: Colours

    func color(light: ThemeColor, dark: ThemeColor) -> NSColor {
        switch mode {
        case .light: return light.platformColor
        case .dark: return dark.platformColor
        case .adaptive: return ThemeColor.dynamic(light: light, dark: dark)
        }
    }

    func color(light: NSColor, dark: NSColor) -> NSColor {
        switch mode {
        case .light: return light
        case .dark: return dark
        case .adaptive:
            return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
        }
    }

    public var foreground: NSColor { color(light: lightTheme.foreground, dark: darkTheme.foreground) }
    public var background: NSColor { color(light: lightTheme.background, dark: darkTheme.background) }
    public var lineNumber: NSColor {
        color(light: lightTheme.lineNumber ?? "#8C959F", dark: darkTheme.lineNumber ?? "#6E7681")
    }
    public var gutterBackground: NSColor {
        color(light: NSColor(srgbRed: 0.965, green: 0.973, blue: 0.98, alpha: 1), dark: NSColor(srgbRed: 0.06, green: 0.075, blue: 0.1, alpha: 1))
    }
    public var secondary: NSColor { color(light: NSColor(srgbRed: 0.35, green: 0.39, blue: 0.43, alpha: 1), dark: NSColor(srgbRed: 0.55, green: 0.58, blue: 0.62, alpha: 1)) }
    var insertedLine: NSColor { color(light: NSColor(srgbRed: 0.85, green: 0.97, blue: 0.87, alpha: 1), dark: NSColor(srgbRed: 0.12, green: 0.26, blue: 0.16, alpha: 1)) }
    var deletedLine: NSColor { color(light: NSColor(srgbRed: 1.0, green: 0.92, blue: 0.91, alpha: 1), dark: NSColor(srgbRed: 0.33, green: 0.13, blue: 0.13, alpha: 1)) }
    /// Closed blocks: the line, the capsule after it and the dots in it.
    var foldedLine: NSColor { color(light: NSColor(srgbRed: 0.94, green: 0.965, blue: 1.0, alpha: 1), dark: NSColor(srgbRed: 0.085, green: 0.125, blue: 0.19, alpha: 1)) }
    var foldMark: NSColor { color(light: NSColor(srgbRed: 0.81, green: 0.86, blue: 0.93, alpha: 1), dark: NSColor(srgbRed: 0.22, green: 0.28, blue: 0.37, alpha: 1)) }
    var foldDots: NSColor { color(light: NSColor(srgbRed: 0.25, green: 0.32, blue: 0.42, alpha: 1), dark: NSColor(srgbRed: 0.76, green: 0.82, blue: 0.9, alpha: 1)) }
    var hunkLine: NSColor { color(light: NSColor(srgbRed: 0.87, green: 0.92, blue: 1.0, alpha: 1), dark: NSColor(srgbRed: 0.12, green: 0.18, blue: 0.3, alpha: 1)) }

    // MARK: Attributes

    private var fgKey: NSAttributedString.Key { coreText ? NSAttributedString.Key(kCTForegroundColorAttributeName as String) : .foregroundColor }
    private var fontKey: NSAttributedString.Key { coreText ? NSAttributedString.Key(kCTFontAttributeName as String) : .font }

    private func value(_ c: NSColor) -> Any { coreText ? c.cgColor : c }
    private func value(_ f: NSFont) -> Any { coreText ? (f as CTFont) : f }

    /// Attributes for unscoped text (whole document base).
    public lazy var baseAttributes: [NSAttributedString.Key: Any] = {
        var a: [NSAttributedString.Key: Any] = [fontKey: value(font), fgKey: value(foreground)]
        if !coreText {
            let p = NSMutableParagraphStyle()
            let w = ("0" as NSString).size(withAttributes: [.font: font]).width
            p.defaultTabInterval = w * 4
            p.tabStops = []
            a[.paragraphStyle] = p
        }
        return a
    }()

    /// Attributes for a scope (cached). Never includes the paragraph style.
    public func attributes(for scope: Scope) -> [NSAttributedString.Key: Any] {
        lock.lock(); defer { lock.unlock() }
        if let a = cache[scope] { return a }
        let l = lightTheme.style(for: scope), d = darkTheme.style(for: scope)
        let style = mode == .dark ? d : l
        var a: [NSAttributedString.Key: Any] = [fgKey: value(color(light: l.foreground, dark: d.foreground))]
        if style.bold { a[fontKey] = value(boldFont) } else if style.italic { a[fontKey] = value(italicFont) } else { a[fontKey] = value(font) }
        if !coreText {
            if l.background != nil || d.background != nil {
                let clear = ThemeColor(rgb: 0, alpha: 0)
                a[.backgroundColor] = color(light: l.background ?? clear, dark: d.background ?? clear)
            }
            if style.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if style.strikethrough { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        }
        cache[scope] = a
        return a
    }

    // MARK: ANSI

    static let ansiLight: [NSColor] = [
        "#24292F", "#CF222E", "#116329", "#4D2D00", "#0969DA", "#8250DF", "#1B7C83", "#6E7781",
        "#57606A", "#A40E26", "#1A7F37", "#633C01", "#218BFF", "#A475F9", "#3192AA", "#8C959F",
    ].map { ThemeColor(stringLiteral: $0).platformColor }
    static let ansiDark: [NSColor] = [
        "#484F58", "#FF7B72", "#3FB950", "#D29922", "#58A6FF", "#BC8CFF", "#39C5CF", "#B1BAC4",
        "#6E7681", "#FFA198", "#56D364", "#E3B341", "#79C0FF", "#D2A8FF", "#56D4DD", "#FFFFFF",
    ].map { ThemeColor(stringLiteral: $0).platformColor }

    func ansiColor(_ c: ANSI.Color) -> NSColor {
        switch c {
        case .indexed(let i) where i < 16:
            return color(light: Self.ansiLight[Int(i)], dark: Self.ansiDark[Int(i)])
        case .indexed(let i):
            let (r, g, b) = ANSI.cubeComponents(i) ?? (0.5, 0.5, 0.5)
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        case .rgb(let r, let g, let b):
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
    }

    func ansiAttributes(_ s: ANSI.Style) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [:]
        var fg = s.foreground.map(ansiColor)
        var bg = s.background.map(ansiColor)
        if s.inverse { swap(&fg, &bg); if fg == nil { fg = background }; if bg == nil { bg = foreground } }
        if var f = fg {
            if s.dim { f = f.withAlphaComponent(0.6) }
            a[fgKey] = value(f)
        } else if s.dim {
            a[fgKey] = value(foreground.withAlphaComponent(0.6))
        }
        if let b = bg, !coreText { a[.backgroundColor] = b }
        if s.bold { a[fontKey] = value(boldFont) } else if s.italic { a[fontKey] = value(italicFont) }
        if !coreText {
            if s.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if s.strike { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        }
        return a
    }
}
