import CoreGraphics
import DesignKit
import Foundation
import RenderKit

/// Thumbnail hook for EbookKit (called by the MediaThumbnail appex for family "ebook"):
/// OpenDocument → embedded Thumbnails/thumbnail.png (text page fallback); EPUB → cover
/// (the catalog leaves EPUB thumbnails to Books, see Catalog/ebook.yaml).
public enum EbookThumbnails {
    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        guard let format = EbookPreview.format(of: input.url) else { return nil }
        let side = max(input.maximumSize.width, input.maximumSize.height) * max(1, input.scale)
        let maxPixel = Int(min(2048, max(64, side)))
        let badge = input.url.pathExtension.uppercased()
        switch format {
        case .odf:
            // The embedded page image shows the document's text, so the text is read and checked for
            // key material before the image is drawn.
            guard let doc = try? OdfReader.read(url: input.url, wantImages: false, thumbnailMaxPixel: maxPixel, deadline: .thumbnail()), !doc.isSecret else { return nil }
            if let img = doc.thumbnail { return ThumbnailImage.drawing(img, maximumSize: input.maximumSize, badge: badge, page: true) }
            guard !doc.encrypted else { return nil }
            let text = DocBlocks.plainText(doc.blocks.filter { if case .notice = $0 { return false }; return true })
                .replacingOccurrences(of: "--- ", with: "").replacingOccurrences(of: " ---", with: "")
            return ThumbnailImage.textPage(title: doc.title, text: text, maximumSize: input.maximumSize, badge: badge)
        case .epub:
            guard let cover = EpubReader.coverImage(url: input.url, maxPixel: maxPixel) else { return nil }
            return ThumbnailImage.drawing(cover, maximumSize: input.maximumSize, badge: nil, page: true)
        }
    }
}
