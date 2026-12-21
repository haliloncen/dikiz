import XCTest
@testable import Core

final class CoreTests: XCTestCase {
    func testAppexIdentifiersAreUniqueAndPrefixed() {
        let ids = Appex.allCases.map(\.bundleIdentifier)
        XCTAssertEqual(Set(ids).count, ids.count)
        for id in ids { XCTAssertTrue(id.hasPrefix(Brand.bundlePrefix + ".")) }
        XCTAssertEqual(Appex.codePreview.bundleIdentifier, "works.halil.dikiz.code.preview")
        XCTAssertEqual(Appex.textThumbnail.bundleIdentifier, "works.halil.dikiz.text.thumbnail")
        XCTAssertEqual(Appex.print3DThumbnail.family, "print3d")
        XCTAssertEqual(Appex.allCases.filter { $0.kind == .preview }.count, 12)
        XCTAssertEqual(Appex.allCases.filter { $0.kind == .thumbnail }.count, 4)
    }

    func testBrand() {
        XCTAssertEqual(Brand.displayName, "Dikiz")
        XCTAssertTrue(Brand.appGroup.hasPrefix(Brand.teamID + "."))
    }

    func testPrefixAndSuffixReading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("core-\(UUID().uuidString).txt")
        try Data("0123456789".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try FileReading.prefix(of: url, maxBytes: 4), Data("0123".utf8))
        XCTAssertEqual(try FileReading.suffix(of: url, maxBytes: 3), Data("789".utf8))
        XCTAssertEqual(FileReading.size(of: url), 10)
        XCTAssertThrowsError(try FileReading.mapped(url, maxBytes: 5))
    }

    func testSettingsRoundTrip() {
        // An absolute path keeps the throwaway suite out of ~/Library/Preferences.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = dir.appendingPathComponent("settings").path
        let d = UserDefaults(suiteName: suite)!
        defer {
            d.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        XCTAssertTrue(SharedSettings.load(from: d).plainThumbnailsEnabled) // on by default
        var s = SharedSettings()
        s.disabledFamilies = ["code"]
        s.plainThumbnailsEnabled = false
        s.save(to: d)
        let loaded = SharedSettings.load(from: d)
        XCTAssertEqual(loaded, s)
        XCTAssertFalse(loaded.isEnabled(.codePreview))
        XCTAssertFalse(loaded.isEnabled(.plainThumbnail))
        XCTAssertTrue(loaded.isEnabled(.markdownPreview))
        XCTAssertTrue(loaded.showPreviewFooter) // on by default
        s.showPreviewFooter = false
        s.save(to: d)
        XCTAssertFalse(SharedSettings.load(from: d).showPreviewFooter)
        // Settings saved before the switch existed have no key for it: the bar is on.
        d.removeObject(forKey: SharedSettings.Key.showPreviewFooter)
        XCTAssertNotNil(d.object(forKey: SharedSettings.Key.theme))
        XCTAssertTrue(SharedSettings.load(from: d).showPreviewFooter)
        XCTAssertFalse(SharedSettings.load(from: d).plainThumbnailsEnabled, "the other keys still count")
    }
}
