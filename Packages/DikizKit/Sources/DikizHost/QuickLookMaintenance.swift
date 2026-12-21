import Core
import Foundation

// MARK: - Running system tools

/// What one external command did.
public struct CommandResult: Sendable, Equatable {
    /// Exit status; nil when the command did not run to the end (could not launch, timed out).
    public var status: Int32?
    public var output: String
    /// Standard error, or why the command did not run.
    public var error: String
    /// The command was stopped because it overstayed its timeout.
    public var timedOut: Bool

    public init(status: Int32?, output: String = "", error: String = "", timedOut: Bool = false) {
        self.status = status; self.output = output; self.error = error; self.timedOut = timedOut
    }

    public var succeeded: Bool { status == 0 }

    /// One line for the UI: the first line of stderr, else the exit status.
    public var problem: String {
        let first = error.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        if !first.isEmpty { return first }
        return status.map { "exit \($0)" } ?? "did not finish"
    }
}

/// Runs a tool and waits for it. Blocking: call it through `ToolQueue`. Injectable for tests.
public protocol CommandRunning: Sendable {
    func run(_ tool: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult
}

/// The real tools (`ProcessRunner.execute`: both pipes drained, SIGTERM then SIGKILL on timeout).
public struct SystemCommandRunner: CommandRunning {
    public init() {}

    public func run(_ tool: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult {
        ProcessRunner.execute(tool, arguments, timeout: timeout)
    }
}

/// Where one of our extensions stands in pluginkit.
public enum ExtensionRegistration: Equatable, Sendable {
    /// Listed and not turned off (any of its copies).
    case enabled
    /// Listed, and turned off in System Settings (`-` election).
    case disabled
    /// Not listed: not discovered yet (first launch from a new place) or not installed.
    case missing
    case unreadable(String)
}

// MARK: - Quick Look refresh

/// Restarts the thumbnail agent and clears the thumbnail cache.
///
/// `com.apple.quicklook.ThumbnailsAgent` remembers, per type, which provider it picked while the process
/// lives; `qlmanage -r` does not reset that and the agent ignores SIGTERM. A SIGKILL'd agent is started again
/// by launchd on the next request, and a fresh agent picks Dikiz for the types it claims (macOS 27.3:
/// 63 of 77 thumbnails Apple had drawn moved to Dikiz). `qlmanage -r cache` drops the cached Apple
/// thumbnails of existing files. Same user, no root, not possible from a sandboxed app.
public enum QuickLookRefresh {
    public static let agentName = "com.apple.quicklook.ThumbnailsAgent"
    public static let killall = "/usr/bin/killall"
    public static let qlmanage = "/usr/bin/qlmanage"
    public static let pluginkit = "/usr/bin/pluginkit"
    public static let killAgentArguments = ["-9", agentName]
    public static let resetCacheArguments = ["-r", "cache"]
    static let timeout: TimeInterval = 15
    /// Failed automatic refreshes of one version before the app stops trying on launch (each one clears the
    /// whole thumbnail cache). The button always works and the status line keeps the last problem.
    public static let maxAutomaticFailures = 2

    public enum Trigger: String, Codable, Sendable { case firstLaunch, button }

    /// What a refresh did (kept in the app's own defaults for the status line).
    public struct Record: Codable, Equatable, Sendable {
        public var date: Date
        public var trigger: Trigger
        public var version: String
        /// The agent was killed, or was not running (launchd starts a fresh one on demand).
        public var agentRestarted: Bool
        public var agentWasRunning: Bool
        public var cacheCleared: Bool
        public var problems: [String]

        public var succeeded: Bool { agentRestarted && cacheCleared }
    }

    /// Runs both steps (blocking).
    public static func run(trigger: Trigger, version: String, runner: CommandRunning, now: Date = Date()) -> Record {
        var problems: [String] = []
        let kill = runner.run(killall, killAgentArguments, timeout: timeout)
        // killall exits 1 and says so when nothing matched: the agent was not running, nothing to forget.
        let notRunning = kill.status == 1 && (kill.error + kill.output).contains("No matching processes")
        let restarted = kill.succeeded || notRunning
        if !restarted { problems.append("killall: \(kill.problem)") }
        let reset = runner.run(qlmanage, resetCacheArguments, timeout: timeout)
        if !reset.succeeded { problems.append("qlmanage: \(reset.problem)") }
        return Record(date: now, trigger: trigger, version: version, agentRestarted: restarted, agentWasRunning: kill.succeeded,
                      cacheCleared: reset.succeeded, problems: problems)
    }

