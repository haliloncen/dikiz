import AppKit
import Combine
import Core

/// Every way into Dikiz's window, each with the section it opens on. Only the user's own
/// choice in the window (the sidebar, ⌘1–5) is remembered; a door never is.
public enum SettingsDoor: Equatable, Sendable {
    /// The app started: Try a File when a file is waiting (Open With started it), else the section the user chose last,
    /// else General.
    case launch
    /// A click on the Dock icon: the window as it is (a miniature comes back).
    case reopen
    /// "Settings…" (⌘,): the window forward on its section, the keyboard on the sidebar with its ring.
    case settingsMenu
    /// "About Dikiz" in the app menu: the About section (About is a section, not the standard panel).
    case aboutMenu
    /// Files from Finder (Open With, a drop on the Dock icon) or dropped on the window: Try a File with the first one.
    case files([URL])
}

/// All of the app's glue between the system's callbacks and the window, so that it runs in SwiftPM tests: the models,
/// the doors, the window's memory and the maintenance hooks (once in the legacy root view). The app keeps one
/// (`AppDelegate.link`); its window is made at first use.
@MainActor
public final class SettingsWindowLink {
    public let models: SettingsWindowModels
    public let opened: OpenedFiles
    private let memory: SettingsWindowMemory
    private let activator: (any SettingsWindowActivator)?
    /// Tests: what the controller does to bring the window forward (a recorder; no window comes on screen).
    public var orderFront: (@MainActor (_ window: NSWindow, _ regardless: Bool) -> Void)?
    private var watches: Set<AnyCancellable> = []
    private var lastHydra: HydraTakeover.State??

    public private(set) var controller: SettingsWindowController?

    /// The app's link: its own defaults for the window's memory (never the App Group), the shared maintenance, the
    /// system's activation, the app's updater (Sparkle in a release build, docs/updates.md).
    public static func app(updates: UpdatesModel) -> SettingsWindowLink {
        SettingsWindowLink(models: SettingsWindowModels(store: SettingsStore(), maintenance: .shared, tryModel: TryFileModel(),
                                                        diagnostics: DiagnosticsModel(), notices: Notices.bundled(), updates: updates),
                           memory: DefaultsSettingsWindowMemory(.standard), activator: SystemActivator())
    }

    public init(models: SettingsWindowModels, opened: OpenedFiles? = nil, memory: SettingsWindowMemory? = nil,
                activator: (any SettingsWindowActivator)? = nil) {
        self.models = models
        self.opened = opened ?? OpenedFiles()
        self.memory = memory ?? MemorySettingsWindowMemory()
        self.activator = activator
        models.tryModel.hydraPreviewIgnored = models.maintenance.stlPreviewsReachDikiz
        lastHydra = .some(models.maintenance.hydraState)
        // Hydra's election decides who previews STL, OBJ and PLY: Try a File's prediction and Diagnostics' listing
        // follow it.
        // `@Published` tells before the value is in: the new state is the one passed.
        models.maintenance.$hydraState.dropFirst().sink { [weak self] state in
            MainActor.assumeIsolated { self?.hydraChanged(state) }
        }.store(in: &watches)
    }

    /// Opens the window through a door (the table in §2.5).
    public func open(_ door: SettingsDoor) {
        switch door {
        case .launch:
            if let request = opened.take() {
                show(.tryFile)
                load(request)
            } else {
                // The remembered section (the controller starts on it), else General.
                show(nil)
            }
        case .reopen:
            show(nil)
        case .settingsMenu:
            show(nil, byKeyboard: true)
        case .aboutMenu:
            show(.about)
        case let .files(urls):
            opened.open(urls)
            guard let request = opened.take() else { return }
            show(.tryFile)
            load(request)
        }
    }

    /// The window's controller, made at first use.
    @discardableResult
    public func window() -> SettingsWindowController {
        if let controller { return controller }
        let view = SettingsWindowView(models: models)
        let controller = SettingsWindowController(view: view, memory: memory)
        controller.activator = activator
        if let orderFront { controller.orderFront = orderFront }
        view.onComma = { [weak self] in self?.open(.settingsMenu) }
        view.onOpenFiles = { [weak self] in self?.open(.files($0)) }
        self.controller = controller
        return controller
    }

    private func show(_ section: SettingsWindowSection?, byKeyboard: Bool = false) {
        window().show(section, byKeyboard: byKeyboard)
    }

    private func load(_ request: OpenedFiles.Request) {
        let models = models
        Task { await models.tryModel.load(request.url, settings: models.store.settings, openedCount: request.count) }
    }

    /// Hydra's state changed (the switch, a check at launch or on General): Try a File predicts again, Diagnostics
    /// scans again when it has scanned before.
    func hydraChanged(_ state: HydraTakeover.State?) {
        guard lastHydra != .some(state) else { return }
        lastHydra = .some(state)
        let models = models
        models.tryModel.hydraPreviewIgnored = state?.dikizPreviews ?? false
        models.tryModel.refresh(settings: models.store.settings)
        if models.diagnostics.inventory != nil { Task { await models.diagnostics.scan(settings: models.store.settings) } }
    }
}
