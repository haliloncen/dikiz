// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsWindowTests.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: five sections and ⌘1–5; Esc never closes the window; General's reading order; a regular app's
// window (no maximum, `.fullScreenNone`); no panel to avoid; en, tr and pseudo instead of Zembil's twenty languages.
import AppKit
import Testing
@testable import DikizHost

/// The settings window's own rules: the sections and their keys, every sidebar name whole,
/// Esc swallowed, the reading order, a window too short scrolls, and where the window opens. The window is never shown:
/// views in a window that is never ordered in.
@MainActor @Suite(.english) struct SettingsWindowTests {
    static let widths: [CGFloat] = [SettingsWindowMetrics.minimumSize.width, SettingsWindowMetrics.defaultSize.width, 1180]

    // MARK: the sections

    @Test func theSectionsAndTheirKeys() {
        let all = SettingsWindowSection.allCases
        #expect(all == [.general, .families, .tryFile, .diagnostics, .about])
        #expect(all.map(\.number) == Array(1 ... 5))
        for section in all { #expect(SettingsWindowSection(number: section.number) == section) }
        #expect(SettingsWindowSection(number: 0) == nil && SettingsWindowSection(number: 6) == nil)
        #expect(Set(all.map(\.symbol)).count == all.count)
        #expect(all.filter(\.startsGroup) == [.tryFile, .about])
        #expect(all.filter { $0.layout == .fill } == [.tryFile])
    }

    /// Every name whole on one line at 95 % of its size or more, in the chosen row's semibold weight.
    @Test(arguments: Languages.all) func everySidebarNameFits(language code: String) throws {
        try Languages.speaking(code) {
            let room = SidebarMetrics.textRoom(width: SidebarMetrics.listWidth)
            let font = NSFont.systemFont(ofSize: SidebarMetrics.textSize, weight: .semibold)
            for section in SettingsWindowSection.allCases {
                let width = ceil((section.title as NSString).size(withAttributes: [.font: font]).width)
                #expect(!section.title.isEmpty && !section.title.contains("\n"), "\(code): \(section)")
                #expect(width * 0.95 <= room, "\(code): \(section.title) is \(width) pt in \(room)")
            }
        }
    }

    // MARK: keys and focus

    /// ⌘1–5 choose, ⌘⇧2 is not the window's, ⌘W closes once per press. Esc does not close (Dikiz, §2.4).
    @Test func theKeysChooseAndClose() throws {
        let (view, window) = WindowTest.window(.general)
        defer { window.close() }
        var closed = 0
        view.onClose = { closed += 1 }
        for (digit, code) in zip(1 ... 5, [18, 19, 20, 21, 23] as [UInt16]) {
            #expect(view.performKeyEquivalent(with: try WindowTest.key("\(digit)", code)))
            #expect(view.section.number == digit)
        }
        // ⌘6 … ⌘9 are no section's.
        #expect(!view.performKeyEquivalent(with: try WindowTest.key("6", 22)))
        #expect(!view.performKeyEquivalent(with: try WindowTest.key("2", 19, [.command, .shift])))
        #expect(view.section == .about)
        #expect(view.performKeyEquivalent(with: try WindowTest.key("w", 13)))
        #expect(closed == 1)
        #expect(view.performKeyEquivalent(with: try WindowTest.key("w", 13, isARepeat: true)))
        #expect(closed == 1)
        view.keyDown(with: try WindowTest.key("\u{1b}", 53, []))
        view.keyDown(with: try WindowTest.key("\u{1b}", 53, [], isARepeat: true))
        #expect(closed == 1, "Esc never closes Dikiz's window")
    }

    /// Esc through the window, with nothing focused and with the sidebar focused: swallowed (no close, and not passed on
    /// to the app, which would beep), once per press or not at all.
    @Test func escapeIsSwallowedByTheWindow() throws {
        let view = SettingsWindowView(models: .inMemory())
        view.reduceMotionOverride = true
        let controller = SettingsWindowController(view: view)
        let window = controller.window
        defer { window.close() }
        var closed = 0
        view.onClose = { closed += 1 }
        WindowTest.settle(view)
        let escape = try WindowTest.key("\u{1b}", 53, [])
        let held = try WindowTest.key("\u{1b}", 53, [], isARepeat: true)
        #expect(window.makeFirstResponder(nil))
        #expect(window.firstResponder === window)
        window.sendEvent(escape)
        window.sendEvent(held)
        window.keyDown(with: escape)
        window.cancelOperation(nil)
        let sidebar = try #require(view.focusOrder().first)
        #expect(window.makeFirstResponder(sidebar))
        window.sendEvent(escape)
        #expect(closed == 0)
        // Zembil's rule, one flag away: then a press closes, its repeats do not.
        view.escapeCloses = true
        #expect(window.makeFirstResponder(nil))
        window.sendEvent(escape)
        window.sendEvent(held)
        #expect(closed == 1)
    }

    /// Tab starts at the sidebar: one stop, a tab group of five.
    @Test func theSidebarIsTheFirstStop() throws {
        let (view, window) = WindowTest.window(.general)
        defer { window.close() }
        let order = view.focusOrder()
        let first = try #require(order.first)
        #expect(first.surface.voice.role == .tabGroup)
        #expect(first.accessibilityLabel() == L10n.text(.sidebarSections))
        #expect(first.accessibilityValue() as? String == SettingsWindowSection.general.title)
        let choices = (first.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
        #expect(choices == SettingsWindowSection.allCases.map(\.title))
        #expect(order.dropFirst().allSatisfy { $0.surface.voice.role != .tabGroup })
    }

    /// General is read column by column, not across by height: the left column (Appearance, Privacy, Thumbnails), the
    /// right (Quick Look, with the Dikiz bar's switch under its first button), then the footer. At every width (one column
    /// below 520 pt reads in its own order: Appearance, Quick Look, Privacy, Thumbnails).
    @Test func thePaneReadsColumnByColumn() throws {
        for width in Self.widths {
            let (view, window) = WindowTest.window(.general, size: CGSize(width: width, height: SettingsWindowMetrics.defaultSize.height))
            defer { window.close() }
            let order = view.focusOrder().compactMap { $0.accessibilityLabel() }
            let font = L10n.text(.fontSizeLabel)
            let left = [L10n.text(.themeLabel), L10n.format(.typeValue, font), font, L10n.text(.lineNumbers), L10n.text(.maskEnv), L10n.text(.plainThumbnails)]
            let right = [L10n.text(.openSystemSettings), L10n.text(.previewFooter), L10n.text(.refreshQuickLook), L10n.text(.hydraToggle)]
            let two = SettingsWindowMetrics.contentWidth(window: width) >= SettingsWindowMetrics.twoColumns
            let pane = two ? left + right : Array(left[0 ..< 4]) + right + Array(left[4...])
            #expect(order == [L10n.text(.sidebarSections)] + pane + [L10n.text(.restoreDefaults)], "\(width): \(order)")
        }
    }

    /// The measure is live: a window too short for the page scrolls.
    @Test func aShortWindowScrolls() {
        let (view, window) = WindowTest.window(.general, size: CGSize(width: SettingsWindowMetrics.defaultSize.width, height: SettingsWindowMetrics.minimumSize.height))
        defer { window.close() }
        #expect(view.nav.paneScrolls)
    }

    /// A regular app's window: titled, resizable, the content's minimum 660 × 460 and no maximum, the normal level, no
    /// full screen, no tabs, never shown here; the section the user chose last comes back, and a new choice is stored.
    @Test func theWindowIsANormalResizableWindow() {
        let memory = MemorySettingsWindowMemory()
        memory.section = SettingsWindowSection.diagnostics.rawValue
        let view = SettingsWindowView(models: .inMemory())
        view.reduceMotionOverride = true
        let controller = SettingsWindowController(view: view, memory: memory)
        defer { controller.window.close() }
        #expect(view.section == .diagnostics)
        let window = controller.window
        #expect(window.styleMask.isSuperset(of: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]))
        #expect(window.contentMinSize == SettingsWindowMetrics.minimumSize)
        #expect(window.contentMaxSize.width >= 10_000 && window.contentMaxSize.height >= 10_000, "\(window.contentMaxSize)")
        #expect(window.level == .normal)
        #expect(window.collectionBehavior.contains(.fullScreenNone))
        #expect(window.tabbingMode == .disallowed)
        #expect(!window.isRestorable)
        #expect(!window.isVisible)
        #expect(window.title == "Dikiz — " + SettingsWindowSection.diagnostics.title)
        view.show(.families)
        #expect(memory.section == "families")
        #expect(window.title == "Dikiz — " + SettingsWindowSection.families.title)
        // A door's section is shown, not stored.
        view.section = .about
        #expect(memory.section == "families")
    }

    @Test func theFirstPlaceIsCentred() {
        let area = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let alone = SettingsWindowController.firstFrame(in: area)
        #expect(alone.size == SettingsWindowMetrics.defaultSize)
        #expect(abs(alone.midX - area.midX) <= 1 && abs(alone.midY - area.midY) <= 1)
        // A small screen: never larger than it.
        let small = CGRect(x: 0, y: 0, width: 1024, height: 560)
        #expect(small.contains(SettingsWindowController.firstFrame(in: small)))
    }

    /// The built-in display (the menu bar's room taken off) and an HP beside it, taller.
    static let laptop = SettingsScreenArea(frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visible: CGRect(x: 0, y: 0, width: 1728, height: 1084))
    static let hp = SettingsScreenArea(frame: CGRect(x: 1728, y: -323, width: 2560, height: 1440), visible: CGRect(x: 1728, y: -323, width: 2560, height: 1415))

    /// The screen the user works on wins over the remembered one: with the size the window was left at, at the same place
    /// relative to the screen; always inside the visible part with its title strip, never larger than it, never smaller
    /// than the window's minimum.
    @Test func theRememberedPlaceFollowsTheScreenInUse() {
        let screens = [Self.laptop, Self.hp]
        typealias C = SettingsWindowController
        #expect(C.workingScreen(screens, pointer: CGPoint(x: 10, y: 10)) == Self.laptop)
        #expect(C.workingScreen(screens, pointer: CGPoint(x: 3000, y: 100)) == Self.hp)
        let onLaptop = CGRect(x: 300, y: 200, width: 900, height: 640)
        #expect(C.frame(stored: onLaptop, on: Self.laptop, screens: screens) == onLaptop)
        let onHP = CGRect(x: 1728 + 2560 - 900 - 40, y: -323 + 1415 - 640 - 20, width: 900, height: 640)
        let moved = C.frame(stored: onHP, on: Self.laptop, screens: screens)
        #expect(moved.size == onHP.size)
        #expect(Self.laptop.visible.contains(moved), "\(moved)")
        #expect(moved.maxX > Self.laptop.visible.maxX - 60 && moved.maxY > Self.laptop.visible.maxY - 40, "\(moved)")
        let off = CGRect(x: 1500, y: 700, width: 820, height: 600)
        let fixed = C.frame(stored: off, on: Self.laptop, screens: screens)
        #expect(Self.laptop.visible.contains(fixed) && fixed.size == off.size, "\(fixed)")
        let tall = CGRect(x: 2000, y: -300, width: 900, height: 1380)
        let shortened = C.frame(stored: tall, on: Self.laptop, screens: screens)
        #expect(shortened.height == Self.laptop.visible.height && Self.laptop.visible.contains(shortened), "\(shortened)")
        let gone = CGRect(x: -3000, y: 0, width: 900, height: 640)
        let centred = C.frame(stored: gone, on: Self.laptop, screens: screens)
        #expect(centred.size == gone.size && abs(centred.midX - Self.laptop.visible.midX) <= 1 && abs(centred.midY - Self.laptop.visible.midY) <= 1, "\(centred)")
        let small = SettingsScreenArea(frame: CGRect(x: 0, y: 0, width: 640, height: 440), visible: CGRect(x: 0, y: 0, width: 640, height: 420))
        let least = C.frame(stored: onLaptop, on: small, screens: [small])
        #expect(least.size == SettingsWindowMetrics.minimumSize && least.minX == 0 && least.maxY == 420, "\(least)")
        #expect(C.frame(stored: nil, on: Self.laptop, screens: screens) == C.firstFrame(in: Self.laptop.visible))
    }

    /// The controller places by those rules with the screens it is given.
    @Test func showPlacesOnTheScreenInUse() {
        let memory = MemorySettingsWindowMemory()
        memory.frame = NSStringFromRect(CGRect(x: 2400, y: 200, width: 900, height: 640))
        let view = SettingsWindowView(models: .inMemory())
        let controller = SettingsWindowController(view: view, memory: memory)
        defer { controller.window.close() }
        controller.screens = { [Self.laptop, Self.hp] }
        controller.pointer = { CGPoint(x: 800, y: 500) }
        controller.place()
        #expect(Self.laptop.visible.contains(controller.window.frame), "\(controller.window.frame)")
        #expect(controller.window.frame.size == CGSize(width: 900, height: 640))
    }

    /// Open while minimised to the Dock: the next opening brings it back where it was, not placed anew.
    @Test func aMiniatureIsStillOpen() {
        #expect(SettingsWindowController.isOpen(visible: false, miniaturized: true))
        #expect(SettingsWindowController.isOpen(visible: true, miniaturized: false))
        #expect(!SettingsWindowController.isOpen(visible: false, miniaturized: false))
    }

    /// ⌘W and ⌘, go by what the key types with ⌘, as a menu's key equivalents: on Russian, whose keys type Cyrillic letters
    /// alone, the layout's ⌘ map gives the Latin letter; without one the key's place stands in. Dvorak's ⌘W closes.
    @Test func theLettersWorkOnEveryLayout() throws {
        func event(_ characters: String, ignoring: String, _ code: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                          characters: characters, charactersIgnoringModifiers: ignoring, isARepeat: false, keyCode: code))
        }
        let (view, window) = WindowTest.window(.general)
        defer { window.close() }
        var closed = 0, commas = 0
        view.onClose = { closed += 1 }
        view.onComma = { commas += 1 }
        #expect(view.performKeyEquivalent(with: try event("ц", ignoring: "ц", 13)))
        #expect(closed == 1)
        #expect(view.performKeyEquivalent(with: try event("б", ignoring: "б", 43)))
        #expect(commas == 1 && closed == 1)
        #expect(view.performKeyEquivalent(with: try event("w", ignoring: "ц", 13)))
        #expect(closed == 2)
        #expect(view.performKeyEquivalent(with: try event(",", ignoring: ",", 13)))
        #expect(commas == 2 && closed == 2)
        #expect(view.performKeyEquivalent(with: try event("w", ignoring: "w", 43)))
        #expect(closed == 3 && commas == 2)
        #expect(view.performKeyEquivalent(with: try event("w", ignoring: "w", 6)))
        #expect(closed == 4)
        #expect(!view.performKeyEquivalent(with: try event("z", ignoring: "z", 13)))
        #expect(closed == 4)
    }
}
