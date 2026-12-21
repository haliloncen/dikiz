import Core
import TypeCatalog
import XCTest
@testable import DikizHost

@MainActor
final class SettingsStoreTests: XCTestCase {
    func testDefaultsWhenNothingStored() {
        let tmp = TempDefaults()
        let store = SettingsStore(defaults: tmp.defaults)
        XCTAssertEqual(store.settings, SharedSettings())
        // The extensions' view of an untouched suite is the same defaults (app need not run).
        XCTAssertEqual(SharedSettings.load(from: tmp.defaults), SharedSettings())
    }

    func testEveryChangeIsWrittenForTheExtensions() {
        let tmp = TempDefaults()
        let store = SettingsStore(defaults: tmp.defaults)
        store.update { $0.theme = .dark }
        store.update { $0.codeFontSize = 15 }
        store.update { $0.maskEnvValues = false }
        store.update { $0.plainThumbnailsEnabled = false }
        store.update { $0.showLineNumbers = false }
        store.setFamily("print3d", enabled: false)
        store.setFamily("code", enabled: false)
        store.setFamily("code", enabled: true)

        let seen = SharedSettings.load(from: tmp.defaults)   // what an appex reads on its next request
        XCTAssertEqual(seen.theme, .dark)
        XCTAssertEqual(seen.codeFontSize, 15)
        XCTAssertFalse(seen.maskEnvValues)
        XCTAssertFalse(seen.plainThumbnailsEnabled)
        XCTAssertFalse(seen.showLineNumbers)
        XCTAssertEqual(seen.disabledFamilies, ["print3d"])
        XCTAssertFalse(seen.isEnabled(.print3DPreview))
        XCTAssertFalse(seen.isEnabled(.print3DThumbnail))
        XCTAssertTrue(seen.isEnabled(.codePreview))
        XCTAssertFalse(seen.isEnabled(.plainThumbnail))
        XCTAssertTrue(seen.isEnabled(.plainPreview))
    }

    func testFontSizeIsClampedAndRounded() {
        let tmp = TempDefaults()
        let store = SettingsStore(defaults: tmp.defaults)
        store.update { $0.codeFontSize = 200 }
        XCTAssertEqual(store.settings.codeFontSize, SettingsStore.fontSizeRange.upperBound)
        store.update { $0.codeFontSize = 1 }
        XCTAssertEqual(store.settings.codeFontSize, SettingsStore.fontSizeRange.lowerBound)
        store.update { $0.codeFontSize = 13.4 }
        XCTAssertEqual(store.settings.codeFontSize, 13)
        store.update { $0.codeFontSize = .nan }
        XCTAssertEqual(store.settings.codeFontSize, SharedSettings().codeFontSize)
        XCTAssertEqual(SharedSettings.load(from: tmp.defaults).codeFontSize, SharedSettings().codeFontSize)
    }

    func testResetAndAllFamilies() {
        let tmp = TempDefaults()
        let store = SettingsStore(defaults: tmp.defaults)
        store.setAllFamilies(enabled: false)
        XCTAssertTrue(Appex.allCases.allSatisfy { !store.settings.isEnabled($0) })
        XCTAssertTrue(Appex.allCases.allSatisfy { !SharedSettings.load(from: tmp.defaults).isEnabled($0) })
        store.setAllFamilies(enabled: true)
        XCTAssertTrue(Appex.allCases.allSatisfy { store.settings.isEnabled($0) })
        store.update { $0.theme = .light; $0.maskEnvValues = false }
        store.resetToDefaults()
        XCTAssertEqual(SharedSettings.load(from: tmp.defaults), SharedSettings())
    }

