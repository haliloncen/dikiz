// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/GlassToggle.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: isEnabled; detail text tier; on a light look the knob is outlined and the track has an edge (3:1).
import AppKit
import SwiftUI

/// On and off with a glass knob that can be pushed over by hand. Held, it swells and the colour of the track shows through.
struct GlassToggle: View {
    @Environment(\.look) private var look
    var title: String
    /// A quieter line under the title, wrapping as it needs; the row grows with it.
    var detail: String? = nil
    /// What VoiceOver reads as the switch's help; the detail when nil. Set when the detail is not always on screen.
    var help: String? = nil
    /// false: the switch alone, for a row that writes its own words beside it (the sounds page's events); `title` is then
    /// what VoiceOver reads.
    var showsTitle = true
    /// false: dimmed, the knob stays where it is, and VoiceOver says the switch is dimmed.
    var isEnabled = true
    var isOn: Bool
    var set: (Bool) -> Void

    @State private var isHeld = false
    @State private var isHovered = false
    @State private var isFocused = false
    /// 0 off … 1 on, while the knob is in hand.
    @State private var carried: CGFloat?
    @State private var startX: CGFloat = 0
    @State private var moved = false

    private static let size = CGSize(width: 48, height: 27)
    private static let knob: CGFloat = 26

    var body: some View {
        HStack(spacing: 12) {
            if showsTitle {
                VStack(alignment: .leading, spacing: 3) {
                    // A long label takes a second (or third) line rather than an ellipsis.
                    Text(title).font(.system(size: 13)).foregroundStyle(look.label).lineLimit(3).minimumScaleFactor(0.9)
                        .fixedSize(horizontal: false, vertical: true)
                        .fitsWhole(title, size: 13, minimumScale: 0.9, lines: 3)
                    if let detail {
                        Text(detail).font(.system(size: 11.5)).foregroundStyle(look.label3).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            control
        }
        .accessibilityHidden(true)
        .overlay {
            // The whole row can be clicked; dragging starts anywhere too.
            PointerSurface(
                voice: ControlVoice(role: .checkBox, label: title, isSelected: isOn, help: help ?? detail, isEnabled: isEnabled),
                onDown: {
                    guard isEnabled else { return }
                    startX = $0.point.x
                    moved = false
                    withAnimation(look.swell) { isHeld = true }
                },
                onDrag: { press in
                    guard isEnabled, isHeld else { return }
                    let travel = press.point.x - startX
                    if !moved, abs(travel) < 3 { return }
                    moved = true
                    let before = carried ?? (isOn ? 1 : 0)
                    let now = min(1, max(0, (isOn ? 1 : 0) + travel / (Self.size.width - Self.knob)))
                    withAnimation(look.follow) { carried = now }
                    if (before > 0.5) != (now > 0.5) { Haptics.snap() }
                },
                onUp: { _ in
                    guard isEnabled, isHeld else { return }
                    let next = moved ? (carried ?? 0) > 0.5 : !isOn
                    withAnimation(look.settle) {
                        isHeld = false
                        carried = nil
                    }
                    if next != isOn { set(next) }
                },
                onHover: { point in withAnimation(look.swell) { isHovered = point != nil } },
                onFocus: { isFocused = $0 },
                onActivate: { if isEnabled { set(!isOn) } }
            )
        }
        .opacity(isEnabled ? 1 : 0.45)
        .padding(.vertical, detail == nil ? 0 : 6)
        .frame(minHeight: 36)
    }

    private var control: some View {
        Animated(carried ?? (isOn ? 1 : 0)) { t in
            let width: CGFloat = isHeld ? 36 : isHovered ? 28 : Self.knob
            let height: CGFloat = isHeld ? 29 : 21
            let low = 3 + Self.knob / 2, high = Self.size.width - 3 - Self.knob / 2
            ZStack {
                Well(shape: Capsule(), fill: look.toggleTrack)
                    .overlay(Capsule().strokeBorder(look.toggleEdge, lineWidth: 1))
                Capsule()
                    .fill(LinearGradient(colors: [look.accent, look.accent.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                    .opacity(Double(min(1, max(0, t))))
                GlassEffectContainer(spacing: 0) {
                    // Outlined as the slider's thumb: on a light look the white knob needs an edge to stand out from
                    // its pale track.
                    GlassDrop(size: CGSize(width: width, height: height), glaze: isHeld ? 0.3 : 0.94, outlined: true)
                        .position(x: low + (high - low) * t, y: Self.size.height / 2)
                        .frame(width: Self.size.width, height: Self.size.height)
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
        }
        .animation(look.settle, value: isOn)
        .overlay { FocusHalo(shape: Capsule(), isOn: isFocused) }
    }
}
