// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Look.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: the house palette instead of terminal themes; the system accent; text tiers raised; wash and sheen;
// words in a colour (`accentText`, `goodText`, `badText`) and the prominent button's fill; the off switch's edge.
import AppKit
import RenderKit
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// The settings window's own greys, one pair for each appearance: Dikiz's wash levels (`DikizStyle.wash`). Never a
/// content theme: the window follows macOS light or dark, and the preview theme is only the hosted preview's.
struct HousePalette: Equatable, Sendable {
    var background: UInt32
    var foreground: UInt32
    var isDark: Bool

    static let dark = HousePalette(background: 0x1D1D1D, foreground: 0xFFFFFF, isDark: true)
    static let light = HousePalette(background: 0xF9F9F9, foreground: 0x1D1D1F, isDark: false)

    static func house(dark: Bool) -> HousePalette { dark ? .dark : .light }
}

/// Colours and motion of the window and its controls. The window is light or dark by the
/// system's appearance; the accent is the user's system accent, lifted to read on the house background.
struct Look: Equatable {
    var base = HousePalette.dark
    var increasedContrast = false
    var reduceMotion = false
    /// Reduce Transparency: the wash is opaque, the sidebar card has no glass, an open list is solid.
    var reducedTransparency = false
    /// The user's accent colour (System Settings › Appearance) as the window's appearance resolves it, sRGB.
    var systemAccent: UInt32 = Look.blue

    static let blue: UInt32 = 0x007AFF

    /// The wash over the window's behind-window blur: the house background at this opacity (Increase Contrast: 0.95,
    /// Reduce Transparency: opaque).
    var washOpacity: Double { reducedTransparency ? 1 : increasedContrast ? 0.95 : dark ? 0.84 : 0.86 }
    /// White at the window's top edge, fading to nothing at `Look.sheenExtent` of its height. None under Increase
    /// Contrast or Reduce Transparency.
    var sheen: Double { reducedTransparency || increasedContrast ? 0 : dark ? 0.06 : 0.30 }
    static let sheenExtent = 0.3

    var dark: Bool { base.isDark }
    var label: Color { dark ? .white.opacity(0.95) : .black.opacity(0.88) }
    var label2: Color { dark ? .white.opacity(label2Opacity) : .black.opacity(label2Opacity) }
    /// Footnotes and quiet values. Zembil's 0.46 reads at about 3.3:1 on Dikiz's wash over a white desktop; a footnote
    /// is a sentence the user reads, so it keeps 4.5:1 (`everyTextTierReadsOnTheWash`).
    var label3: Color { dark ? .white.opacity(label3Opacity) : .black.opacity(label3Opacity) }
    var label2Opacity: Double { dark ? (increasedContrast ? 0.92 : 0.72) : (increasedContrast ? 0.84 : 0.62) }
    var label3Opacity: Double { dark ? (increasedContrast ? 0.8 : 0.62) : (increasedContrast ? 0.74 : 0.58) }
    var hairline: Color { dark ? .white.opacity(increasedContrast ? 0.5 : 0.13) : .black.opacity(increasedContrast ? 0.5 : 0.11) }
    /// Wells: the track, the segmented control, an empty card.
    var well: Color { dark ? .black.opacity(0.24) : .black.opacity(0.07) }
    var wellRim: Color { dark ? .white.opacity(increasedContrast ? 0.5 : 0.09) : .black.opacity(increasedContrast ? 0.5 : 0.08) }
    var raised: Color { dark ? .white.opacity(0.09) : .white.opacity(0.55) }
    /// A small raised capsule or card that is not a well (a button, a tag): dark, a white tint; light, a faint grey, as
    /// white on the window's near-white wash all but disappears.
    func capsuleFill(hovered: Bool) -> Color { dark ? .white.opacity(hovered ? 0.18 : 0.10) : .black.opacity(hovered ? 0.08 : 0.05) }
    /// Light only: the hairline that draws such a capsule or card on the wash (dark: the rim alone does). Clear in dark.
    var capsuleEdge: Color { dark ? .clear : .black.opacity(increasedContrast ? 0.5 : 0.10) }
    /// The off switch's track: in light deeper than a well (black 0.10), so that an off switch reads on the wash.
    var toggleTrack: Color { dark ? well : .black.opacity(0.10) }
    /// Light only: the off switch's edge, so that the track reads at 3:1 on the page (a white knob in a pale track on a
    /// pale page had nothing to tell it apart, about 1.25:1; `theSwitchStandsOutFromItsTrack`). Clear in dark, where the
    /// white knob on the dark track does it.
    var toggleEdge: Color { dark ? .clear : .black.opacity(increasedContrast ? 0.6 : 0.42) }
    /// Fills and lines in the accent (the lens, a track, a ring): 3:1 on the house background. Words take `accentText`.
    var accent: Color { Color(hex: accentHex) }
    /// The system accent, lifted to 3:1 on the house background (yellow on the light house needs it).
    var accentHex: UInt32 { lifted(systemAccent) }
    var good: Color { Color(hex: lifted(Self.green(dark: dark))) }
    var bad: Color { Color(hex: lifted(Self.red(dark: dark))) }

