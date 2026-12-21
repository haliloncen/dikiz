import AppKit
import Core
import RenderKit
import SwiftUI
import UniformTypeIdentifiers

/// "Try a File": renders a dropped file in-process with the appexes' own factories and hooks,
/// so a type can be checked without Finder and without registering anything.
@MainActor
public final class TryFileModel: ObservableObject {
    /// Overrides the theme from General for this pane only.
    public enum Appearance: String, CaseIterable, Sendable { case fromSettings, light, dark
        /// For views that follow the system appearance instead of `SharedSettings.theme`.
        public var nsAppearance: NSAppearance? {
            switch self {
            case .fromSettings: return nil
            case .light: return NSAppearance(named: .aqua)
            case .dark: return NSAppearance(named: .darkAqua)
            }
        }

        /// Renderers pick palettes from `settings.theme`, so the choice has to go in there.
        public func applied(to settings: SharedSettings) -> SharedSettings {
            var s = settings
            switch self {
            case .fromSettings: break
            case .light: s.theme = .light
            case .dark: s.theme = .dark
            }
            return s
        }
    }

    public enum PreviewState { case idle, rendering, shown(NSView), disabled, failed(String) }
    public enum ThumbnailState { case idle, rendering, shown(NSImage, badge: String?), none, disabled, failed(String) }

    @Published public private(set) var plan: RenderPlan?
    @Published public private(set) var preview: PreviewState = .idle
    @Published public private(set) var thumbnail: ThumbnailState = .idle
    @Published public private(set) var previewMs: Int?
    @Published public private(set) var thumbnailMs: Int?
    @Published public var appearance: Appearance = .fromSettings
    @Published public var ignoreSwitches = false
    /// Apple's 3D preview is ignored with pluginkit (General > 3D takeover) or absent: STL/OBJ/PLY reach Dikiz.
    @Published public var hydraPreviewIgnored = false
    /// How many files Finder asked the app to open with the shown one (1 when chosen or dropped here).
    @Published public private(set) var openedCount = 1

    public static let thumbnailSize = CGSize(width: 256, height: 256)

    /// How "Choose File…" asks for a file: the open panel begun as a sheet on the settings window, never `runModal`.
    /// `done` gets the chosen file; nothing when the panel is cancelled. Tests put a
    /// recorder here: no panel is shown.
    public var openPanel: @MainActor (_ window: NSWindow?, _ done: @escaping @MainActor (URL) -> Void) -> Void = TryFileModel.openPanelSheet(on:done:)

