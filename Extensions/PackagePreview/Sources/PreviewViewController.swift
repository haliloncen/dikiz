import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import PackageKit

/// Principal class of PackagePreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .packagePreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await PackagePreview.makeView(for: input)
    }
}
