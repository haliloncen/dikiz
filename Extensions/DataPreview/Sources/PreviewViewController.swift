import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import DataKit

/// Principal class of DataPreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .dataPreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        try await DataPreview.makeView(for: input)
    }
}
