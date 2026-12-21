import AppKit

/// Every look value of the chrome, shared by the app and all extensions. Colours are dynamic: they follow
/// the appearance they are drawn in and have a stronger variant for Increase Contrast. The palette of
/// file content is `Theme`, not this.
public enum DikizStyle {
    // MARK: Colours

    /// Fine line around floating surfaces and stages. Draw it `edgeWidth(for:)` wide.
    public static let edge = dynamic("edge") { $0.contrast ? $0.label(0.55) : $0.dark ? white(1, 0.16) : white(0, 0.10) }
    /// Empty states and the track of a segment rail.
    public static let fillQuiet = dynamic("fillQuiet") { $0.label($0.contrast ? 0.08 : 0.04) }
    /// Borderless control under the pointer.
    public static let fillHover = dynamic("fillHover") { $0.label($0.contrast ? 0.14 : 0.08) }
    /// Borderless control while pressed, and the selected one of a group.
    public static let fillPressed = dynamic("fillPressed") { $0.label($0.contrast ? 0.22 : 0.14) }
    /// Line between two groups in a cluster (1 × 16).
    public static let groupSeparator = dynamic("groupSeparator") { $0.label($0.contrast ? 0.45 : 0.15) }
    /// Secondary text on chrome and chips. `secondaryLabelColor` reaches only 4.0:1 on white and 3.8:1 on
    /// a chip; this is the same grey, just dark enough for 4.5:1. In dark mode they are equal.
    public static let textSecondary = dynamic("textSecondary") {
        $0.contrast ? $0.resolve(.labelColor) : $0.dark ? $0.resolve(.secondaryLabelColor) : white(0, 0.56)
    }
    /// Ground of the Dikiz bar under a preview (`PreviewFooter`): the window's own ground with a quiet grey over it, opaque,
    /// so the bar stands apart from a white or black page and reads the same over the Quick Look panel, under a pinned
    /// theme and in a rendered picture (the design's #ECECEE / #232327, near enough). Increase Contrast darkens the grey;
    /// the bar's `edge` and text (`textSecondary`) get stronger there too.
    public static let footerFill = dynamic("footerFill") { composite($0.label($0.contrast ? 0.10 : 0.06), over: $0.resolve(.windowBackgroundColor)) }
    /// Controls and selection use the user's own accent colour, never a brand colour.
    public static var accent: NSColor { .controlAccentColor }

    /// `contrast` nil: Increase Contrast as the appearance and the system say. SwiftUI passes its own
    /// `colorSchemeContrast`, so a view redraws when the setting changes (here and in the functions below).
    public static func edgeWidth(for appearance: NSAppearance, contrast: Bool? = nil) -> CGFloat { Context(appearance, contrast: contrast).contrast ? 1 : 0.5 }

    /// Meaning of a chip or a banner.
    public enum Tone: String, Sendable, CaseIterable { case neutral, accent, info, warning, danger }

    /// Colours of a chip (capsule, height 18) or a banner (radius 8).
    public struct Tint {
        public let fill: NSColor
        public let text: NSColor
        /// nil: no edge.
        public let edge: NSColor?
        public let edgeWidth: CGFloat
    }

    public static func chip(_ tone: Tone, for appearance: NSAppearance, contrast: Bool? = nil) -> Tint {
        let c = Context(appearance, contrast: contrast)
        switch tone {
        case .neutral:
            return Tint(fill: c.label(c.contrast ? 0.12 : 0.07), text: c.resolve(c.contrast ? .labelColor : textSecondary), edge: nil, edgeWidth: 0)
        case .accent:
            let accent = c.resolve(.controlAccentColor), alpha = c.contrast ? 0.22 : 0.14
            return Tint(fill: accent.withAlphaComponent(alpha), text: accentText(accent, fillAlpha: alpha, dark: c.dark), edge: nil, edgeWidth: 0)
        case .info, .warning, .danger:
            let (hue, alpha) = hue(of: tone)
            let h = c.resolve(hue)
            return Tint(fill: h.withAlphaComponent(alpha + (c.contrast ? 0.08 : 0)), text: c.resolve(.labelColor),
                        edge: c.contrast ? h : nil, edgeWidth: c.contrast ? 1 : 0)
        }
    }

