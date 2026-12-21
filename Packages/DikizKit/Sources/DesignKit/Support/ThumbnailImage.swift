import CoreGraphics
import CoreText
import Foundation
import RenderKit

/// Thumbnail drawings built from an embedded/decoded image (light theme, no WebKit).
public enum ThumbnailImage {
    /// Image size scaled to fit `maximumSize` (enlarged when smaller), in points.
    public static func fittedSize(_ size: CGSize, in maximumSize: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, maximumSize.width > 0, maximumSize.height > 0 else { return CGSize(width: 1, height: 1) }
        let scale = min(maximumSize.width / size.width, maximumSize.height / size.height)
        return CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
    }

    /// Draws `image` filling the context. `page` adds a white background and a hairline border
    /// (document pages such as ODF thumbnails); `pixelArt` uses nearest-neighbour scaling.
    public static func drawing(_ image: CGImage, maximumSize: CGSize, badge: String?, pixelArt: Bool = false, page: Bool = false) -> ThumbnailDrawing {
        let size = fittedSize(CGSize(width: image.width, height: image.height), in: maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            let rect = CGRect(origin: .zero, size: size)
            if page {
                ctx.setFillColor(Theme.thumbnail.background.cgColor)
                ctx.fill(rect)
            }
            ctx.interpolationQuality = pixelArt ? .none : .high
            ctx.draw(image, in: rect)
            if page {
                ctx.setStrokeColor(Theme.thumbnail.border.cgColor)
                ctx.setLineWidth(max(1, size.width / 256))
                ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            }
            return true
        }
    }

    /// A text page (title + first lines) for documents without an embedded preview.
    public static func textPage(title: String?, text: String, maximumSize: CGSize, badge: String?) -> ThumbnailDrawing? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty || !(title ?? "").isEmpty else { return nil }
        let size = ThumbnailCanvas.pageSize(fitting: maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ThumbnailCanvas.drawPage(in: ctx, size: size)
            var lines = body
            if let title, !title.isEmpty { lines = title + "\n\n" + body }
            ThumbnailCanvas.drawTextLines(String(lines.prefix(4000)), in: ctx, size: size, columns: 42)
            return true
        }
    }
}
