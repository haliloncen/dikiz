import AppKit
import Core
import Testing
@testable import DikizHost

/// General: it stands whole at the first size, as every Zembil section but About does,
/// and each of its controls writes what it says, to the store and to the shared settings on disk, or runs its tool.
@MainActor @Suite(.english) struct GeneralSectionTests {
    /// Maintenance over the fake tools (nothing of this Mac runs), as the app has it.
    static func maintenance(_ runner: FakeRunner, _ tmp: TempDefaults) -> QuickLookMaintenance {
        let m = QuickLookMaintenance(runner: runner, defaults: tmp.defaults, version: "1.0.0 (7)")
        m.registrationDelay = 0.01
        m.registrationAttempts = 3
        return m
    }

    /// General as it stands at its tallest in daily use: right after the first launch (the 3D switch's state line and
    /// the note that Dikiz took the 3D previews, when that is the default) and after a refresh (its status line).
    static func firstLaunch(_ tmp: TempDefaults, _ runner: FakeRunner) async -> SettingsWindowModels {
        let m = maintenance(runner, tmp)
        await m.launch()
        await m.refreshNow()
        return SettingsWindowModels(store: SettingsStore(defaults: tmp.defaults, appGroupAvailable: true), maintenance: m,
                                    tryModel: TryFileModel(), diagnostics: DiagnosticsModel(), notices: nil)
    }

    /// The pane's lower margin, and the fade above it, at the first size.
    static let fold = WindowTest.paneBottom() - SettingsWindowMetrics.fade

    /// At 820 × 600 General needs no scrolling (the scroll view says so, and its lowest control ends above the fade at
    /// the lower edge, 580), every control inside the column, in English, Turkish and the pseudo language: at rest (no
    /// tool has run) and as it stands after the first launch and a refresh. The twin of Zembil's
    /// `generalFitsTheFirstSize`.
    @Test(arguments: Languages.all) func generalFitsTheFirstSize(language code: String) async throws {
        let tmp = TempDefaults(), runner = FakeRunner()
        let launched = await Self.firstLaunch(tmp, runner)
        #expect(launched.maintenance.hydraStateLine != nil && launched.maintenance.lastRefresh != nil)
        try Languages.speaking(code) {
            for (state, models) in [("at rest", SettingsWindowModels.inMemory()), ("after the first launch", launched)] {
                let (view, window) = WindowTest.window(.general, models: models)
                defer { window.close() }
                let note: Comment = "\(code) \(state)"
                let controls = WindowTest.paneControls(view)
                let lowest = controls.map(\.frame.maxY).max() ?? 0
                print("General \(code) \(state): lowest control \(lowest) of \(Self.fold), page \(view.nav.pageHeight)")
                #expect(!view.nav.paneScrolls, note)
                #expect(lowest <= Self.fold, "\(note): lowest \(lowest) under \(Self.fold)")
                let width = SettingsWindowMetrics.defaultSize.width
                let left = SettingsWindowMetrics.columnLeft(window: width), column = SettingsWindowMetrics.contentWidth(window: width)
                for (label, frame) in controls {
                    #expect(frame.minX >= left - 1 && frame.maxX <= left + column + 1, "\(note): \(label) \(frame)")
                }
                // Restore Defaults is the lowest control: nothing hides under the footer.
                let restore = try #require(WindowTest.control(L10n.text(.restoreDefaults), in: view), note)
                #expect(restore.maxY == lowest, "\(note): \(restore)")
            }
        }
    }

    /// Each control writes its own setting and nothing else, to the store and to the shared settings on disk; Restore
    /// Defaults brings them all back; the prominent button opens System Settings; Refresh and the 3D switch run their
    /// tools (fakes). A closure that wrote the wrong key (line numbers for the .env mask) would fail here.
    @Test func generalControlsReachTheStore() async throws {
        let tmp = TempDefaults(), runner = FakeRunner()
        let maintenance = Self.maintenance(runner, tmp)
        await maintenance.launch() // as the app starts: the 3D switch's state matches its election
        var models = SettingsWindowModels(store: SettingsStore(defaults: tmp.defaults, appGroupAvailable: true), maintenance: maintenance,
                                          tryModel: TryFileModel(), diagnostics: DiagnosticsModel(), notices: nil)
        var opened = 0
        models.openExtensionsSettings = { opened += 1 }
        let store = models.store
        let (view, window) = WindowTest.window(.general, models: models)
        defer { window.close() }

        /// A control by its name, in this suite's language: no other window test turns the run loop while this one waits
        /// for its tools (`WindowTurn`).
        func control(_ key: Str) throws -> PointerSurfaceView {
            try #require(view.focusOrder().first { $0.accessibilityLabel() == L10n.text(key) },
                         "\(key) not in \(view.focusOrder().map { $0.accessibilityLabel() ?? "" })")
        }
        /// Presses a control as VoiceOver does.
        func press(_ key: Str) throws {
            let surface = try control(key)
            #expect(surface.accessibilityPerformPress(), "\(key)")
        }
        /// Runs `act`, then checks that the settings are `expected` in the store and on disk.
        func expect(_ expected: SharedSettings, after what: String, _ act: () throws -> Void) throws {
            try act()
            WindowTest.settle(view)
            #expect(store.settings == expected, "\(what): store")
            #expect(SharedSettings.load(from: tmp.defaults) == expected, "\(what): disk")
        }
        var want = SharedSettings()
        #expect(store.settings == want)

