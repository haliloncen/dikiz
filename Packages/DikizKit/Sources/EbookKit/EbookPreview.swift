import AppKit
import Core
import DesignKit
import RenderKit

/// View factory for the EbookPreview appex: OpenDocument (embedded
/// thumbnail + text/tables/slides outline), EPUB (cover, details, contents, first chapter as
/// native text: no WebKit, so no document scripts can run). Comics are ContainerCore's.
/// Damaged files give a card instead of an error.
public enum EbookPreview {
    public enum Format { case odf, epub }

    public static func format(of url: URL) -> Format? {
        switch url.pathExtension.lowercased() {
        case "odt", "ods", "odp", "odg", "ott", "ots", "otp", "otg": return .odf
        case "epub": return .epub
        default: return nil
        }
    }

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let url = input.url
        let log = DikizLog(category: "ebook")
        guard let format = format(of: url) else {
            return CardView(title: url.lastPathComponent, subtitle: L10n.t("Could not read this file."), kind: .error)
        }
        switch format {
        case .odf:
            let doc = await UILanguage.detached(priority: .userInitiated) { log.interval("odf.read") { try? OdfReader.read(url: url) } }.value
            guard let doc else { return damagedCard(url) }
            return odfView(doc, fileName: url.lastPathComponent)
        case .epub:
            let book = await UILanguage.detached(priority: .userInitiated) { log.interval("epub.read") { try? EpubReader.read(url: url) } }.value
            guard let book else { return damagedCard(url) }
            return epubView(book, fileName: url.lastPathComponent)
        }
    }

    @MainActor
    static func damagedCard(_ url: URL) -> NSView {
        CardView(title: url.lastPathComponent, subtitle: L10n.t("This file is damaged or not in the expected format."), kind: .error)
    }

    @MainActor
    public static func odfView(_ doc: OdfDocument, fileName: String) -> NSView {
        let main: NSView
        if doc.blocks.isEmpty, let t = doc.thumbnail {
            main = CheckerImageView(image: t, checker: false, caption: L10n.t("Embedded preview"))
        } else if doc.blocks.isEmpty {
            main = CheckerImageView(image: nil, placeholder: doc.notices.first ?? L10n.t("No embedded preview in this file."))
        } else if doc.kind == .spreadsheet && !doc.isSecret {
            // Sheets keep their width and scroll both ways.
            let style = DocRenderer.Style(baseSize: 13, serif: false, maxTableWidth: nil)
            main = TextPanelView(attributed: DocRenderer.attributed(doc.blocks, style: style), wraps: false)
        } else {
            let style = DocRenderer.Style(baseSize: 14, serif: false, maxImageWidth: 560)
            main = TextPanelView(attributed: DocRenderer.attributed(doc.blocks, style: style), readingWidth: 720)
        }
        let sectionTitle = doc.kind == .spreadsheet ? L10n.t("Sheets") : doc.kind == .text ? L10n.t("Outline") : L10n.t("Slides")
        let side = TextPanelView(attributed: InfoText.build(
            title: doc.title ?? (fileName as NSString).deletingPathExtension, kind: doc.kindName, facts: doc.facts,
            sections: [InfoText.Section(title: sectionTitle, items: Array(doc.outline.prefix(400)), more: max(0, doc.outline.count - 400))],
            notices: doc.notices, leadImage: doc.thumbnail, leadImageMaxWidth: 220), background: .windowBackgroundColor)
        return TwoPaneView(main: main, side: side, sideWidth: 280, sideLeading: true)
    }

    @MainActor
    public static func epubView(_ book: EpubBook, fileName: String) -> NSView {
        let toc = book.toc
        let main: NSView
        if !book.chapter.isEmpty {
            main = TextPanelView(attributed: DocRenderer.attributed(book.chapter, style: DocRenderer.Style(baseSize: 15, serif: true, maxImageWidth: 520)), readingWidth: 640)
        } else {
            main = CheckerImageView(image: book.cover, checker: false, placeholder: book.notices.first ?? L10n.t("No embedded preview in this file."))
        }
        let side = TextPanelView(attributed: InfoText.build(
            title: book.title ?? (fileName as NSString).deletingPathExtension, kind: L10n.t("EPUB book"), facts: book.facts,
            sections: [InfoText.Section(title: L10n.t("Contents"), items: Array(toc.prefix(400)), more: max(0, toc.count - 400))],
            notices: book.notices, leadImage: book.cover, leadImageMaxWidth: 200), background: .windowBackgroundColor)
        return TwoPaneView(main: main, side: side, sideWidth: 280, sideLeading: true)
    }
}