    /// `pluginkit -m -v -i <id>` for one of our extensions (read-only). Right after a copy to /Applications the
    /// discovery may lag.
    public static func registration(of appex: Appex, runner: CommandRunning) -> ExtensionRegistration {
        let id = appex.bundleIdentifier
        let r = runner.run(pluginkit, ["-m", "-v", "-i", id], timeout: timeout)
        guard r.succeeded else { return .unreadable(r.problem) }
        let lines = PluginKitParser.parse(r.output).filter { $0.bundleID == id }
        if lines.isEmpty { return .missing }
        return lines.contains { $0.election != .disabled } ? .enabled : .disabled
    }

    /// Our thumbnail extension is listed and on: a fresh agent that asked before that would remember Apple again.
    public static func dikizThumbnailsRegistered(runner: CommandRunning) -> Bool {
        registration(of: .textThumbnail, runner: runner) == .enabled
    }
}

// MARK: - 3D takeover (Hydra)

/// Apple's Hydra preview extension claims STL, OBJ and PLY exactly, and Apple wins an exact tie, so
/// Dikiz's Print3DPreview only gets these previews once the user ignores Hydra's preview with pluginkit
/// (measured on macOS 27.3; USD files then go to Apple's SceneKit viewer, .usdz stays with RealityKit;
/// MaterialX and Alembic were not measured). Per user, undone with `-e default`; it outlives the app, so the
/// switch has to be off before Dikiz is deleted (README, "Uninstall"). Thumbnails do not change: the agent
/// ignores elections for Apple's extensions.
public enum HydraTakeover {
    /// On by default, in line with claiming every type Dikiz shows better: Apple's 3D preview is turned
    /// off and Dikiz previews STL/OBJ/PLY without a question first. While the user has not chosen, every launch
    /// applies it as `checkHydra(atLaunch:)` describes: only while Print3DPreview is listed and on, never again
    /// once Hydra came back on after Dikiz had ignored it (recorded as the user's OFF), and given back when
    /// Print3DPreview disappears. The General pane shows `hydraAppliedAtLaunch` after an automatic apply, and
    /// switching it off always gives the previews back (`setHydraTakeover(false)`).
    public static let enabledByDefault = true

    public static var bundleID: String { AppleQuickLookLists.current.hydraPreviewBundleID }
    public static let readArguments = ["-m", "-v", "-i"]
    /// The extension that gets the previews once Hydra's is ignored.
    public static let dikizAppex = Appex.print3DPreview

    public enum Election: String, Sendable { case ignore, `default` }

    public enum State: Equatable, Sendable {
        /// Hydra is on: Apple previews STL/OBJ/PLY.
        case apple
        /// Hydra's preview is ignored: Dikiz previews them.
        case ignored
        /// No Hydra preview extension on this system.
        case missing
        case unreadable(String)

        /// Quick Look sends STL/OBJ/PLY previews to Dikiz (no Apple extension claims them).
        public var dikizPreviews: Bool { self == .ignored || self == .missing }
    }

    /// `pluginkit -m -v -i <id>`: a leading "-" is the ignore election.
    public static func state(from r: CommandResult) -> State {
        guard r.succeeded else { return .unreadable(r.problem) }
        guard let line = PluginKitParser.parse(r.output).first(where: { $0.bundleID == bundleID }) else { return .missing }
        return line.election == .disabled ? .ignored : .apple
    }

    public static func read(runner: CommandRunning) -> State {
        state(from: runner.run(QuickLookRefresh.pluginkit, readArguments + [bundleID], timeout: QuickLookRefresh.timeout))
    }

    public static func elect(_ e: Election, runner: CommandRunning) -> CommandResult {
        runner.run(QuickLookRefresh.pluginkit, ["-e", e.rawValue, "-i", bundleID], timeout: QuickLookRefresh.timeout)
    }
}

// MARK: - App model

/// The app's Quick Look upkeep: the refresh on the first launch of each version, the "Refresh Quick Look"
/// button and the 3D takeover switch. Everything it remembers lives in the app's own defaults (not the
/// App Group: the extensions never need it). Every tool runs on `ToolQueue`, never on the main thread.
@MainActor
public final class QuickLookMaintenance: ObservableObject {
    public enum HydraNote: Equatable, Sendable {
        /// The switch is on; Dikiz ignored Hydra when it started (it had been waiting for Print3DPreview).
        case appliedAtLaunch
        /// Hydra came back on after Dikiz had ignored it (`pluginkit -e default`, a macOS update): Dikiz does
        /// not override that and turned its switch off.
        case turnedBackOn
        /// The switch is off: Dikiz gave back what it had taken.
        case restored
        /// Print3DPreview is missing or turned off: Dikiz gave the previews back so the files keep a preview.
        case restoredWithoutPrint3D
        /// The switch is on, but Print3DPreview is missing or turned off: Hydra stays on.
        case waitsForPrint3D
        case failed(String)
    }

