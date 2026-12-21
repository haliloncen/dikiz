import AppKit
import Core
import RenderKit

/// View factory for the PackagePreview appex: installers, disk images, app
/// packages, bundles, binaries, VMs and Wallet passes. Parses off the main thread and shows a
/// card with the reason when a file is damaged (never throws for our own types).
public enum PackagePreview {
    static let log = DikizLog(category: "package")

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let url = input.url
        let inspection = await UILanguage.detached(priority: .userInitiated) { () -> Inspection in
            log.interval("inspect") {
                do { return try PackageInspector.inspect(url: url) }
                catch { return PackageInspector.fallback(url: url, error: error) }
            }
        }.value
        let view = ReportView(inspection)
        switch input.settings.theme {
        case .light: view.appearance = NSAppearance(named: .aqua)
        case .dark: view.appearance = NSAppearance(named: .darkAqua)
        case .system: break
        }
        return view
    }
}
