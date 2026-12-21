import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import EbookKit

/// Principal class of EbookPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .ebookPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await EbookPreview.makeView(for: input)
    }
}
