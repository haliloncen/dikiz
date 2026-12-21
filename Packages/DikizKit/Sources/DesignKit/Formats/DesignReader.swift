import CoreGraphics
import Core
import Foundation

/// Builds `DesignDocument`s (preview) and embedded thumbnail images. Never throws for content
/// problems: damaged files become a document with a notice (the preview shows a card).
public enum DesignReader {
    /// Longest side of the main preview image.
    public static let previewMaxPixel = 3072
    public static let pageMaxPixel = 1200

    public static func document(url: URL, format: DesignFormat) -> DesignDocument {
        let fileTitle = url.deletingPathExtension().lastPathComponent
        let size = FileReading.size(of: url).map { [(L10n.t("Size"), Fmt.bytes($0))] } ?? []
        var doc = read(url: url, format: format, title: fileTitle, facts: size, deadline: .preview())
        if DocSecret.isSecret(fileName: url.lastPathComponent, text: doc.sniffText) { doc.mask(title: fileTitle, facts: size) }
        return doc
    }

    private static func read(url: URL, format: DesignFormat, title: String, facts: [(String, String)], deadline: Deadline) -> DesignDocument {
        var doc = DesignDocument(kind: format.kindName, title: title)
        doc.facts = facts
        switch format {
        case .aseprite:
            readAseprite(url: url, &doc)
        case .indesign:
            guard let data = try? FileReading.mapped(url, maxBytes: 4 * 1024 * 1024 * 1024) else {
                doc.notices.append(L10n.t("Could not read this file.")); return doc
            }
            AdobeFormats.indesign(data, &doc, maxPixel: pageMaxPixel, maxPages: 12, deadline: deadline)
        case .graffle:
            let pkg = try? PackageReader(url: url)
            if let pkg, let (img, _, _) = ZipDesignFormats.firstImage(pkg, GraffleReader.imageCandidates, maxPixel: previewMaxPixel, maxBytes: Caps.image) {
                doc.image = img
                doc.imageCaption = L10n.t("Embedded preview")
            }
            if let plist = GraffleReader.plist(url: url, package: pkg) {
                GraffleReader.read(plist, &doc, maxPixel: previewMaxPixel)
            } else if doc.image == nil {
                doc.notices.append(L10n.t("This file is damaged or not in the expected format."))
            }
        default:
            guard let pkg = try? PackageReader(url: url) else {
                doc.notices.append(L10n.t("This file is damaged or not in the expected format."))
                return doc
            }
            if let (img, name, size) = ZipDesignFormats.firstImage(pkg, ZipDesignFormats.previewCandidates(format), maxPixel: previewMaxPixel, maxBytes: Caps.image) {
                doc.image = img
                let merged = name.lowercased() == "mergedimage.png"
                var caption = L10n.t(merged ? "Merged image" : "Embedded preview")
                if let (w, h) = size { caption += " · " + doc.formattedPixels(w, h) }
                doc.imageCaption = caption
            }
            switch format {
            case .krita: ZipDesignFormats.krita(pkg, &doc)
            case .openRaster: ZipDesignFormats.openRaster(pkg, &doc)
            case .sketch: ZipDesignFormats.sketch(pkg, &doc)
            case .procreate: ZipDesignFormats.procreate(pkg, &doc)
            case .xd: ZipDesignFormats.xd(pkg, &doc)
            case .xmind: ZipDesignFormats.xmind(pkg, &doc, deadline: deadline)
            case .idml: AdobeFormats.idml(pkg, &doc, maxPixel: pageMaxPixel, deadline: deadline)
            default: break
            }
        }
        if doc.image == nil && doc.pages.isEmpty && doc.body.isEmpty && !doc.notices.contains(L10n.t("This file is damaged or not in the expected format.")) {
            doc.notices.append(L10n.t("No embedded preview in this file."))
        }
        return doc
    }

