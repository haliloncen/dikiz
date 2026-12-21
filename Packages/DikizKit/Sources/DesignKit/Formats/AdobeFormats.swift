import CoreGraphics
import Foundation

/// XMP packet reader: page thumbnails (xmpGImg:image, base64 JPEG) and document facts.
/// InDesign stores page previews in xmp:PageInfo and a document thumbnail in xmp:Thumbnails.
public struct XMPInfo {
    public var title: String?
    public var creatorTool: String?
    public var pageCount: Int?
    public var pageSize: (w: Double, h: Double, unit: String)?
    public var created: String?
    public var modified: String?
    /// `dc:format`, the MIME type of the file the packet describes.
    public var format: String?
    public var fonts: [(name: String, style: String?)] = []
    public var pageImages: [Data] = []
    public var thumbnailImages: [Data] = []

    /// Images to show: page previews, else the document thumbnail.
    public var images: [Data] { pageImages.isEmpty ? thumbnailImages : pageImages }

    /// `dc:format` says InDesign. Placed files carry their own XMP with their own format.
    var isInDesign: Bool { format?.lowercased().contains("indesign") ?? false }

    /// Calls `body` with every `<x:xmpmeta>…</x:xmpmeta>` packet in raw file bytes (also the old
    /// `x:xapmeta`) until it returns false. One pass: large InDesign files are mostly binary, so
    /// `memchr` finds the colon of "x:x" and only then the names are compared. An end tag belongs
    /// to the last start tag before it.
    static func forEachPacket(in data: Data, maxPacket: Int = 32 * 1024 * 1024, deadline: Deadline = .never,
                              _ body: (UnsafeRawBufferPointer) -> Bool) {
        let names = ["xmpmeta", "xapmeta"].map { Array($0.utf8) }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            let n = raw.count, step = 16 * 1024 * 1024
            var i = 0, hits = 0
            var open: Int?
            while i < n {
                guard let hit = memchr(base + i, 0x3A, min(step, n - i)) else {
                    i += step
                    if deadline.expired { return }
                    continue
                }
                let colon = UnsafeRawPointer(hit) - base
                i = colon + 1
                hits += 1
                if hits & 0xFFFF == 0 && deadline.expired { return }
                // "<x:xmpmeta" or "</x:xmpmeta>"
                guard colon >= 2, colon + 8 < n, raw[colon - 1] == 0x78, raw[colon + 1] == 0x78,
                      names.contains(where: { memcmp(base + colon + 1, $0, $0.count) == 0 }) else { continue }
                if raw[colon - 2] == 0x3C {
                    open = colon - 2
                } else if raw[colon - 2] == 0x2F, colon >= 3, raw[colon - 3] == 0x3C, raw[colon + 8] == 0x3E, let start = open {
                    open = nil
                    let end = colon + 9
                    if end - start <= maxPacket, !body(UnsafeRawBufferPointer(rebasing: raw[start..<end])) { return }
                }
            }
        }
    }

    /// The document's own packet among any number of placed-image packets: the one with page
    /// previews (`xmp:PageInfo`) or `dc:format` InDesign, else one with a page count and no
    /// format of its own. nil when there is none: a placed image never stands in for the document.
    static func document(in data: Data, maxImages: Int = 200, deadline: Deadline = .never) -> XMPInfo? {
        var found: XMPInfo?, fallback: XMPInfo?
        let hints = ["PageInfo", "NPages", "x-indesign"].map { Array($0.utf8) }
        forEachPacket(in: data, deadline: deadline) { p in
            // Most packets belong to placed images: look before parsing.
            guard hints.contains(where: { memmem(p.baseAddress!, p.count, $0, $0.count) != nil }) else { return true }
            let info = XMPInfo(packet: [UInt8](p), maxImages: maxImages, deadline: deadline)
            if !info.pageImages.isEmpty || info.isInDesign { found = info; return false }
            if fallback == nil, info.pageCount != nil, info.format == nil { fallback = info }
            return true
        }
        return found ?? fallback
    }

    /// `maxImages`: page previews to read (a thumbnail needs one).
    init(packet: [UInt8], maxImages: Int = 200, deadline: Deadline = .never) {
        var stack: [String] = []
        var text = ""
        var inThumbnails = 0, inPageInfo = 0, inFonts = 0, inTitle = 0, inMaxPageSize = 0
        var fontName: String?, fontStyle: String?
        var pw: Double?, ph: Double?, unit = ""
        func addImage(_ b64: String) {
            guard let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), d.count > 8 else { return }
            if inPageInfo > 0 { pageImages.append(d) } else { thumbnailImages.append(d) }
        }
        func attributes(_ t: MarkupTag) {
            for (q, v) in t.attributes {
                let name = q.split(separator: ":").last.map(String.init) ?? q
                if q == "dc:format" { format = format ?? v }
                switch name {
                case "creatortool": creatorTool = creatorTool ?? v
                case "createdate": created = created ?? v
                case "modifydate": modified = modified ?? v
                case "npages": pageCount = pageCount ?? Int(v)
                case "image": addImage(v)
                case "fontname" where inFonts > 0: fontName = v
                case "fontface" where inFonts > 0: fontStyle = v
                case "w" where inMaxPageSize > 0: pw = Double(v)
                case "h" where inMaxPageSize > 0: ph = Double(v)
                case "unit" where inMaxPageSize > 0: unit = v
                default: break
                }
            }
        }
        Markup.scan(packet, deadline: deadline) { ev in
            switch ev {
            case .start(let t):
                stack.append(t.name)
                text = ""
                switch t.name {
                case "thumbnails": inThumbnails += 1
                case "pageinfo": inPageInfo += 1
                case "fonts": inFonts += 1
                case "title": inTitle += 1
                case "maxpagesize": inMaxPageSize += 1
                case "li" where inFonts > 0: fontName = nil; fontStyle = nil
                default: break
                }
                attributes(t)
            case .text(let s):
                text += s
            case .end(let q, let name):
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if q == "dc:format", !value.isEmpty { format = format ?? value }
                switch name {
                case "creatortool": if !value.isEmpty { creatorTool = creatorTool ?? value }
                case "createdate": if !value.isEmpty { created = created ?? value }
                case "modifydate": if !value.isEmpty { modified = modified ?? value }
                case "npages": pageCount = pageCount ?? Int(value)
                case "image": addImage(text)
                case "fontname": if inFonts > 0 { fontName = value }
                case "fontface": if inFonts > 0 { fontStyle = value }
                case "w": if inMaxPageSize > 0 { pw = Double(value) }
                case "h": if inMaxPageSize > 0 { ph = Double(value) }
                case "unit": if inMaxPageSize > 0 { unit = value }
                case "li":
                    if inTitle > 0, title == nil, !value.isEmpty { title = value }
                    if inFonts > 0, let n = fontName { fonts.append((n, fontStyle)); fontName = nil; fontStyle = nil }
                case "thumbnails": inThumbnails = max(0, inThumbnails - 1)
                case "pageinfo": inPageInfo = max(0, inPageInfo - 1)
                case "fonts": inFonts = max(0, inFonts - 1)
                case "title": inTitle = max(0, inTitle - 1)
                case "maxpagesize": inMaxPageSize = max(0, inMaxPageSize - 1)
                default: break
                }
                if !stack.isEmpty { stack.removeLast() }
                text = ""
            }
            return pageImages.count < maxImages
        }
        if let pw, let ph { pageSize = (pw, ph, unit) }
        _ = inThumbnails
    }

    func apply(to doc: inout DesignDocument, maxPixel: Int, maxPages: Int, deadline: Deadline = .never) {
        if let t = title, !t.isEmpty { doc.title = t }
        if let n = pageCount { doc.facts.append((L10n.t("Pages"), "\(n)")) }
        if let s = pageSize {
            let units = ["millimeters": "mm", "centimeters": "cm", "inches": "in", "points": "pt", "picas": "pc", "pixels": "px"]
            let u = units[s.unit.lowercased()] ?? s.unit.lowercased()
            if let w = Fmt.number(s.w), let h = Fmt.number(s.h) { doc.facts.append((L10n.t("Page size"), "\(w) × \(h)\(u.isEmpty ? "" : " " + u)")) }
        }
        if let c = creatorTool { doc.facts.append((L10n.t("Application"), c)) }
        if let c = created { doc.facts.append((L10n.t("Created"), Fmt.date(c))) }
        if let m = modified { doc.facts.append((L10n.t("Modified"), Fmt.date(m))) }
        if !fonts.isEmpty {
            doc.facts.append((L10n.t("Fonts"), "\(fonts.count)"))
            doc.sections.append(.capped(L10n.t("Fonts"), fonts.map { InfoText.Item($0.name, detail: $0.style) }))
        }
        let decoded = images.prefix(maxPages).compactMap {
            deadline.expired ? nil : ImageDecode.image($0, maxPixel: maxPixel, maxSourcePixels: ImageDecode.inlineMaxSourcePixels)
        }
        if decoded.count > 1 {
            doc.pages = decoded
            doc.image = decoded.first
        } else if let first = decoded.first {
            doc.image = first
            doc.imageCaption = L10n.t("Embedded preview")
        }
    }
}

