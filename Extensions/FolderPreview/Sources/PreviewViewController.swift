import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import FolderKit

/// Principal class of FolderPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .folderPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await FolderPreview.makeView(for: input)
    }
}
