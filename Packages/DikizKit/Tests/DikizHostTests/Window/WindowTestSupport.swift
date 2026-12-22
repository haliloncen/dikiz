// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsWindowTests.swift (window, key), SettingsWindowSectionsTests.swift (settle,
// measure) and SettingsWindowSectionsBTests.swift (paneControls). Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: one shared copy for the window's suites instead of a private one in each; Dikiz's in-memory models;
// no sidebar foot to leave out of the pane's controls; `control(_:in:)` gives the frame; `paneBottom`, `FrontRecorder`
// and `RecordingActivator` are Dikiz's.
import AppKit
import Testing
@testable import DikizHost

/// What the settings window's tests share: a window that is never shown, its controls and keys.
@MainActor
enum WindowTest {
    /// Turns the run loop until `view` is laid out: every open window is brought up to date, in this task's language, so a
    /// Swift Testing test needs the window turn (`WindowTurn`) for it.
    static func settle(_ view: NSView) {
        WindowTurn.check("WindowTest.settle")
        for _ in 0 ..< 4 {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// The accent the test windows are drawn with, not this Mac's (System Settings › Appearance): the system's default
    /// blue, or `DIKIZ_TEST_ACCENT=RRGGBB` for a run with another one.
    static let accent: UInt32 = ProcessInfo.processInfo.environment["DIKIZ_TEST_ACCENT"].flatMap { UInt32($0, radix: 16) } ?? 0x007AFF

    /// A look that does not follow this Mac: the accent is `accent`, Reduce Motion is on, Increase Contrast and Reduce
    /// Transparency are off (a hosted runner has Reduce Transparency on). A test changes them after this.
    static func pinLook(_ view: SettingsWindowView) {
        view.reduceMotionOverride = true
        view.increaseContrastOverride = false
        view.reduceTransparencyOverride = false
        view.accentOverride = accent
    }

    /// The settings view in a borderless window that is never ordered in, at `size`, on `section`, with in-memory
    /// models (no App Group, no tools run, no extension installed), the look pinned (`pinLook`) and the scrollers pinned.
    static func window(_ section: SettingsWindowSection, size: CGSize = SettingsWindowMetrics.defaultSize, scrollers: NSScroller.Style = .overlay,
                       models: SettingsWindowModels? = nil) -> (SettingsWindowView, NSWindow) {
        let view = SettingsWindowView(models: models ?? .inMemory())
        pinLook(view)
        view.section = section
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        view.frame = CGRect(origin: .zero, size: size)
        window.contentView?.addSubview(view)
        // While the first window of a process settles, macOS can find out that there is no trackpad and give every scroll
        // view the Mac's style.
        for _ in 0..<3 {
            view.pinScrollers(scrollers)
            settle(view)
            if view.scrollViewsForTesting.allSatisfy({ $0.scrollerStyle == scrollers }) { break }
        }
        return (view, window)
    }

    /// The pane's controls (not the sidebar's list), from the window's top left.
    static func paneControls(_ view: SettingsWindowView) -> [(label: String, frame: CGRect)] {
        view.focusOrder().filter { $0.surface.voice.role != .tabGroup }.map { ($0.accessibilityLabel() ?? "", $0.convert($0.bounds, to: view.host)) }
    }

    static func control(_ label: String, in view: SettingsWindowView) -> CGRect? {
        paneControls(view).first { $0.label == label }?.frame
    }

    static func key(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = .command, isARepeat: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                                      characters: characters, charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: code))
    }

    /// Where the page ends in a window of this height: the pane's lower margin.
    static func paneBottom(_ height: CGFloat = SettingsWindowMetrics.defaultSize.height) -> CGFloat { height - SettingsWindowMetrics.inset }

    static func measure(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
    }

    /// Records what the controller would do to bring the window forward; nothing comes on screen.
    final class FrontRecorder {
        var calls: [Bool] = []
    }
}

/// Records activation instead of activating the app.
@MainActor
final class RecordingActivator: SettingsWindowActivator {
    var isActive = false
    var activations = 0
    func activate() { activations += 1 }
}