    @Published public private(set) var isRefreshing = false
    @Published public private(set) var lastRefresh: QuickLookRefresh.Record?
    /// First launch of this version, but our extensions were not registered yet: nothing was run.
    @Published public private(set) var refreshWaitsForRegistration = false
    @Published public private(set) var hydraState: HydraTakeover.State?
    /// Print3DPreview in pluginkit, read when it matters for the 3D takeover (nil: not read).
    @Published public private(set) var print3DRegistration: ExtensionRegistration?
    @Published public private(set) var hydraWanted: Bool
    @Published public private(set) var hydraBusy = false
    @Published public private(set) var hydraNote: HydraNote?

    /// nil: inert (tests, screenshots); nothing is ever run.
    let runner: CommandRunning?
    let defaults: UserDefaults?
    public let version: String
    /// How long the app waits for pluginkit to list one of our extensions.
    var registrationAttempts = 8
    var registrationDelay: TimeInterval = 2.5

    enum Key {
        static let refreshedVersion = "QuickLookRefresh.version"
        static let lastRefresh = "QuickLookRefresh.last"
        /// [version: failed automatic refreshes]; only the current version is kept.
        static let automaticFailures = "QuickLookRefresh.automaticFailures"
        static let hydraChoice = "HydraTakeover.choice"
        static let hydraAppliedByDikiz = "HydraTakeover.appliedByDikiz"
    }

    public init(runner: CommandRunning?, defaults: UserDefaults?, version: String) {
        self.runner = runner
        self.defaults = defaults
        self.version = version
        hydraWanted = (defaults?.object(forKey: Key.hydraChoice) as? Bool) ?? HydraTakeover.enabledByDefault
        if let data = defaults?.data(forKey: Key.lastRefresh) {
            lastRefresh = try? JSONDecoder().decode(QuickLookRefresh.Record.self, from: data)
        }
    }

    /// The running app: real tools, the app's own defaults, this bundle's version.
    public static let shared = QuickLookMaintenance(runner: SystemCommandRunner(), defaults: .standard, version: AppVersion.current)

    /// Runs nothing; for panes rendered outside the app.
    public static func inert() -> QuickLookMaintenance { QuickLookMaintenance(runner: nil, defaults: nil, version: "") }

    public var isLive: Bool { runner != nil }

    /// The user switched the takeover on or off themselves (else the default applies).
    public var hydraChoice: Bool? { defaults?.object(forKey: Key.hydraChoice) as? Bool }

    /// Dikiz itself ignored Hydra (the state before was `.apple`); only then does it give the previews back.
    var hydraAppliedByDikiz: Bool {
        get { defaults?.bool(forKey: Key.hydraAppliedByDikiz) ?? false }
        set { defaults?.set(newValue, forKey: Key.hydraAppliedByDikiz) }
    }

    /// Try a File: Quick Look sends STL/OBJ/PLY previews to Dikiz.
    public var stlPreviewsReachDikiz: Bool { hydraState?.dikizPreviews ?? false }

    /// Called once when the app has launched.
    public func launch() async {
        guard isLive else { return }
        await checkHydra(atLaunch: true)
        await refreshIfNewVersion()
    }

    /// Asks pluginkit about one of our extensions until `done` accepts the answer or the attempts run out.
    func pollRegistration(of appex: Appex, runner: CommandRunning,
                          until done: (ExtensionRegistration) -> Bool) async -> ExtensionRegistration {
        var last = ExtensionRegistration.missing
        let attempts = max(1, registrationAttempts)
        for i in 0..<attempts {
            last = await ToolQueue.run { QuickLookRefresh.registration(of: appex, runner: runner) }
            if done(last) { break }
            if i + 1 < attempts { try? await Task.sleep(nanoseconds: UInt64(registrationDelay * 1_000_000_000)) }
        }
        return last
    }

    // MARK: Refresh

    /// Failed automatic refreshes of this version so far.
    var automaticFailures: Int {
        get { (defaults?.dictionary(forKey: Key.automaticFailures)?[version] as? Int) ?? 0 }
        set { defaults?.set([version: newValue], forKey: Key.automaticFailures) }
    }

