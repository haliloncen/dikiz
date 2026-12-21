import AppKit
import AppexSupport
import Core
import DiagramKit
import RenderKit
import TypeCatalog
import Highlight

/// Principal class of CodePreview.appex. Keep it thin: logic lives in DikizKit.
final class PreviewViewController: DikizPreviewController {
    override var appex: Appex { .codePreview }

    @MainActor
    override func makeContent(for input: PreviewInput) async throws -> NSView {
        if let animation = LottieSupport.previewIfAnimation(input.url) { return animation }
        return try await CodePreview.makeView(for: input)
    }
}
