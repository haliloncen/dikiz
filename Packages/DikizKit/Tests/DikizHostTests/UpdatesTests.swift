import AppKit
import Core
import Foundation
import SwiftUI
import Testing
@testable import DikizHost

/// The updater (docs/updates.md): what the Info.plist carries, when Sparkle is made at all, the model About and the
/// app menu follow, and About's Updates group. No Sparkle here: the package never links it, and the app makes its
/// `SparkleUpdater` only when `UpdateMode` is on.
@MainActor @Suite(.english) struct UpdatesTests {
    static func appInfo() throws -> [String: Any] {
        let data = try Data(contentsOf: SourceTree.repoRoot.appendingPathComponent("App/Info.plist"))
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    // MARK: the Info.plist

    /// The feed is the site's appcast, the key Dikiz's own (32 bytes of ed25519), and Sparkle's defaults are Zembil's: a
    /// check once a day, the update downloaded and installed on quit, the archive checked before it is unpacked.
    @Test func theInfoPlistCarriesTheFeedTheKeyAndTheDefaults() throws {
        let info = try Self.appInfo()
        #expect(info[UpdateInfoKey.feedURL] as? String == "https://dikiz.halil.works/appcast.xml")
        #expect(info[UpdateInfoKey.feedURL] as? String == UpdateConfiguration.feed.absoluteString)
        let key = try #require(info[UpdateInfoKey.publicKey] as? String)
        #expect(key == UpdateConfiguration.publicKey)
        #expect(Data(base64Encoded: key)?.count == 32)
        #expect(info[UpdateInfoKey.automaticChecks] as? Bool == true)
        #expect(info[UpdateInfoKey.automaticallyUpdate] as? Bool == true)
        #expect(info[UpdateInfoKey.checkInterval] as? Int == UpdateConfiguration.checkInterval)
        #expect(info[UpdateInfoKey.verifyBeforeExtraction] as? Bool == true)
    }

    // MARK: when Sparkle runs

    @Test func aReleaseBuildRunsTheUpdater() throws {
        let info = try Self.appInfo()
        #expect(UpdateMode.resolve(debugBuild: false, arguments: ["/Applications/Dikiz.app/Contents/MacOS/Dikiz"], environment: [:], info: info,
                                   testRun: false) == .on)
    }

    /// Debug builds, test runs and `--no-updates` make no updater; neither does a build without an https feed or a key.
    @Test func debugTestAndAgentRunsMakeNone() throws {
        let info = try Self.appInfo()
        func mode(debug: Bool = false, _ arguments: [String] = ["Dikiz"], _ environment: [String: String] = [:], plist: [String: Any]? = nil,
                  test: Bool = false) -> UpdateMode {
            UpdateMode.resolve(debugBuild: debug, arguments: arguments, environment: environment, info: plist ?? info, testRun: test)
        }
        #expect(mode(debug: true) == .off("debug build"))
        #expect(mode(["Dikiz", "--no-updates"]) == .off("--no-updates"))
        #expect(mode(test: true) == .off("test run"))
        #expect(mode(["Dikiz"], ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]) == .off("test run"))
        #expect(UpdateMode.resolve(debugBuild: false, arguments: [], environment: [:], info: nil, testRun: false) == .off("no Info.plist"))
        var plain = info
        plain[UpdateInfoKey.feedURL] = "http://dikiz.halil.works/appcast.xml"
        #expect(mode(plist: plain) == .off("no https feed in this build"))
        var keyless = info
        keyless[UpdateInfoKey.publicKey] = nil
        #expect(mode(plist: keyless) == .off("no public key in this build"))
        keyless[UpdateInfoKey.publicKey] = "PLACEHOLDER"
        #expect(mode(plist: keyless) == .off("no public key in this build"))
        #expect(!mode(debug: true).isOn && mode().isOn)
    }

    /// This process is a test run: whatever else it says, the real Info.plist makes no updater here.
    @Test func thisTestRunMakesNoUpdater() throws {
        #expect(UpdateMode.isTestRun)
        #expect(UpdateMode.resolve(debugBuild: false, arguments: ["Dikiz"], environment: [:], info: try Self.appInfo()) == .off("test run"))
    }

    // MARK: the model

    @Test func theModelFollowsTheUpdater() {
        let fake = FakeUpdater()
        let model = UpdatesModel(updater: fake)
        #expect(model.state.isEnabled && model.state.canCheck && model.state.automaticChecks)
        model.start()
        model.checkNow()
        #expect(fake.calls == ["start", "check"])

        fake.session(true)
        #expect(model.state.isChecking && !model.state.canCheck)
        model.checkNow()
        #expect(fake.calls == ["start", "check"], "no second check while one runs")

        let when = Date(timeIntervalSince1970: 1_800_000_000)
        fake.session(false, checkedAt: when)
        #expect(model.state.lastCheck == when && model.state.canCheck)

        model.setAutomaticChecks(false)
        #expect(!model.state.automaticChecks)
        #expect(fake.calls.last == "automatic false")
    }

    @Test func anUpdaterThatIsOffDoesNothing() {
        let model = UpdatesModel.off("test")
        #expect(model.state == .disabled)
        model.start()
        model.checkNow()
        model.setAutomaticChecks(false)
        #expect(model.state == .disabled)
    }

    @Test func theStatusLineSaysWhatRunsOrWhenDikizLooked() {
        let fake = FakeUpdater()
        let model = UpdatesModel(updater: fake)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        #expect(model.statusLine(formatter: formatter) == "Not checked for updates yet.")
        fake.session(true)
        #expect(model.statusLine(formatter: formatter) == "Checking for updates…")
        fake.session(false, checkedAt: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(model.statusLine(formatter: formatter) == "Last checked for updates on 2027-01-15 08:00.")
    }

    // MARK: About

    /// A copy with an updater shows the Updates group in About, under the hero's sentences and above the third-party
    /// software: the switch, Check Now and the line beside it; both controls do what they say. General has no Updates
    /// group: it stands whole at the first size (`generalFitsTheFirstSize`).
    @Test func aboutShowsTheUpdatesGroup() throws {
        let fake = FakeUpdater()
        let models = SettingsWindowModels.inMemory(notices: try AboutSectionTests.notices(), updates: UpdatesModel(updater: fake))
        let (view, window) = WindowTest.window(.about, models: models)
        defer { window.close() }
        let toggle = try #require(WindowTest.control(L10n.text(.updatesAutomatic), in: view))
        let button = try #require(WindowTest.control(L10n.text(.updatesCheckNow), in: view))
        let texts = view.textFramesForTesting()
        let privacy = try #require(texts[L10n.text(.aboutPrivacy)])
        let line = try #require(texts[L10n.text(.updatesNeverChecked)])
        let thirdParty = try #require(texts[L10n.text(.thirdPartyHeader)])
        #expect(privacy.maxY < toggle.minY && toggle.maxY < button.minY, "under the hero: \(privacy) \(toggle) \(button)")
        #expect(button.maxY < thirdParty.minY && line.maxY < thirdParty.minY, "above the notices: \(button) \(line) \(thirdParty)")
        #expect(abs(line.midY - button.midY) <= 8 && line.minX > button.maxX, "the line beside Check Now: \(button) \(line)")

        for label in [L10n.text(.updatesCheckNow), L10n.text(.updatesAutomatic)] {
            let control = try #require(view.focusOrder().first { $0.accessibilityLabel() == label }, "\(label)")
            #expect(control.accessibilityPerformPress(), "\(label)")
            WindowTest.settle(view)
        }
        #expect(fake.calls == ["check", "automatic false"])

        let (general, generalWindow) = WindowTest.window(.general, models: .inMemory(updates: UpdatesModel(updater: FakeUpdater())))
        defer { generalWindow.close() }
        #expect(WindowTest.control(L10n.text(.updatesAutomatic), in: general) == nil)
        #expect(WindowTest.control(L10n.text(.updatesCheckNow), in: general) == nil)
    }

    /// Debug builds, test runs and `--no-updates`: no Updates group, nothing that would check.
    @Test func aboutHasNoUpdatesGroupWithoutAnUpdater() {
        let (view, window) = WindowTest.window(.about, models: .inMemory(updates: .off("test")))
        defer { window.close() }
        #expect(WindowTest.control(L10n.text(.updatesAutomatic), in: view) == nil)
        #expect(WindowTest.control(L10n.text(.updatesCheckNow), in: view) == nil)
        #expect(view.textFramesForTesting()[L10n.text(.updatesHeader)] == nil)
        #expect(view.textFramesForTesting()[L10n.text(.aboutPrivacy)] != nil)
    }

    /// The app menu's item is there only with an updater.
    @Test func theMenuItemIsThereOnlyWithAnUpdater() {
        func size(_ model: UpdatesModel) -> CGSize {
            let host = NSHostingView(rootView: CheckForUpdatesCommand(updates: model))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        #expect(size(UpdatesModel(updater: FakeUpdater())).width > 0)
        #expect(size(.off("test")) == .zero)
    }

    // MARK: the project

    /// Sparkle is pinned exactly (Zembil's version) and linked into the app alone; no module of the package imports it.
    @Test func sparkleIsTheAppsAlone() throws {
        let root = SourceTree.repoRoot
        let spec = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        #expect(Notices.specPins(spec, url: "https://github.com/sparkle-project/Sparkle", version: "2.11.0"))
        let app = try String(contentsOf: root.appendingPathComponent("App/target.yml"), encoding: .utf8)
        #expect(app.contains("      - package: Sparkle\n        product: Sparkle\n"))
        let extensions = root.appendingPathComponent("Extensions")
        for name in try FileManager.default.contentsOfDirectory(atPath: extensions.path) {
            let target = extensions.appendingPathComponent("\(name)/target.yml")
            guard let text = try? String(contentsOf: target, encoding: .utf8) else { continue }
            #expect(!text.contains("Sparkle"), "\(name)")
        }
        let sources = SourceTree.packageRoot.appendingPathComponent("Sources")
        let walker = try #require(FileManager.default.enumerator(atPath: sources.path))
        let swiftFiles = walker.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }
        for file in swiftFiles {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            #expect(!text.contains("import Sparkle"), "\(file)")
        }
    }
}

