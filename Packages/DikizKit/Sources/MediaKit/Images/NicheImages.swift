import AppKit
import Core
import ImageIO
import RenderKit

/// QOI, APNG, PCX, XBM, XPM, WBMP and PSB: decode to a CGImage (own decoders or ImageIO).
enum NicheImages {
    struct Decoded {
        let image: CGImage
        let format: String
        let pixelWidth: Int
        let pixelHeight: Int
        var frames: Int = 1
        var loopDuration: Double?
        var hasAlpha = false
        /// APNG: the file data, for the animation.
        var animationData: Data?
        var rows: [(String, String)] = []
    }

    /// Text formats (XBM/XPM) and own decoders read at most this much.
    static let maxBytes: Int64 = 64 * 1024 * 1024

    static func decode(kind: MediaKind, url: URL, maxPixelSize: Int? = nil) throws -> Decoded {
        switch kind {
        case .apng, .psb:
            let data = try FileReading.mapped(url, maxBytes: 2 * 1024 * 1024 * 1024)
            return try imageIO(data, format: kind == .apng ? "APNG" : "PSB", maxPixelSize: maxPixelSize)
        default:
            let data = try FileReading.mapped(url, maxBytes: maxBytes)
            return try decode(kind: kind, data: data)
        }
    }

    static func decode(kind: MediaKind, data: Data) throws -> Decoded {
        let bytes = [UInt8](data)
        let rgba: RGBAImage
        var rows: [(String, String)] = []
        switch kind {
        case .qoi:
            let h = try QOIDecoder.header(bytes)
            rgba = try QOIDecoder.decode(bytes)
            rows.append((L10n.t("Channels"), h.channels == 4 ? "RGBA" : "RGB"))
            rows.append((L10n.t("Colour space"), h.colorspace == 0 ? L10n.t("sRGB, linear alpha") : L10n.t("all linear")))
        case .pcx:
            let h = try PCXDecoder.header(bytes)
            rgba = try PCXDecoder.decode(bytes)
            rows.append((L10n.t("Depth"), "\(h.bitsPerPixel) bit × \(h.planes) " + L10n.t("planes")))
            rows.append((L10n.t("Version"), "\(h.version)" + (h.encoding == 1 ? ", RLE" : "")))
        case .xbm:
            rgba = try XBMDecoder.decode(bytes)
            rows.append((L10n.t("Depth"), "1 bit"))
        case .xpm:
            rgba = try XPMDecoder.decode(bytes)
        case .wbmp:
            rgba = try WBMPDecoder.decode(bytes)
            rows.append((L10n.t("Depth"), "1 bit"))
        case .apng, .psb:
            return try imageIO(data, format: kind == .apng ? "APNG" : "PSB", maxPixelSize: nil)
        default:
            throw MediaParseError.unsupported(kind.rawValue)
        }
        guard let cg = rgba.cgImage() else { throw MediaParseError.invalid("image") }
        return Decoded(image: cg, format: kind.displayName, pixelWidth: rgba.width, pixelHeight: rgba.height,
                       hasAlpha: rgba.hasAlpha, rows: rows)
    }

    static func imageIO(_ data: Data, format: String, maxPixelSize: Int?) throws -> Decoded {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw MediaParseError.badMagic(format) }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let frames = CGImageSourceGetCount(src)
        // Preview: decode at most 4096 px on the long side; thumbnails pass their own cap.
        let cap = maxPixelSize ?? 4096
        let image: CGImage?
        if max(w, h) > cap || maxPixelSize != nil {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceThumbnailMaxPixelSize: cap,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        guard let image else { throw MediaParseError.invalid("ImageIO could not decode") }
        var d = Decoded(image: image, format: format, pixelWidth: w, pixelHeight: h)
        d.frames = frames
        d.hasAlpha = props[kCGImagePropertyHasAlpha] as? Bool ?? false
        if frames > 1 && maxPixelSize == nil {
            // Only the preview shows the length; a file with absurdly many frames gets a partial sum.
            var total = 0.0
            let deadline = Date().addingTimeInterval(0.5)
            for i in 0..<min(frames, 10_000) where Date() < deadline {
                let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
                let png = p?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
                let delay = (png?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double) ?? (png?[kCGImagePropertyAPNGDelayTime] as? Double) ?? 0.1
                total += delay
            }
            d.loopDuration = total
            d.animationData = data
        }
        if let depth = props[kCGImagePropertyDepth] as? Int { d.rows.append((L10n.t("Depth"), "\(depth) bit")) }
        if let model = props[kCGImagePropertyColorModel] as? String { d.rows.append((L10n.t("Colour model"), model)) }
        return d
    }

    // MARK: preview + thumbnail

    @MainActor
    static func makeView(kind: MediaKind, url: URL) throws -> NSView {
        let d = try decode(kind: kind, url: url)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let canvas = ImageCanvasView(image: d.image)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        if let data = d.animationData { canvas.animate(data: data) }
        var parts = [d.format, "\(d.pixelWidth) × \(d.pixelHeight)"]
        if d.frames > 1 {
            parts.append(L10n.n(Int(d.frames), "%d frames"))
            if let t = d.loopDuration { parts.append(Fmt.duration(t)) }
        }
        if d.hasAlpha { parts.append(L10n.t("alpha")) }
        if let size = FileReading.size(of: url) { parts.append(Fmt.bytes(size)) }
        parts += d.rows.map { "\($0.0): \($0.1)" }
        let info = NSTextField(labelWithString: parts.joined(separator: "  ·  "))
        info.font = .systemFont(ofSize: 11)
        info.textColor = .secondaryLabelColor
        info.lineBreakMode = .byTruncatingTail
        info.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(canvas)
        root.addSubview(info)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            canvas.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            canvas.bottomAnchor.constraint(equalTo: info.topAnchor, constant: -8),
            info.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            info.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
            info.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        return root
    }

    static func thumbnail(kind: MediaKind, input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let maxPx = Int(max(input.maximumSize.width, input.maximumSize.height) * max(1, input.scale))
        let d = try decode(kind: kind, url: input.url, maxPixelSize: kind == .apng || kind == .psb ? maxPx : nil)
        return ThumbDraw.image(d.image, maximumSize: input.maximumSize, badge: kind.badge)
    }
}