/// InDesign (.indd binary database with an XMP packet), IDML (ZIP of XML), OmniGraffle.
enum AdobeFormats {
    static let inddGUID: [UInt8] = [0x06, 0x06, 0xED, 0xF5, 0xD8, 0x1D, 0x46, 0xE5, 0xBD, 0x31, 0xEF, 0xE7, 0xFE, 0x74, 0xB7, 0x1D]

    static func indesign(_ data: Data, _ doc: inout DesignDocument, maxPixel: Int, maxPages: Int, deadline: Deadline = .never) {
        if !data.starts(with: inddGUID) { doc.notices.append(L10n.t("This file is damaged or not in the expected format.")) }
        // Without its own packet only the file name and size are shown.
        XMPInfo.document(in: data, deadline: deadline)?.apply(to: &doc, maxPixel: maxPixel, maxPages: maxPages, deadline: deadline)
    }

    /// Spread and story entries in document order.
    private static func idmlParts(_ pkg: PackageReader, deadline: Deadline) -> (spreads: [String], stories: [String])? {
        guard let map = pkg.bytes("designmap.xml", maxBytes: Caps.xml) else { return nil }
        var spreads: [String] = [], stories: [String] = []
        Markup.scan(map, deadline: deadline) { ev in
            if case .start(let t) = ev, let src = t.attribute("src") {
                if t.name == "spread" { spreads.append(src) }
                if t.name == "story" { stories.append(src) }
            }
            return true
        }
        return (spreads, stories)
    }