        // Theme: the segments' choices, as VoiceOver presses them.
        let theme = try control(.themeLabel)
        let choices = try #require(theme.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(choices.count == SharedSettings.Theme.allCases.count)
        want.theme = .dark
        try expect(want, after: "theme") { _ = #expect(choices[2].accessibilityPerformPress()) }

        // The code font size: one step up, as VoiceOver's increment does.
        let size = try control(.fontSizeLabel)
        want.codeFontSize = SharedSettings().codeFontSize + 1
        try expect(want, after: "font size") { _ = #expect(size.accessibilityPerformIncrement()) }

        want.showLineNumbers.toggle()
        try expect(want, after: "line numbers") { try press(.lineNumbers) }
        want.showPreviewFooter.toggle()
        try expect(want, after: "Dikiz bar") { try press(.previewFooter) }
        #expect(try control(.previewFooter).accessibilityHelp() == L10n.text(.previewFooterFootnote))
        want.maskEnvValues.toggle()
        try expect(want, after: ".env mask") { try press(.maskEnv) }
        want.plainThumbnailsEnabled.toggle()
        try expect(want, after: "plain thumbnails") { try press(.plainThumbnails) }

        // Restore Defaults: everything back.
        try expect(SharedSettings(), after: "Restore Defaults") { try press(.restoreDefaults) }

        // The prominent button: System Settings, once.
        try press(.openSystemSettings)
        #expect(opened == 1)

        // Refresh Quick Look: the agent restarted and the cache reset (fakes).
        let ran = runner.calls.count
        func since() -> ArraySlice<String> { runner.calls.dropFirst(ran) }
        try press(.refreshQuickLook)
        try await Self.until("refresh") { since().contains(QuickLookMaintenanceTests.reset) && !maintenance.isRefreshing }
        #expect(since().contains(QuickLookMaintenanceTests.kill) && since().contains(QuickLookMaintenanceTests.reset), "\(since())")
        #expect(maintenance.lastRefresh?.succeeded == true)

        // The 3D switch: its election through pluginkit, both ways, and the user's choice stored. It is off while a check
        // runs (General checks the state when it appears).
        func ready(_ what: String) async throws {
            try await Self.until(what) { !maintenance.hydraBusy }
            WindowTest.settle(view)
            #expect(try control(.hydraToggle).isAccessibilityEnabled(), "\(what)")
        }
        try await ready("3D switch ready")
        let before = maintenance.hydraWanted
        try press(.hydraToggle)
        let election = before ? QuickLookMaintenanceTests.restore : QuickLookMaintenanceTests.ignore
        try await Self.until("3D switch") { runner.calls.contains(election) && !maintenance.hydraBusy }
        #expect(maintenance.hydraWanted == !before)
        #expect(tmp.defaults.object(forKey: QuickLookMaintenance.Key.hydraChoice) as? Bool == !before)
        try await ready("3D switch ready again")
        try press(.hydraToggle)
        let back = before ? QuickLookMaintenanceTests.ignore : QuickLookMaintenanceTests.restore
        try await Self.until("3D switch back") { runner.calls.dropFirst(runner.calls.lastIndex(of: election) ?? 0).contains(back) && !maintenance.hydraBusy }
        #expect(maintenance.hydraWanted == before)
        // None of that touched the shared settings.
        #expect(SharedSettings.load(from: tmp.defaults) == SharedSettings())
    }

    /// Waits (at most 5 s) for the fakes to have run.
    static func until(_ what: String, _ done: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 100 where !done() { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(done(), "\(what): the tool did not run in 5 s")
    }
}
