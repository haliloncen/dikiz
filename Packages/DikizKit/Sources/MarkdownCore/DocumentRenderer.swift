import Core
import Foundation
import RenderKit
import SecretSniff
import TextCore

/// Which renderer a file goes to.
public enum DocumentKind: String, CaseIterable {
    case markdown, mdx, rmarkdown, mermaidFile, notebook, mhtml, man, feed, docc

    /// By extension first, then catalog entry id; Markdown when unknown.
    public static func detect(url: URL, catalogEntryID: String? = nil) -> DocumentKind {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "md", "markdown", "mdown", "mkd", "mkdn", "mdwn": return .markdown
        case "mdx": return .mdx
        case "rmd", "qmd": return .rmarkdown
        case "mmd", "mermaid": return .mermaidFile
        case "ipynb": return .notebook
        case "mhtml", "mht": return .mhtml
        case "man", "mdoc", "roff", "1", "2", "3", "4", "5", "6", "7", "8", "9": return .man
        case "rss", "atom", "opml": return .feed
        case "tutorial", "guide": return .docc
        default: break
        }
        switch catalogEntryID {
        case "markdown-variants": return .rmarkdown
        case "mermaid": return .mermaidFile
        case "jupyter": return .notebook
        case "mhtml": return .mhtml
        case "man": return .man
        case "rss-opml": return .feed
        case "docc": return .docc
        default: return .markdown
        }
    }

    /// Bytes read for a preview (structured formats need the whole file).
    public var previewReadLimit: Int {
        switch self {
        // 48 MB: a 95 MB notebook took 4.1 s to first content (budget 5 s).
        case .notebook: return 48 * 1024 * 1024
        case .mhtml: return 64 * 1024 * 1024
        case .feed: return 16 * 1024 * 1024
        default: return Limits.textShownBytesWhenHuge
        }
    }

    /// True when a truncated read cannot be rendered (JSON, MIME).
    var needsWholeFile: Bool { self == .notebook || self == .mhtml }
}

/// Turns a file (or its bytes) into a `RenderedPage`. Pure: no WebKit, no main actor, so it is
/// testable headless and usable from the thumbnail side.
public enum DocumentRenderer {
    public static func page(for url: URL, catalogEntryID: String? = nil, language: String? = nil) throws -> RenderedPage {
        let kind = DocumentKind.detect(url: url, catalogEntryID: catalogEntryID)
        let total = FileReading.size(of: url) ?? 0
        if kind.needsWholeFile && total > Int64(kind.previewReadLimit) {
            let note = MDStrings.format(.tooLarge, MDStrings.byteCount(total), language: language)
            return RenderedPage(html: MarkdownPage.wrap(body: "<p class=\"dikiz-notice\">\(HTMLText.escape(note))</p>", title: url.lastPathComponent),
                                title: url.lastPathComponent, kind: kind.rawValue)
        }
        let data = try FileReading.prefix(of: url, maxBytes: kind.previewReadLimit)
        return limitingPictures(page(data: data, kind: kind, fileName: url.lastPathComponent, totalBytes: total, language: language,
                    xattrEncoding: TextDecoding.xattrEncoding(of: url)))
    }

    /// WebKit decodes `data:` pictures at full size, so those that do not fit are replaced first.
    static func limitingPictures(_ page: RenderedPage, bytes: Int = Limits.pagePictureBytes, maxPictureBytes: Int = Limits.pictureMaxBytes) -> RenderedPage {
        var pictures = EmbeddedPictures(bytes: bytes, maxPictureBytes: maxPictureBytes)
        var page = page
        page.html = pictures.limitHTML(page.html)
        return page
    }

