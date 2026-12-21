import Foundation
import RenderKit

/// Thumbnail hook for DesignKit (called by the MediaThumbnail appex for family "design"):
/// the file's own embedded preview, the decoded first Aseprite frame, or an IDML text page.
/// Returns nil (system icon) when the file has nothing to show.
public enum DesignThumbnails {
    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        guard let format = DesignFormat.from(url: input.url) else { return nil }
        let side = max(input.maximumSize.width, input.maximumSize.height) * max(1, input.scale)
        let maxPixel = Int(min(2048, max(64, side)))
        let badge = input.url.pathExtension.uppercased()
        if let t = DesignReader.thumbnail(url: input.url, format: format, maxPixel: maxPixel) {
            return ThumbnailImage.drawing(t.image, maximumSize: input.maximumSize, badge: badge, pixelArt: t.pixelArt, page: t.page)
        }
        if format == .idml, let (title, text) = DesignReader.idmlText(url: input.url) {
            return ThumbnailImage.textPage(title: title, text: text, maximumSize: input.maximumSize, badge: badge)
        }
        return nil
    }
}