    /// The test process is not signed with the App Group, like an unsigned build of the app.
    func testUnentitledProcessHasNoAppGroup() {
        XCTAssertNotNil(UserDefaults(suiteName: "ZZZZZZZZZZ.not.a.group"), "a suite object proves nothing")
        XCTAssertFalse(AppGroupAccess.isEntitled)
        let store = SettingsStore()
        XCTAssertFalse(store.isAppGroupAvailable)
        XCTAssertNil(store.defaults, "nothing is written where the extensions cannot read it")
        store.update { $0.theme = .dark }
        XCTAssertEqual(store.settings.theme, .dark)
        store.reload()
        XCTAssertEqual(store.settings.theme, .system, "changes stay in memory")
        XCTAssertFalse(SettingsStore(defaults: TempDefaults().defaults).isAppGroupAvailable)
    }

    func testEntitledProcessSharesSettings() {
        let tmp = TempDefaults()
        let store = SettingsStore(defaults: tmp.defaults, appGroupAvailable: true)
        XCTAssertTrue(store.isAppGroupAvailable)
        store.update { $0.theme = .dark }
        XCTAssertEqual(SharedSettings.load(from: tmp.defaults).theme, .dark)
    }

    func testReloadPicksUpExternalChanges() {
        let tmp = TempDefaults()
        let store = SettingsStore(defaults: tmp.defaults)
        var s = SharedSettings()
        s.codeFontSize = 18
        s.save(to: tmp.defaults)
        store.reload()
        XCTAssertEqual(store.settings.codeFontSize, 18)
    }
}

final class FamilyCatalogTests: XCTestCase {
    func testEveryAppexIsSwitchedByExactlyOneFamily() {
        let families = FamilyCatalog.all()
        XCTAssertEqual(Set(families.map(\.key)).count, families.count, "family keys are unique")
        for appex in Appex.allCases {
            XCTAssertEqual(families.filter { $0.appexes.contains(appex) }.count, 1, "\(appex)")
        }
        // The switch key is exactly what the appex checks (SharedSettings.isEnabled → Appex.family).
        for f in families { XCTAssertTrue(f.appexes.allSatisfy { $0.family == f.key }) }
        // Every family the app shows has a title (localised) and description.
        for f in families { XCTAssertNotEqual(L10n.familyTitle(f.key), f.key, "missing title for \(f.key)") }
        for f in families { XCTAssertFalse(L10n.familyInfo(f.key).isEmpty, "missing description for \(f.key)") }
    }

    func testCatalogEntriesAreCoveredAndCounted() {
        let families = FamilyCatalog.all()
        let routed = Catalog.all.filter { $0.preview != nil || $0.thumbnail != nil }
        for e in routed {
            XCTAssertTrue(families.contains { f in f.appexes.contains { $0.rawValue == e.preview || $0.rawValue == e.thumbnail } }, e.id)
        }
        let code = try! XCTUnwrap(families.first { $0.key == "code" })
        XCTAssertGreaterThan(code.typeCount, 0)
        XCTAssertTrue(code.hasPreview)
        XCTAssertFalse(code.hasThumbnail)
        let text = try! XCTUnwrap(families.first { $0.key == "text" })
        XCTAssertTrue(text.hasThumbnail)
        XCTAssertTrue(text.catalogFamilies.contains("code"))
        let plain = try! XCTUnwrap(families.first { $0.key == "plain" })
        XCTAssertTrue(plain.hasPreview && plain.hasThumbnail)
        XCTAssertLessThanOrEqual(families.map(\.sampleExtensions.count).max() ?? 0, 10)
    }

    func testSyntheticCatalog() {
        let e = CatalogEntry(id: "x-one", family: "design", name: "X", wave: "M1", extensions: ["aaa", "bbb"], filenames: ["Xfile"],
                             filenamePatterns: [], utis: [], dyn: [], preview: "DesignPreview", thumbnail: "MediaThumbnail")
        let families = FamilyCatalog.all(entries: [e])
        XCTAssertEqual(families.first { $0.key == "design" }?.sampleExtensions, [".aaa", ".bbb", "Xfile"])
        XCTAssertEqual(families.first { $0.key == "media" }?.catalogFamilies, ["design"])
        XCTAssertEqual(families.first { $0.key == "code" }?.typeCount, 0)
    }
}
