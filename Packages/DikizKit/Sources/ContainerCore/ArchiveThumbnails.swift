import AppKit
import CoreText
import Foundation
import RenderKit

/// Thumbnail hook of ContainerCore (comics = first page, developer packages and
/// deb/rpm = type badge, plain archives = none in the first version).
/// Not wired yet: wiring it adds `case "archive": ArchiveThumbnails.drawing(for:)` to the
/// MediaThumbnail dispatch, and EbookThumbnails can delegate comics here.
public enum ArchiveThumbnails {
    static let badgeKinds: [String: (label: String, color: (CGFloat, CGFloat, CGFloat))] = [
        "whl": ("WHL", (0.22, 0.46, 0.69)), "nupkg": ("NUPKG", (0.00, 0.40, 0.73)), "gem": ("GEM", (0.80, 0.20, 0.18)),
        "crate": ("CRATE", (0.72, 0.36, 0.13)), "vsix": ("VSIX", (0.00, 0.48, 0.80)), "xpi": ("XPI", (0.90, 0.38, 0.05)),
        "crx": ("CRX", (0.13, 0.55, 0.30)), "war": ("WAR", (0.55, 0.35, 0.20)), "deb": ("DEB", (0.66, 0.05, 0.27)),
        "rpm": ("RPM", (0.80, 0.00, 0.00)),
    ]

    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let ext = input.url.pathExtension.lowercased()
        if ComicBook.extensions.contains(ext) { return comicDrawing(for: input) }
        if badgeKinds[ext] != nil { return badgeDrawing(for: input, ext: ext) }
        return nil
    }

    // MARK: comics

    static func comicDrawing(for input: ThumbnailInput) -> ThumbnailDrawing? {
        let started = Date()
        guard let doc = try? ArchiveInspector.open(url: input.url, budget: ScanBudget(time: 0.8, maxEntries: 20_000)) else { return nil }
        guard let first = ComicBook.pages(of: doc).first else { return nil }
        let left = max(0.2, ArchiveLimits.thumbnailTime - Date().timeIntervalSince(started))
        let maxPixels = Int(max(input.maximumSize.width, input.maximumSize.height) * max(input.scale, 1))
        guard let image = ComicBook.pageImage(doc, first, maxPixels: max(64, maxPixels), time: left) else { return nil }
        let size = fit(CGSize(width: image.width, height: image.height), in: input.maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: input.url.pathExtension.uppercased()) { ctx in
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
            return true
        }
    }

    static func fit(_ s: CGSize, in box: CGSize) -> CGSize {
        guard s.width > 0, s.height > 0 else { return box }
        let k = min(box.width / s.width, box.height / s.height)
        return CGSize(width: max(1, floor(s.width * k)), height: max(1, floor(s.height * k)))
    }

    // MARK: type badge

    static func badgeDrawing(for input: ThumbnailInput, ext: String) -> ThumbnailDrawing? {
        guard let kind = badgeKinds[ext] else { return nil }
        var lines: [String] = []
        if let doc = try? ArchiveInspector.open(url: input.url, budget: ScanBudget(time: 0.8, maxEntries: 5000)),
           let rows = doc.summary?.rows {
            let pick = { (k: String) in rows.first { $0.key == L10n.t(k) }?.value }
            if let n = pick("Package") ?? pick("Name") ?? pick("Display name") ?? pick("Identifier") ?? pick("Title") { lines.append(n) }
            if let v = pick("Version") { lines.append(v) }
            if let a = pick("Architecture") { lines.append(a) }
        }
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: nil) { ctx in
            draw(label: kind.label, color: kind.color, lines: lines, in: ctx, size: size)
            return true
        }
    }

    /// Page with a coloured band, the type label and up to three manifest lines.
    static func draw(label: String, color: (CGFloat, CGFloat, CGFloat), lines: [String], in ctx: CGContext, size: CGSize) {
        let theme = Theme.thumbnail
        ThumbnailCanvas.drawPage(in: ctx, size: size, theme: theme)
        ctx.textMatrix = .identity
        let band = CGRect(x: 0, y: size.height * 0.62, width: size.width, height: size.height * 0.22)
        ctx.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
        ctx.fill(band)
        let labelFont = CTFontCreateWithName("Helvetica-Bold" as CFString, max(6, size.width / CGFloat(max(4, label.count + 1)) * 1.1), nil)
        drawLine(label, font: labelFont, color: CGColor(gray: 1, alpha: 1), in: ctx, centerX: size.width / 2,
                 centerY: band.midY, maxWidth: size.width * 0.9)
        let textFont = CTFontCreateWithName("Helvetica" as CFString, max(5, size.width / 13), nil)
        var y = band.minY - size.width / 9
        for l in lines.prefix(3) {
            drawLine(l, font: textFont, color: theme.foreground.cgColor, in: ctx, centerX: size.width / 2, centerY: y,
                     maxWidth: size.width * 0.86)
            y -= size.width / 9
        }
    }

    static func drawLine(_ s: String, font: CTFont, color: CGColor, in ctx: CGContext, centerX: CGFloat, centerY: CGFloat, maxWidth: CGFloat) {
        let attr = NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        var line = CTLineCreateWithAttributedString(attr as CFAttributedString)
        if CTLineGetTypographicBounds(line, nil, nil, nil) > Double(maxWidth) {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]) as CFAttributedString)
            line = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, ellipsis) ?? line
        }
        let b = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.textPosition = CGPoint(x: centerX - b.width / 2 - b.minX, y: centerY - b.height / 2 - b.minY)
        CTLineDraw(line, ctx)
    }
}
