// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsPopUpTests.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: a made-up list of 21 names in the pane (no Dikiz pane has a pop-up, §7) instead of Zembil's
// language row; Esc closes the list and never the window; the Turkish type-select, wheel and picture tests are not
// ported (they hang on Zembil's languages).
import AppKit
import Testing
@testable import DikizHost

/// The glass pop-up: keyboard, type to select, pointer, the click outside, VoiceOver, and where the list hangs. Events
/// are made by hand and handed to the test's own window, which is never shown.
@MainActor @Suite(.english) struct SettingsPopUpTests {
    private let settle = WindowTest.settle

    private func keyEvent(_ code: UInt16, _ characters: String = "", at time: TimeInterval = 0, repeat isARepeat: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
                                      characters: characters, charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: code))
    }

    private func key(_ code: UInt16, _ characters: String = "", at time: TimeInterval = 0, repeat isARepeat: Bool = false, to view: SettingsWindowView,
                     settles: Bool = true) throws {
        try PopUpPage.button(view).keyDown(with: keyEvent(code, characters, at: time, repeat: isARepeat))
        if settles { settle(view) }
    }

    private func type(_ text: String, at time: TimeInterval, to view: SettingsWindowView) throws {
        for (offset, character) in text.enumerated() {
            try key(character == " " ? 49 : 0, String(character), at: time + Double(offset) * 0.1, to: view)
        }
    }

    private func session(_ view: SettingsWindowView) throws -> PopUpSession { try #require(view.state.popUp) }

    private let pressed = Pressed()
    final class Pressed { var view: NSView? }

    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, in view: SettingsWindowView) throws {
        let window = try #require(view.window)
        let location = view.convert(CGPoint(x: point.x, y: view.bounds.height - point.y), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                    pressure: type == .leftMouseUp ? 0 : 1))
        switch type {
        case .leftMouseDown:
            let content = try #require(window.contentView)
            let hit = try #require(content.hitTest(content.convert(location, from: nil)))
            pressed.view = hit
            hit.mouseDown(with: event)
        case .leftMouseDragged: pressed.view?.mouseDragged(with: event)
        default:
            pressed.view?.mouseUp(with: event)
            pressed.view = nil
        }
    }

    private func click(at point: CGPoint, in view: SettingsWindowView) throws {
        try mouse(.leftMouseDown, at: point, in: view)
        try mouse(.leftMouseUp, at: point, in: view)
        settle(view)
    }

    private func hit(at point: CGPoint, in view: SettingsWindowView) throws -> NSView? {
        let window = try #require(view.window), content = try #require(window.contentView)
        return content.hitTest(content.convert(view.convert(CGPoint(x: point.x, y: view.bounds.height - point.y), to: nil), from: nil))
    }

    private func otherClick(_ type: NSEvent.EventType, at point: CGPoint, in view: SettingsWindowView) throws {
        let window = try #require(view.window)
        let location = view.convert(CGPoint(x: point.x, y: view.bounds.height - point.y), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let target = try #require(try hit(at: point, in: view))
        if type == .rightMouseDown { target.rightMouseDown(with: event) } else { target.otherMouseDown(with: event) }
        settle(view)
    }

    private func listFrame(_ view: SettingsWindowView) throws -> CGRect {
        let list = try #require(view.openListForTesting())
        let frame = list.convert(list.bounds, to: view)
        return CGRect(x: frame.minX, y: view.bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }

    private func buttonFrame(_ view: SettingsWindowView) throws -> CGRect {
        let button = try PopUpPage.button(view)
        let frame = button.convert(button.bounds, to: view)
        return CGRect(x: frame.minX, y: view.bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The sidebar's first row (General), top left origin: outside the list, a control of its own.
    private func sidebarRow(_ view: SettingsWindowView) throws -> CGPoint {
        let sidebar = try #require(view.focusOrder().first { $0.surface.voice.role == .tabGroup })
        let frame = sidebar.convert(sidebar.bounds, to: view)
        return CGPoint(x: frame.midX, y: view.bounds.height - frame.maxY + 20)
    }

    // MARK: keyboard

    @Test func arrowsMoveTheHighlightAndReturnChooses() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        var closes = 0
        view.onClose = { closes += 1 }

        try key(125, to: view)
        #expect(try session(view).highlighted == 0)
        #expect(view.wantsEveryKey, "Escape and the app's keys belong to the open list")
        try key(125, to: view)
        try key(125, to: view)
        #expect(try session(view).highlighted == 2)
        #expect(choice.choices == 0)
        try key(124, to: view)
        #expect(try session(view).highlighted == 2)

        try key(36, to: view)
        #expect(choice.chosen == 2 && choice.choices == 1)
        #expect(view.state.popUp == nil && !view.wantsEveryKey)

        try key(49, " ", to: view)
        #expect(try session(view).highlighted == 2)
        for _ in 0 ..< 4 { try key(126, to: view) }
        #expect(try session(view).highlighted == 0)
        try key(119, to: view)
        #expect(try session(view).highlighted == 20)
        try key(115, to: view)
        #expect(try session(view).highlighted == 0)
        try key(121, to: view)
        let paged = try session(view).highlighted
        #expect(paged >= 5 && paged <= 12, "a page: \(paged)")
        try key(49, " ", to: view)
        #expect(choice.chosen == paged)
        #expect(view.state.popUp == nil)

        // Escape closes the list without a change, and only the list; a second one does not close Dikiz's window.
        try key(36, to: view)
        try key(125, to: view)
        try key(53, to: view)
        #expect(view.state.popUp == nil && choice.chosen == paged)
        try key(53, to: view)
        #expect(closes == 0)
    }

    @Test func theHighlightStaysInSight() throws {
        let (view, window, _) = PopUpPage.window(size: SettingsWindowMetrics.minimumSize)
        defer { window.close() }
        try key(49, " ", to: view)
        let open = try session(view)
        #expect(open.maxScroll > 0, "21 rows do not fit under the button of the smallest window")
        for _ in 0 ..< 20 {
            try key(125, to: view)
            let row = open.rowFrame(open.highlighted)
            #expect(row.minY >= open.scroll - 0.5 && row.maxY <= open.scroll + open.placement.frame.height + 0.5, "\(open.summary)")
        }
        #expect(open.highlighted == 20 && abs(open.scroll - open.maxScroll) < 0.5)
    }

    @Test func ctlPressOpensAndClosesWithoutTheKeyboard() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        let before = window.firstResponder
        #expect(view.popUpSummary == "closed")
        #expect(view.pressPopUpForTesting())
        settle(view)
        #expect(view.openListForTesting() != nil)
        #expect(view.popUpSummary != "closed")
        #expect(window.firstResponder === before)
        #expect(view.pressPopUpForTesting())
        settle(view)
        #expect(view.openListForTesting() == nil)
        #expect(window.firstResponder === before)
        #expect(choice.choices == 0)
        view.nav.testPage = nil
        view.section = .general
        settle(view)
        #expect(!view.pressPopUpForTesting(), "General has no pop-up")
    }

    @Test func tabClosesTheList() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        let button = try PopUpPage.button(view)
        button.takeFocus(byKeyboard: true)
        try key(49, " ", to: view)
        #expect(view.state.popUp != nil)
        try key(48, "\t", to: view)
        #expect(view.state.popUp == nil)
        #expect(window.firstResponder !== button)
        #expect(choice.choices == 0)
    }

    @Test func heldSpaceOrReturnDoesNotGoRound() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        try key(49, " ", at: 10, to: view)
        #expect(view.state.popUp != nil)
        for (code, characters) in [(49, " "), (36, "\r"), (76, "\u{3}"), (49, " ")] as [(UInt16, String)] {
            try key(code, characters, at: 10.5, repeat: true, to: view)
            #expect(view.state.popUp != nil, "a repeat of \(code) closed the list")
        }
        #expect(choice.choices == 0)
        try key(125, at: 11, repeat: true, to: view)
        try key(125, at: 11.1, repeat: true, to: view)
        #expect(try session(view).highlighted == 2)
        try key(36, "\r", at: 12, to: view)
        #expect(view.state.popUp == nil && choice.chosen == 2)
        for (code, characters) in [(36, "\r"), (36, "\r"), (76, "\u{3}"), (49, " ")] as [(UInt16, String)] {
            try key(code, characters, at: 12.5, repeat: true, to: view)
            #expect(view.state.popUp == nil, "a repeat of \(code) opened the list again")
        }
        #expect(choice.choices == 1)
    }

    @Test func aLetterOpensTheListOnlyOnAMatch() throws {
        let (view, window, _) = PopUpPage.window()
        defer { window.close() }
        let button = try PopUpPage.button(view)
        func press(_ code: UInt16, _ characters: String, at time: TimeInterval) throws -> Bool? {
            let handled = button.surface.onKey?(try keyEvent(code, characters, at: time))
            settle(view)
            return handled
        }
        #expect(try press(16, "y", at: 1) == true, "a letter is the control's, matched or not")
        #expect(view.state.popUp == nil, "no name starts with y")
        #expect(try press(18, "1", at: 3) == true)
        #expect(view.state.popUp == nil)
        #expect(try press(44, "/", at: 5) == false)
        #expect(view.state.popUp == nil)
        #expect(try press(37, "l", at: 7) == true)
        #expect(try session(view).highlighted == PopUpPage.names.firstIndex(of: "Lemon"))
        #expect(try press(44, "/", at: 7.2) == true)
        #expect(view.state.popUp != nil)
    }

    // MARK: type to select

    @Test func typingFindsARowByItsName() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        let index = { (name: String) in PopUpPage.names.firstIndex(of: name)! }
        try type("b", at: 0, to: view)
        #expect(try session(view).highlighted == index("Banana"))
        try type("l", at: 0.3, to: view)
        #expect(try session(view).highlighted == index("Blackberry"), "\"bl\"")
        try type("g", at: 2, to: view)
        #expect(try session(view).highlighted == index("Grape"))
        try type("g", at: 2.3, to: view)
        #expect(try session(view).highlighted == index("Guava"), "the same letter again steps on")
        try type("x", at: 5, to: view)
        #expect(try session(view).highlighted == index("Guava"))
        #expect(choice.choices == 0, "typing only moves the highlight")
        try key(36, at: 6, to: view)
        #expect(choice.chosen == index("Guava"))
    }

    @Test func typeSelectByItself() {
        let keys = [["System"], ["English", "İngilizce"], ["Türkçe", "Turkish"], ["Deutsch", "Almanca", "German"], ["Italiano", "İtalyanca"]]
        var select = TypeSelect()
        #expect(select.type("i", at: 0, from: 0, keys: keys) == 1, "i finds İngilizce")
        #expect(select.type("i", at: 0.2, from: 1, keys: keys) == 4, "and again Italiano")
        #expect(select.type("i", at: 0.4, from: 4, keys: keys) == 1, "and round again")
        #expect(select.isTyping(at: 0.9))
        #expect(!select.isTyping(at: 1.5))
        #expect(select.type("t", at: 2, from: 1, keys: keys) == 2, "a pause starts afresh: Türkçe")
        #expect(select.type("u", at: 2.1, from: 2, keys: keys) == 2, "tu stays")
        #expect(select.type("RK", at: 2.2, from: 2, keys: keys) == 2, "case does not count")
        #expect(select.type("q", at: 5, from: 2, keys: keys) == nil)
    }

    // MARK: pointer

    @Test func aClickOutsideClosesWithoutAChange() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        var closes = 0
        view.onClose = { closes += 1 }
        try PopUpPage.open(view)
        let row = try sidebarRow(view)
        #expect(!(try listFrame(view)).contains(row))
        try click(at: row, in: view)
        #expect(view.state.popUp == nil)
        #expect(view.section == .general)
        #expect(choice.choices == 0 && closes == 0)
        settle(view)
        #expect(!view.watchesClicksOutside)
        try PopUpPage.open(view)
        #expect(view.state.popUp != nil && view.watchesClicksOutside)
        view.clickedInAnotherWindow()
        settle(view)
        #expect(view.state.popUp == nil && !view.watchesClicksOutside)
        #expect(choice.choices == 0 && closes == 0)
    }

    @Test func anyButtonOutsideTheListClosesIt() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        for type in [NSEvent.EventType.rightMouseDown, .otherMouseDown] {
            try PopUpPage.open(view)
            try otherClick(type, at: try sidebarRow(view), in: view)
            #expect(view.state.popUp == nil, "\(type)")
            #expect(view.section == .general && choice.choices == 0)
        }
    }

    @Test func thePointerChoosesARow() throws {
        let (view, window, choice) = PopUpPage.window()
        defer { window.close() }
        let button = try buttonFrame(view)
        try click(at: CGPoint(x: button.midX, y: button.midY), in: view)
        let open = try session(view)
        let list = try listFrame(view)
        #expect(abs(list.minY - (button.maxY + PopUpMetrics.gap)) < 1 && abs(list.minX - button.minX) < 1, "hangs from the button: \(list) \(button)")
        let row = open.rowFrame(3).offsetBy(dx: list.minX, dy: list.minY - open.scroll)
        view.hoverForTesting(atWindowPoint: view.convert(CGPoint(x: row.midX, y: view.bounds.height - row.midY), to: nil))
        settle(view)
        #expect(open.highlighted == 3)
        try click(at: CGPoint(x: row.midX, y: row.midY), in: view)
        #expect(choice.chosen == 3 && view.state.popUp == nil)
    }

    @Test func controlsUnderTheListStayDark() throws {
        let (view, window, _) = PopUpPage.window()
        defer { window.close() }
        let controls = view.focusOrder()
        #expect(controls.count >= 3 && controls.allSatisfy { $0.hearsPointer })
        let list = try PopUpPage.open(view)
        #expect(list.hearsPointer)
        #expect(!view.focusOrder().contains { $0.hearsPointer })
        try key(53, to: view)
        #expect(view.focusOrder().allSatisfy { $0.hearsPointer })
    }

    // MARK: VoiceOver

    @Test func voiceOverFollowsTheHighlight() throws {
        let (view, window, _) = PopUpPage.window(chosen: 4)
        defer { window.close() }
        let button = try PopUpPage.button(view)
        button.takeFocus(byKeyboard: true)
        #expect(window.firstResponder === button)
        var heard: [(element: AnyObject, notification: NSAccessibility.Notification)] = []
        VoicePost.listener = { element, notification in heard.append((element as AnyObject, notification)) }
        defer { VoicePost.listener = nil }

        try key(49, " ", to: view)
        let list = try #require(view.openListForTesting())
        let rows = try #require(list.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(rows.count == 21)
        func ours() -> [(AnyObject, NSAccessibility.Notification)] {
            heard.filter { item in item.element === list || item.element === button || rows.contains { $0 === item.element } }.map { ($0.element, $0.notification) }
        }
        #expect(ours().contains { $0.0 === list && $0.1 == .created })
        #expect(ours().last.map { $0.0 === rows[4] && $0.1 == .focusedUIElementChanged } == true, "\(ours())")
        #expect((button.accessibilityFocusedUIElement as AnyObject?) === rows[4])
        heard.removeAll()
        try key(125, to: view)
        #expect(ours().contains { $0.0 === list && $0.1 == .selectedChildrenChanged })
        #expect((button.accessibilityFocusedUIElement as AnyObject?) === rows[5])
        #expect(rows[4].accessibilityValue() as? Int == 1 && rows[5].accessibilityValue() as? Int == 0)
        heard.removeAll()
        try key(53, to: view)
        #expect(ours().contains { $0.0 === button && $0.1 == .focusedUIElementChanged }, "\(ours())")
        #expect(!button.isAccessibilityExpanded())
    }

    // MARK: where the list hangs

    @Test(arguments: Languages.all) func theListIsNeverCutByTheWindow(language code: String) throws {
        try Languages.speaking(code) {
            for size in [SettingsWindowMetrics.defaultSize, SettingsWindowMetrics.minimumSize] {
                let (view, window, _) = PopUpPage.window(size: size, chosen: 12)
                defer { window.close() }
                try PopUpPage.open(view)
                let list = try listFrame(view)
                let note: Comment = "\(code) \(size): \(list) in \(view.bounds.size)"
                let inside = view.bounds.insetBy(dx: PopUpMetrics.margin - 0.5, dy: PopUpMetrics.margin - 0.5)
                #expect(inside.contains(list), note)
                #expect(list.minY > (try buttonFrame(view)).maxY, note)
                let open = try session(view)
                #expect(list.height <= PopUpMetrics.mostHeight(open.items) + 0.5, note)
                let chosen = open.rowFrame(open.selected)
                #expect(chosen.minY >= open.scroll && chosen.maxY <= open.scroll + list.height, note)
            }
        }
    }

    @Test func placementOpensUpwardOnlyWithoutRoomBelow() {
        let room = CGSize(width: 372, height: 688)
        let wanted: CGFloat = 340
        let down = PopUpPlacement.make(anchor: CGRect(x: 16, y: 80, width: 340, height: 34), wanted: wanted, room: room)
        #expect(!down.upward && down.frame.minY == 120 && down.frame.height == wanted)
        let up = PopUpPlacement.make(anchor: CGRect(x: 16, y: 600, width: 340, height: 34), wanted: wanted, room: room)
        #expect(up.upward && up.frame.maxY == 594 && up.frame.height == wanted)
        let small = CGSize(width: 372, height: 360)
        for y: CGFloat in [40, 100, 160, 220, 300] {
            let placed = PopUpPlacement.make(anchor: CGRect(x: 16, y: y, width: 340, height: 34), wanted: wanted, room: small)
            let below = small.height - PopUpMetrics.margin - (y + 34 + PopUpMetrics.gap), above = y - PopUpMetrics.gap - PopUpMetrics.margin
            #expect(placed.upward == (above > below), "\(y)")
            #expect(placed.frame.minY >= PopUpMetrics.margin - 0.5 && placed.frame.maxY <= small.height - PopUpMetrics.margin + 0.5, "\(y): \(placed.frame)")
            #expect(abs(placed.frame.height - min(wanted, max(above, below))) < 0.5)
        }
        let wide = PopUpPlacement.make(anchor: CGRect(x: -20, y: 80, width: 500, height: 34), wanted: wanted, room: room)
        #expect(wide.frame.minX >= PopUpMetrics.margin && wide.frame.maxX <= room.width - PopUpMetrics.margin)
    }
}
