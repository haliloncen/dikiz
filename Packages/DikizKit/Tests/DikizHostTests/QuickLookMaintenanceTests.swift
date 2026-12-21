import Core
import Foundation
import XCTest
@testable import DikizHost

/// A scripted stand-in for killall, qlmanage and pluginkit: nothing on this Mac is run.
final class FakeRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    /// Hydra's election as the fake pluginkit reports and changes it ("" = default, "-" = ignore, nil = not installed).
    var hydraFlag: String? = ""
    /// Reading Hydra's election fails (pluginkit error).
    var hydraReadFails = false
    /// Print3DPreview as pluginkit lists it ("+" = on, "-" = turned off in System Settings, nil = not listed).
    var print3DFlag: String? = "+"
    var dikizRegistered = true
    var killall = CommandResult(status: 0)
    var qlmanage = CommandResult(status: 0, output: "qlmanage: resetting quicklookd cache\n")
    var electionFails = false

    var calls: [String] { lock.withLock { log } }

    func run(_ tool: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult {
        let line = ([tool] + arguments).joined(separator: " ")
        lock.withLock { log.append(line) }
        switch tool {
        case "/usr/bin/killall": return killall
        case "/usr/bin/qlmanage": return qlmanage
        case "/usr/bin/pluginkit":
            if arguments.first == "-e" {
                if electionFails { return CommandResult(status: 1, error: "pluginkit: operation failed\n") }
                lock.withLock { if hydraFlag != nil { hydraFlag = arguments[1] == "ignore" ? "-" : "" } }
                return CommandResult(status: 0)
            }
            let id = arguments.last ?? ""
            if id == HydraTakeover.bundleID {
                if hydraReadFails { return CommandResult(status: 64, error: "pluginkit: bad option\n") }
                guard let flag = lock.withLock({ hydraFlag }) else { return CommandResult(status: 0) }
                return CommandResult(status: 0, output: Self.line(flag: flag, id: id, path: "/System/Library/PrivateFrameworks/Hydra.framework/Plugins/HydraQLPreviewExtension.appex"))
            }
            if id == Appex.print3DPreview.bundleIdentifier {
                guard let flag = lock.withLock({ print3DFlag }) else { return CommandResult(status: 0) }
                return CommandResult(status: 0, output: Self.line(flag: flag, id: id, path: "/Applications/Dikiz.app/Contents/PlugIns/Print3DPreview.appex"))
            }
            guard dikizRegistered else { return CommandResult(status: 0) }
            return CommandResult(status: 0, output: Self.line(flag: "+", id: id, path: "/Applications/Dikiz.app/Contents/PlugIns/TextThumbnail.appex"))
        default:
            return CommandResult(status: nil, error: "unexpected tool \(tool)")
        }
    }

    /// The shape of `pluginkit -m -v -i <id>` on macOS 27.3 (flag column, tabs, trailing count line).
    static func line(flag: String, id: String, path: String) -> String {
        "\(flag.isEmpty ? " " : flag)    \(id)(1.0)\tFF92DFC6-642D-583D-BB5F-F2D05C8D8060\t2026-12-16 21:36:21 +0000\t\(path)\n (1 plug-in)\n"
    }
}

@MainActor
final class QuickLookMaintenanceTests: XCTestCase {
    static let kill = "/usr/bin/killall -9 com.apple.quicklook.ThumbnailsAgent"
    static let reset = "/usr/bin/qlmanage -r cache"
    static let ignore = "/usr/bin/pluginkit -e ignore -i com.apple.HydraQLPreviewExtension"
    static let restore = "/usr/bin/pluginkit -e default -i com.apple.HydraQLPreviewExtension"
    static let readHydra = "/usr/bin/pluginkit -m -v -i com.apple.HydraQLPreviewExtension"
    static let readPrint3D = "/usr/bin/pluginkit -m -v -i \(Appex.print3DPreview.bundleIdentifier)"

    func model(_ runner: FakeRunner, _ tmp: TempDefaults, version: String = "1.0.0 (7)") -> QuickLookMaintenance {
        let m = QuickLookMaintenance(runner: runner, defaults: tmp.defaults, version: version)
        m.registrationDelay = 0.01
        m.registrationAttempts = 3
        return m
    }

    /// The user turned the 3D switch on (as `setHydraTakeover(true)` stores it).
    func chooseHydra(_ on: Bool, _ tmp: TempDefaults) {
        tmp.defaults.set(on, forKey: QuickLookMaintenance.Key.hydraChoice)
    }