    static func green(dark: Bool) -> UInt32 { dark ? 0x30D158 : 0x28CD41 }
    static func red(dark: Bool) -> UInt32 { dark ? 0xFF453A : 0xFF3B30 }

    func lifted(_ hex: UInt32) -> UInt32 { Contrast.lifted(hex, on: base.background, towards: base.foreground, ratio: 3) }

    // MARK: words in a colour

    /// Words in the accent, green or red (a tag such as "Dikiz" or "lost", a family's name, a status symbol beside its
    /// words): lifted to 4.5:1, 7:1 under Increase Contrast, on every ground words stand on in this window
    /// (`textGrounds`). The 3:1 tones (`accent`, `good`, `bad`) are for fills and lines only.
    var accentText: Color { Color(hex: liftedText(systemAccent)) }
    var goodText: Color { Color(hex: liftedText(Self.green(dark: dark))) }
    var badText: Color { Color(hex: liftedText(Self.red(dark: dark))) }
    /// Words: 4.5:1, and 7:1 under Increase Contrast (as every text tier, `everyTextTierReadsOnTheWash`).
    var textRatio: Double { increasedContrast ? 7 : 4.5 }

    func liftedText(_ hex: UInt32) -> UInt32 { Contrast.lifted(hex, onLuminances: textGrounds, towards: base.foreground, ratio: textRatio) }

    /// What words stand on, as the text tiers are measured, by luminance: the wash over a
    /// pure white and a pure black desktop with the blur counted as no help, without and with the sheen where content
    /// starts (52 + 10 pt in a 460 pt window), and each of those under a capsule's fill (a tag, a button) and a well's (a
    /// result list). Mixed exactly, not in whole sRGB steps.
    var textGrounds: [Double] {
        typealias RGB = (Double, Double, Double)
        func rgb(_ hex: UInt32) -> RGB { (Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255) }
        func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t) }
        let content = Double((SettingsWindowMetrics.titleBar + SettingsWindowMetrics.pageTop) / (SettingsWindowMetrics.minimumSize.height * Self.sheenExtent))
        let sheenAtContent = sheen * max(0, 1 - content)
        var grounds: [RGB] = []
        for desktop: UInt32 in [0xFFFFFF, 0x000000] {
            let washed = mix(rgb(desktop), rgb(base.background), washOpacity)
            for ground in [washed, mix(washed, rgb(0xFFFFFF), sheenAtContent)] {
                grounds += [ground, mix(ground, rgb(capsuleInk.hex), capsuleInk.alpha), mix(ground, rgb(0x000000), wellAlpha)]
            }
        }
        return grounds.map { Contrast.luminance(red: $0.0, green: $0.1, blue: $0.2) }
    }

    /// `capsuleFill(hovered: false)` and `well` as numbers, for `textGrounds`.
    private var capsuleInk: (hex: UInt32, alpha: Double) { dark ? (0xFFFFFF, 0.10) : (0x000000, 0.05) }
    private var wellAlpha: Double { dark ? 0.24 : 0.07 }

    // MARK: the prominent button

    /// The prominent button's fill (the pane's one tinted action): the system accent as the window's appearance resolves
    /// it, deepened towards black just as far as its white words need to read at 4.5:1 (7:1 under Increase Contrast),
    /// whatever accent the user chose (yellow, green and orange are deepened the most). Hovered, a step deeper. Not the
    /// 3:1 `accent`: in dark that is lifted towards white, and white words on it would read worse, not better.
    func prominentFillHex(hovered: Bool) -> UInt32 {
        let fill = Contrast.lifted(systemAccent, on: Self.prominentInk, towards: 0x000000, ratio: textRatio)
        return hovered ? Contrast.mix(fill, 0x000000, 0.1) : fill
    }

    func prominentFill(hovered: Bool) -> Color { Color(hex: prominentFillHex(hovered: hovered)) }

    /// The prominent button's words: white, as macOS draws them on a tinted button.
    static let prominentInk: UInt32 = 0xFFFFFF

    /// Text that needs attention: the panes' one warning colour (`DikizStyle.pane(...).warningText`), derived for 4.5:1
    /// on the wash (7:1 under Increase Contrast).
    var warning: Color { Color(nsColor: warningColor) }
    var warningColor: NSColor {
        DikizStyle.pane(for: NSAppearance(named: dark ? .darkAqua : .aqua)!, contrast: increasedContrast).warningText
    }

    var knob: Color { .white }

    func spring(_ response: Double, _ damping: Double) -> Animation? {
        reduceMotion ? nil : .spring(response: response, dampingFraction: damping)
    }

    /// The two edges of a travelling lens: the leading one runs ahead, the other follows.
    var lensLead: Animation? { spring(0.22, 0.78) }
    var lensTrail: Animation? { spring(0.36, 0.76) }
    var swell: Animation? { spring(0.30, 0.62) }
    var settle: Animation? { spring(0.34, 0.74) }
    var follow: Animation? { reduceMotion ? nil : .interactiveSpring(response: 0.11, dampingFraction: 0.86) }
    var surface: Animation { reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.30, dampingFraction: 0.84) }
    var fade: Animation { .easeOut(duration: 0.16) }
}

