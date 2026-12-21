// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsEscapeTests.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: Esc closes only an open list, never the window (escapeCloses keeps Zembil's rule a flag away);
// the list is the made-up one of the pop-up tests.
import AppKit
import Testing
@testable import DikizHost

@MainActor @Suite(.english) struct SettingsEscapeTests {
    func esc(held: Bool) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: held, keyCode: 53)!
    }

    /// Dikiz: Esc never closes the window. With Zembil's rule turned on, only a press closes, never its repeats.
    @Test func onlyAPressClosesAndOnlyWhenAsked() {
        let view = SettingsWindowView(models: .inMemory())
        var closed = 0
        view.onClose = { closed += 1 }
        view.keyDown(with: esc(held: false))
        view.cancelOperation(nil)
        #expect(closed == 0)
        view.escapeCloses = true
        for _ in 0 ..< 10 { view.keyDown(with: esc(held: true)) }
        #expect(closed == 0)
        view.keyDown(with: esc(held: false))
        #expect(closed == 1)
        view.cancelOperation(nil)
        #expect(closed == 2)
    }

    /// The list open, Esc held for 30 repeats, every key handed to the window as AppKit would: the press closes the list,
    /// the window stays; the next press and its repeats close nothing.
    @Test func aHeldEscapeClosesOnlyTheList() throws {
        let (view, holder, choice) = PopUpPage.window()
        defer { holder.close() }
        view.removeFromSuperview()
        let controller = SettingsWindowController(view: view)
        let window = controller.window
        defer { window.close() }
        var closed = 0
        view.onClose = { closed += 1 }
        WindowTest.settle(view)
        let button = try PopUpPage.button(view)
        button.takeFocus(byKeyboard: true)
        #expect(window.firstResponder === button)
        func send(_ event: NSEvent) {
            window.sendEvent(event)
            WindowTest.settle(view)
        }
        try PopUpPage.open(view)
        #expect(view.state.popUp != nil && view.wantsEveryKey)
        send(esc(held: false))
        #expect(view.state.popUp == nil, "the press closes the list")
        for _ in 0 ..< 30 { send(esc(held: true)) }
        send(esc(held: false))
        for _ in 0 ..< 30 { send(esc(held: true)) }
        #expect(closed == 0, "the window stays")
        #expect(choice.choices == 0)
    }

    /// The list's own side: a repeat of Esc closes no list; the press closes the list only.
    @Test func theListClosesOnAPressOnly() throws {
        let (view, window, _) = PopUpPage.window()
        defer { window.close() }
        var closed = 0
        view.onClose = { closed += 1 }
        try PopUpPage.open(view)
        let button = try PopUpPage.button(view)
        for _ in 0 ..< 10 {
            button.keyDown(with: esc(held: true))
            WindowTest.settle(view)
        }
        #expect(view.state.popUp != nil && closed == 0)
        button.keyDown(with: esc(held: false))
        WindowTest.settle(view)
        #expect(view.state.popUp == nil && closed == 0)
        for _ in 0 ..< 10 { button.keyDown(with: esc(held: true)) }
        #expect(closed == 0)
    }
}