    func testRefreshRunsBothCommandsInOrder() {
        let runner = FakeRunner()
        let r = QuickLookRefresh.run(trigger: .button, version: "1", runner: runner)
        XCTAssertEqual(runner.calls, [Self.kill, Self.reset])
        XCTAssertTrue(r.succeeded)
        XCTAssertTrue(r.agentWasRunning)
        XCTAssertEqual(r.problems, [])
    }

    func testAgentThatIsNotRunningCountsAsRestarted() {
        let runner = FakeRunner()
        runner.killall = CommandResult(status: 1, error: "No matching processes belonging to you were found\n")
        let r = QuickLookRefresh.run(trigger: .button, version: "1", runner: runner)
        XCTAssertTrue(r.agentRestarted)
        XCTAssertFalse(r.agentWasRunning)
        XCTAssertTrue(r.succeeded)
    }

    func testFailuresAreReported() {
        let runner = FakeRunner()
        runner.killall = CommandResult(status: 1, error: "kill: 123: Operation not permitted\n")
        runner.qlmanage = CommandResult(status: nil, error: "qlmanage timed out")
        let r = QuickLookRefresh.run(trigger: .button, version: "1", runner: runner)
        XCTAssertFalse(r.agentRestarted)
        XCTAssertFalse(r.cacheCleared)
        XCTAssertEqual(r.problems, ["killall: kill: 123: Operation not permitted", "qlmanage: qlmanage timed out"])
    }

    func testFirstLaunchOfAVersionRefreshesOnce() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        let m = model(runner, tmp)
        await m.refreshIfNewVersion()
        XCTAssertEqual(runner.calls, ["/usr/bin/pluginkit -m -v -i works.halil.dikiz.text.thumbnail", Self.kill, Self.reset])
        XCTAssertEqual(m.lastRefresh?.trigger, .firstLaunch)
        XCTAssertEqual(m.lastRefresh?.version, "1.0.0 (7)")
        XCTAssertTrue(m.refreshStatusLine().hasPrefix("Quick Look was refreshed for this version of Dikiz on "))

        // Same version, new process: nothing runs; the line still says what happened.
        let again = model(runner, tmp)
        XCTAssertEqual(again.lastRefresh, m.lastRefresh, "kept in the app's defaults")
        await again.refreshIfNewVersion()
        XCTAssertEqual(runner.calls.count, 3)