    static func readAseprite(url: URL, _ doc: inout DesignDocument) {
        guard let data = try? FileReading.mapped(url, maxBytes: 256 * 1024 * 1024) else {
            doc.notices.append(L10n.t("Could not read this file.")); return
        }
        let bytes = [UInt8](data)
        if SwatchFile.isSwatchFile(bytes) {
            doc.kind = L10n.t("Adobe swatches")
            guard let sw = try? SwatchFile(bytes: bytes) else { doc.notices.append(L10n.t("This file is damaged or not in the expected format.")); return }
            doc.facts.append((L10n.t("Colors"), "\(sw.swatches.count)"))
            if !sw.groups.isEmpty { doc.facts.append((L10n.t("Groups"), "\(sw.groups.count)")) }
            doc.facts.append((L10n.t("Version"), sw.version))
            doc.image = sw.gridImage(maxSide: 768)
            doc.sections.append(.capped(L10n.t("Colors"), sw.swatches.map {
                InfoText.Item($0.name.isEmpty ? $0.hex : $0.name, depth: $0.group == nil ? 0 : 1, detail: "\($0.hex) \($0.model)")
            }))
            return
        }
        let file: AsepriteFile
        do { file = try AsepriteFile(bytes: bytes) } catch {
            doc.notices.append(L10n.t("This file is damaged or not in the expected format.")); return
        }
        doc.facts.append((L10n.t("Canvas"), doc.formattedPixels(file.width, file.height)))
        doc.facts.append((L10n.t("Color mode"), file.colorModeName))
        doc.facts.append((L10n.t("Frames"), "\(file.frameCount)"))
        if file.frameCount > 1 { doc.facts.append((L10n.t("Duration"), Fmt.duration(ms: file.totalDurationMS))) }
        doc.facts.append((L10n.t("Layers"), "\(file.layers.filter { $0.type != 1 }.count)"))
        if !file.tags.isEmpty { doc.facts.append((L10n.t("Tags"), "\(file.tags.count)")) }
        if file.depth == 8 { doc.facts.append((L10n.t("Palette"), "\(file.palette.count)")) }
        if let img = file.firstFrameImage {
            doc.image = img
            doc.pixelArt = true
            doc.imageCaption = L10n.t("First frame")
        } else if file.width * file.height > AsepriteFile.maxPixels {
            doc.notices.append(L10n.t("The canvas is too large to decode here."))
        }
        if file.usesOtherBlendModes { doc.notices.append(L10n.t("Layer blend modes other than Normal are drawn as Normal.")) }
        if file.tilemapCelsSkipped > 0 || file.celsSkippedForBudget { doc.notices.append(L10n.t("Some layers are not drawn in this preview.")) }
        // Aseprite lists layers bottom-up in the file; show them top-down like the app does.
        var hiddenLevel: [Int: Bool] = [:]
        var visibleFlags: [Bool] = []
        for l in file.layers {
            let parentHidden = l.childLevel > 0 ? (hiddenLevel[l.childLevel - 1] ?? false) : false
            let hidden = parentHidden || !l.visible
            hiddenLevel[l.childLevel] = hidden
            visibleFlags.append(!hidden)
        }
        let items = zip(file.layers, visibleFlags).reversed().map { l, vis in
            InfoText.Item(l.name, depth: l.childLevel, dimmed: !vis, detail: l.type == 1 ? L10n.t("group") : (l.type == 2 ? "tilemap" : nil))
        }
        doc.sections.append(.capped(L10n.t("Layers"), Array(items)))
        if !file.tags.isEmpty {
            doc.sections.append(.capped(L10n.t("Tags"), file.tags.map { InfoText.Item($0.name, detail: "\($0.from + 1)–\($0.to + 1)") }))
        }
    }

    // MARK: Thumbnails

    public struct Thumbnail {
        public var image: CGImage
        public var pixelArt: Bool
        public var page: Bool
    }

