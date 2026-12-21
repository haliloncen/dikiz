import AppKit
import Core
import os
@preconcurrency import Sparkle

/// Sparkle 2 behind `Updater` (docs/updates.md), through its standard controller: the standard window for everything it
/// has to say (an update found, its notes, the download, Install and Relaunch), the defaults from App/Info.plist (a check
/// once a day, downloaded in the background, installed when Dikiz quits), the user's own choice in Sparkle's user
/// defaults. Dikiz is not sandboxed, so Sparkle installs without its XPC services.
///
/// Made only when `UpdateMode` is on (`AppUpdates.make`): debug builds, test runs and `--no-updates` never create it.
@MainActor
final class SparkleUpdater: NSObject, Updater {
    private(set) var state = UpdateState(isEnabled: true) { didSet { if state != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private var controller: SPUStandardUpdaterController?
    private var observations: [NSKeyValueObservation] = []
    private nonisolated static let log = Logger(subsystem: Brand.logSubsystem, category: "updates")

    func start() {
        guard controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        let updater = controller.updater
        do {
            try updater.start()
            Self.log.info("updates: feed \(updater.feedURL?.absoluteString ?? "-", privacy: .public), automatic checks=\(updater.automaticallyChecksForUpdates)")
        } catch {
            // Logged, never an alert: Dikiz still does its work without updates.
            Self.log.error("updates: Sparkle did not start: \(error.localizedDescription, privacy: .public)")
            state.isEnabled = false
            return
        }
        observe(updater, \.canCheckForUpdates)
        observe(updater, \.sessionInProgress)
        observe(updater, \.automaticallyChecksForUpdates)
        observe(updater, \.lastUpdateCheckDate)
        refresh()
    }

    private func observe<Value>(_ updater: SPUUpdater, _ path: KeyPath<SPUUpdater, Value>) {
        observations.append(updater.observe(path, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        })
    }

    private func refresh() {
        guard let updater = controller?.updater else { return }
        state.canCheck = state.isEnabled && updater.canCheckForUpdates
        state.isChecking = updater.sessionInProgress
        state.lastCheck = updater.lastUpdateCheckDate
        state.automaticChecks = updater.automaticallyChecksForUpdates
    }

    func checkForUpdates() {
        guard let controller, state.isEnabled else { return }
        Self.log.info("updates: check (asked)")
        controller.checkForUpdates(nil)
    }

    func setAutomaticChecks(_ on: Bool) {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = on
        Self.log.info("updates: automatic checks=\(updater.automaticallyChecksForUpdates)")
        refresh()
    }
}

extension SparkleUpdater: SPUUpdaterDelegate {
    /// App/Info.plist sets `SUEnableAutomaticChecks`: Sparkle never asks for permission at the second launch.
    nonisolated func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        // Sparkle has written the check down: the last-check line follows.
        MainActor.assumeIsolated { refresh() }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        Self.log.info("updates: stopped: \(error.localizedDescription, privacy: .public)")
    }
}

/// The app's updater: Sparkle when `UpdateMode` says so, else one that never runs.
enum AppUpdates {
    @MainActor
    static func make() -> UpdatesModel {
        #if DEBUG
        let debugBuild = true
        #else
        let debugBuild = false
        #endif
        let mode = UpdateMode.resolve(debugBuild: debugBuild, arguments: CommandLine.arguments,
                                      environment: ProcessInfo.processInfo.environment, info: Bundle.main.infoDictionary)
        switch mode {
        case .on:
            return UpdatesModel(updater: SparkleUpdater())
        case let .off(reason):
            let log = Logger(subsystem: Brand.logSubsystem, category: "updates")
            return UpdatesModel(updater: DisabledUpdater(reason: reason, log: { line in log.info("\(line, privacy: .public)") }))
        }
    }
}
