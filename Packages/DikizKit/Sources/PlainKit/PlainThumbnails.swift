import Core
import Foundation
import RenderKit
import SecretSniff
import TextCore

/// Drawing for the PlainThumbnail appex (on by default): dotfiles, extensionless scripts,
/// plain text with the right encoding (CP1254 Turkish, CP437 `.nfo`).
/// - reads at most 64 KB (`Limits.thumbnailTextBytes`);
/// - secret files (name, location or content) → nil: nothing is drawn, the system keeps its icon;
/// - binary → nil at once (NUL/control bytes in the first 8 KB);
/// - secret values masked like the preview (`TextMasking`), `.env` → key names only;
/// - light theme, monochrome like Apple's text thumbnails.
public enum PlainThumbnails {
    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        guard let text = thumbnailText(for: input.url) else { return nil }
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        let firstLine = text.text.prefix(while: { $0 != "\n" && $0 != "\r" })
        let badge = NameRouting.badge(fileName: input.url.lastPathComponent, firstLine: firstLine)
        let body = text.text
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ThumbnailCanvas.drawPage(in: ctx, size: size)
            ThumbnailCanvas.drawTextLines(body, in: ctx, size: size)
            return true
        }
    }

    /// The text a thumbnail shows (at most `Limits.thumbnailTextLines` lines), or nil to decline.
    static func thumbnailText(for url: URL) -> PlainText? {
        let name = url.lastPathComponent
        guard FileReading.isRegularFile(url), let total = FileReading.size(of: url), total > 0 else { return nil }
        if SecretSniff.checkName(name, path: url.path).isSecret { return nil }
        guard var data = try? FileReading.prefix(of: url, maxBytes: Limits.thumbnailTextBytes) else { return nil }
        if TextSniffer.looksBinary(data) { return nil } // fast failure: nothing is drawn for binaries
        if SecretSniff.checkContent(data, fileName: name).isSecret { return nil }
        if let payload = TextSniffer.binaryStart(data) { data = data.prefix(payload) }
        guard var text = TextSniffer.decode(data, fileName: name, truncated: Int64(data.count) < total, totalBytes: total,
                                            xattrEncoding: TextDecoding.xattrEncoding(of: url)) else { return nil }
        // The preview's masking (TextMasking): env files show their keys only, everything else the
        // preview's masked text. Thumbnails never reveal values.
        if let masked = TextMasking.mask(text.text, fileName: name, languageID: PlainPreview.maskingLanguage(name, text.text), form: .thumbnail) {
            text.text = masked.text
        }
        var lines = text.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .prefix(Limits.thumbnailTextLines)
        // Leading blank lines waste the small page.
        while let first = lines.first, first.allSatisfy({ $0 == " " || $0 == "\t" }) , lines.count > 1 { lines = lines.dropFirst() }
        text.text = lines.map { $0.count > 200 ? String($0.prefix(200)) : String($0) }.joined(separator: "\n")
        if text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        return text
    }
}
