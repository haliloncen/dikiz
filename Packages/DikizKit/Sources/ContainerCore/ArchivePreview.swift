import AppKit
import Core
import RenderKit

/// View factory for the ArchivePreview appex. Lists the archive off the main
/// thread within `ArchiveLimits` and never throws for archive content: damaged or unknown
/// files get a card (Quick Look would not fall back to another extension anyway).
public enum ArchivePreview {
    /// Colours entry text: (text, file name, font size, dark) → attributed text, called off the
    /// main thread. Set by the appex so ContainerCore itself does not depend on Highlight.
    nonisolated(unsafe) public static var textStyler: (@Sendable (String, String, CGFloat, Bool) -> NSAttributedString)?

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let url = input.url
        let settings = input.settings
        let isComic = ComicBook.isComic(url)
        let result: Result<Prepared, Error> = await UILanguage.detached(priority: .userInitiated) {
            Result { try prepare(url: url, comic: isComic) }
        }.value
        switch result {
        case .success(let p): return view(for: p, settings: settings)
        case .failure(let error):
            return TextCard.make(title: L10n.f("Could not read the archive: %@", L10n.error(error)),
                                 rows: [.init(L10n.t("Name"), ArchiveSafety.displayName(url.lastPathComponent))])
        }
    }

    /// Everything decided off the main thread.
    struct Prepared {
        let doc: ArchiveDocument
        var single: EntryContent?
        var comicPages: [ArchiveItem] = []
        var comicThumbs: [CGImage?] = []
    }

    static func prepare(url: URL, comic: Bool) throws -> Prepared {
        let deadline = Date().addingTimeInterval(ArchiveLimits.firstContentTime)
        let doc = try ArchiveInspector.open(url: url)
        var p = Prepared(doc: doc)
        if doc.kind == .compressed, let item = doc.listing.items.first {
            p.single = doc.content(for: item, deadline: deadline)
        }
        if comic {
            ComicBook.loadSummary(doc)
            p.comicPages = ComicBook.pages(of: doc)
            p.comicThumbs = ComicView.firstThumbnails(doc, p.comicPages, deadline: min(deadline, Date().addingTimeInterval(1.5)))
        }
        if p.single == nil && p.comicPages.isEmpty { _ = doc.tree }      // sorted here, not on the main thread
        return p
    }

    @MainActor
    static func view(for p: Prepared, settings: SharedSettings) -> NSView {
        let doc = p.doc
        if !p.comicPages.isEmpty {
            return ComicView(doc: doc, pages: p.comicPages, thumbnails: p.comicThumbs)
        }
        if doc.kind == .compressed, let c = p.single { return SingleFileView(doc: doc, content: c, settings: settings) }
        if doc.kind == .unknown {
            return TextCard.make(title: L10n.t("Unrecognised archive"), rows: [
                .init(L10n.t("Name"), ArchiveSafety.displayName(doc.displayName)),
                .init(L10n.t("Size"), doc.fileSize.map(L10n.bytes) ?? "—")])
        }
        return ArchiveBrowserView(doc: doc, settings: settings)
    }
}
