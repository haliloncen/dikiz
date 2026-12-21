// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Sources/UpdateKit/Updater.swift and UpdateConfiguration.swift (UpdateMode). Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: one channel (the release feed), no development feed, island notice or Restart Now: Sparkle's
// standard window says everything; the updater is off in debug builds, test runs and with `--no-updates`; the switch is
// "Check for updates automatically"; `UpdatesModel` carries the state to the About pane and the app menu.
import Combine
import Foundation

/// The Info.plist keys of the updater: all Sparkle's own (App/Info.plist).
public enum UpdateInfoKey {
    public static let feedURL = "SUFeedURL"
    public static let publicKey = "SUPublicEDKey"
    public static let automaticChecks = "SUEnableAutomaticChecks"
    public static let automaticallyUpdate = "SUAutomaticallyUpdate"
    public static let checkInterval = "SUScheduledCheckInterval"
    public static let verifyBeforeExtraction = "SUVerifyUpdateBeforeExtraction"
}

/// What a release build of Dikiz checks: the appcast on the site, signed for this key. App/Info.plist
/// carries the same values (UpdatesConfigurationTests), so a build that lost them has no updater.
public enum UpdateConfiguration {
    /// The appcast of the release GitHub marks Latest, served by the site (docs/updates.md).
    public static let feed = URL(string: "https://dikiz.halil.works/appcast.xml")!
    /// The EdDSA public key every update must be signed for; its private half is in the owner's login keychain, account
    /// `works.halil.dikiz` (never in the repository).
    public static let publicKey = "Awti9INe1Gvije4u5DICl7hPMh7ldSKQMHo2SMJFYqg="
    /// Sparkle's scheduled check: once a day.
    public static let checkInterval = 86400
}

/// Whether this process runs the updater at all.
public enum UpdateMode: Equatable, Sendable {
    case on
    /// Why not, for the log.
    case off(String)

    /// Starts Dikiz without the updater: no Sparkle object, no check, no connection, no menu item, no Updates group.
    public static let noUpdatesArgument = "--no-updates"

    /// Debug builds, test runs (XCTest in the process or its environment) and `--no-updates` never check, download or
    /// open a connection; a build without an https feed or without a public key has nothing to check.
    public static func resolve(debugBuild: Bool, arguments: [String], environment: [String: String], info: [String: Any]?,
                               testRun: Bool = UpdateMode.isTestRun) -> UpdateMode {
        // Reasons for the log.
        if debugBuild { return .off("debug build") }
        if arguments.contains(noUpdatesArgument) { return .off("\(noUpdatesArgument)") }
        if testRun || environment.keys.contains(where: { $0.hasPrefix("XCTest") }) { return .off("test run") }
        guard let info else { return .off("no Info.plist") }
        guard let feed = (info[UpdateInfoKey.feedURL] as? String).flatMap(URL.init(string:)), feed.scheme == "https" else {
            return .off("no https feed in this build")
        }
        guard let key = info[UpdateInfoKey.publicKey] as? String, Data(base64Encoded: key)?.count == 32 else {
            return .off("no public key in this build")
        }
        return .on
    }

    /// XCTest is loaded: `swift test`, `xcodebuild test`.
    public static var isTestRun: Bool { NSClassFromString("XCTestCase") != nil }

    public var isOn: Bool { if case .on = self { true } else { false } }
}

/// The updater as the app sees it.
public struct UpdateState: Equatable, Sendable {
    /// False in debug builds, test runs and with `--no-updates`: nothing checks, nothing is shown.
    public var isEnabled: Bool
    /// "Check Now" / "Check for Updates…" may be chosen now (Sparkle's `canCheckForUpdates`).
    public var canCheck: Bool
    /// Sparkle has a session open: a check, a download, or a found update waiting in its window.
    public var isChecking: Bool
    /// The last check that reached the feed; nil before the first.
    public var lastCheck: Date?
    /// "Check for updates automatically": Sparkle's own `SUEnableAutomaticChecks`.
    public var automaticChecks: Bool

