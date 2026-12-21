import AppKit
import Core
import SwiftUI
import Testing
@testable import DikizHost

/// Families from the kit: every row fits its column in every language, the rows
/// stand in two columns exactly from a 700 pt column, Turn All On and Off and each switch reach the store, and Tab reads
/// the buttons, then the switches column by column.
@MainActor @Suite(.english) struct FamiliesSectionTests {
    static var families: [ToggleFamily] { FamiliesSection.families }
    static var titles: [String] { families.map { L10n.familyTitle($0.key) } }

    /// The family switches, from the window's top left, in Tab's order.
    static func switches(_ view: SettingsWindowView) -> [(label: String, frame: CGRect)] {
        let titles = Set(Self.titles)
        return WindowTest.paneControls(view).filter { titles.contains($0.label) }
    }

    static func press(_ label: String, in view: SettingsWindowView) throws {
        let control = try #require(view.focusOrder().first { $0.accessibilityLabel() == label }, "\(label)")
        #expect(control.accessibilityPerformPress(), "\(label)")
        WindowTest.settle(view)
    }

    /// Every family's name takes at most two lines and no word of it is cut; every switch and button stands in the column
    /// under the title strip; at 660 and 820 one column, at 1180 two.
    @Test(arguments: Languages.all) func familiesFitTheColumn(language code: String) throws {
        try Languages.speaking(code) {
            let font = NSFont.systemFont(ofSize: 13, weight: .medium)
            let line = ceil(NSLayoutManager().defaultLineHeight(for: font))
            for width in [CGFloat(660), 820, 1180] {
                let (view, window) = WindowTest.window(.families, size: CGSize(width: width, height: 600))
                defer { window.close() }
                let note: Comment = "\(code) at \(width)"
                let left = SettingsWindowMetrics.columnLeft(window: width, section: .families)
                let column = SettingsWindowMetrics.contentWidth(window: width, section: .families)
                let texts = view.textFramesForTesting()
                for title in Self.titles {
                    let frame = try #require(texts[title], "\(note): \(title)")
                    #expect(frame.height <= 2 * line + 1, "\(note): \(title) takes \(frame.height) pt, \(line) a line")
                    for word in title.split(separator: " ") {
                        let wide = WindowTest.measure(String(word), 13, .medium)
                        #expect(wide <= frame.width + 0.5, "\(note): \"\(word)\" is \(wide) pt in a \(frame.width) pt title")
                    }
                    #expect(frame.minX >= left - 0.5 && frame.maxX <= left + column + 0.5, "\(note): \(title) \(frame)")
                }
                let controls = WindowTest.paneControls(view)
                #expect(controls.count == Self.titles.count + 2, "\(note): \(controls.map(\.label))")
                for (label, frame) in controls {
                    #expect(frame.minX >= left - 1 && frame.maxX <= left + column + 1, "\(note): \(label) \(frame) in \(left)…\(left + column)")
                    #expect(frame.minY >= SettingsWindowMetrics.titleBar - 0.5, "\(note): \(label) \(frame)")
                }
                let columns = Set(Self.switches(view).map { Int($0.frame.maxX.rounded()) })
                #expect(columns.count == (column >= FamiliesSection.twoColumns ? 2 : 1), "\(note): switches end at \(columns.sorted())")
            }
        }
    }

    /// Two columns of rows exactly from a 700 pt column: at 699 pt one, at 700 two, the first half of the families on the
    /// left (the larger half when they are odd).
    @Test func twoColumnsExactlyFrom700() throws {
        let pane = SettingsWindowMetrics.sidebar + 2 * SettingsWindowMetrics.panePadding
        for column in [CGFloat(699), 700] {
            let width = column + pane
            #expect(SettingsWindowMetrics.contentWidth(window: width, section: .families) == column)
            let (view, window) = WindowTest.window(.families, size: CGSize(width: width, height: 600))
            defer { window.close() }
            let switches = Self.switches(view)
            #expect(switches.count == Self.titles.count, "\(column)")
            let ends = switches.map { $0.frame.maxX.rounded() }
            if column < FamiliesSection.twoColumns {
                #expect(Set(ends).count == 1, "\(column): \(Set(ends))")
            } else {
                let split = FamiliesSection.split(Self.titles.count)
                #expect(split == (Self.titles.count + 1) / 2)
                let leftEnd = try #require(ends.first), rightEnd = try #require(ends.last)
                #expect(leftEnd < rightEnd, "\(column)")
                #expect(ends.prefix(split).allSatisfy { $0 == leftEnd } && ends.dropFirst(split).allSatisfy { $0 == rightEnd }, "\(column): \(ends)")
                // Side by side: the first row of each column starts on the same line.
                #expect(abs(switches[0].frame.minY - switches[split].frame.minY) <= 12, "\(column): \(switches[0].frame) \(switches[split].frame)")
            }
        }
    }

    /// Turn All Off turns every family off in the store and every switch says so; Turn All On turns them all back on; one
    /// switch turns its own family only.
    @Test func turnAllOnAndOffReachTheStore() throws {
        let models = SettingsWindowModels.inMemory()
        let store = models.store
        let (view, window) = WindowTest.window(.families, models: models)
        defer { window.close() }
        let keys = Self.families.map(\.key)
        #expect(keys.allSatisfy(store.isFamilyEnabled))
        func states() -> [Bool] {
            let titles = Set(Self.titles)
            return view.focusOrder().filter { titles.contains($0.accessibilityLabel() ?? "") }.map { $0.isAccessibilitySelected() }
        }
        #expect(states() == Array(repeating: true, count: keys.count))

        try Self.press(L10n.text(.turnAllOff), in: view)
        #expect(keys.allSatisfy { !store.isFamilyEnabled($0) }, "\(store.settings.disabledFamilies)")
        #expect(states() == Array(repeating: false, count: keys.count))

        try Self.press(L10n.text(.turnAllOn), in: view)
        #expect(keys.allSatisfy(store.isFamilyEnabled), "\(store.settings.disabledFamilies)")
        #expect(states() == Array(repeating: true, count: keys.count))

        let markdown = try #require(Self.families.first { $0.key == "markdown" })
        try Self.press(L10n.familyTitle(markdown.key), in: view)
        #expect(!store.isFamilyEnabled(markdown.key))
        #expect(keys.filter { !store.isFamilyEnabled($0) } == [markdown.key])
        try Self.press(L10n.familyTitle(markdown.key), in: view)
        #expect(keys.allSatisfy(store.isFamilyEnabled))
    }

    /// Tab reads Turn All On, Turn All Off, then every switch in the families' order: one column top to bottom, or the
    /// left column and then the right one; each switch's VoiceOver help says what its family shows and its types.
    @Test(arguments: [CGFloat(820), 1180]) func familiesTabOrder(width: CGFloat) throws {
        let (view, window) = WindowTest.window(.families, size: CGSize(width: width, height: 600))
        defer { window.close() }
        let labels = WindowTest.paneControls(view).map(\.label)
        #expect(labels == [L10n.text(.turnAllOn), L10n.text(.turnAllOff)] + Self.titles, "\(width): \(labels)")
        let first = try #require(Self.families.first)
        let control = try #require(view.focusOrder().first { $0.accessibilityLabel() == L10n.familyTitle(first.key) })
        let help = control.accessibilityHelp() ?? ""
        #expect(help.contains(L10n.familyInfo(first.key)) && help.contains(FamiliesSection.typesLine(first)), "\(help)")
        #expect(control.accessibilityRole() == .checkBox)
    }
}