/// Dikiz's permanent identity: `works.halil.dikiz`, its extensions under it, the App Group, version 1.0.0.
@Suite struct IdentityTests {
    static let root = SourceTree.repoRoot
    /// The identity before 1.0.0, written in two parts so that this file does not name it.
    static let old = "works.halil." + "quicklook"

    @Test func theBrandIsWorksHalilDikiz() {
        #expect(Brand.bundlePrefix == "works.halil.dikiz")
        #expect(Brand.appGroup == "3XSUL2TZW6.works.halil.dikiz")
        #expect(Brand.logSubsystem == "works.halil.dikiz")
        #expect(Appex.codePreview.bundleIdentifier == "works.halil.dikiz.code.preview")
    }

    /// The app is `works.halil.dikiz`, every extension `works.halil.dikiz.<family>.<kind>`, and every one of them carries
    /// the App Group.
    @Test func everyTargetIsUnderTheBundleId() throws {
        let app = try String(contentsOf: Self.root.appendingPathComponent("App/target.yml"), encoding: .utf8)
        #expect(app.contains("PRODUCT_BUNDLE_IDENTIFIER: works.halil.dikiz\n"))
        let spec = try String(contentsOf: Self.root.appendingPathComponent("project.yml"), encoding: .utf8)
        #expect(spec.contains("bundleIdPrefix: works.halil.dikiz\n"))
        var entitlements = [Self.root.appendingPathComponent("App/Dikiz.entitlements")]
        let extensions = Self.root.appendingPathComponent("Extensions")
        var count = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: extensions.path).sorted() {
            guard let target = try? String(contentsOf: extensions.appendingPathComponent("\(name)/target.yml"), encoding: .utf8) else { continue }
            count += 1
            let id = target.split(separator: "\n").first { $0.contains("PRODUCT_BUNDLE_IDENTIFIER:") }.map(String.init) ?? ""
            #expect(id.contains("works.halil.dikiz."), "\(name): \(id)")
            entitlements.append(extensions.appendingPathComponent("\(name)/\(name).entitlements"))
        }
        #expect(count == 16)
        for url in entitlements {
            let plist = try #require(NSDictionary(contentsOf: url) as? [String: Any], "\(url.lastPathComponent)")
            #expect((plist["com.apple.security.application-groups"] as? [String]) == [Brand.appGroup], "\(url.lastPathComponent)")
        }
    }

    /// Nothing that builds, runs or tests Dikiz names the identity from before 1.0.0 (no migration).
    @Test func theOldIdentityIsGone() throws {
        var offenders: [String] = []
        let folders = ["App", "Extensions", "Catalog", "Config", "scripts", "Packages/DikizKit/Sources", "Packages/DikizKit/Tests"]
        let skipped: Set<String> = [".build"]
        for folder in folders {
            let base = Self.root.appendingPathComponent(folder)
            guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for case let url as URL in walker {
                if skipped.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let data = try? Data(contentsOf: url) else { continue }
                if data.range(of: Data(Self.old.utf8)) != nil { offenders.append(url.path) }
            }
        }
        for file in ["project.yml", "README.md"] {
            let text = try String(contentsOf: Self.root.appendingPathComponent(file), encoding: .utf8)
            if text.contains(Self.old) { offenders.append(file) }
        }
        #expect(offenders.isEmpty, "\(offenders.joined(separator: "\n"))")
    }

    /// 1.0.0; a local build's number is a plain number (a release passes the UTC minute, scripts/release/build-number.sh).
    @Test func theVersionIs100() throws {
        let config = try String(contentsOf: Self.root.appendingPathComponent("Config/Base.xcconfig"), encoding: .utf8)
        func value(_ key: String) -> String? {
            config.split(separator: "\n").first { $0.hasPrefix("\(key) = ") }.map { String($0.dropFirst(key.count + 3)).trimmingCharacters(in: .whitespaces) }
        }
        #expect(value("MARKETING_VERSION") == "1.0.0")
        let build = try #require(value("CURRENT_PROJECT_VERSION"))
        #expect(!build.isEmpty && build.allSatisfy(\.isNumber) && build.count < 12, "\(build)")
    }
}
