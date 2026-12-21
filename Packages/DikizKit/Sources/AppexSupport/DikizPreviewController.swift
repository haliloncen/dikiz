import AppKit
import Core
import QuickLookUI
import RenderKit
import TypeCatalog

/// Base class for every view-based preview appex. The appex subclass (principal class
/// `$(PRODUCT_MODULE_NAME).PreviewViewController`) overrides `appex` and `makeContent(for:)`.
/// Logs the DIKIZ-HANDLED marker, re-reads settings, resolves the catalog
/// entry, runs the factory on the main actor, puts the Dikiz bar under the content and reports errors back to Quick Look.
open class DikizPreviewController: NSViewController, QLPreviewingController {
    open var appex: Appex { fatalError("override appex") }

    /// Build the content view. Throw to let the system fall back (generic preview).
    @MainActor
    open func makeContent(for input: PreviewInput) async throws -> NSView {
        input.stubCard(family: appex.family)
    }

    public lazy var log = DikizLog(appex: appex)

    /// The settings of one request: the App Group's, read again every time. Tests override it, so that they neither read
    /// nor need the settings of the Mac they run on.
    open func loadSettings() -> SharedSettings {
        SharedSettings.load()
    }

    open override func loadView() {
        view = PreviewContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    }

    public func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        let uti = DikizLog.contentTypeIdentifier(of: url)
        log.handled(appex, url: url, uti: uti)
        let settings = loadSettings()
        guard settings.isEnabled(appex) else {
            log.logger.notice("DIKIZ-RESULT declined appex=\(self.appex.rawValue, privacy: .public) reason=disabled")
            handler(DikizError.disabledInSettings(appex))
            return
        }
        let entry = Catalog.entry(for: url, contentType: uti)
        let input = PreviewInput(url: url, contentType: uti, catalogEntryID: entry?.id,
                                 catalogFamily: entry?.family, settings: settings)
        let started = Date()
        Task { @MainActor in
            do {
                let content = try await self.makeContent(for: input)
                self.show(content, for: input)
                self.log.logger.notice("DIKIZ-RESULT ok appex=\(self.appex.rawValue, privacy: .public) ms=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)")
                handler(nil)
            } catch {
                self.log.logger.notice("DIKIZ-RESULT error appex=\(self.appex.rawValue, privacy: .public) error=\(String(describing: error), privacy: .public)")
                handler(error)
            }
        }
    }

    /// The content and the Dikiz bar under it (`PreviewComposition`, the same view `dikiz-render` draws), over the whole
    /// preview. Only after `makeContent` succeeded: when it throws, nothing here changes and Quick Look falls back.
    @MainActor
    private func show(_ content: NSView, for input: PreviewInput) {
        view.subviews.forEach { $0.removeFromSuperview() }
        (view as? PreviewContainerView)?.pin(input.settings.theme)
        let composition = PreviewComposition(content: content, input: input)
        composition.frame = view.bounds
        composition.autoresizingMask = [.width, .height]
        view.addSubview(composition)
    }
}

/// Root view of every preview. A fixed theme (setting) applies to all content here, so no module has
/// to handle it; the background then no longer comes from the Quick Look panel, so it is drawn too.
final class PreviewContainerView: NSView {
    private var isPinned = false

    func pin(_ theme: SharedSettings.Theme) {
        isPinned = theme != .system
        switch theme {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isPinned else { return }
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}