    /// The open panel as a sheet on `window`. Without a window (never in the app) a panel of its own that does not block.
    public static func openPanelSheet(on window: NSWindow?, done: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { done(url) }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private struct Job: Equatable {
        let url: URL
        let settings: SharedSettings
        let ignoreSwitches: Bool
        let hydraPreviewIgnored: Bool
    }
    /// What the shown (or running) render was made with.
    private var lastJob: Job?
    private var generation = 0

    public init() {}

    private func job(_ url: URL, _ settings: SharedSettings) -> Job {
        Job(url: url, settings: appearance.applied(to: settings), ignoreSwitches: ignoreSwitches, hydraPreviewIgnored: hydraPreviewIgnored)
    }

    public func load(_ url: URL, settings: SharedSettings, openedCount: Int = 1) async {
        self.openedCount = max(1, openedCount)
        await run(start(job(url, settings)))
    }

    /// Renders preview and thumbnail for the current file. A newer call wins over older ones.
    public func render(settings: SharedSettings) async {
        guard let url = plan?.url else { return }
        await run(start(job(url, settings)))
    }

    /// Renders again only if the settings differ from those of the last render. The pane calls
    /// this whenever it appears, because settings change while it is off screen. The old result is
    /// dropped before this returns: an unmasked .env must not show up again once masking is on.
    @discardableResult
    public func refresh(settings: SharedSettings) -> Task<Void, Never>? {
        guard let url = plan?.url else { return nil }
        let next = job(url, settings)
        guard next != lastJob else { return nil }
        let started = start(next)
        return Task { await run(started) }
    }

    private func start(_ job: Job) -> (plan: RenderPlan, job: Job, generation: Int) {
        let fresh = RenderPlan.make(for: job.url, settings: job.settings,
                                    claims: DikizClaims.current.with(hydraPreviewIgnored: job.hydraPreviewIgnored))
        plan = fresh
        lastJob = job
        generation += 1
        previewMs = nil
        thumbnailMs = nil
        preview = .rendering
        thumbnail = .rendering
        return (fresh, job, generation)
    }

    private func run(_ r: (plan: RenderPlan, job: Job, generation: Int)) async {
        async let thumb: Void = renderThumbnail(r.plan, ignoreSwitches: r.job.ignoreSwitches, generation: r.generation)
        await renderPreview(r.plan, job: r.job, generation: r.generation)
        await thumb
    }

    private func renderPreview(_ plan: RenderPlan, job: Job, generation gen: Int) async {
        guard gen == generation else { return }
        guard plan.previewEnabled || job.ignoreSwitches else { preview = .disabled; return }
        let started = Date()
        do {
            let input = plan.previewInput(settings: job.settings)
            let view = try await RenderRouter.previewView(appex: plan.preview, input: input)
            guard gen == generation else { return }
            previewMs = Int(Date().timeIntervalSince(started) * 1000)
            preview = .shown(Self.composition(of: view, input: input))
        } catch {
            guard gen == generation else { return }
            previewMs = Int(Date().timeIntervalSince(started) * 1000)
            preview = .failed(String(describing: error))
        }
    }

    /// The preview as Quick Look shows it (`AppexSupport.DikizPreviewController.show`): the content over the Dikiz bar,
    /// which follows the bar's switch in General, and a pinned theme (General, or the appearance picked here) pins the
    /// bar's and the clusters' appearance as the appex's root view does.
    static func composition(of content: NSView, input: PreviewInput) -> PreviewComposition {
        let composition = PreviewComposition(content: content, input: input)
        switch input.settings.theme {
        case .system: composition.appearance = nil
        case .light: composition.appearance = NSAppearance(named: .aqua)
        case .dark: composition.appearance = NSAppearance(named: .darkAqua)
        }
        return composition
    }

    private func renderThumbnail(_ plan: RenderPlan, ignoreSwitches: Bool, generation gen: Int) async {
        guard gen == generation else { return }
        guard let appex = plan.thumbnail else { thumbnail = .none; return }
        guard plan.thumbnailEnabled || ignoreSwitches else { thumbnail = .disabled; return }
        let input = plan.thumbnailInput(maximumSize: Self.thumbnailSize, scale: 2)
        let family = plan.family
        let result = await UILanguage.detached(priority: .userInitiated) { () -> (Data?, String?, String?, Int) in
            let started = Date()
            do {
                guard let d = try RenderRouter.thumbnail(appex: appex, input: input, family: family) else {
                    return (nil, nil, nil, Int(Date().timeIntervalSince(started) * 1000))
                }
                let png = ThumbnailCanvas.png(of: d, scale: 2)
                return (png, d.badge, png == nil ? "drawing failed" : nil, Int(Date().timeIntervalSince(started) * 1000))
            } catch {
                return (nil, nil, String(describing: error), Int(Date().timeIntervalSince(started) * 1000))
            }
        }.value
        guard gen == generation else { return }
        thumbnailMs = result.3
        if let err = result.2 { thumbnail = .failed(err); return }
        guard let png = result.0, let image = NSImage(data: png) else { thumbnail = .none; return }
        image.size = NSSize(width: image.size.width / 2, height: image.size.height / 2)
        thumbnail = .shown(image, badge: result.1)
    }

    public func clear() {
        generation += 1
        plan = nil
        lastJob = nil
        preview = .idle
        thumbnail = .idle
        previewMs = nil
        thumbnailMs = nil
    }
}

/// Keeps the hosted preview from taking drops. A WKWebView registers for file drags itself, so a
/// second file dropped on a Markdown preview would go to the web view; without registered types
/// AppKit walks up to the pane's own drop destination.
final class PreviewContainerView: NSView {
    private var content: NSView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func show(_ view: NSView) {
        if content !== view {
            content?.removeFromSuperview()
            content = view
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        Self.refuseDrops(view)
    }

    /// Views may register when they enter a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let content { Self.refuseDrops(content) }
    }

    static func refuseDrops(_ view: NSView) {
        if !view.registeredDraggedTypes.isEmpty { view.unregisterDraggedTypes() }
        view.subviews.forEach(refuseDrops)
    }
}