    /// The automatic refresh: once per installed version, after our extensions are registered; given up after
    /// `QuickLookRefresh.maxAutomaticFailures` failures (each run clears the whole thumbnail cache).
    public func refreshIfNewVersion() async {
        guard let runner, !isRefreshing, defaults?.string(forKey: Key.refreshedVersion) != version,
              automaticFailures < QuickLookRefresh.maxAutomaticFailures else { return }
        isRefreshing = true
        let registered = await pollRegistration(of: .textThumbnail, runner: runner) { $0 == .enabled } == .enabled
        isRefreshing = false
        guard registered else { refreshWaitsForRegistration = true; return }
        await refresh(trigger: .firstLaunch)
    }

    /// The "Refresh Quick Look" button.
    public func refreshNow() async { await refresh(trigger: .button) }

    func refresh(trigger: QuickLookRefresh.Trigger) async {
        guard let runner, !isRefreshing else { return }
        isRefreshing = true
        let version = version
        let record = await ToolQueue.run { QuickLookRefresh.run(trigger: trigger, version: version, runner: runner) }
        isRefreshing = false
        lastRefresh = record
        refreshWaitsForRegistration = false
        if let data = try? JSONEncoder().encode(record) { defaults?.set(data, forKey: Key.lastRefresh) }
        // The agent is the part that matters: a failed cache reset is reported but not retried.
        if record.agentRestarted {
            defaults?.set(version, forKey: Key.refreshedVersion)
        } else if trigger == .firstLaunch {
            automaticFailures += 1
        }
    }

    // MARK: 3D takeover

    /// Hydra calls run one after another (the pane reads the state while the launch check may run).
    private var hydraQueue: Task<Void, Never>?

    private func serially(_ body: @escaping @MainActor () async -> Void) async {
        let previous = hydraQueue
        let next = Task { @MainActor in
            await previous?.value
            self.hydraBusy = true
            await body()
            self.hydraBusy = false
        }
        hydraQueue = next
        await next.value
    }

    /// Reads Hydra's election (and Print3DPreview's, when Dikiz should be previewing). At launch it also applies
    /// the user's choice:
    /// - switch on, Hydra on and never ignored by Dikiz: ignored once Print3DPreview is listed and on, else
    ///   Hydra stays on and the pane says why;
    /// - Hydra on again after Dikiz had ignored it: someone turned it back on (`pluginkit -e default`, a macOS
    ///   update). Dikiz does not override that: its switch goes off;
    /// - Hydra ignored by Dikiz while the switch is off, or while Print3DPreview is missing or off: given back.
    /// Hydra ignored by someone else is left alone at launch. While the user has not chosen, the default
    /// (`HydraTakeover.enabledByDefault`, on) applies.
    public func checkHydra(atLaunch: Bool = false) async {
        guard let runner else { return }
        await serially { await self.checkHydra(atLaunch: atLaunch, runner: runner) }
    }

    private func checkHydra(atLaunch: Bool, runner: CommandRunning) async {
        let state = await ToolQueue.run { HydraTakeover.read(runner: runner) }
        hydraState = state
        guard atLaunch else {
            if state == .ignored { print3DRegistration = await readPrint3D(runner) }
            return
        }
        switch state {
        case .apple where hydraAppliedByDikiz:
            hydraAppliedByDikiz = false
            if hydraWanted {
                defaults?.set(false, forKey: Key.hydraChoice)
                hydraWanted = false
                hydraNote = .turnedBackOn
            }
        case .apple where hydraWanted:
            let p = await pollRegistration(of: HydraTakeover.dikizAppex, runner: runner) { $0 == .enabled || $0 == .disabled }
            print3DRegistration = p
            guard p == .enabled else { hydraNote = .waitsForPrint3D; return }
            if await elect(.ignore, runner: runner) { hydraNote = .appliedAtLaunch }
        case .ignored where hydraAppliedByDikiz:
            guard hydraWanted else {
                if await elect(.default, runner: runner) { hydraNote = .restored }
                return
            }
            let p = await pollRegistration(of: HydraTakeover.dikizAppex, runner: runner) { $0 == .enabled || $0 == .disabled }
            print3DRegistration = p
            if p == .missing || p == .disabled, await elect(.default, runner: runner) { hydraNote = .restoredWithoutPrint3D }
        case .ignored:
            print3DRegistration = await readPrint3D(runner)
        default:
            break
        }
    }

    private func readPrint3D(_ runner: CommandRunning) async -> ExtensionRegistration {
        await ToolQueue.run { QuickLookRefresh.registration(of: HydraTakeover.dikizAppex, runner: runner) }
    }

