import CoreGraphics
import Foundation
import SecretSniff

/// Comic book archives (CBZ = zip, CBR = rar, CB7 = 7z, CBT = tar): pages are the image
/// entries in natural name order; ComicInfo.xml (if present) gives title/series/number.
public enum ComicBook {
    public static let extensions: Set<String> = ["cbz", "cbr", "cb7", "cbt"]
    static let pageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff", "jp2"]

    public static func isComic(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    /// Image entries in reading order (macOS metadata and hidden files skipped).
    public static func pages(of doc: ArchiveDocument) -> [ArchiveItem] {
        doc.listing.items
            .filter { $0.kind == .file && !$0.isMacMetadata && !$0.name.hasPrefix(".") && !$0.isEncrypted
                && pageExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// One page decoded in memory and downsampled to `maxPixels` on the long side.
    public static func pageImage(_ doc: ArchiveDocument, _ page: ArchiveItem, maxPixels: Int,
                                 time: TimeInterval = ArchiveLimits.entryPreviewTime) -> CGImage? {
        if let s = page.size, s > UInt64(ArchiveLimits.entryImageBytes) { return nil }
        guard let d = try? doc.read(page, limit: ArchiveLimits.entryImageBytes, time: time), d.complete else { return nil }
        return EntryContent.image(from: d.data, maxPixels: maxPixels)
    }

    /// ComicInfo.xml card for CBZ (other containers: read through the document).
    static func summary(zip: ZipArchive, ext: String) -> SummaryCard? {
        guard extensions.contains(ext) else { return nil }
        let info = zip.entries.first { $0.name.lowercased() == "comicinfo.xml" }
        let d = info.flatMap { try? zip.data(for: $0, maxBytes: 1 << 20) }
        return summary(comicInfo: d, pageCount: nil)
    }

    static func summary(comicInfo: Data?, pageCount: Int?) -> SummaryCard? {
        var rows: [SummaryCard.Row] = []
        if let d = comicInfo, SecretSniff.checkContent(d).isSecret {
            rows.append(.init(L10n.t("Summary"), SecretSniff.cardTitle)) // details with key material are not shown
        } else if let d = comicInfo {
            let v = XMLValues.values(["Title", "Series", "Number", "Writer", "Publisher", "Year", "PageCount", "Summary"], in: d)
            for (k, label) in [("Title", "Title"), ("Series", "Series"), ("Number", "Number"), ("Writer", "Writer"),
                               ("Publisher", "Publisher"), ("Year", "Created"), ("Summary", "Summary")] {
                if let s = v[k], !s.isEmpty { rows.append(.init(L10n.t(label), String(s.prefix(400)))) }
            }
        }
        if let n = pageCount { rows.append(.init(L10n.t("Pages"), "\(n)")) }
        return rows.isEmpty ? nil : SummaryCard(title: L10n.t("Comic book"), rows: rows)
    }

    /// Title line for the preview header: "Series #Number: Title" when ComicInfo has them.
    public static func title(_ doc: ArchiveDocument) -> String {
        guard let rows = doc.summary?.rows else { return doc.displayName }
        let get = { (k: String) in rows.first { $0.key == L10n.t(k) }?.value }
        var parts: [String] = []
        if let s = get("Series") { parts.append(get("Number").map { "\(s) #\($0)" } ?? s) }
        if let t = get("Title") { parts.append(t) }
        return parts.isEmpty ? doc.displayName : parts.joined(separator: ": ")
    }

    /// For non-zip comics: read ComicInfo.xml through the document.
    static func loadSummary(_ doc: ArchiveDocument) {
        guard doc.summary == nil else { return }
        if let info = doc.listing.items.first(where: { $0.name.lowercased() == "comicinfo.xml" }),
           let d = try? doc.read(info, limit: 1 << 20, time: 0.5) {
            doc.summary = summary(comicInfo: d.data, pageCount: nil)?.masked()
        }
    }
}
