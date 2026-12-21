// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Transfer/TransferFoot.swift (DropRim). Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: only DropRim is ported (the window-wide file drop that opens Try a File).
import SwiftUI

/// The window's edge in the accent while a file hovers over it.
struct DropRim: View {
    @Environment(\.look) private var look
    var isOn: Bool
    var radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(look.accent.opacity(isOn ? 0.9 : 0), lineWidth: 2)
            .shadow(color: look.accent.opacity(isOn ? 0.45 : 0), radius: 6)
            .animation(look.fade, value: isOn)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