    public init(isEnabled: Bool, canCheck: Bool = false, isChecking: Bool = false, lastCheck: Date? = nil, automaticChecks: Bool = true) {
        self.isEnabled = isEnabled
        self.canCheck = canCheck
        self.isChecking = isChecking
        self.lastCheck = lastCheck
        self.automaticChecks = automaticChecks
    }

    public static let disabled = UpdateState(isEnabled: false)
}

/// The updater behind a protocol, so that tests, pictures and debug builds use one that never touches Sparkle or the
/// network. The app's Sparkle adapter is App/Sources/Updates/SparkleUpdater.swift (the app target alone links Sparkle).
@MainActor
public protocol Updater: AnyObject {
    var state: UpdateState { get }
    /// Any part of `state` changed.
    var onChange: (() -> Void)? { get set }
    /// Starts Sparkle's schedule (the daily check). Nothing before this.
    func start()
    /// "Check Now" / "Check for Updates…": the user asked, so Sparkle's own window shows what it finds.
    func checkForUpdates()
    func setAutomaticChecks(_ on: Bool)
}

/// The updater of debug builds, test runs and `--no-updates`: no Sparkle object, no check, no connection.
@MainActor
public final class DisabledUpdater: Updater {
    public let reason: String
    public let state = UpdateState.disabled
    public var onChange: (() -> Void)?
    public var log: ((String) -> Void)?

    public init(reason: String, log: ((String) -> Void)? = nil) {
        self.reason = reason
        self.log = log
    }

    // Log lines.
    public func start() { log?("updates: off (\(reason))") }
    public func checkForUpdates() { log?("updates: off (\(reason)), no check") }
    public func setAutomaticChecks(_ on: Bool) { log?("updates: off (\(reason)), automatic checks=\(on) not stored") }
}

/// A stand-in for tests and pictures: records what it was asked and lets the test say what Sparkle would have done.
@MainActor
public final class FakeUpdater: Updater {
    public private(set) var state: UpdateState { didSet { if state != oldValue { onChange?() } } }
    public var onChange: (() -> Void)?
    public private(set) var calls: [String] = []

    public init(state: UpdateState = UpdateState(isEnabled: true, canCheck: true)) {
        self.state = state
    }

    public func start() { calls.append("start") }
    public func checkForUpdates() { calls.append("check") }
    public func setAutomaticChecks(_ on: Bool) {
        calls.append("automatic \(on)")
        state.automaticChecks = on
    }

    /// Sparkle's session opens (a check runs) or closes, with the time it wrote down.
    public func session(_ open: Bool, checkedAt date: Date? = nil) {
        state.isChecking = open
        state.canCheck = !open
        if let date { state.lastCheck = date }
    }
}

/// The updater's state for SwiftUI: the About pane's Updates group and the app menu's "Check for Updates…" follow it.
@MainActor
public final class UpdatesModel: ObservableObject {
    public let updater: any Updater
    @Published public private(set) var state: UpdateState

    public init(updater: any Updater) {
        self.updater = updater
        state = updater.state
        updater.onChange = { [weak self] in
            guard let self else { return }
            if state != self.updater.state { state = self.updater.state }
        }
    }

    /// An updater that never runs (no Sparkle, nothing shown).
    public static func off(_ reason: String) -> UpdatesModel { UpdatesModel(updater: DisabledUpdater(reason: reason)) }

    public func start() { updater.start() }

    /// "Check Now", "Check for Updates…": Sparkle's window answers.
    public func checkNow() {
        guard state.isEnabled, state.canCheck else { return }
        updater.checkForUpdates()
    }

    public func setAutomaticChecks(_ on: Bool) {
        guard state.isEnabled else { return }
        updater.setAutomaticChecks(on)
    }

    /// The line under Check Now: what runs, or when Dikiz last looked.
    public func statusLine(formatter: DateFormatter = QuickLookMaintenance.dateFormatter) -> String {
        if state.isChecking { return L10n.text(.updatesChecking) }
        guard let last = state.lastCheck else { return L10n.text(.updatesNeverChecked) }
        return L10n.format(.updatesLastChecked, formatter.string(from: last))
    }
}