        // An update runs it again.
        let updated = model(runner, tmp, version: "1.1.0 (8)")
        await updated.refreshIfNewVersion()
        XCTAssertEqual(runner.calls.suffix(2), [Self.kill, Self.reset])
        XCTAssertEqual(updated.lastRefresh?.version, "1.1.0 (8)")
    }

    func testFirstLaunchWaitsForOurExtensions() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.dikizRegistered = false
        let m = model(runner, tmp)
        await m.refreshIfNewVersion()
        XCTAssertFalse(runner.calls.contains(Self.kill), "a fresh agent would remember Apple again")
        XCTAssertEqual(runner.calls.count, 3, "asked pluginkit registrationAttempts times")
        XCTAssertTrue(m.refreshWaitsForRegistration)
        XCTAssertEqual(m.refreshStatusLine(), L10n.text(.refreshWaiting))
        runner.dikizRegistered = true
        let next = model(runner, tmp)
        await next.refreshIfNewVersion()
        XCTAssertTrue(runner.calls.contains(Self.kill), "tried again on the next launch")
    }

    func testFailedAgentRestartIsRetriedButCacheFailureIsNot() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.killall = CommandResult(status: 2, error: "killall: bad\n")
        let m = model(runner, tmp)
        await m.refreshIfNewVersion()
        XCTAssertEqual(m.refreshStatusLine(), "Quick Look could not be refreshed: killall: killall: bad")
        XCTAssertNil(tmp.defaults.string(forKey: QuickLookMaintenance.Key.refreshedVersion))

        runner.killall = CommandResult(status: 0)
        runner.qlmanage = CommandResult(status: 1, error: "no cache\n")
        await m.refreshNow()
        XCTAssertEqual(m.lastRefresh?.trigger, .button)
        XCTAssertEqual(m.refreshStatusLine(), "The thumbnail agent was restarted, but the thumbnail cache was not cleared: qlmanage: no cache")
        XCTAssertEqual(tmp.defaults.string(forKey: QuickLookMaintenance.Key.refreshedVersion), "1.0.0 (7)", "the button counts for this version")
    }

    func testStatusLines() async {
        let tmp = TempDefaults()
        let m = model(FakeRunner(), tmp)
        XCTAssertEqual(m.refreshStatusLine(), L10n.text(.refreshNever))
        await m.refreshNow()
        let f = DateFormatter()
        f.dateFormat = "yyyy"
        XCTAssertEqual(m.refreshStatusLine(formatter: f), L10n.format(.refreshDoneManual, f.string(from: Date())))
    }


    /// Each automatic run clears the whole thumbnail cache: a version whose refresh keeps failing is not retried
    /// on every launch. The button still works and the status line keeps the problem.
    func testAutomaticRefreshGivesUpAfterRepeatedFailures() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.killall = CommandResult(status: 2, error: "killall: bad\n")
        for _ in 0..<QuickLookRefresh.maxAutomaticFailures {
            await model(runner, tmp).refreshIfNewVersion()
        }
        XCTAssertEqual(runner.calls.filter { $0 == Self.kill }.count, QuickLookRefresh.maxAutomaticFailures)
        let before = runner.calls.count
        let next = model(runner, tmp)
        await next.refreshIfNewVersion()
        XCTAssertEqual(runner.calls.count, before, "nothing runs once the automatic attempts are used up")
        XCTAssertEqual(next.refreshStatusLine(), "Quick Look could not be refreshed: killall: killall: bad")

        // A new version gets its own attempts; the button always runs.
        await model(runner, tmp, version: "1.1.0 (8)").refreshIfNewVersion()
        XCTAssertEqual(runner.calls.filter { $0 == Self.kill }.count, QuickLookRefresh.maxAutomaticFailures + 1)
        runner.killall = CommandResult(status: 0)
        await next.refreshNow()
        XCTAssertTrue(next.lastRefresh?.succeeded == true)
    }

    // MARK: 3D takeover

    func testHydraStateParsing() {
        let path = "/System/Library/PrivateFrameworks/Hydra.framework/Plugins/HydraQLPreviewExtension.appex"
        let id = HydraTakeover.bundleID
        XCTAssertEqual(HydraTakeover.state(from: CommandResult(status: 0, output: FakeRunner.line(flag: "", id: id, path: path))), .apple)
        XCTAssertEqual(HydraTakeover.state(from: CommandResult(status: 0, output: FakeRunner.line(flag: "+", id: id, path: path))), .apple)
        XCTAssertEqual(HydraTakeover.state(from: CommandResult(status: 0, output: FakeRunner.line(flag: "-", id: id, path: path))), .ignored)
        XCTAssertEqual(HydraTakeover.state(from: CommandResult(status: 0, output: "")), .missing)
        XCTAssertEqual(HydraTakeover.state(from: CommandResult(status: 0, output: FakeRunner.line(flag: "-", id: "com.example.other", path: path))), .missing)
        XCTAssertEqual(HydraTakeover.state(from: CommandResult(status: 64, error: "pluginkit: bad option\n")), .unreadable("pluginkit: bad option"))
        XCTAssertEqual(HydraTakeover.state(from: CommandResult(status: nil, error: "")), .unreadable("did not finish"))
        XCTAssertTrue(HydraTakeover.State.ignored.dikizPreviews)
        XCTAssertTrue(HydraTakeover.State.missing.dikizPreviews, "no Hydra on this Mac: Dikiz's exact claim wins")
        XCTAssertFalse(HydraTakeover.State.apple.dikizPreviews)
        XCTAssertFalse(HydraTakeover.State.unreadable("x").dikizPreviews)
    }

    func testRegistrationParsing() {
        let runner = FakeRunner()
        XCTAssertEqual(QuickLookRefresh.registration(of: .print3DPreview, runner: runner), .enabled)
        runner.print3DFlag = ""
        XCTAssertEqual(QuickLookRefresh.registration(of: .print3DPreview, runner: runner), .enabled, "no election yet: used")
        runner.print3DFlag = "-"
        XCTAssertEqual(QuickLookRefresh.registration(of: .print3DPreview, runner: runner), .disabled)
        runner.print3DFlag = nil
        XCTAssertEqual(QuickLookRefresh.registration(of: .print3DPreview, runner: runner), .missing)
        runner.dikizRegistered = false
        XCTAssertFalse(QuickLookRefresh.dikizThumbnailsRegistered(runner: runner))
    }

    /// Before the user chooses, the constant decides (on by default). Either way no choice
    /// is stored for the user, so the implicit-OFF rule and a later switch still work.
    func testDefaultFollowsTheConstant() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        let m = model(runner, tmp)
        XCTAssertEqual(m.hydraWanted, HydraTakeover.enabledByDefault)
        XCTAssertNil(m.hydraChoice)
        await m.launch()
        XCTAssertNil(m.hydraChoice, "the default is not stored as the user's choice")
        if HydraTakeover.enabledByDefault {
            XCTAssertEqual(runner.calls.filter { $0 == Self.ignore }.count, 1)
            XCTAssertLessThan(runner.calls.firstIndex(of: Self.readPrint3D)!, runner.calls.firstIndex(of: Self.ignore)!,
                              "Print3DPreview is checked before Hydra is ignored")
            XCTAssertEqual(m.hydraNote, .appliedAtLaunch, "the automatic apply is shown")
            XCTAssertFalse(m.hydraNoteIsProblem)
            XCTAssertEqual(m.hydraState, .ignored)
            XCTAssertTrue(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))
        } else {
            XCTAssertFalse(runner.calls.contains { $0.hasPrefix("/usr/bin/pluginkit -e") }, "no election before the user chooses")
            XCTAssertNil(m.hydraNote)
            XCTAssertEqual(m.hydraState, .apple)
        }
    }

    /// Hydra was ignored by hand before Dikiz first started (so Dikiz never recorded it as its own): the launch
    /// leaves it alone whatever the default, and the user's switch OFF still gives the previews back.
    func testHandIgnoredHydraIsLeftAloneAndTheSwitchOffGivesItBack() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.hydraFlag = "-"
        let m = model(runner, tmp)
        await m.launch()
        XCTAssertFalse(runner.calls.contains { $0.hasPrefix("/usr/bin/pluginkit -e") }, "nothing to elect at launch")
        XCTAssertEqual(m.hydraState, .ignored)
        XCTAssertNil(m.hydraNote)
        XCTAssertEqual(m.hydraStateLine, L10n.text(.hydraStateDikiz))
        XCTAssertTrue(m.stlPreviewsReachDikiz)
        XCTAssertFalse(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz), "not Dikiz's election")
        XCTAssertEqual(m.hydraWanted, HydraTakeover.enabledByDefault)

        await m.setHydraTakeover(false)
        XCTAssertEqual(Array(runner.calls.suffix(3)), [Self.readHydra, Self.restore, Self.readHydra])
        XCTAssertEqual(runner.hydraFlag, "", "Apple's 3D preview is back")
        XCTAssertEqual(m.hydraState, .apple)
        XCTAssertEqual(m.hydraChoice, false)
        XCTAssertNil(m.hydraNote)
        XCTAssertFalse(m.stlPreviewsReachDikiz)

        let next = model(runner, tmp)
        await next.launch()
        XCTAssertFalse(runner.calls.contains(Self.ignore), "the explicit OFF is kept on the next launch")
        XCTAssertEqual(next.hydraState, .apple)
    }

    func testLaunchTakesThe3DPreviewsWhenChosenAndRespectsAnOutsideUndo() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        chooseHydra(true, tmp)
        let m = model(runner, tmp)
        await m.checkHydra(atLaunch: true)
        XCTAssertEqual(runner.calls, [Self.readHydra, Self.readPrint3D, Self.ignore, Self.readHydra])
        XCTAssertEqual(m.hydraState, .ignored)
        XCTAssertEqual(m.hydraNote, .appliedAtLaunch)
        XCTAssertEqual(m.hydraStateLine, L10n.text(.hydraStateDikiz))
        XCTAssertTrue(m.stlPreviewsReachDikiz)
        XCTAssertTrue(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))

        // Next launch: still ignored, Print3DPreview still on, nothing to do.
        let next = model(runner, tmp)
        await next.checkHydra(atLaunch: true)
        XCTAssertEqual(runner.calls.filter { $0 == Self.ignore }.count, 1)
        XCTAssertNil(next.hydraNote)

        // Someone ran `pluginkit -e default` (the documented undo) or macOS reset it: not overridden.
        runner.hydraFlag = ""
        let later = model(runner, tmp)
        await later.checkHydra(atLaunch: true)
        XCTAssertEqual(runner.calls.filter { $0 == Self.ignore }.count, 1, "Hydra is not ignored again")
        XCTAssertEqual(later.hydraNote, .turnedBackOn)
        XCTAssertFalse(later.hydraWanted)
        XCTAssertEqual(later.hydraChoice, false, "recorded as the user's OFF")
        XCTAssertFalse(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))

        let after = model(runner, tmp)
        await after.checkHydra(atLaunch: true)
        XCTAssertEqual(runner.calls.filter { $0 == Self.ignore }.count, 1)
        XCTAssertNil(after.hydraNote)
    }

    /// Hydra is never ignored while nothing of Dikiz would take its previews.
    func testPrint3DNotListedKeepsHydra() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.print3DFlag = nil
        chooseHydra(true, tmp)
        let m = model(runner, tmp)
        await m.checkHydra(atLaunch: true)
        XCTAssertFalse(runner.calls.contains(Self.ignore))
        XCTAssertEqual(runner.calls.filter { $0 == Self.readPrint3D }.count, 3, "waited registrationAttempts times for pluginkit")
        XCTAssertEqual(m.hydraNote, .waitsForPrint3D)
        XCTAssertTrue(m.hydraNoteIsProblem)
        XCTAssertEqual(m.hydraState, .apple)
        XCTAssertEqual(m.hydraStateLine, L10n.text(.hydraStateApple))
        XCTAssertTrue(m.hydraWanted, "the choice stays; the next launch tries again")

        runner.print3DFlag = "+"
        let next = model(runner, tmp)
        await next.checkHydra(atLaunch: true)
        XCTAssertTrue(runner.calls.contains(Self.ignore))
        XCTAssertEqual(next.hydraNote, .appliedAtLaunch)
    }

    func testPrint3DTurnedOffKeepsHydraWithoutWaiting() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.print3DFlag = "-"
        chooseHydra(true, tmp)
        let m = model(runner, tmp)
        await m.checkHydra(atLaunch: true)
        XCTAssertFalse(runner.calls.contains(Self.ignore))
        XCTAssertEqual(runner.calls.filter { $0 == Self.readPrint3D }.count, 1, "turned off is an answer, not a lag")
        XCTAssertEqual(m.hydraNote, .waitsForPrint3D)

        // The switch says the same and does not ignore Hydra either.
        let fresh = TempDefaults()
        let s = model(runner, fresh)
        await s.setHydraTakeover(true)
        XCTAssertFalse(runner.calls.contains(Self.ignore))
        XCTAssertEqual(s.hydraNote, .waitsForPrint3D)
        XCTAssertEqual(s.hydraChoice, true)
        XCTAssertFalse(fresh.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))
    }

    /// Dikiz had ignored Hydra and Print3DPreview went away (turned off, app moved): previews go back to Apple
    /// and come back to Dikiz once it is on again.
    func testPrint3DGoneGivesThePreviewsBackUntilItReturns() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        chooseHydra(true, tmp)
        await model(runner, tmp).checkHydra(atLaunch: true)
        XCTAssertEqual(runner.hydraFlag, "-")

        runner.print3DFlag = "-"
        let pane = model(runner, tmp)
        await pane.checkHydra()
        XCTAssertEqual(pane.hydraStateLine, L10n.text(.hydraStateNobody), "the pane does not claim Dikiz previews them")

        let m = model(runner, tmp)
        await m.checkHydra(atLaunch: true)
        XCTAssertTrue(runner.calls.contains(Self.restore))
        XCTAssertEqual(m.hydraNote, .restoredWithoutPrint3D)
        XCTAssertEqual(m.hydraState, .apple)
        XCTAssertTrue(m.hydraWanted)
        XCTAssertFalse(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))

        runner.print3DFlag = nil
        await model(runner, tmp).checkHydra(atLaunch: true)
        XCTAssertEqual(runner.calls.filter { $0 == Self.ignore }.count, 1, "not while it is missing")

        runner.print3DFlag = "+"
        let back = model(runner, tmp)
        await back.checkHydra(atLaunch: true)
        XCTAssertEqual(runner.calls.filter { $0 == Self.ignore }.count, 2)
        XCTAssertEqual(back.hydraNote, .appliedAtLaunch, "Dikiz gave it back itself: not an outside undo")
    }

    func testUserChoiceOffGivesThePreviewsBackAndIsKept() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.hydraFlag = "-"
        let m = model(runner, tmp)
        await m.setHydraTakeover(false)
        XCTAssertEqual(runner.calls, [Self.readHydra, Self.restore, Self.readHydra])
        XCTAssertEqual(m.hydraState, .apple)
        XCTAssertFalse(m.hydraWanted)
        XCTAssertEqual(m.hydraChoice, false)

        let next = model(runner, tmp)
        XCTAssertFalse(next.hydraWanted, "the choice survives a relaunch")
        await next.checkHydra(atLaunch: true)
        XCTAssertFalse(runner.calls.contains(Self.ignore), "an explicit OFF is never overridden")

        await next.setHydraTakeover(true)
        XCTAssertEqual(Array(runner.calls.suffix(4)), [Self.readHydra, Self.readPrint3D, Self.ignore, Self.readHydra])
        XCTAssertEqual(next.hydraState, .ignored)
        XCTAssertTrue(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))
    }

    /// Ignored by someone else and not wanted: Dikiz leaves it alone. Ignored by Dikiz and no longer wanted: given back.
    func testOnlyWhatDikizTookIsGivenBack() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.hydraFlag = "-"
        chooseHydra(false, tmp)
        let m = model(runner, tmp)
        await m.checkHydra(atLaunch: true)
        XCTAssertFalse(runner.calls.contains(Self.restore))
        tmp.defaults.set(true, forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz)
        let again = model(runner, tmp)
        await again.checkHydra(atLaunch: true)
        XCTAssertTrue(runner.calls.contains(Self.restore))
        XCTAssertEqual(again.hydraNote, .restored)
        XCTAssertFalse(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))
    }

    /// Switching on while someone else already ignored Hydra takes nothing, so a later launch with the switch
    /// off does not give back an election Dikiz never made.
    func testSwitchOnWhenAlreadyIgnoredIsNotDikizs() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.hydraFlag = "-"
        let m = model(runner, tmp)
        await m.setHydraTakeover(true)
        XCTAssertFalse(runner.calls.contains(Self.ignore))
        XCTAssertFalse(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))
        XCTAssertEqual(m.hydraStateLine, L10n.text(.hydraStateDikiz))

        chooseHydra(false, tmp)
        await model(runner, tmp).checkHydra(atLaunch: true)
        XCTAssertFalse(runner.calls.contains(Self.restore), "not Dikiz's to give back")
        XCTAssertEqual(runner.hydraFlag, "-")
    }

    func testUnreadableStateChangesNothing() async {
        for wanted in [true, false] {
            let tmp = TempDefaults()
            let runner = FakeRunner()
            runner.hydraReadFails = true
            chooseHydra(wanted, tmp)
            tmp.defaults.set(true, forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz)
            let m = model(runner, tmp)
            await m.checkHydra(atLaunch: true)
            XCTAssertEqual(runner.calls, [Self.readHydra], "wanted=\(wanted)")
            XCTAssertEqual(m.hydraState, .unreadable("pluginkit: bad option"))
            XCTAssertEqual(m.hydraStateLine, L10n.format(.hydraStateUnknown, "pluginkit: bad option"))
            XCTAssertNil(m.hydraNote)
            XCTAssertFalse(m.stlPreviewsReachDikiz)
            XCTAssertTrue(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz), "kept for a readable launch")
        }
    }

    func testFailuresAndMissingHydra() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        runner.electionFails = true
        chooseHydra(true, tmp)
        let m = model(runner, tmp)
        await m.checkHydra(atLaunch: true)
        XCTAssertEqual(m.hydraNote, .failed("pluginkit: pluginkit: operation failed"))
        XCTAssertTrue(m.hydraNoteIsProblem)
        XCTAssertEqual(m.hydraState, .apple)
        XCTAssertFalse(tmp.defaults.bool(forKey: QuickLookMaintenance.Key.hydraAppliedByDikiz))

        let gone = FakeRunner()
        gone.hydraFlag = nil
        let goneDefaults = TempDefaults()
        chooseHydra(true, goneDefaults)
        let g = model(gone, goneDefaults)
        await g.checkHydra(atLaunch: true)
        XCTAssertEqual(g.hydraState, .missing)
        XCTAssertFalse(gone.calls.contains(Self.ignore))
        XCTAssertEqual(g.hydraStateLine, L10n.text(.hydraStateMissing))
        XCTAssertTrue(g.stlPreviewsReachDikiz, "Try a File agrees with General: Dikiz previews them")
    }

    /// The pane reading the state while the launch check runs must not skip the launch check.
    func testConcurrentChecksDoNotSkipTheLaunchTakeover() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        chooseHydra(true, tmp)
        let m = model(runner, tmp)
        async let a: Void = m.checkHydra()
        async let b: Void = m.checkHydra(atLaunch: true)
        _ = await (a, b)
        XCTAssertTrue(runner.calls.contains(Self.ignore))
        XCTAssertFalse(m.hydraBusy)
    }

    func testInertModelRunsNothing() async {
        let m = QuickLookMaintenance.inert()
        XCTAssertFalse(m.isLive)
        await m.launch()
        await m.refreshNow()
        await m.setHydraTakeover(false)
        XCTAssertNil(m.lastRefresh)
        XCTAssertNil(m.hydraState)
        XCTAssertTrue(m.hydraWanted == HydraTakeover.enabledByDefault, "no choice is stored without defaults")
    }

    func testFullLaunch() async {
        let tmp = TempDefaults()
        let runner = FakeRunner()
        chooseHydra(true, tmp)
        let m = model(runner, tmp)
        await m.launch()
        XCTAssertTrue(runner.calls.contains(Self.ignore))
        XCTAssertTrue(runner.calls.contains(Self.kill))
        XCTAssertLessThan(runner.calls.firstIndex(of: Self.ignore)!, runner.calls.firstIndex(of: Self.kill)!)
    }

    func testAppVersionString() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ver-\(UUID().uuidString).bundle")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "12", "CFBundleIdentifier": "x.y"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: dir.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(AppVersion.of(try XCTUnwrap(Bundle(url: dir))), "0.2.0 (12)")
    }
}

