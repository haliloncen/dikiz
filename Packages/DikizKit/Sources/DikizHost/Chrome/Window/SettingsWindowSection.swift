// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Window/SettingsWindowSection.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: Dikiz's five sections, titles, symbols, tiles, groups, layouts and column widths.
import SwiftUI

/// The sections of the settings window's sidebar, in their order, which is also ⌘1 … ⌘5.
public enum SettingsWindowSection: String, CaseIterable, Sendable {
    case general, families, tryFile, diagnostics, about

    /// Its name in the sidebar and over its pane, in the language shown.
    public var title: String {
        switch self {
        case .general: L10n.text(.sectionGeneral)
        case .families: L10n.text(.sectionFamilies)
        case .tryFile: L10n.text(.sectionTryFile)
        case .diagnostics: L10n.text(.sectionDiagnostics)
        case .about: L10n.text(.sectionAbout)
        }
    }

    /// The symbol on its tile. No two share a shape (`everyTileReadsApart`).
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .families: "square.grid.2x2.fill"
        case .tryFile: "eye.fill"
        case .diagnostics: "stethoscope"
        case .about: "info.circle.fill"
        }
    }

    /// The colour of its tile, one of its own for every section, as System Settings has them (grey, blue, orange, green
    /// and indigo as fixed system-like pairs). A little deeper on light glass than on dark.
    func tile(dark: Bool) -> UInt32 {
        switch self {
        case .general: dark ? 0x8E8E93 : 0x8A8A8F // grey
        case .families: dark ? 0x0A84FF : 0x007AFF // blue
        case .tryFile: dark ? 0xFF9F0A : 0xF28C00 // orange
        case .diagnostics: dark ? 0x30D158 : 0x28B94C // green
        case .about: dark ? 0x5E5CE6 : 0x5148D4 // indigo
        }
    }

    /// A hairline above it in the sidebar: the settings, then the tools, then the app itself.
    var startsGroup: Bool { self == .tryFile || self == .about }

    /// How the pane holds the section (§2.3): a scrolling page, or the whole pane laid out by the section (Try a File).
    enum Layout { case page, fill }

    var layout: Layout { self == .tryFile ? .fill : .page }

    /// The widest the section's column grows: the setting panes keep a column one can read (780 pt, centred); the work
    /// panes use the room the window gives.
    var widestColumn: CGFloat {
        switch self {
        case .general, .families, .about: SettingsWindowMetrics.widestColumn
        case .tryFile, .diagnostics: .infinity
        }
    }

    /// ⌘1 … ⌘5.
    public var number: Int { Self.allCases.firstIndex(of: self)! + 1 }

    public init?(number: Int) {
        guard (1 ... Self.allCases.count).contains(number) else { return nil }
        self = Self.allCases[number - 1]
    }
}
