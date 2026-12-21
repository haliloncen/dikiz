// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/ChoiceSurface.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: GlassButton and DisclosureCapsule only (ChoiceSurface and GlidingRing are cards' input, which no
// Dikiz pane has); GlassButton gains `prominent` (its own fill for white words), `isEnabled`, `help`, a title that
// fits its column and `lines` (a long title on two lines); DisclosureCapsule tells VoiceOver it is open or closed, under a
// label of its own.
import AppKit
import SwiftUI

/// A small glass button: a symbol in a circle, or words in a capsule (with a symbol before them when both are given).
/// `prominent`: the pane's one tinted action, white words on the accent deepened for them (`Look.prominentFill`). `isEnabled` false: dimmed, no press,
/// and VoiceOver says it is dimmed; it keeps the keyboard if it had it.
struct GlassButton: View {
    @Environment(\.look) private var look
    var title: String
    var symbol: String?
    var height: CGFloat = 30
    var prominent = false
    var isEnabled = true
    /// A symbol and the title side by side; false: a symbol alone in a circle (VoiceOver reads the title).
    var showsTitle = false
    /// What VoiceOver reads after a pause, and the tooltip: what the button does, in more words than its title.
    var help: String? = nil
    /// How many lines the title may take before it shrinks: 2 for a long title that must stay whole in a column (the
    /// capsule then grows into a rounded rectangle with the same corners).
    var lines = 1
    var action: () -> Void

    @State private var isPressed = false
    @State private var isHovered = false
    @State private var isFocused = false

    private var lit: Bool { isHovered && isEnabled }

    var body: some View {
        Group {
            if let symbol, !showsTitle {
                Image(systemName: symbol).font(.system(size: height * 0.38, weight: .semibold)).frame(width: height, height: height)
            } else {
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)) }
                    // Its own width when there is room; in a narrow column (a long translation) it takes its second line
                    // when it has one, shrinks a little, then ends in "…", and the button never leaves its column
                    // (`SettingsLanguageFitTests` holds every language to no "…"). VoiceOver reads the whole title.
                    Text(title).font(.system(size: 12.5, weight: prominent ? .semibold : .medium)).lineLimit(lines)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.85).truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: lines > 1)
                        .fitsWhole(title, size: 12.5, weight: prominent ? .semibold : .medium, minimumScale: 0.85, lines: lines)
                }
                .padding(.horizontal, 13).padding(.vertical, lines > 1 ? 7 : 0).frame(minHeight: height)
            }
        }
        .foregroundStyle(prominent ? Color(hex: Look.prominentInk) : lit ? look.label : look.label2)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(prominent ? Color.clear : look.capsuleEdge, lineWidth: 0.5))
        .overlay(Rim(shape: shape, strength: lit ? 0.9 : 0.6))
        .glassEffect(.clear, in: shape)
        .opacity(isEnabled ? 1 : 0.45)
        .scaleEffect(isPressed ? 1.12 : 1)
        .accessibilityHidden(true)
        .overlay { FocusHalo(shape: shape, isOn: isFocused) }
        .overlay {
            PointerSurface(
                voice: ControlVoice(role: .button, label: title, help: help, isEnabled: isEnabled),
                onDown: { _ in if isEnabled { withAnimation(look.swell) { isPressed = true } } },
                onUp: { press in
                    withAnimation(look.swell) { isPressed = false }
                    if press.isInside, isEnabled { action() }
                },
                onHover: { point in withAnimation(look.fade) { isHovered = point != nil } },
                onFocus: { isFocused = $0 },
                onActivate: { if isEnabled { action() } }
            )
        }
    }

    /// A capsule at one line's height (its corners are half the height); a taller, two-line button keeps those corners.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: height / 2) }

    private var fill: Color {
        guard prominent else { return look.capsuleFill(hovered: lit) }
        // The accent deepened until its white words read at 4.5:1 (7:1 with Increase Contrast); hovered a step deeper.
        return look.prominentFill(hovered: lit)
    }
}

/// A small glass capsule in a caption row that opens and closes what lies below it. VoiceOver hears it as a disclosure
/// triangle that is open or closed (value 1 or 0, `isAccessibilityExpanded`), under `voiceLabel` when the visible title
/// alone does not say what it opens (every notice's "Licence" in About).
struct DisclosureCapsule: View {
    @Environment(\.look) private var look
    var title: String
    /// What VoiceOver calls it; nil: the title.
    var voiceLabel: String? = nil
    var isOpen: Bool
    var action: () -> Void

    @State private var isPressed = false
    @State private var isHovered = false
    @State private var isFocused = false

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0))
        }
        .foregroundStyle(isHovered ? look.label : look.label2)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Capsule().fill(look.capsuleFill(hovered: isHovered)))
        .overlay(Capsule().strokeBorder(look.capsuleEdge, lineWidth: 0.5))
        .overlay(Rim(shape: Capsule(), strength: isHovered ? 0.9 : 0.6))
        .scaleEffect(isPressed ? 1.08 : 1)
        .accessibilityHidden(true)
        .overlay { FocusHalo(shape: Capsule(), isOn: isFocused) }
        .overlay {
            PointerSurface(
                voice: ControlVoice(role: .disclosureTriangle, label: voiceLabel ?? title, isSelected: isOpen, isExpanded: isOpen),
                onDown: { _ in withAnimation(look.swell) { isPressed = true } },
                onUp: { press in
                    withAnimation(look.swell) { isPressed = false }
                    if press.isInside { action() }
                },
                onHover: { point in withAnimation(look.fade) { isHovered = point != nil } },
                onFocus: { isFocused = $0 },
                onActivate: action
            )
        }
    }
}
