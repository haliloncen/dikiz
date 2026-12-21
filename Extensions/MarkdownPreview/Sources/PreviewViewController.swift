import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import MarkdownCore

/// Principal class of MarkdownPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .markdownPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await MarkdownPreview.makeView(for: input)
    }
}
