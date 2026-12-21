import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import PlainKit

/// Principal class of PlainPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .plainPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await PlainPreview.makeView(for: input)
    }
}
