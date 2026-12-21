import AppKit
import Core
import RenderKit

/// View factory for the DesignPreview appex: embedded preview image (or
/// page grid / text body) plus a side panel with facts, layers and outlines. Never throws for
/// damaged content: Quick Look would show its generic preview and no other extension.
public enum DesignPreview {
    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let log = DikizLog(category: "design")
        guard let format = DesignFormat.from(url: input.url) else {
            return CardView(title: input.url.lastPathComponent, subtitle: L10n.t("Could not read this file."), kind: .error)
        }
        let url = input.url
        let doc = await UILanguage.detached(priority: .userInitiated) {
            log.interval("design.read") { DesignReader.document(url: url, format: format) }
        }.value
        return view(for: doc)
    }

    /// The preview view for an already-read document (tests and the appex share this).
    @MainActor
    public static func view(for doc: DesignDocument) -> NSView {
        let main: NSView
        if doc.pages.count > 1 {
            main = ImageGridView(images: doc.pages, labels: doc.pages.indices.map { L10n.f("Page %d", $0 + 1) })
        } else if let img = doc.image {
            main = CheckerImageView(image: img, pixelArt: doc.pixelArt, caption: doc.imageCaption)
        } else if !doc.body.isEmpty {
            main = TextPanelView(attributed: DocRenderer.attributed(doc.body), readingWidth: 680)
        } else {
            main = CheckerImageView(image: nil, placeholder: doc.notices.first ?? L10n.t("No embedded preview in this file."))
        }
        let info = InfoText.build(title: doc.title, kind: doc.kind, facts: doc.facts, sections: doc.sections, notices: doc.notices)
        let side = TextPanelView(attributed: info, background: .windowBackgroundColor)
        return TwoPaneView(main: main, side: side, sideWidth: 280, sideLeading: false)
    }
}
