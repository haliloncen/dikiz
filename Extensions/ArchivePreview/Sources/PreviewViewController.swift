import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import ContainerCore
import Highlight

/// Principal class of ArchivePreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .archivePreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        ArchivePreview.textStyler = { CodeHighlighter.attributed($0, path: $1, fontSize: $2, dark: $3) }
        return try await ArchivePreview.makeView(for: input)
    }
}
