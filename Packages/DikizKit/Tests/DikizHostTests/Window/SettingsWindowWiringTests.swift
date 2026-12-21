import AppKit
import Testing
@testable import DikizHost

/// The app's glue (`SettingsWindowLink`): each door opens its own section, only the user's
/// choice is remembered, files go to Try a File, ⌘, puts the ring on the sidebar, the memory is the app's own defaults,
/// and Hydra's election reaches Try a File. No window comes on screen: the link's `orderFront` records.
@MainActor @Suite(.english) struct SettingsWindowWiringTests {
    final class Recorder {
        var fronts = 0
    }

    func link(memory: SettingsWindowMemory? = nil, opened: OpenedFiles? = nil,
              models: SettingsWindowModels? = nil) -> (SettingsWindowLink, Recorder, RecordingActivator) {
        let activator = RecordingActivator()
        activator.isActive = true
        let link = SettingsWindowLink(models: models ?? .inMemory(), opened: opened, memory: memory ?? MemorySettingsWindowMemory(), activator: activator)
        let recorder = Recorder()
        link.orderFront = { _, _ in recorder.fronts += 1 }
        return (link, recorder, activator)
    }

    func file() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-wiring-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("hello.swift")
        try "let x = 1\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func launchOpensTheRememberedSectionElseGeneral() {
        let (first, fronts, activator) = link()
        first.open(.launch)
        let controller = first.controller
        defer { controller?.window.close() }
        #expect(controller?.view.section == .general)
        #expect(fronts.fronts == 1 && activator.activations == 1)
        #expect(controller?.window.isVisible == false, "the recorder brings nothing on screen")

        let memory = MemorySettingsWindowMemory()
        memory.section = SettingsWindowSection.diagnostics.rawValue
        let (again, _, _) = link(memory: memory)
        again.open(.launch)
        defer { again.controller?.window.close() }
        #expect(again.controller?.view.section == .diagnostics)
    }

    /// A file waiting at launch (Open With started Dikiz): Try a File, and the remembered section stays as it was.
    @Test func filesAtLaunchOpenTryFile() throws {
        let memory = MemorySettingsWindowMemory()
        memory.section = SettingsWindowSection.families.rawValue
        let opened = OpenedFiles()
        opened.open([try file()])
        let (link, _, _) = link(memory: memory, opened: opened)
        link.open(.launch)
        defer { link.controller?.window.close() }
        #expect(link.controller?.view.section == .tryFile)
        #expect(memory.section == "families", "a door is not the user's choice")
        #expect(opened.pending == nil, "taken once")
    }

    /// Files later (Open With, a drop on the Dock icon or on the window): Try a File; the user's choice in between is
    /// remembered, the door is not.
    @Test func filesWhileOpenGoToTryFile() throws {
        let memory = MemorySettingsWindowMemory()
        let (link, fronts, _) = link(memory: memory)
        link.open(.launch)
        let controller = try #require(link.controller)
        defer { controller.window.close() }
        controller.view.show(.families)
        #expect(memory.section == "families")
        link.open(.files([try file()]))
        #expect(controller.view.section == .tryFile)
        #expect(memory.section == "families")
        #expect(fronts.fronts == 2)
        // A drop on the window goes through the same door.
        controller.view.show(.general)
        controller.view.onOpenFiles?([try file()])
        #expect(controller.view.section == .tryFile && memory.section == "general")
        // Nothing that is a file: nothing changes.
        controller.view.show(.about)
        link.open(.files([URL(string: "https://example.com")!]))
        #expect(controller.view.section == .about)
    }

    @Test func aboutMenuOpensAbout() throws {
        let memory = MemorySettingsWindowMemory()
        let (link, _, _) = link(memory: memory)
        link.open(.aboutMenu)
        let controller = try #require(link.controller)
        defer { controller.window.close() }
        #expect(controller.view.section == .about)
        #expect(memory.section == nil)
        #expect(controller.window.title == "Dikiz — " + SettingsWindowSection.about.title)
    }

    /// "Settings…" (and ⌘, inside the window) brings the window forward with the keyboard on the sidebar.
    @Test func settingsMenuPutsTheRingOnTheSidebar() throws {
        let (link, fronts, _) = link()
        link.open(.settingsMenu)
        let controller = try #require(link.controller)
        defer { controller.window.close() }
        WindowTest.settle(controller.view)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let sidebar = try #require(controller.view.focusOrder().first)
        #expect(sidebar.surface.voice.role == .tabGroup)
        #expect(controller.window.firstResponder === sidebar)
        #expect(fronts.fronts == 1)
        controller.window.makeFirstResponder(nil)
        controller.view.onComma?()
        WindowTest.settle(controller.view)
        #expect(fronts.fronts == 2)
        #expect(controller.window.firstResponder === controller.view.focusOrder().first)
    }

    /// A click on the Dock icon: the window as it was left (the section stays).
    @Test func reopenKeepsTheSection() throws {
        let (link, fronts, _) = link()
        link.open(.launch)
        let controller = try #require(link.controller)
        defer { controller.window.close() }
        controller.view.show(.diagnostics)
        link.open(.reopen)
        #expect(controller.view.section == .diagnostics)
        #expect(fronts.fronts == 2)
        #expect(link.window() === controller, "one window")
    }

    /// The window's memory lives in the app's own defaults under two keys, never in the App Group.
    @Test func theMemoryIsTheAppsOwnDefaults() {
        let tmp = TempDefaults()
        let memory = DefaultsSettingsWindowMemory(tmp.defaults)
        #expect(DefaultsSettingsWindowMemory.frameKey == "settingsWindow.frame")
        #expect(DefaultsSettingsWindowMemory.sectionKey == "settingsWindow.section")
        let view = SettingsWindowView(models: .inMemory())
        let controller = SettingsWindowController(view: view, memory: memory)
        defer { controller.window.close() }
        view.show(.families)
        #expect(tmp.defaults.string(forKey: "settingsWindow.section") == "families")
        let source = try? String(contentsOf: SourceTree.hostSources.appendingPathComponent("Chrome/Window/SettingsWindowLink.swift"), encoding: .utf8)
        #expect(source?.contains("DefaultsSettingsWindowMemory(.standard)") == true)
    }

    /// Hydra's election changes (the switch, a check): Try a File predicts STL, OBJ and PLY again for the new owner.
    @Test func theHydraHookFollowsTheElection() async {
        let runner = FakeRunner()
        let tmp = TempDefaults()
        let maintenance = QuickLookMaintenance(runner: runner, defaults: tmp.defaults, version: "1.0.0 (7)")
        var models = SettingsWindowModels.inMemory()
        models.maintenance = maintenance
        let (link, _, _) = link(models: models)
        await maintenance.checkHydra()
        #expect(maintenance.hydraState == .apple)
        #expect(!models.tryModel.hydraPreviewIgnored)
        runner.hydraFlag = "-"
        await maintenance.checkHydra()
        #expect(maintenance.hydraState == .ignored)
        #expect(models.tryModel.hydraPreviewIgnored)
        runner.hydraFlag = ""
        await maintenance.checkHydra()
        #expect(!models.tryModel.hydraPreviewIgnored)
        _ = link
    }
}
