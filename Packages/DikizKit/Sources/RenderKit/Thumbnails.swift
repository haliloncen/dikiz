import AppKit
import CoreText
import Foundation

/// What a module hands back to a thumbnail appex. The appex wraps it in
/// `QLThumbnailReply(contextSize:drawing:)` (keeps QuickLookThumbnailing out of the package).
public struct ThumbnailDrawing {
    public var contextSize: CGSize
    public var badge: String?
    /// Draw into a CGContext of `contextSize` (points; origin bottom-left). Return false = failed.
    public var draw: (CGContext) -> Bool

    public init(contextSize: CGSize, badge: String? = nil, draw: @escaping (CGContext) -> Bool) {
        self.contextSize = contextSize; self.badge = badge; self.draw = draw
    }
}

/// Input every thumbnail hook receives.
public struct ThumbnailInput {
    public let url: URL
    public let maximumSize: CGSize
    public let scale: CGFloat
    public let contentType: String?
    public init(url: URL, maximumSize: CGSize, scale: CGFloat, contentType: String?) {
        self.url = url; self.maximumSize = maximumSize; self.scale = scale; self.contentType = contentType
    }
}

/// CoreGraphics/CoreText helpers shared by every thumbnail.
public enum ThumbnailCanvas {
    /// Portrait "page" size (ratio 0.77, like a text document) fitting in `maximumSize`.
    public static func pageSize(fitting maximumSize: CGSize) -> CGSize {
        let ratio: CGFloat = 0.77
        var h = maximumSize.height
        var w = h * ratio
        if w > maximumSize.width { w = maximumSize.width; h = w / ratio }
        return CGSize(width: max(1, floor(w)), height: max(1, floor(h)))
    }

    /// White page with a hairline border.
    public static func drawPage(in ctx: CGContext, size: CGSize, theme: Theme = .thumbnail) {
        let rect = CGRect(origin: .zero, size: size)
        ctx.setFillColor(theme.background.cgColor)
        ctx.fill(rect)
        ctx.setStrokeColor(theme.border.cgColor)
        ctx.setLineWidth(max(1, size.width / 256))
        ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
    }

    /// Draws the first lines of `text` top-down with CoreText in a monospaced font scaled to the
    /// page width (about `columns` characters per line). Returns the number of lines drawn.
    @discardableResult
    /// How many lines `drawTextLines` fits on a page of `size` (callers that show the END of a
    /// file, such as logs, keep only this many last lines).
    public static func textLineCapacity(size: CGSize, columns: CGFloat = 60) -> Int {
        let margin = size.width * 0.06
        let fontSize = max(2, (size.width - 2 * margin) / (columns * 0.6))
        return max(1, Int((size.height - 2 * margin) / (fontSize * 1.25)))
    }

    public static func drawTextLines(_ text: String, in ctx: CGContext, size: CGSize, columns: CGFloat = 60,
                                     theme: Theme = .thumbnail, attributed: NSAttributedString? = nil) -> Int {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.03, dy: size.width * 0.03))
        ctx.textMatrix = .identity
        let margin = size.width * 0.06
        let fontSize = max(2, (size.width - 2 * margin) / (columns * 0.6))
        let font = CTFontCreateWithName("Menlo" as CFString, fontSize, nil)
        let lineHeight = fontSize * 1.25
        let maxLines = Int((size.height - 2 * margin) / lineHeight)
        var drawn = 0
        var y = size.height - margin - fontSize
        let source: NSAttributedString = attributed ?? NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): theme.foreground.cgColor,
        ])
        let full = source.string as NSString
        var location = 0
        while drawn < maxLines && location < full.length {
            let lineRange = full.lineRange(for: NSRange(location: location, length: 0))
            var contentRange = lineRange
            while contentRange.length > 0 {
                let c = full.character(at: contentRange.location + contentRange.length - 1)
                if c == 10 || c == 13 { contentRange.length -= 1 } else { break }
            }
            let clipped = NSRange(location: contentRange.location, length: min(contentRange.length, Int(columns) + 4))
            let piece = source.attributedSubstring(from: clipped)
            let line = CTLineCreateWithAttributedString(piece as CFAttributedString)
            ctx.textPosition = CGPoint(x: margin, y: y)
            CTLineDraw(line, ctx)
            y -= lineHeight
            drawn += 1
            location = lineRange.location + lineRange.length
            if lineRange.length == 0 { break }
        }
        return drawn
    }

    /// Small centred label (used by stubs and type cards).
    public static func drawCentredLabel(_ text: String, in ctx: CGContext, size: CGSize, theme: Theme = .thumbnail) {
        ctx.textMatrix = .identity
        let fontSize = max(6, size.width / 10)
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): theme.secondary.cgColor,
        ])
        let line = CTLineCreateWithAttributedString(attr as CFAttributedString)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.textPosition = CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2)
        CTLineDraw(line, ctx)
    }

    /// Facts card: page, title, rule and a few fact lines, readable at Finder's small sizes. Shared by
    /// the families that have no picture to show (WebAssembly, VMs without a screenshot, Rive, WebM).
    public static func factsCard(title: String, lines: [String], badge: String?, maximumSize: CGSize) -> ThumbnailDrawing {
        let size = pageSize(fitting: maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            drawPage(in: ctx, size: size)
            let margin = size.width * 0.09
            let titleSize = max(7, size.width * 0.105), lineSize = max(5, size.width * 0.072)
            let width = size.width - 2 * margin
            var y = size.height - margin - titleSize
            drawLine(title, at: CGPoint(x: margin, y: y), size: titleSize, weight: .semibold, color: CGColor(gray: 0.1, alpha: 1), in: ctx, maxWidth: width)
            y -= titleSize * 0.6
            ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
            ctx.fill(CGRect(x: margin, y: y, width: width, height: max(0.5, size.width / 256)))
            y -= lineSize * 1.6
            for l in lines {
                guard y > margin else { break }
                drawLine(l, at: CGPoint(x: margin, y: y), size: lineSize, color: CGColor(gray: 0.35, alpha: 1), in: ctx, maxWidth: width)
                y -= lineSize * 1.55
            }
            return true
        }
    }

    /// One line of system-font text, truncated with "…" at `maxWidth`.
    public static func drawLine(_ s: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: CGColor,
                                in ctx: CGContext, maxWidth: CGFloat) {
        guard !s.isEmpty else { return }
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let colour = NSColor(cgColor: color) ?? .white
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: colour]))
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: colour]))
        ctx.textMatrix = .identity
        ctx.textPosition = p
        CTLineDraw(CTLineCreateTruncatedLine(line, Double(maxWidth), .end, token) ?? line, ctx)
    }

    /// A stub "type card" thumbnail: page + centred label.
    public static func stubCard(label: String, maximumSize: CGSize) -> ThumbnailDrawing {
        let size = pageSize(fitting: maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: nil) { ctx in
            drawPage(in: ctx, size: size)
            drawCentredLabel(label, in: ctx, size: size)
            return true
        }
    }

    /// Renders a drawing into PNG data (tests, qlthumbs-free golden checks).
    public static func png(of drawing: ThumbnailDrawing, scale: CGFloat = 1) -> Data? {
        let w = Int(drawing.contextSize.width * scale), h = Int(drawing.contextSize.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.textMatrix = .identity
        guard drawing.draw(ctx), let image = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