/// The real process runner, with harmless system tools (sh, yes, head, sleep).
final class SystemCommandRunnerTests: XCTestCase {
    func testLargeOutputIsDrained() {
        let r = SystemCommandRunner().run("/bin/sh", ["-c", "yes | head -c 200000"], timeout: 20)
        XCTAssertEqual(r.status, 0)
        XCTAssertEqual(r.output.utf8.count, 200_000, "a full pipe would block the tool")
        XCTAssertFalse(r.timedOut)
    }

    func testStandardErrorAndExitStatus() {
        let r = SystemCommandRunner().run("/bin/sh", ["-c", "echo out; echo 'No matching processes' >&2; exit 3"], timeout: 20)
        XCTAssertEqual(r.status, 3)
        XCTAssertEqual(r.output, "out\n")
        XCTAssertEqual(r.problem, "No matching processes")
        XCTAssertThrowsError(try ProcessRunner.run("/bin/sh", ["-c", "exit 3"], timeout: 20)) { e in
            XCTAssertEqual("\(e)", "exit code 3")
        }
    }

    func testTimeoutStopsTheTool() {
        let started = Date()
        let r = SystemCommandRunner().run("/bin/sleep", ["5"], timeout: 0.2)
        XCTAssertNil(r.status)
        XCTAssertTrue(r.timedOut)
        XCTAssertEqual(r.problem, "sleep timed out")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3.5)
        XCTAssertThrowsError(try ProcessRunner.run("/bin/sleep", ["5"], timeout: 0.2)) { e in XCTAssertEqual("\(e)", "timed out") }
    }

    /// A tool that ignores SIGTERM (like the thumbnail agent) is killed after the grace period.
    func testToolIgnoringSIGTERMIsKilled() {
        let started = Date()
        let r = SystemCommandRunner().run("/bin/sh", ["-c", "trap '' TERM; while :; do sleep 0.05; done"], timeout: 0.3)
        XCTAssertNil(r.status)
        XCTAssertTrue(r.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testMissingToolDoesNotLaunch() {
        let r = SystemCommandRunner().run("/nonexistent/dikiz-tool", [], timeout: 1)
        XCTAssertNil(r.status)
        XCTAssertFalse(r.timedOut)
        XCTAssertTrue(r.problem.hasPrefix("cannot launch dikiz-tool"), r.problem)
        XCTAssertThrowsError(try ProcessRunner.run("/nonexistent/dikiz-tool", [], timeout: 1)) { e in
            XCTAssertTrue("\(e)".hasPrefix("cannot launch dikiz-tool"), "\(e)")
        }
    }

    func testToolQueueRunsOffTheCooperativePool() async {
        let onMain = await ToolQueue.run { Thread.isMainThread }
        XCTAssertFalse(onMain)
        let r = await ToolQueue.run { SystemCommandRunner().run("/bin/sh", ["-c", "printf ok"], timeout: 20) }
        XCTAssertEqual(r.output, "ok")
    }
}

/// Finder "Open With" and Dock drops go to Try a File; they may arrive before the window is up.
@MainActor
final class OpenedFilesTests: XCTestCase {
    func testKeepsTheFirstFileURLOnceAndCountsTheRest() {
        let o = OpenedFiles()
        o.open([URL(string: "https://example.com/a.md")!])
        XCTAssertNil(o.pending, "only file URLs")
        o.open([URL(fileURLWithPath: "/tmp/a.stl"), URL(string: "https://example.com/x")!, URL(fileURLWithPath: "/tmp/b.stl")])
        let r = o.take()
        XCTAssertEqual(r?.url.lastPathComponent, "a.stl")
        XCTAssertEqual(r?.count, 2)
        XCTAssertNil(o.take())
    }

    /// The app delegate hands files over before any window observes them; the window takes them on appear.
    func testFilesOpenedBeforeTheWindowWaitForIt() {
        let o = OpenedFiles()
        o.open([URL(fileURLWithPath: "/tmp/early.obj")])
        o.open([URL(fileURLWithPath: "/tmp/later.ply")])
        XCTAssertEqual(o.pending?.url.lastPathComponent, "later.ply", "the newest request wins")
        XCTAssertEqual(o.take()?.count, 1)
    }
}

/// CFBundleDocumentTypes only add Dikiz to "Open With": Viewer + Alternate, so Dikiz never outranks another app
/// (for a type no other app opens it may still be the one a double-click picks).
final class DocumentTypesTests: XCTestCase {
    func testDocumentTypesAreViewerAlternateOnly() throws {
        let url = SourceTree.repoRoot.appendingPathComponent("App/Info.plist")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let types = try XCTUnwrap(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        XCTAssertFalse(types.isEmpty)
        var all: [String] = []
        for t in types {
            XCTAssertEqual(t["CFBundleTypeRole"] as? String, "Viewer", "\(t)")
            XCTAssertEqual(t["LSHandlerRank"] as? String, "Alternate", "\(t)")
            XCTAssertNotNil(t["CFBundleTypeName"] as? String)
            all += try XCTUnwrap(t["LSItemContentTypes"] as? [String])
        }
        XCTAssertEqual(Set(all).count, all.count, "no type twice")
        for id in ["public.plain-text", "public.comma-separated-values-text", "public.svg-image", "org.oasis-open.opendocument.text",
                   "public.standard-tesselated-geometry-format", "public.geometry-definition-format", "public.polygon-file-format",
                   "net.daringfireball.markdown", "public.json"] {
            XCTAssertTrue(all.contains(id), id)
        }
        for broad in ["public.data", "public.item", "public.content", "public.folder", "public.directory"] {
            XCTAssertFalse(all.contains(broad), "\(broad) would list Dikiz for everything")
        }
        XCTAssertNil(plist["UTExportedTypeDeclarations"], "no exported types")
    }
}

/// Try a File tells whether Finder would show Apple's preview, with the 3D takeover state.
final class RenderPlanTakeoverTests: XCTestCase {
    func testMeshPreviewFollowsTheHydraElection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plan-3d-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("cube.stl")
        try Data("solid cube\nendsolid cube\n".utf8).write(to: url)
        let apple = RenderPlan.make(for: url, settings: SharedSettings(), claims: DikizClaims.current.with(hydraPreviewIgnored: false))
        XCTAssertEqual(apple.previewReach, .appleKeeps)
        XCTAssertEqual(apple.preview, .print3DPreview, "rendered here anyway")
        let ours = RenderPlan.make(for: url, settings: SharedSettings(), claims: DikizClaims.current.with(hydraPreviewIgnored: true))
        XCTAssertEqual(ours.previewReach, .dikiz)
        XCTAssertEqual(ours.preview, .print3DPreview)
        XCTAssertFalse(ours.thumbnailReachable, "Hydra keeps the thumbnail whatever the election")
        XCTAssertTrue(DikizClaims.current.with(hydraPreviewIgnored: true).hydraPreviewIgnored)
    }

    func testTryFileModelUsesTheTakeoverState() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plan-3d-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("cube.ply")
        try Data("ply\nformat ascii 1.0\nelement vertex 0\nend_header\n".utf8).write(to: url)
        let model = await TryFileModel()
        await model.load(url, settings: SharedSettings())
        let before = await model.plan?.previewReach
        XCTAssertEqual(before, .appleKeeps)
        await MainActor.run { model.hydraPreviewIgnored = true }
        _ = await model.refresh(settings: SharedSettings())?.value
        let after = await model.plan?.previewReach
        XCTAssertEqual(after, .dikiz)
    }
}
