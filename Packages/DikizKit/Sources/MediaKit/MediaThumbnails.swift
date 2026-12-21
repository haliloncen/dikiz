import Core
import Foundation
import RenderKit

/// Thumbnail hook for MediaKit (called by the MediaThumbnail appex for every family that is not
/// design/ebook/package). Returns nil to decline: the system keeps its icon.
public enum MediaThumbnails {
    static let log = DikizLog(category: "media")

    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let head = [UInt8]((try? FileReading.prefix(of: input.url, maxBytes: 4096)) ?? Data())
        guard let kind = MediaKind.detect(url: input.url, contentType: input.contentType, head: head) else { return nil }
        do {
            switch kind {
            case .subtitles: return try SubtitleRender.thumbnail(input: input)
            case .qoi, .apng, .pcx, .xbm, .xpm, .wbmp, .psb: return try NicheImages.thumbnail(kind: kind, input: input)
            case .exr: return try EXRRender.thumbnail(input: input)
            case .eps: return try EPSRender.thumbnail(input: input)
            case .woff, .woff2: return try FontRender.thumbnail(input: input, kind: kind)
            case .xiphAudio: return try AudioRender.thumbnail(input: input)
            case .midi: return try MIDIRender.thumbnail(input: input)
            case .matroska: return try MatroskaRender.thumbnail(input: input)
            }
        } catch {
            log.logger.notice("media thumbnail declined kind=\(kind.rawValue, privacy: .public) error=\(String(describing: error), privacy: .private)")
            return nil
        }
    }

    /// Embedded-image API for other modules (design/package/ebook): draws `imageData` (PNG/JPEG/
    /// TIFF/... anything ImageIO reads) as a thumbnail fitted into `maximumSize`, decoded at the
    /// pixel size the request needs. Returns nil if the data is not an image.
    public static func embeddedImage(_ imageData: Data, maximumSize: CGSize, scale: CGFloat = 2, badge: String? = nil) -> ThumbnailDrawing? {
        let maxPx = Int(max(maximumSize.width, maximumSize.height) * max(1, scale))
        guard let image = ImageIOHelper.image(from: imageData, maxPixelSize: max(16, maxPx)) else { return nil }
        return ThumbDraw.image(image, maximumSize: maximumSize, badge: badge)
    }
}