    static func idml(_ pkg: PackageReader, _ doc: inout DesignDocument, maxPixel: Int, deadline: Deadline = .never) {
        if let meta = pkg.bytes("META-INF/metadata.xml", maxBytes: Caps.xml) {
            XMPInfo(packet: meta, deadline: deadline).apply(to: &doc, maxPixel: maxPixel, maxPages: 12, deadline: deadline)
        }
        guard let parts = idmlParts(pkg, deadline: deadline) else { return }
        var pages = 0
        for s in parts.spreads.prefix(500) where !deadline.expired {
            guard let x = pkg.bytes(s, maxBytes: Caps.xml) else { continue }
            Markup.scan(x, deadline: deadline) { ev in
                if case .start(let t) = ev, t.name == "page" { pages += 1 }
                return true
            }
        }
        doc.facts.append((L10n.t("Spreads"), "\(parts.spreads.count)"))
        doc.facts.append((L10n.t("Pages"), "\(pages)"))
        doc.facts.append((L10n.t("Stories"), "\(parts.stories.count)"))
        if let fx = pkg.bytes("Resources/Fonts.xml", maxBytes: Caps.xml) {
            var fonts: [String] = []
            Markup.scan(fx, deadline: deadline) { ev in
                if case .start(let t) = ev, t.name == "fontfamily", let n = t.attribute("name") { fonts.append(n) }
                return fonts.count < 2000
            }
            if !fonts.isEmpty {
                doc.facts.append((L10n.t("Fonts"), "\(fonts.count)"))
                doc.sections.append(.capped(L10n.t("Fonts"), fonts.map { InfoText.Item($0) }))
            }
        }
        doc.body = idmlBody(pkg, stories: parts.stories, deadline: deadline)
    }

    /// Title and story text only (thumbnail: text page and key-material check).
    static func idmlText(_ pkg: PackageReader, _ doc: inout DesignDocument, deadline: Deadline) {
        if let meta = pkg.bytes("META-INF/metadata.xml", maxBytes: Caps.xml),
           let t = XMPInfo(packet: meta, maxImages: 1, deadline: deadline).title { doc.title = t }
        if let parts = idmlParts(pkg, deadline: deadline) { doc.body = idmlBody(pkg, stories: parts.stories, deadline: deadline) }
    }

