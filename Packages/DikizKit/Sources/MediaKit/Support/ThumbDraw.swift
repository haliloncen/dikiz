import AppKit
import CoreText
import RenderKit

/// Thumbnail drawing helpers (light theme only, points, origin bottom-left).
enum ThumbDraw {
    /// Size of an image of `pixelSize` fitted into `maximumSize` (never larger than the image
    /// itself unless it is tiny, then at most 8x so icons/pixel art still fill some space).
    static func fit(_ pixelSize: CGSize, in maximumSize: CGSize) -> CGSize {
        guard pixelSize.width > 0, pixelSize.height > 0 else { return maximumSize }
        var s = min(maximumSize.width / pixelSize.width, maximumSize.height / pixelSize.height)
        if s > 1 { s = min(s, 8) }
        return CGSize(width: max(1, floor(pixelSize.width * s)), height: max(1, floor(pixelSize.height * s)))
    }

    /// The image itself as the thumbnail (like Apple's image thumbnails).
    static func image(_ image: CGImage, maximumSize: CGSize, badge: String?) -> ThumbnailDrawing {
        let size = fit(CGSize(width: image.width, height: image.height), in: maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ctx.interpolationQuality = CGFloat(image.width) < size.width ? .none : .high
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
            return true
        }
    }

    /// Square "cover" thumbnail (album art): the image fitted, no page.
    static func cover(_ image: CGImage, maximumSize: CGSize, badge: String?) -> ThumbnailDrawing {
        Self.image(image, maximumSize: maximumSize, badge: badge)
    }

    static func font(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CTFont {
        NSFont.systemFont(ofSize: size, weight: weight) as CTFont
    }

    /// Draws one line of text at `point` (baseline).
    static func text(_ s: String, at point: CGPoint, font: CTFont, color: CGColor, in ctx: CGContext, maxWidth: CGFloat? = nil) {
        var str = s
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: str, attributes: attrs))
        if let maxWidth, CTLineGetTypographicBounds(line, nil, nil, nil) > Double(maxWidth) {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
            if let t = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, token) { line = t } else {
                str = String(str.prefix(8)); line = CTLineCreateWithAttributedString(NSAttributedString(string: str, attributes: attrs))
            }
        }
        ctx.textMatrix = .identity
        ctx.textPosition = point
        CTLineDraw(line, ctx)
    }

    static func textWidth(_ s: String, font: CTFont) -> CGFloat {
        let attrs = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs)), nil, nil, nil))
    }
}