    /// Same hues as the chips, always with an edge.
    public static func banner(_ tone: Tone, for appearance: NSAppearance, contrast: Bool? = nil) -> Tint {
        let c = Context(appearance, contrast: contrast), chip = chip(tone, for: appearance, contrast: contrast)
        let h = tone == .neutral ? c.resolve(.labelColor) : c.resolve(hue(of: tone).0)
        return Tint(fill: chip.fill, text: c.resolve(.labelColor), edge: c.contrast ? h : h.withAlphaComponent(0.30), edgeWidth: c.contrast ? 1 : 0.5)
    }

    private static func hue(of tone: Tone) -> (NSColor, CGFloat) {
        switch tone {
        case .neutral: return (.labelColor, 0.07)
        case .accent: return (.controlAccentColor, 0.14)
        case .info: return (.systemBlue, 0.12)
        case .warning: return (.systemOrange, 0.16)
        case .danger: return (.systemRed, 0.14)
        }
    }

    /// Accent-coloured text on an accent-tinted fill. Light mode starts 25% toward black; a pale accent
    /// (yellow, green, orange) goes on until the text reaches 4.5:1. Dark mode goes toward white likewise.
    static func accentText(_ accent: NSColor, fillAlpha: CGFloat, dark: Bool) -> NSColor {
        let page = white(dark ? 0.16 : 1, 1), toward = white(dark ? 1 : 0, 1)
        let background = composite(accent.withAlphaComponent(fillAlpha), over: page)
        var part: CGFloat = dark ? 0 : 0.25
        while part < 1 {
            let text = mix(accent, toward, part)
            if contrastRatio(text, background) >= 4.6 { return text }
            part += 0.05
        }
        return toward
    }

    /// `top` painted over an opaque `bottom`, in sRGB.
    static func composite(_ top: NSColor, over bottom: NSColor) -> NSColor {
        let t = top.usingColorSpace(.sRGB) ?? top, b = bottom.usingColorSpace(.sRGB) ?? bottom, a = t.alphaComponent
        return NSColor(srgbRed: b.redComponent + (t.redComponent - b.redComponent) * a, green: b.greenComponent + (t.greenComponent - b.greenComponent) * a,
                       blue: b.blueComponent + (t.blueComponent - b.blueComponent) * a, alpha: 1)
    }

    /// `part` of the way from `a` to `b`, in sRGB (`NSColor.blended` works in another colour space).
    static func mix(_ a: NSColor, _ b: NSColor, _ part: CGFloat) -> NSColor {
        composite(b.withAlphaComponent(part), over: a.withAlphaComponent(1))
    }

