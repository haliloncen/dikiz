import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import DesignKit

/// Principal class of DesignPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .designPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await DesignPreview.makeView(for: input)
    }
}
