// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Window/WideSections.swift (StackedSliderRow). Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: only StackedSliderRow is ported.
import SwiftUI

/// A slider with its label and value on a line above it, so that the track has the column's whole width and a long
/// language's label never shortens it.
struct StackedSliderRow: View {
    @Environment(\.look) private var look
    var title: String
    var value: Double
    var scale: SliderScale
    var defaultValue: Double
    var decimals = 0
    var unit = 1.0
    /// The value's box; nil: `ValueField.width`, as wide as the window's longest value.
    var fieldWidth: CGFloat? = nil
    var format: (Double) -> String
    var set: (Double, ControlPhase) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13)).foregroundStyle(look.label).lineLimit(1).minimumScaleFactor(0.8).accessibilityHidden(true)
                    .fitsWhole(title, size: 13, minimumScale: 0.8)
                Spacer(minLength: 4)
                ValueField(title: title, text: format(value), digits: Readout.plain(value / unit, decimals: decimals), decimals: decimals, fieldWidth: fieldWidth) {
                    set(scale.quantised($0 * unit), .jump)
                }
            }
            .frame(height: 26)
            GlassSlider(title: title, value: value, scale: scale, defaultValue: defaultValue, format: format, set: set)
        }
    }
}