    /// The switch in General. Remembers the user's choice, then applies it: ON ignores Hydra only while it is on
    /// and Print3DPreview is listed and on; OFF gives the previews back to Apple whenever Hydra is ignored, also
    /// when Dikiz did not ignore it itself (by hand before the first launch, an older build): the user asked for
    /// Apple's preview, so `hydraAppliedByDikiz` does not matter here.
    public func setHydraTakeover(_ on: Bool) async {
        guard let runner else { return }
        defaults?.set(on, forKey: Key.hydraChoice)
        hydraWanted = on
        await serially {
            self.hydraNote = nil
            let state = await ToolQueue.run { HydraTakeover.read(runner: runner) }
            self.hydraState = state
            switch (on, state) {
            case (true, .apple):
                let p = await self.readPrint3D(runner)
                self.print3DRegistration = p
                guard p == .enabled else { self.hydraNote = .waitsForPrint3D; return }
                _ = await self.elect(.ignore, runner: runner)
            case (true, .ignored):
                // Already ignored, by Dikiz or by someone else; not marked as Dikiz's if it was not.
                self.print3DRegistration = await self.readPrint3D(runner)
            case (false, .ignored):
                // Whoever ignored it: an explicit OFF always runs `pluginkit -e default`.
                _ = await self.elect(.default, runner: runner)
            case (false, .apple), (false, .missing):
                self.hydraAppliedByDikiz = false
            default:
                break
            }
        }
    }

    /// Runs the election and reads the state back; true when the state is what was asked for. Callers elect
    /// `.ignore` only from `.apple`, so a successful ignore is Dikiz's own.
    private func elect(_ e: HydraTakeover.Election, runner: CommandRunning) async -> Bool {
        let (result, state) = await ToolQueue.run { () -> (CommandResult, HydraTakeover.State) in
            let r = HydraTakeover.elect(e, runner: runner)
            return (r, HydraTakeover.read(runner: runner))
        }
        hydraState = state
        let ok = result.succeeded && (e == .ignore ? state == .ignored : state != .ignored)
        if ok {
            hydraAppliedByDikiz = e == .ignore
        } else {
            hydraNote = .failed(result.succeeded ? "pluginkit -e \(e.rawValue): no change" : "pluginkit: \(result.problem)")
        }
        return ok
    }

    // MARK: Text

    public func refreshStatusLine(formatter: DateFormatter? = nil) -> String {
        let formatter = formatter ?? Self.dateFormatter
        if isRefreshing { return L10n.text(.refreshRunning) }
        if refreshWaitsForRegistration { return L10n.text(.refreshWaiting) }
        guard let r = lastRefresh else { return L10n.text(.refreshNever) }
        let when = formatter.string(from: r.date)
        if r.succeeded { return L10n.format(r.trigger == .firstLaunch ? .refreshDoneAuto : .refreshDoneManual, when) }
        if r.agentRestarted { return L10n.format(.refreshPartial, r.problems.joined(separator: "; ")) }
        return L10n.format(.refreshFailed, r.problems.joined(separator: "; "))
    }

    public var hydraStateLine: String? {
        switch hydraState {
        case nil: return nil
        case .apple: return L10n.text(.hydraStateApple)
        case .ignored:
            if print3DRegistration == .missing || print3DRegistration == .disabled { return L10n.text(.hydraStateNobody) }
            return L10n.text(.hydraStateDikiz)
        case .missing: return L10n.text(.hydraStateMissing)
        case .unreadable(let why): return L10n.format(.hydraStateUnknown, why)
        }
    }

    public var hydraNoteIsProblem: Bool {
        switch hydraNote {
        case .failed, .waitsForPrint3D, .restoredWithoutPrint3D: return true
        default: return false
        }
    }

    public var hydraNoteLine: String? {
        switch hydraNote {
        case nil: return nil
        case .appliedAtLaunch: return L10n.text(.hydraAppliedAtLaunch)
        case .turnedBackOn: return L10n.text(.hydraTurnedBackOn)
        case .restored: return L10n.text(.hydraRestored)
        case .restoredWithoutPrint3D: return L10n.text(.hydraRestoredWithoutPrint3D)
        case .waitsForPrint3D: return L10n.text(.hydraWaitsForPrint3D)
        case .failed(let why): return L10n.format(.hydraFailed, why)
        }
    }

    public static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}

/// "1.2.0 (45)" from a bundle's Info.plist.
public enum AppVersion {
    public static var current: String { of(.main) }

    public static func of(_ bundle: Bundle) -> String {
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }
}