    public static func page(data: Data, kind: DocumentKind, fileName: String, totalBytes: Int64? = nil,
                            language: String? = nil, xattrEncoding: String.Encoding? = nil) -> RenderedPage {
        let total = totalBytes ?? Int64(data.count)
        let truncated = Int64(data.count) < total
        // The viewer's check(url:) saw the first 2 MB; notebooks, MHTML and feeds read far more.
        if DocumentSecrets.isSecret(data, fileName: fileName) { return secretPage(fileName: fileName, kind: kind, language: language) }
        var notice: String?
        if truncated {
            notice = MDStrings.format(.truncated, MDStrings.byteCount(Int64(data.count)), MDStrings.byteCount(total), language: language)
        }
        switch kind {
        case .notebook:
            guard let nb = (try? Notebook.parse(data))?.masked() else {
                return textFallback(data, fileName: fileName, language: language, notice: notice, label: "json")
            }
            let (body, math, mermaid) = nb.html(language: language)
            let title = nb.title ?? fileName
            let lang = HTMLText.looksTurkish(nb.cells.prefix(20).map(\.source).joined(separator: " ")) ? "tr" : "en"
            return RenderedPage(html: MarkdownPage.wrap(body: body, title: title, lang: lang, bodyClass: "notebook", notice: notice),
                                title: title, needsMath: math, needsMermaid: mermaid, kind: kind.rawValue)
        case .mhtml:
            guard let archive = MHTMLArchive.parse(data) else {
                return textFallback(data, fileName: fileName, language: language, notice: notice, label: "")
            }
            // Parts may be base64 or quoted-printable: scan them decoded too.
            if DocumentSecrets.isSecret(archive, fileName: fileName) { return secretPage(fileName: fileName, kind: kind, language: language) }
            let (html, title) = archive.renderPage(language: language)
            return RenderedPage(html: html, title: title ?? fileName, kind: kind.rawValue)
        case .feed:
            let feed = FeedDocument.parse(data)
            let title = feed.title.isEmpty ? fileName : feed.title
            return RenderedPage(html: MarkdownPage.wrap(body: feed.bodyHTML(language: language), title: title, bodyClass: "feed", notice: notice),
                                title: title, kind: kind.rawValue)
        default:
            break
        }
        // Text formats.
        guard let decoded = TextDecoding.decode(data, truncated: truncated, totalBytes: total, xattrEncoding: xattrEncoding) else {
            let body = "<p class=\"dikiz-notice\">\(HTMLText.escape(MDStrings.text(.binaryFile, language: language)))</p>"
            return RenderedPage(html: MarkdownPage.wrap(body: body, title: fileName), title: fileName, kind: kind.rawValue)
        }
        return page(text: decoded.text, kind: kind, fileName: fileName, language: language, notice: notice)
    }

    /// The page shown instead of a document that holds a secret.
    static func secretPage(fileName: String, kind: DocumentKind, language: String?) -> RenderedPage {
        let body = "<p class=\"dikiz-notice\"><strong>\(HTMLText.escape(MDStrings.text(.secretTitle, language: language)))</strong> "
            + "\(HTMLText.escape(MDStrings.text(.secretSubtitle, language: language)))</p>"
        var page = RenderedPage(html: MarkdownPage.wrap(body: body, title: fileName), title: fileName, kind: kind.rawValue)
        page.isSecret = true
        return page
    }