    /// Story text, up to `Caps.bodyText` characters.
    private static func idmlBody(_ pkg: PackageReader, stories: [String], deadline: Deadline) -> [DocBlock] {
        var blocks: [DocBlock] = []
        var total = 0
        func full() -> Bool { total >= Caps.bodyText || blocks.count >= DocBlocks.maxBlocks }
        for s in stories.prefix(60) where !full() && !deadline.expired {
            guard let x = pkg.bytes(s, maxBytes: Caps.xml) else { continue }
            var para = ""
            var heading = false
            var inContent = false
            func flush() {
                let t = para.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty {
                    blocks.append(heading ? .heading(level: 2, [DocRun(t)]) : .paragraph([DocRun(t)], .body))
                    total += t.count
                }
                para = ""
            }
            Markup.scan(x, deadline: deadline) { ev in
                switch ev {
                case .start(let t):
                    if t.name == "paragraphstylerange" {
                        flush()
                        let style = (t.attribute("appliedparagraphstyle") ?? "").lowercased()
                        // l10n-scan: off (a Turkish style name in documents)
                        heading = style.contains("head") || style.contains("title") || style.contains("başlık")
                        // l10n-scan: on
                    }
                    if t.name == "content" { inContent = true }
                    if t.name == "br" { flush() }
                case .end(_, let n):
                    if n == "content" { inContent = false }
                    if n == "paragraphstylerange" || n == "story" { flush() }
                case .text(let s):
                    if inContent, para.utf8.count < Caps.bodyText { para += s.prefix(Caps.bodyText) }
                }
                return !full()
            }
            flush()
        }
        if full() { blocks.append(.notice(L10n.t("Text continues in the document."))) }
        return blocks
    }
}

/// OmniGraffle: a package directory, a ZIP, or a (gzip-compressed) property list.
enum GraffleReader {
    static let imageCandidates = ["preview.jpeg", "preview.jpg", "preview.png", "QuickLook/Preview.pdf", "QuickLook/Preview.png",
                                  "QuickLook/Thumbnail.tiff", "QuickLook/Thumbnail.png", "Thumbnails/thumbnail.png"]

    /// Reads the data plist from a package/zip or the file itself.
    static func plist(url: URL, package: PackageReader?) -> [String: Any]? {
        var raw: Data?
        if let package, let name = package.first(of: ["data.plist", "Data.plist"]) {
            raw = try? package.data(name, maxBytes: 64 * 1024 * 1024)
        } else if package == nil {
            raw = try? Data(contentsOf: url, options: [.alwaysMapped])
        }
        guard var d = raw, d.count > 8 else { return nil }
        if d.starts(with: [0x1F, 0x8B]) {
            guard let inflated = try? Inflate.gzip([UInt8](d), maxOutput: 128 * 1024 * 1024) else { return nil }
            d = Data(inflated)
        }
        return (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) as? [String: Any]
    }

    static func read(_ plist: [String: Any], _ doc: inout DesignDocument, maxPixel: Int) {
        var sheets: [(String, Int)] = []
        if let list = plist["Sheets"] as? [[String: Any]] {
            for (i, s) in list.prefix(1000).enumerated() {
                sheets.append((s["SheetTitle"] as? String ?? L10n.f("Sheet %@", "\(i + 1)"), (s["GraphicsList"] as? [Any])?.count ?? 0))
            }
        } else {
            sheets.append((plist["SheetTitle"] as? String ?? L10n.f("Sheet %@", "1"), (plist["GraphicsList"] as? [Any])?.count ?? 0))
        }
        if let app = plist["ApplicationVersion"] as? [Any], let name = app.first as? String {
            let short = name.split(separator: ".").last.map(String.init) ?? name
            doc.facts.append((L10n.t("Application"), short + (app.count > 1 ? " \(app[1])" : "")))
        }
        doc.facts.append((L10n.t("Sheets"), "\(sheets.count)"))
        doc.facts.append((L10n.t("Objects"), "\(sheets.reduce(0) { $0 + $1.1 })"))
        doc.sections.append(.capped(L10n.t("Sheets"), sheets.map { InfoText.Item($0.0, detail: "\($0.1)") }))
        if doc.image == nil {
            for key in ["QuickLookPreview", "QuickLookThumbnail"] {
                if let d = plist[key] as? Data, let img = ImageDecode.image(d, maxPixel: maxPixel) {
                    doc.image = img
                    doc.imageCaption = L10n.t("Embedded preview")
                    break
                }
            }
        }
    }
}