    /// WCAG contrast of two opaque colours.
    static func contrastRatio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func luminance(_ c: NSColor) -> CGFloat {
            guard let s = c.usingColorSpace(.sRGB) else { return 0 }
            func linear(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(s.redComponent) + 0.7152 * linear(s.greenComponent) + 0.0722 * linear(s.blueComponent)
        }
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    // MARK: Window backdrop (settings window)

    /// Tint over the blurred desktop behind the settings window, and the sheen at its top.
    public struct Wash {
        public let fill: NSColor
        /// White at the top edge, fading to nothing at `sheenExtent` of the height. 0: no sheen.
        public let sheenAlpha: CGFloat
        public static let sheenExtent: CGFloat = 0.35
        /// Where pane content starts (the toolbar's bottom edge) and the shortest window (its minimum height):
        /// of everything text sits on, the sheen is strongest there. Above it only the system's bold title sits.
        public static let contentTop: CGFloat = 52
        public static let shortestWindow: CGFloat = 560
        /// The sheen's alpha where content starts in the shortest window.
        public var sheenAtContent: CGFloat { sheenAlpha * max(0, 1 - Self.contentTop / (Self.sheenExtent * Self.shortestWindow)) }
    }

    /// Wash opacity. Design spec §4.1: body text keeps at least 7:1 over a pure white and a pure black desktop.
    /// Counted at the worst: the blur no help (it only averages the desktop), the system material's own tint
    /// left out, the sheen where content starts (`ChromeTests.testWashKeepsBodyTextAtSevenToOne`).
    /// - Light: the spec's 0.82 (7:1 holds from 0.70 up).
    /// - Dark: the spec's 0.80 leaves body text at 6.9:1 over a white desktop (6.3:1 under the sheen), so the
    ///   least opacity on a 0.01 grid that reaches 7:1 there: 0.84 (build 6 had lowered both to 0.72 / 0.68).
    public static let washAlphaDark: CGFloat = 0.84
    public static let washAlphaLight: CGFloat = 0.82
    /// Increase Contrast: nearly opaque, no sheen.
    public static let washAlphaContrast: CGFloat = 0.95

    public static func wash(for appearance: NSAppearance, reduceTransparency: Bool, contrast: Bool? = nil) -> Wash {
        let c = Context(appearance, contrast: contrast)
        if reduceTransparency { return Wash(fill: c.resolve(.windowBackgroundColor), sheenAlpha: 0) }
        let level: CGFloat = c.dark ? 0.115 : 0.975
        if c.contrast { return Wash(fill: white(level, washAlphaContrast), sheenAlpha: 0) }
        return Wash(fill: white(level, c.dark ? washAlphaDark : washAlphaLight), sheenAlpha: c.dark ? 0.05 : 0.28)
    }

    // MARK: Settings panes (on the wash)

    /// Text and surfaces of the settings panes, which sit straight on the wash.
    ///
    /// The text colours are derived, not chosen: secondary text is the label colour at the least alpha (0.05
    /// steps) and warning text the system orange taken toward black (light) or white (dark) by the least share
    /// (0.05 steps) that keeps the floor on every ground a pane has (`paneGrounds`): 4.5:1, and 7:1 for
    /// warnings under Increase Contrast, where secondary text is the label colour itself (spec §3.5).
    /// The surfaces are the spec's own tokens (`edge`, `fillQuiet`) plus one recess:
    /// - divider: the line between rows, `edge`;
    /// - slot: a recess for an empty stage, thumbnail tiles and tables, darker than the wash, with a shade
    ///   cast inward by its top edge and a lit line inside its bottom edge (two inset shadows), and under
    ///   Increase Contrast the `edge` around it;
    /// - box: a block of text (licences), `fillQuiet` in light mode, a darker fill in dark mode (a lighter
    ///   one would take white text under 7:1 over a white desktop), and `edge`.
    public struct PaneTokens {
        public let secondaryText: NSColor
        public let warningText: NSColor
        public let divider: NSColor
        /// Width of `divider`, of the box's edge and of the slot's edge.
        public let lineWidth: CGFloat
        public let slotFill: NSColor
        public let slotShade: NSColor
        public let slotLight: NSColor
        /// nil: no edge (the inset shadows draw the slot).
        public let slotEdge: NSColor?
        public let boxFill: NSColor
        public let boxEdge: NSColor
    }

    public static func pane(for appearance: NSAppearance, contrast: Bool? = nil) -> PaneTokens {
        let c = Context(appearance, contrast: contrast)
        let derived = paneText(dark: c.dark, contrast: c.contrast)
        let edge = c.contrast ? c.label(0.55) : c.dark ? white(1, 0.16) : white(0, 0.10)
        let surfaces = paneSurfaces(dark: c.dark)
        return PaneTokens(
            secondaryText: derived.secondary, warningText: derived.warning,
            divider: edge, lineWidth: c.contrast ? 1 : 0.5,
            slotFill: surfaces.slot, slotShade: white(0, c.dark ? 0.55 : 0.22), slotLight: white(1, c.dark ? 0.10 : 0.75),
            slotEdge: c.contrast ? edge : nil,
            boxFill: surfaces.box, boxEdge: edge)
    }

    /// Fills of the slot and the box: darker than the wash (black 0.20 / 0.12 in dark mode), and in light mode
    /// black 0.06 and `fillQuiet` (the label colour at 0.04).
    static func paneSurfaces(dark: Bool) -> (slot: NSColor, box: NSColor) {
        dark ? (white(0, 0.20), white(0, 0.12)) : (white(0, 0.06), white(0, 0.04))
    }

    /// Every ground text sits on in a pane: the wash over a pure white and a pure black desktop, with no sheen
    /// and with the sheen where content starts, bare and under a slot and a box (opaque colours).
    public static func paneGrounds(for appearance: NSAppearance, contrast: Bool? = nil) -> [NSColor] {
        let c = Context(appearance, contrast: contrast)
        let wash = wash(for: appearance, reduceTransparency: false, contrast: c.contrast)
        let surfaces = paneSurfaces(dark: c.dark)
        var out: [NSColor] = []
        for desktop in [white(1, 1), white(0, 1)] {
            for sheen in [0, wash.sheenAtContent] {
                let ground = composite(white(1, sheen), over: composite(wash.fill, over: desktop))
                for fill in [NSColor.clear, surfaces.slot, surfaces.box] { out.append(composite(fill, over: ground)) }
            }
        }
        return out
    }

    /// The worst contrast of `text` (may be translucent) over `grounds`.
    public static func worstContrast(_ text: NSColor, over grounds: [NSColor]) -> CGFloat {
        grounds.map { contrastRatio(composite(text, over: $0), $0) }.min() ?? 0
    }

    /// Derived once per mode (`PaneTokens`).
    private static let paneTextCache: [String: (secondary: NSColor, warning: NSColor)] = {
        var out: [String: (secondary: NSColor, warning: NSColor)] = [:]
        for dark in [false, true] {
            for contrast in [false, true] {
                let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
                let c = Context(appearance, contrast: contrast), grounds = paneGrounds(for: appearance, contrast: contrast)
                let label = c.resolve(.labelColor)
                var secondary = label
                if !contrast {
                    var alpha: CGFloat = 0.40
                    while alpha < label.alphaComponent, worstContrast(label.withAlphaComponent(alpha), over: grounds) < 4.5 { alpha += 0.05 }
                    secondary = label.withAlphaComponent(min(alpha, label.alphaComponent))
                }
                let orange = c.resolve(.systemOrange), toward = white(dark ? 1 : 0, 1)
                let floor: CGFloat = contrast ? 7 : 4.5
                var part: CGFloat = 0
                while part < 1, worstContrast(mix(orange, toward, part), over: grounds) < floor + 0.1 { part += 0.05 }
                out["\(dark)\(contrast)"] = (secondary, mix(orange, toward, min(part, 1)))
            }
        }
        return out
    }()

    static func paneText(dark: Bool, contrast: Bool) -> (secondary: NSColor, warning: NSColor) {
        paneTextCache["\(dark)\(contrast)"]!
    }

    // MARK: Painted cluster

    /// Values of the drawn stand-in (`Painted`).
    public struct PaintedLook {
        public let fill: NSColor
        /// White at the top edge, fading to nothing at half height.
        public let highlightAlpha: CGFloat
        public let edge: NSColor
        public let edgeWidth: CGFloat
        public let shadow: NSColor
        public static let shadowOffset: CGFloat = 2
        public static let shadowBlur: CGFloat = 10
    }

    public static func painted(for appearance: NSAppearance, contrast: Bool? = nil) -> PaintedLook {
        let c = Context(appearance, contrast: contrast)
        return PaintedLook(fill: white(c.dark ? 0.20 : 0.96, 0.92), highlightAlpha: c.dark ? 0.16 : 0.70,
                           edge: c.contrast ? c.label(0.55) : c.dark ? white(1, 0.22) : white(0, 0.12), edgeWidth: c.contrast ? 1 : 0.5,
                           shadow: white(0, c.dark ? 0.30 : 0.14))
    }

    // MARK: Shapes and spacing

    /// Corner radii; corners are continuous (`cornerCurve = .continuous`). A nested shape has the outer
    /// radius minus the padding. Clusters, chips and the rail are capsules.
    public enum Radius {
        public static let stage: CGFloat = 14
        /// Least radius of a stage that follows the window's own corners.
        public static let stageMinimum: CGFloat = 12
        public static let thumbnailTile: CGFloat = 10
        public static let box: CGFloat = 10
        public static let banner: CGFloat = 8
    }

    /// 4 pt grid.
    public enum Spacing {
        public static let pane: CGFloat = 20
        public static let block: CGFloat = 12
        public static let clusterInset: CGFloat = 12
        public static let clusterPaddingX: CGFloat = 6
        public static let clusterPaddingY: CGFloat = 4
        public static let clusterItem: CGFloat = 4
        public static let headerPaddingX: CGFloat = 10
        public static let headerPaddingY: CGFloat = 6
        public static let headerItem: CGFloat = 8
        /// Between the icon and the app's name in the Dikiz bar.
        public static let footerIconGap: CGFloat = 5
        public static let chip: CGFloat = 6
        public static let card: CGFloat = 24
    }

    /// Fixed sizes. Heights of system controls are never fixed: they are taller on macOS 26.
    public enum Size {
        public static let clusterHeight: CGFloat = 36
        public static let clusterMaxWidth: CGFloat = 560
        public static let sliderMinWidth: CGFloat = 160
        public static let chipHeight: CGFloat = 18
        public static let chipPaddingX: CGFloat = 7
        public static let headerHeight: CGFloat = 30
        public static let compactHeaderHeight: CGFloat = 24
        /// The Dikiz bar under a preview and the app icon in it.
        public static let footerHeight: CGFloat = 22
        public static let footerIcon: CGFloat = 14
        public static let cardMaxWidth: CGFloat = 420
        /// Stage placement limit for window-concentric corners.
        public static let concentricLimit: CGFloat = 16
    }

    // MARK: Type

    public enum Font {
        public static let body = NSFont.systemFont(ofSize: 13)
        public static let secondary = NSFont.systemFont(ofSize: 11)
        public static let headerTitle = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        /// The app's name in the Dikiz bar; its facts are `secondary`.
        public static let footerBrand = NSFont.systemFont(ofSize: 11, weight: .medium)
        public static let chip = NSFont.systemFont(ofSize: 11, weight: .medium)
        public static let banner = NSFont.systemFont(ofSize: 11.5)
        /// Text on a cluster. Digits have one width, so counters do not jump.
        public static let control = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        /// The reading of a control on a cluster ("+1.5 EV").
        public static let controlValue = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        /// Counters and timings ("Layer 42 / 180", "+1.5 EV").
        public static let counter = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        public static let monospacedData = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        public static let cardTitle = NSFont.systemFont(ofSize: 17, weight: .semibold)
        public static let cardKey = NSFont.systemFont(ofSize: 11)
        public static let cardValue = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        public static let emptyTitle = NSFont.systemFont(ofSize: 15, weight: .semibold)
        /// SF Symbol sizes.
        public static let controlSymbol = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        public static let cardSymbol = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
    }

    // MARK: Motion

    /// Seconds. Nothing animates while a preview opens, and nothing at all under Reduce Motion.
    public enum Motion {
        public static let clusterFade: TimeInterval = 0.18
        public static let hover: TimeInterval = 0.12
    }

    // MARK: - Building blocks

    struct Context {
        let appearance: NSAppearance
        let dark: Bool
        let contrast: Bool

        init(_ appearance: NSAppearance, contrast: Bool? = nil) {
            self.appearance = appearance
            dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            self.contrast = contrast ?? ChromeEnvironment.increasesContrast(appearance)
        }

        /// A system colour as plain sRGB in this appearance.
        func resolve(_ colour: NSColor) -> NSColor {
            var out = colour
            appearance.performAsCurrentDrawingAppearance { out = colour.usingColorSpace(.sRGB) ?? colour }
            return out
        }

        func label(_ alpha: CGFloat) -> NSColor { resolve(.labelColor).withAlphaComponent(alpha) }
    }

    static func white(_ level: CGFloat, _ alpha: CGFloat) -> NSColor { NSColor(srgbRed: level, green: level, blue: level, alpha: alpha) }

    private static func dynamic(_ name: String, _ make: @escaping (Context) -> NSColor) -> NSColor {
        NSColor(name: "works.halil.dikiz.\(name)") { make(Context($0)) }
    }
}
