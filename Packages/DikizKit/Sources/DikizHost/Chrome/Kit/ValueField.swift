// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Controls/ValueField.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: width from Dikiz's values; strings from L10n.
import AppKit
import SwiftUI

/// A value that turns into a small editor when it is clicked. Return or Tab takes the number, Escape keeps the old one.
struct ValueField: View {
    @Environment(\.look) private var look
    var title: String
    var text: String
    /// The bare number, where typing starts.
    var digits: String
    var decimals: Int
    /// A group of rows that shows only short values may take a narrower box of its own (`boxWidth(fitting:)`); nil: `width`.
    var fieldWidth: CGFloat? = nil
    var commit: (Double) -> Void

    @State private var entry: NumberEntry?
    @State private var isHovered = false
    @State private var isFocused = false

    /// The least width: four digits and a unit in Turkish (Zembil's measure, kept).
    static let least: CGFloat = 62

    /// As wide as the longest value any row shows in the language shown, never narrower than `least`: every slider row
    /// ends in a box of the same width, so the sliders line up.
    @MainActor static var width: CGFloat {
        // Dikiz's longest value: the code font size at its largest.
        boxWidth(fitting: [L10n.format(.fontSizeValue, Readout.plain(SettingsStore.fontSizeRange.upperBound))])
    }

    /// A box as wide as the longest of these values, never narrower than `least`.
    @MainActor static func boxWidth(fitting samples: [String]) -> CGFloat {
        // Measured a little heavier than drawn: the digits are monospaced.
        let widest = SegmentFit.measure(samples, size: 12.5, weight: .semibold).max() ?? 0
        return max(least, ceil(widest) + 14)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        ZStack {
            shape.fill(look.raised).opacity(entry != nil || isHovered ? 1 : 0)
            if entry != nil {
                shape.strokeBorder(look.accent, lineWidth: 1.5).shadow(color: look.accent.opacity(0.5), radius: 4)
            }
            HStack(spacing: 1) {
                Spacer(minLength: 0)
                if let entry {
                    Text(entry.text).foregroundStyle(entry.isFresh ? look.label2 : look.label)
                    Capsule().fill(look.accent).frame(width: 2, height: 15)
                } else {
                    Text(text).foregroundStyle(isHovered ? look.label : look.label2).contentTransition(.numericText())
                }
            }
            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 6)
            FocusHalo(shape: shape, isOn: isFocused && entry == nil)
            PointerSurface(
                voice: ControlVoice(role: .button, label: L10n.format(.typeValue, title), value: entry?.text ?? text),
                onDown: { _ in begin() },
                onHover: { point in withAnimation(look.fade) { isHovered = point != nil } },
                onKey: key,
                onFocus: { isFocused = $0 },
                onBlur: finish,
                onActivate: begin,
                cursor: { _ in .iBeam }
            )
        }
        .frame(width: fieldWidth ?? Self.width, height: 26)
        .animation(look.fade, value: entry != nil)
        .holdsKeys(entry != nil) { entry = nil }
    }

    private func begin() { if entry == nil { entry = NumberEntry(digits, decimals: decimals, mark: Readout.decimalMark) } }

    private func finish() {
        if let value = entry?.value, entry?.isFresh == false { commit(value) }
        entry = nil
    }

    private func key(_ event: NSEvent) -> Bool {
        if entry == nil {
            // A digit on a focused value starts typing right away.
            guard let typed = event.characters, typed.first?.isNumber == true, event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
            begin()
        }
        switch event.keyCode {
        case 53: entry = nil // ⎋
        case 36, 76: finish()
        case 48:
            finish()
            return false // and on to the next control
        case 51, 117: entry?.deleteBackward()
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
            entry?.type(event.characters ?? "")
        }
        return true
    }
}
