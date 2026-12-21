import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import MediaKit

/// Principal class of MediaPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .mediaPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await MediaPreview.makeView(for: input)
    }
}
