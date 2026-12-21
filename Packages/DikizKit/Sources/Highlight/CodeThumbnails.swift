import AppKit
import Core
import RenderKit
import SecretSniff
import TextCore

/// Drawing for the TextThumbnail appex (code, config, logs; Plain uses it too): the first lines
/// coloured with the light palette on a white page, like the system's text thumbnails, plus the
/// extension badge. Types that say more in a summary get a card (scene, diff, source map, LaTeX)
/// or a small label in the corner (package count, Kubernetes kind, "minified").
/// Reads at most `Limits.thumbnailTextBytes`; summaries read up to `summaryBytes`.
public enum CodeThumbnails {
    static let maxLineChars = 160
    static let columns: CGFloat = 60
    static let logExtensions: Set<String> = ["log", "out", "err"]
    /// Counts need more of the file than the lines that are drawn; past this they read "1,234+".
    static let summaryBytes = 1 << 20

    /// What the page of coloured lines shows.
    struct Page {
        var text: String
        var languageID: String
        /// Label in the top right corner.
        var label: String?
        /// The text is the end of the file (logs): the last lines matter.
        var fromEnd = false
    }

    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let url = input.url
        if SecretSniff.check(url: url).isSecret { return nil }
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        if let card = try ThumbnailCard.make(for: url) {
            return ThumbnailDrawing(contextSize: size, badge: badge(for: url)) { ctx in card.draw(in: ctx, size: size); return true }
        }
        guard var page = try page(url: url) else { return nil }
        // A log shows its last lines: keep as many of the last ones as the page holds.
        if page.fromEnd {
            let capacity = ThumbnailCanvas.textLineCapacity(size: size, columns: columns)
            let lines = page.text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count > capacity { page.text = lines.suffix(capacity).joined(separator: "\n") }
        }
        return pageDrawing(page.text, languageID: page.languageID, label: page.label, size: size, badge: badge(for: url))
    }

    /// The code page for text another module has already read and masked (property lists: DataKit's
    /// `DataThumbnails.propertyListText`). Same look as every code thumbnail.
    public static func drawing(maskedText text: String, languageID: String, for input: ThumbnailInput) -> ThumbnailDrawing {
        pageDrawing(text, languageID: languageID, label: nil, size: ThumbnailCanvas.pageSize(fitting: input.maximumSize),
                    badge: badge(for: input.url))
    }

    static func pageDrawing(_ text: String, languageID: String, label: String?, size: CGSize, badge: String?) -> ThumbnailDrawing {
        // Same metrics as ThumbnailCanvas.drawTextLines: about `columns` characters per line.
        let fontSize = max(2, (size.width - 2 * size.width * 0.06) / (columns * 0.6))
        let attributed = colour(text, languageID: languageID, fontSize: fontSize)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ThumbnailCanvas.drawPage(in: ctx, size: size)
            ThumbnailCanvas.drawTextLines(attributed.string, in: ctx, size: size, columns: columns, attributed: attributed)
            if let label { ThumbnailCard.drawLabel(label, in: ctx, size: size) }
            return true
        }
    }

    static func thumbnailText(url: URL) throws -> String? { try page(url: url)?.text }

    /// The text a thumbnail shows: head of the file (tail for logs), secret values hidden,
    /// minified files broken into lines, ANSI escapes stripped, tabs expanded, lines clipped.
    static func page(url: URL) throws -> Page? {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let isLog = logExtensions.contains(ext)
        guard let decoded = try read(url, maxBytes: Limits.thumbnailTextBytes, tail: isLog) else { return nil }
        // The caller's check(url:) scanned the head; a log's tail lies past it. Scan what is drawn
        // (it goes into Finder's thumbnail cache).
        if SecretSniff.checkShown(text: decoded.text, fileName: name).isSecret { return nil }
        var text = decoded.text
        var lang = CodeLanguages.languageID(forFileName: name, content: CodeLanguages.contentHead(text, fileName: name))
        if isLog, lang == "plaintext" { lang = "log" }
        // The same entry point as the preview (values never reach Finder's cache): env files show
        // their keys only, everything else the preview's masked text.
        if let masked = TextMasking.mask(text, fileName: name, languageID: lang, form: .thumbnail) {
            text = masked.text
            switch masked.format {
            case .vpn: lang = "conf"
            case .envSuffix(envLike: true): lang = "dotenv"
            default: break
            }
        }
        if ANSI.containsEscapes(text) { text = ANSI.parse(text).text }
        var label: String?
        if lang == "json" || lang == "xml" || CodeLanguages.prettyFlavours[lang] != nil {
            let index = LineIndex(text as NSString)
            let minified = ContentSniff.looksMinified(longestLine: index.longestLine, lineCount: index.count, length: index.length)
            if let flavour = CodeLanguages.prettyFlavours[lang] {
                if minified, let f = CodePretty.format(text, flavour) {
                    text = f.text
                    // One long line in a written file does not make it a minified one.
                    if index.length / max(1, index.count) > 500 { label = L10n.minified }
                }
            } else if minified || index.longestLine > 2_000 {
                text = lang == "json" ? JSONPretty.format(text) : XMLPretty.format(text)
            }
        }
        if lang == "yaml", let kinds = kubernetesKinds(text) { label = kinds }
        if LockfileSummary.isLockfileName(name), let whole = decoded.truncated ? try read(url, maxBytes: summaryBytes) : decoded,
           let s = LockfileSummary.parse(fileName: name, text: whole.text), s.packages > 0 {
            label = L10n.packages(s.packages, partial: whole.truncated)
            if lang == "plaintext" { lang = s.language }
        }

        var lines: [Substring] = []
        let all = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
        let slice = isLog && decoded.fromEnd ? all.suffix(Limits.thumbnailTextLines + 1) : all.prefix(Limits.thumbnailTextLines)
        for line in slice { lines.append(line.prefix(maxLineChars)) }
        if isLog, lines.last?.isEmpty == true { lines.removeLast() }
        return Page(text: lines.joined(separator: "\n").replacingOccurrences(of: "\t", with: "    "), languageID: lang, label: label,
                    fromEnd: isLog && decoded.fromEnd)
    }

    /// Decoded start (or end) of a text file; nil for binary files and video.
    static func read(_ url: URL, maxBytes: Int, tail: Bool = false) throws -> DecodedText? {
        let head = try FileReading.prefix(of: url, maxBytes: Limits.binarySniffBytes)
        if MPEGTS.isTransportStream(head) || TextDecoding.looksBinary(head) { return nil }
        guard let d = tail ? try TextDecoding.readTail(url, maxBytes: maxBytes) : try TextDecoding.read(url, maxBytes: maxBytes) else { return nil }
        guard d.text.hasPrefix("\u{FEFF}") else { return d }
        return DecodedText(text: String(d.text.dropFirst()), encoding: d.encoding, encodingName: d.encodingName, hadBOM: true,
                           lineEnding: d.lineEnding, truncated: d.truncated, totalBytes: d.totalBytes, fromEnd: d.fromEnd)
    }

    /// "Deployment", or "Deployment +2" when the manifest has more kinds.
    static func kubernetesKinds(_ text: String) -> String? {
        let y = YAMLSummary.parse(text)
        guard y.flavour == "Kubernetes", let first = y.kinds.first else { return nil }
        let others = Set(y.kinds).count - 1
        return others > 0 ? "\(first) +\(others)" : first
    }

    /// CoreText-ready coloured text (light palette).
    static func colour(_ text: String, languageID: String, fontSize: CGFloat) -> NSAttributedString {
        let palette = CodePalette(mode: .light, fontSize: fontSize, coreText: true)
        let colourer = Colourer(text: text as NSString, language: CodeLanguages.language(languageID), palette: palette)
        return colourer.attributedString()
    }

    /// Extension badge ("SWIFT", "ENV" for .env, nil for Dockerfile-like names).
    static func badge(for url: URL) -> String? {
        let ext = url.pathExtension
        if !ext.isEmpty { return String(ext.uppercased().prefix(10)) }
        let name = url.lastPathComponent
        if name.hasPrefix("."), name.count <= 8 { return String(name.dropFirst()).uppercased() }
        return nil
    }
}