extension EnvironmentValues {
    @Entry var look = Look()
    /// The section is taller than the pane: vertical scrolling belongs to the page, not to the slider under the pointer.
    @Entry var pageScrolls = false
    @Entry var surface: SurfaceState?
    /// Where a control stands in the reading order of the settings window's pane (`SettingsWindowView.keyOrder`): the
    /// pane reads group by group, each top to bottom, so that two columns are read one after the other, not across.
    @Entry var readingGroup = ReadingGroup.pane
}

/// The settings window's reading groups, in their order. A section laid out in columns names its columns; everything else
/// is `pane` and is read top to bottom, then left to right.
enum ReadingGroup: Int, Comparable {
    case pane, leftColumn, rightColumn
    /// Under the two columns: what spans the pane, or the left one of two controls side by side, each with its label
    /// above it; then the right one.
    case below, belowRight

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

extension View {
    /// While `active`, Escape and the window's shortcuts go to this control (`SettingsWindowView.wantsEveryKey`). `stop` is
    /// called when the view leaves its window in the middle of it.
    func holdsKeys(_ active: Bool, stop: @escaping () -> Void) -> some View { modifier(HoldsKeys(active: active, stop: stop)) }
}

private struct HoldsKeys: ViewModifier {
    @Environment(\.surface) private var surface
    @State private var isCounted = false
    var active: Bool
    var stop: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { count(active) }
            .onChange(of: surface?.isShown) { if surface?.isShown == false, active { stop() } }
            .onDisappear {
                if active { stop() }
                count(false)
            }
    }

    private func count(_ on: Bool) {
        guard on != isCounted else { return }
        isCounted = on
        surface?.keyHolders += on ? 1 : -1
    }
}

/// A light tap on the trackpad, only while a finger is doing the dragging.
@MainActor
enum Haptics {
    static func snap() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    static func level() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
}

/// Glass rim: the light comes from the top left.
struct Rim<S: InsettableShape>: View {
    @Environment(\.look) private var look
    var shape: S
    var strength = 1.0
    /// For thumbs and lenses. A stroke with a gradient is a picture that is drawn again whenever it moves, and the main
    /// thread then waits for the window server; a plain stroke under a gradient mask is only moved.
    var isMoving = false

    private typealias Light = [(at: CGFloat, alpha: Double)]
    private var white: Light { look.dark ? [(0, 0.62), (0.32, 0.18), (0.62, 0.06), (1, 0.34)] : [(0, 0.95), (0.4, 0.5), (0.55, 0.2), (0.7, 0), (0.85, 0.4), (1, 0.8)] }
    private var black: Light { look.dark ? [] : [(0.45, 0), (0.7, 0.10), (0.95, 0)] }
    private var lineWidth: CGFloat { look.increasedContrast ? 1.5 : 1 }

    var body: some View {
        Group {
            if isMoving {
                ZStack {
                    shape.strokeBorder(.white, lineWidth: lineWidth).mask(gradient(white, .black))
                    if !black.isEmpty { shape.strokeBorder(.black, lineWidth: lineWidth).mask(gradient(black, .black)) }
                }
            } else {
                ZStack {
                    shape.strokeBorder(gradient(white, .white), lineWidth: lineWidth)
                    if !black.isEmpty { shape.strokeBorder(gradient(black, .black), lineWidth: lineWidth) }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func gradient(_ light: Light, _ color: Color) -> LinearGradient {
        LinearGradient(stops: light.map { .init(color: color.opacity($0.alpha * strength), location: $0.at) }, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A sunken well: a slot for what is a slot (a track, segments, thumbnail tiles, a result list, a licence text).
struct Well<S: InsettableShape>: View {
    @Environment(\.look) private var look
    var shape: S
    /// The well's fill; nil: `look.well`.
    var fill: Color?

    var body: some View {
        shape.fill((fill ?? look.well).shadow(.inner(color: .black.opacity(look.dark ? 0.35 : 0.12), radius: 2.5, y: 1)))
            .overlay(shape.strokeBorder(look.wellRim, lineWidth: look.increasedContrast ? 1 : 0.5))
            .allowsHitTesting(false)
    }
}

struct Caption: View {
    @Environment(\.look) private var look
    var text: String
    var trailing: String?
    var warns = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(look.label2).lineLimit(1).layoutPriority(1)
                .fitsWhole(text, size: 12, weight: .semibold)
            Spacer(minLength: 8)
            if let trailing {
                // In a long language the note on the right gets smaller rather than taking a second line.
                Text(trailing).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(warns ? look.warning : look.label3)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
    }
}