    public static func page(text: String, kind: DocumentKind, fileName: String, language: String? = nil, notice: String? = nil) -> RenderedPage {
        let text = DocumentSecrets.mask(text, fileName: fileName)
        switch kind {
        case .man:
            guard ManPage.isRoff(text) else {
                let note = [notice, MDStrings.text(.notRoff, language: language)].compactMap { $0 }.joined(separator: " ")
                return RenderedPage(html: MarkdownPage.wrap(body: "<pre>\(HTMLText.escape(text))</pre>", title: fileName, notice: note),
                                    title: fileName, kind: kind.rawValue)
            }
            let man = ManPage.render(text, language: language)
            let title = man.title.isEmpty ? fileName : "\(man.title)(\(man.section))"
            return RenderedPage(html: MarkdownPage.wrap(body: man.bodyHTML(language: language), title: title, bodyClass: "man", notice: notice),
                                title: man.nameLine ?? title, kind: kind.rawValue)
        case .mermaidFile:
            if let type = MarkdownVariants.mermaidType(text) {
                let body = "<h1 class=\"mermaid-title\">\(HTMLText.escape(fileName))</h1><div class=\"feed-meta\">\(HTMLText.escape(MDStrings.text(.mermaidDiagram, language: language))) · \(HTMLText.escape(type))</div>\n"
                    + MermaidHTML.block(source: text, language: language)
                return RenderedPage(html: MarkdownPage.wrap(body: body, title: fileName, notice: notice), title: fileName,
                                    needsMermaid: true, kind: kind.rawValue)
            }
            return markdownPage(text, flavor: .multimarkdown, fileName: fileName, language: language, notice: notice, kind: kind)
        case .mdx:
            return markdownPage(text, flavor: .mdx, fileName: fileName, language: language, notice: notice, kind: kind)
        case .rmarkdown:
            return markdownPage(text, flavor: .rmarkdown, fileName: fileName, language: language, notice: notice, kind: kind)
        case .docc:
            return markdownPage(text, flavor: .docc, fileName: fileName, language: language, notice: notice, kind: kind)
        default:
            return markdownPage(text, flavor: .gfm, fileName: fileName, language: language, notice: notice, kind: .markdown)
        }
    }

    static func markdownPage(_ text: String, flavor: MarkdownOptions.Flavor, fileName: String, language: String?,
                             notice: String?, kind: DocumentKind) -> RenderedPage {
        var options = MarkdownOptions()
        options.flavor = flavor
        options.language = language
        let doc = MarkdownHTML.document(text, options: options)
        let lang = HTMLText.looksTurkish(doc.sample) ? "tr" : "en"
        let title = doc.title ?? fileName
        var body = doc.html
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body = "<p class=\"fm-null\">\(HTMLText.escape(MDStrings.text(.emptyDocument, language: language)))</p>"
        }
        return RenderedPage(html: MarkdownPage.wrap(body: body, title: title, lang: lang, notice: notice), title: title,
                            needsMath: doc.hasMath, needsMermaid: doc.hasMermaid, kind: kind.rawValue)
    }

    static func textFallback(_ data: Data, fileName: String, language: String?, notice: String?, label: String) -> RenderedPage {
        let decoded = TextDecoding.decode(data.prefix(Limits.textShownBytesWhenHuge), truncated: data.count > Limits.textShownBytesWhenHuge)?.text ?? ""
        let text = DocumentSecrets.mask(decoded, fileName: fileName, language: label.isEmpty ? "plaintext" : label)
        let body = "<pre class=\"code\"><code>\(CodeColoring.html(code: text, label: label))</code></pre>"
        return RenderedPage(html: MarkdownPage.wrap(body: body, title: fileName, notice: notice), title: fileName, kind: "text")
    }
}

/// Secret checks over everything a Markdown-family viewer shows (not only the file head).
public enum DocumentSecrets {
    /// The text with credentials hidden (`TextMasking`, the entry point of every text viewer;
    /// Markdown: `MarkdownMasking`): front matter, fenced code by its language, prose and tables,
    /// so the page, its front matter table and its thumbnail never show them (owner rule
    /// 2026-12-19: masking has no exceptions).
    public static func mask(_ text: String, fileName: String, language: String = "markdown") -> String {
        TextMasking.mask(text, fileName: fileName, languageID: language)?.text ?? text
    }

    /// Raw bytes, all of them (windowed), with XML/HTML line-break entities decoded too.
    public static func isSecret(_ data: Data, fileName: String) -> Bool {
        SecretSniff.checkShown(data, fileName: fileName).isSecret
    }

    /// Decoded text parts of an MHTML archive (base64 and quoted-printable bodies).
    public static func isSecret(_ archive: MHTMLArchive, fileName: String) -> Bool {
        for part in archive.parts {
            let type = part.contentType
            guard type.hasPrefix("text/") || type.contains("xml") || type.contains("json") || type.contains("javascript") else { continue }
            if SecretSniff.checkShown(text: part.text, fileName: fileName).isSecret { return true }
        }
        return false
    }
}
