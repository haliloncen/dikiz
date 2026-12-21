// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/SettingsKit/Window/AccountCardsSlot.swift (SettingsKeyBlock) and
// preview/Sources/AccountViewKit/Controls.swift (KeyboardFocus). Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: the protocol and the event the keyboard's focus comes from only (no AppKit control of the kit's
// own, so no FocusableControl or KeyViewOrder); comments for Dikiz's hosted views (the preview, a search field).
import AppKit

/// Something the settings window's Tab walks into that is not one of its own controls: an AppKit view whose keyboard stops
/// it names in reading order (Try a File's hosted preview, Diagnostics' search field). The window places it among its
/// controls by its frame and reading group.
@MainActor
protocol SettingsKeyBlock: NSView {
    var keyViews: [NSView] { get }
    var readingGroup: ReadingGroup { get }
}

/// The event being handled, for a hosted AppKit view that tells a held key from a press (the search field's Escape).
@MainActor
enum KeyboardFocus {
    /// The event being handled; tests give their own (`NSApp.currentEvent` is nil there).
    static var currentEvent: () -> NSEvent? = { NSApp?.currentEvent }
}
