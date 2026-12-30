import AppKit
import CoreGraphics
import Foundation
import RenderKit

/// Decodes embedded raster/vector images (data: URLs inside diagrams) with a pixel cap.
enum ImageDecoding {
    /// `budget` is shared by all pictures of a diagram.
    static func cgImage(from data: Data, maxPixel: Int, budget: PictureBudget = PictureBudget()) -> CGImage? {
        guard !data.isEmpty else { return nil }
        if SourcePicture.pixelSize(data) != nil { return budget.thumbnail(data, maxPixel: maxPixel, maxPixels: maxSourcePixels) }
        // SVG (ImageIO does not read it; NSImage does via CoreSVG).
        let head = String(decoding: data.prefix(512), as: UTF8.self)
        guard head.contains("<svg") || head.contains("<?xml") || head.contains(":svg") else { return nil }
        let facts = SVGInspector.inspect(data, deadline: Date().addingTimeInterval(0.2))
        guard facts.complete, facts.cost <= maxSVGCost, let svg = SVGSupport.drawable(data), svg.omitted == 0,
              let image = SVGSupport.image(from: svg.data) else { return nil }
        let size = image.size
        let scale = min(1, CGFloat(maxPixel) / max(size.width, size.height)) * 2
        var rect = CGRect(x: 0, y: 0, width: max(1, size.width * scale), height: max(1, size.height * scale))
        guard budget.take(bytes: Num.int(rect.width * rect.height * 4, in: 0...Int.max / 2)) else { return nil }
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    static let maxSourcePixels = 100_000_000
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
