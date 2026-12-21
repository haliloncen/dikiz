import AppKit
import Core
import SwiftUI
import Testing
@testable import DikizHost

/// About from the kit: a row for every notice the app ships, Zembil's among them;
/// a row's Licence capsule opens its text under it and the page grows, nothing scrolls inside; the hero and the caption
/// row stand on the first screen in every language.
@MainActor @Suite(.english) struct AboutSectionTests {
    /// The notices the app ships (App/Sources/Resources/ThirdPartyNotices.json, `dikiz-host-tool notices`).
    static func notices() throws -> NoticesFile {
        let data = try Data(contentsOf: SourceTree.appSources.appendingPathComponent("Resources/\(Notices.fileName)"))
        return try #require(Notices.decode(data))
    }

    /// The rows' Licence capsules (each named after its notice for VoiceOver: "Licence, Zembil").
    static func capsules(_ view: SettingsWindowView) -> [PointerSurfaceView] {
        view.focusOrder().filter { $0.surface.voice.role == .disclosureTriangle }
    }

    @Test func aboutListsEveryNotice() throws {
        let notices = try Self.notices()
        #expect(notices.entries.count >= 10)
        let zembil = try #require(notices.entries.first { $0.name == "Zembil" }, "Zembil is in the notices")
        #expect(zembil.licence == "Apache-2.0" && zembil.allowed && zembil.source.contains("zembil"), "\(zembil.title) \(zembil.licence) \(zembil.source)")

        let (view, window) = WindowTest.window(.about, models: .inMemory(notices: notices))
        defer { window.close() }
        let left = SettingsWindowMetrics.columnLeft(window: SettingsWindowMetrics.defaultSize.width, section: .about)
        let column = SettingsWindowMetrics.contentWidth(window: SettingsWindowMetrics.defaultSize.width, section: .about)

        // A row per notice, in the file's order, each with its Licence capsule on its line, in the column.
        let texts = view.textFramesForTesting()
        let rows = try notices.entries.map { entry in try #require(texts[entry.title], "a row for \(entry.title)") }
        #expect(zip(rows, rows.dropFirst()).allSatisfy { $0.maxY < $1.minY }, "rows in order")
        let capsules = Self.capsules(view)
        #expect(capsules.count == notices.entries.count)
        for (row, capsule) in zip(rows, capsules) {
            let frame = capsule.convert(capsule.bounds, to: view.host)
            #expect(abs(frame.midY - row.midY) <= 16 && frame.maxX <= left + column + 1 && frame.minX > row.minX, "\(row) \(frame)")
        }
        #expect(WindowTest.control(L10n.text(.copyNotices), in: view) != nil)

        // Zembil's row opens its licence under it and the page grows; closed again, the page is as it was.
        let index = try #require(notices.entries.firstIndex(of: zembil))
        let closed = view.nav.pageHeight
        #expect(closed > 0)
        #expect(capsules[index].accessibilityPerformPress())
        WindowTest.settle(view)
        let open = view.nav.pageHeight
        #expect(open > closed + 200, "the Apache licence makes the page longer: \(closed) → \(open)")
        let below = try #require(view.textFramesForTesting()[notices.entries[index + 1].title])
        #expect(below.minY > rows[index + 1].minY + 200, "the next row moved down under the text: \(rows[index + 1]) → \(below)")
        #expect(Self.capsules(view)[index].accessibilityPerformPress())
        WindowTest.settle(view)
        #expect(abs(view.nav.pageHeight - closed) <= 0.5, "\(closed) → \(open) → \(view.nav.pageHeight)")
        let back = try #require(view.textFramesForTesting()[notices.entries[index + 1].title])
        #expect(abs(back.minY - rows[index + 1].minY) <= 0.5)
    }

    /// Without a notices file: the note says so, and there is nothing to copy or open; the only controls are the
    /// Updates group's (an in-memory window has a fake updater), and without an updater there are none.
    @Test func aboutWithoutNotices() throws {
        let (view, window) = WindowTest.window(.about, models: .inMemory(notices: nil))
        defer { window.close() }
        #expect(view.textFramesForTesting()[L10n.text(.noNotices)] != nil)
        #expect(WindowTest.paneControls(view).map(\.label) == [L10n.text(.updatesAutomatic), L10n.text(.updatesCheckNow)],
                "\(WindowTest.paneControls(view).map(\.label))")
        let (bare, bareWindow) = WindowTest.window(.about, models: .inMemory(notices: nil, updates: .off("test")))
        defer { bareWindow.close() }
        #expect(WindowTest.paneControls(bare).isEmpty, "\(WindowTest.paneControls(bare).map(\.label))")
    }

    /// The privacy sentence names the update feed's address in every language, and About keeps that address on one line.
    /// (The pseudo-language accents every letter, the address included, so it is not one of them.)
    @Test(arguments: Languages.shipped) func theFeedAddressStaysWhole(language code: String) throws {
        try Languages.speaking(code) {
            let address = "dikiz.halil.works/appcast.xml"
            #expect(L10n.text(.aboutPrivacy).contains(address), "\(code): aboutPrivacy does not name \(address)")
            #expect(AboutSection.privacyLine.contains("dikiz.halil.works/\u{2060}appcast.xml"), "\(code): \(AboutSection.privacyLine)")
            #expect(AboutSection.privacyLine.replacingOccurrences(of: "\u{2060}", with: "") == L10n.text(.aboutPrivacy))
        }
    }

    /// At 820 × 600 the hero (icon, name, the two sentences), the Updates group and the caption row with Copy Notices
    /// stand above the bottom fade, in every language; the buttons in the column.
    @Test(arguments: Languages.all) func aboutFirstScreen(language code: String) throws {
        let notices = try Self.notices()
        try Languages.speaking(code) {
            let (view, window) = WindowTest.window(.about, models: .inMemory(notices: notices))
            defer { window.close() }
            let line = WindowTest.paneBottom() - SettingsWindowMetrics.fade
            let texts = view.textFramesForTesting()
            for words in [Brand.displayName, L10n.text(.aboutPrivacy), L10n.text(.thirdPartyHeader)] {
                let frame = try #require(texts[words], "\(code): \(words)")
                #expect(frame.maxY <= line, "\(code): \(words) \(frame) under \(line)")
                #expect(frame.minY >= SettingsWindowMetrics.titleBar, "\(code): \(words) \(frame)")
            }
            let width = SettingsWindowMetrics.defaultSize.width
            let left = SettingsWindowMetrics.columnLeft(window: width, section: .about)
            let column = SettingsWindowMetrics.contentWidth(window: width, section: .about)
            for key in [Str.updatesAutomatic, .updatesCheckNow, .copyNotices] {
                let control = try #require(WindowTest.control(L10n.text(key), in: view), "\(code): \(key)")
                #expect(control.maxY <= line && control.minX >= left - 1 && control.maxX <= left + column + 1, "\(code): \(key) \(control)")
            }
        }
    }
}
