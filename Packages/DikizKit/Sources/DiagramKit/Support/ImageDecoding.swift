import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// Decodes embedded raster/vector images (data: URLs inside diagrams) with a pixel cap.
enum ImageDecoding {
    static func cgImage(from data: Data, maxPixel: Int) -> CGImage? {
        guard !data.isEmpty else { return nil }
        if let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0 {
            // A small file can claim a picture of any size.
            if let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
               w * h > maxSourcePixels { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            if let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return img }
        }
        // SVG (ImageIO does not read it; NSImage does via CoreSVG).
        let head = String(decoding: data.prefix(512), as: UTF8.self)
        guard head.contains("<svg") || head.contains("<?xml") || head.contains(":svg") else { return nil }
        let facts = SVGInspector.inspect(data, deadline: Date().addingTimeInterval(0.2))
        guard facts.complete, facts.cost <= maxSVGCost, let image = SVGSupport.image(from: data) else { return nil }
        let size = image.size
        let scale = min(1, CGFloat(maxPixel) / max(size.width, size.height)) * 2
        var rect = CGRect(x: 0, y: 0, width: max(1, size.width * scale), height: max(1, size.height * scale))
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    static let maxSourcePixels = 100e6
    /// About 0.1 s each; a diagram can hold many of them.
    static let maxSVGCost = 10_000

    /// `data:<mime>[;base64],<payload>` → bytes.
    static func dataURL(_ s: String, maxBytes: Int = 32 * 1024 * 1024) -> Data? {
        guard s.hasPrefix("data:"), let comma = s.firstIndex(of: ","), s.utf8.count <= maxBytes * 2 else { return nil }
        let meta = s[..<comma]
        let payload = String(s[s.index(after: comma)...])
        if meta.hasSuffix(";base64") || !payload.contains("<") {
            if let d = Data(base64Encoded: payload, options: .ignoreUnknownCharacters), !d.isEmpty { return d }
        }
        return payload.removingPercentEncoding.map { Data($0.utf8) }
    }
}