    /// The embedded (or decoded) image for a thumbnail, longest side `maxPixel`. nil = decline.
    public static func thumbnail(url: URL, format: DesignFormat, maxPixel: Int) -> Thumbnail? {
        let deadline = Deadline.thumbnail()
        let maxSource = ImageDecode.thumbnailMaxSourcePixels
        switch format {
        case .aseprite:
            guard let data = try? FileReading.mapped(url, maxBytes: 64 * 1024 * 1024) else { return nil }
            let bytes = [UInt8](data)
            if SwatchFile.isSwatchFile(bytes) {
                guard let sw = try? SwatchFile(bytes: bytes), let img = sw.gridImage(maxSide: max(64, maxPixel)) else { return nil }
                return Thumbnail(image: img, pixelArt: false, page: true)
            }
            guard let file = try? AsepriteFile(bytes: bytes), let img = file.firstFrameImage else { return nil }
            return Thumbnail(image: img, pixelArt: true, page: false)
        case .indesign:
            guard let data = try? FileReading.mapped(url, maxBytes: 4 * 1024 * 1024 * 1024),
                  let first = XMPInfo.document(in: data, maxImages: 1, deadline: deadline)?.images.first,
                  let img = ImageDecode.image(first, maxPixel: maxPixel, maxSourcePixels: maxSource) else { return nil }
            return Thumbnail(image: img, pixelArt: false, page: true)
        case .idml:
            guard let pkg = try? PackageReader(url: url), let meta = pkg.bytes("META-INF/metadata.xml", maxBytes: Caps.xml),
                  let first = XMPInfo(packet: meta, maxImages: 1, deadline: deadline).images.first,
                  let img = ImageDecode.image(first, maxPixel: maxPixel, maxSourcePixels: maxSource),
                  !textIsSecret(pkg, format, deadline: deadline) else { return nil }
            return Thumbnail(image: img, pixelArt: false, page: true)
        case .graffle:
            let pkg = try? PackageReader(url: url)
            if let pkg, let (img, _, _) = ZipDesignFormats.firstImage(pkg, GraffleReader.imageCandidates, maxPixel: maxPixel, maxBytes: Caps.thumbnailImage, maxSourcePixels: maxSource) {
                return Thumbnail(image: img, pixelArt: false, page: true)
            }
            guard let plist = GraffleReader.plist(url: url, package: pkg) else { return nil }
            for key in ["QuickLookThumbnail", "QuickLookPreview"] {
                if let d = plist[key] as? Data, let img = ImageDecode.image(d, maxPixel: maxPixel, maxSourcePixels: maxSource) { return Thumbnail(image: img, pixelArt: false, page: true) }
            }
            return nil
        default:
            guard let pkg = try? PackageReader(url: url),
                  let (img, _, _) = ZipDesignFormats.firstImage(pkg, ZipDesignFormats.thumbnailCandidates(format), maxPixel: maxPixel, maxBytes: Caps.thumbnailImage, maxSourcePixels: maxSource),
                  !textIsSecret(pkg, format, deadline: deadline) else { return nil }
            let pixelArt = img.width <= 64 && img.height <= 64
            return Thumbnail(image: img, pixelArt: pixelArt, page: format == .xmind)
        }
    }

    /// The embedded image of a text-heavy format shows the document's text, so the text decides
    /// whether the image may be drawn.
    static func textIsSecret(_ pkg: PackageReader, _ format: DesignFormat, deadline: Deadline) -> Bool {
        var doc = DesignDocument(kind: "", title: "")
        switch format {
        case .xmind: ZipDesignFormats.xmind(pkg, &doc, deadline: deadline)
        case .idml: AdobeFormats.idmlText(pkg, &doc, deadline: deadline)
        default: return false
        }
        return DocSecret.isSecret(fileName: pkg.url.lastPathComponent, text: doc.sniffText)
    }

    /// Text page fallback for IDML without an embedded preview.
    public static func idmlText(url: URL) -> (title: String, text: String)? {
        guard let pkg = try? PackageReader(url: url) else { return nil }
        var doc = DesignDocument(kind: "", title: url.deletingPathExtension().lastPathComponent)
        AdobeFormats.idmlText(pkg, &doc, deadline: .thumbnail())
        let text = DocBlocks.plainText(doc.body).replacingOccurrences(of: "## ", with: "")
        guard !text.isEmpty, !DocSecret.isSecret(fileName: url.lastPathComponent, text: doc.sniffText) else { return nil }
        return (doc.title, text)
    }
}
