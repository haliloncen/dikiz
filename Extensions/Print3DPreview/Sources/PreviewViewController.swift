import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import Print3D

/// Principal class of Print3DPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .print3DPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await Print3DPreview.makeView(for: input)
    }
}
