import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import DiagramKit

/// Principal class of DiagramPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .diagramPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await DiagramPreview.makeView(for: input)
    }
}
