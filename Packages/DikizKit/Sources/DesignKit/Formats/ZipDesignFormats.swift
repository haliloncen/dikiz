import CoreGraphics
import Foundation

/// Readers for ZIP-based design files: Krita, OpenRaster, Sketch, Procreate, Adobe XD, XMind.
/// Locations of embedded previews: OpenRaster spec (mergedimage.png,
/// Thumbnails/thumbnail.png), Krita (mergedimage.png, preview.png), Sketch file-format docs
/// (previews/preview.png), community notes for Procreate (QuickLook/Thumbnail.png), XD
/// (preview.png, thumbnail.png), XMind (Thumbnails/thumbnail.png).
enum ZipDesignFormats {
    // MARK: Embedded image candidates (preview: largest first; thumbnail: smallest first)

    static func previewCandidates(_ f: DesignFormat) -> [String] {
        switch f {
        case .krita: return ["mergedimage.png", "preview.png"]
        case .openRaster: return ["mergedimage.png", "Thumbnails/thumbnail.png"]
        case .sketch: return ["previews/preview.png", "previews/preview.jpg"]
        case .procreate: return ["QuickLook/Thumbnail.png", "QuickLook/Thumbnail.jpg"]
        case .xd: return ["preview.png", "thumbnail.png"]
        case .xmind: return ["Thumbnails/thumbnail.png", "Thumbnails/thumbnail.jpg"]
        case .graffle: return GraffleReader.imageCandidates
        default: return []
        }
    }

    static func thumbnailCandidates(_ f: DesignFormat) -> [String] {
        switch f {
        case .krita: return ["preview.png", "mergedimage.png"]
        case .openRaster: return ["Thumbnails/thumbnail.png", "mergedimage.png"]
        case .xd: return ["thumbnail.png", "preview.png"]
        default: return previewCandidates(f)
        }
    }

    /// Decodes the first readable candidate. Returns the image, its entry name and original size.
    /// A candidate with more than `maxSourcePixels` is passed over for the next one.
    static func firstImage(_ pkg: PackageReader, _ names: [String], maxPixel: Int, maxBytes: Int,
                           maxSourcePixels: Int = ImageDecode.previewMaxSourcePixels) -> (CGImage, String, (Int, Int)?)? {
        for n in names {
            guard let found = pkg.find(n), let d = try? pkg.data(found, maxBytes: maxBytes) else { continue }
            if let img = ImageDecode.image(d, maxPixel: maxPixel, maxSourcePixels: maxSourcePixels) {
                return (img, found, ImageDecode.pixelSize(d))
            }
        }
        return nil
    }

    // MARK: Krita

    static func krita(_ pkg: PackageReader, _ doc: inout DesignDocument) {
        guard let xml = pkg.bytes("maindoc.xml", maxBytes: Caps.xml) else { return }
        var depth = 0
        var items: [InfoText.Item] = []
        var hiddenStack: [Bool] = []
        var inMasks = 0
        var sawImage = false
        var groups = 0
        Markup.scan(xml) { ev in
            switch ev {
            case .start(let t):
                switch t.name {
                case "image" where t.attribute("width") != nil && !sawImage:
                    sawImage = true
                    if let w = Int(t.attribute("width") ?? ""), let h = Int(t.attribute("height") ?? "") {
                        doc.facts.append((L10n.t("Canvas"), doc.formattedPixels(w, h)))
                    }
                    if let cs = t.attribute("colorspacename"), !cs.isEmpty { doc.facts.append((L10n.t("Color space"), cs)) }
                    if let res = t.attribute("x-res"), let v = Double(res).flatMap(Fmt.int), v > 0 { doc.facts.append((L10n.t("Resolution"), "\(v) ppi")) }
                    if let n = t.attribute("name"), !n.isEmpty, doc.title.isEmpty { doc.title = n }
                case "layers": depth += 1
                case "masks": inMasks += 1
                case "layer" where inMasks == 0:
                    let visible = (t.attribute("visible") ?? "1") != "0"
                    let parentHidden = hiddenStack.last ?? false
                    let isGroup = (t.attribute("nodetype") ?? "") == "grouplayer"
                    if isGroup { groups += 1 }
                    items.append(InfoText.Item(t.attribute("name") ?? "?", depth: max(0, depth - 1), dimmed: !visible || parentHidden,
                                               detail: isGroup ? L10n.t("group") : nil))
                    hiddenStack.append(!visible || parentHidden) // popped by the (possibly synthetic) end tag
                default: break
                }
            case .end(_, let name):
                switch name {
                case "layers": depth = max(0, depth - 1)
                case "masks": inMasks = max(0, inMasks - 1)
                case "layer" where inMasks == 0: if !hiddenStack.isEmpty { hiddenStack.removeLast() }
                default: break
                }
            case .text: break
            }
            return true
        }
        doc.facts.append((L10n.t("Layers"), "\(items.count - groups)"))
        doc.sections.append(.capped(L10n.t("Layers"), items))
        if let info = pkg.bytes("documentinfo.xml", maxBytes: 1 << 20) {
            var inTitle = false
            var title = ""
            Markup.scan(info) { ev in
                switch ev {
                case .start(let t): if t.name == "title" { inTitle = true }
                case .end(_, let n): if n == "title" { inTitle = false; return false }
                case .text(let s): if inTitle { title += s }
                }
                return true
            }
            let t = Fmt.clean(title)
            if !t.isEmpty { doc.title = t }
        }
    }

    // MARK: OpenRaster

    static func openRaster(_ pkg: PackageReader, _ doc: inout DesignDocument) {
        guard let xml = pkg.bytes("stack.xml", maxBytes: Caps.xml) else { return }
        var depth = 0
        var hidden: [Bool] = []
        var items: [InfoText.Item] = []
        var layerCount = 0
        Markup.scan(xml) { ev in
            switch ev {
            case .start(let t):
                switch t.name {
                case "image":
                    if let w = Int(t.attribute("w") ?? ""), let h = Int(t.attribute("h") ?? "") {
                        doc.facts.append((L10n.t("Canvas"), doc.formattedPixels(w, h)))
                    }
                    if let v = t.attribute("version") { doc.facts.append((L10n.t("Version"), v)) }
                case "stack":
                    let vis = (t.attribute("visibility") ?? "visible") != "hidden"
                    let parentHidden = hidden.last ?? false
                    if depth > 0 {
                        items.append(InfoText.Item(t.attribute("name") ?? L10n.t("group"), depth: depth - 1, dimmed: !vis || parentHidden, detail: L10n.t("group")))
                    }
                    hidden.append(!vis || parentHidden); depth += 1 // undone by the end tag
                case "layer":
                    let vis = (t.attribute("visibility") ?? "visible") != "hidden"
                    items.append(InfoText.Item(t.attribute("name") ?? "?", depth: max(0, depth - 1), dimmed: !vis || (hidden.last ?? false)))
                    layerCount += 1
                default: break
                }
            case .end(_, let name):
                if name == "stack" { depth = max(0, depth - 1); if !hidden.isEmpty { hidden.removeLast() } }
            case .text: break
            }
            return true
        }
        doc.facts.append((L10n.t("Layers"), "\(layerCount)"))
        doc.sections.append(.capped(L10n.t("Layers"), items))
    }

    // MARK: Sketch

    static func sketch(_ pkg: PackageReader, _ doc: inout DesignDocument) {
        guard let metaData = try? pkg.data("meta.json", maxBytes: Caps.json),
              let meta = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any] else { return }
        if let v = meta["appVersion"] as? String { doc.facts.append((L10n.t("Application"), "Sketch \(v)")) }
        let pages = meta["pagesAndArtboards"] as? [String: Any] ?? [:]
        // Page order from document.json when it is small enough; else by name.
        var order: [String] = []
        if let size = pkg.size(of: "document.json"), size <= UInt64(Caps.json),
           let d = try? pkg.data("document.json", maxBytes: Caps.json),
           let docJSON = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let refs = docJSON["pages"] as? [[String: Any]] {
            order = refs.compactMap { ($0["_ref"] as? String)?.split(separator: "/").last.map(String.init) }
        }
        var ids = order.filter { pages[$0] != nil }
        let rest = pages.keys.filter { !ids.contains($0) }.sorted {
            ((pages[$0] as? [String: Any])?["name"] as? String ?? "") < ((pages[$1] as? [String: Any])?["name"] as? String ?? "")
        }
        ids += rest
        var items: [InfoText.Item] = []
        var artboards = 0
        for id in ids {
            guard let p = pages[id] as? [String: Any] else { continue }
            items.append(InfoText.Item(p["name"] as? String ?? "?"))
            let abs = (p["artboards"] as? [String: Any] ?? [:]).values.compactMap { ($0 as? [String: Any])?["name"] as? String }.sorted()
            artboards += abs.count
            items += abs.map { InfoText.Item($0, depth: 1) }
        }
        doc.facts.append((L10n.t("Pages"), "\(ids.count)"))
        doc.facts.append((L10n.t("Artboards"), "\(artboards)"))
        doc.sections.append(.capped(L10n.t("Pages"), items))
    }

    // MARK: Procreate (Document.archive is a keyed archive read as plain data)

    static func procreate(_ pkg: PackageReader, _ doc: inout DesignDocument) {
        guard let d = try? pkg.data("Document.archive", maxBytes: Caps.json),
              let plist = try? BinaryPlist.parse(d), let archive = try? KeyedArchive(plist),
              let root = archive.root else { return }
        if let name = archive.string(root, "name"), !name.isEmpty { doc.title = name }
        if let size = archive.string(root, "size"), let (wide, high) = Fmt.pair(size), let w = Fmt.int(wide), let h = Fmt.int(high) {
            doc.facts.append((L10n.t("Canvas"), doc.formattedPixels(w, h)))
        }
        if let dpi = archive.number(root, "SilicaDocumentArchiveDPIKey").flatMap(Fmt.int), dpi > 0 {
            doc.facts.append((L10n.t("Resolution"), "\(dpi) dpi"))
        }
        let layers = archive.array(root, "layers")
        doc.facts.append((L10n.t("Layers"), "\(layers.count)"))
        if let strokes = archive.number(root, "strokeCount").flatMap(Fmt.int) { doc.facts.append((L10n.t("Strokes"), "\(strokes)")) }
        let items = layers.map { l -> InfoText.Item in
            let hidden = archive.resolve(l["hidden"])?.bool ?? false
            return InfoText.Item(archive.string(l, "name") ?? "?", dimmed: hidden)
        }
        doc.sections.append(.capped(L10n.t("Layers"), items))
    }

    // MARK: Adobe XD (manifest JSON)

    static func xd(_ pkg: PackageReader, _ doc: inout DesignDocument) {
        guard let d = try? pkg.data("manifest", maxBytes: Caps.json),
              let manifest = try? JSONSerialization.jsonObject(with: d) else { return }
        var names: [String] = []
        func walk(_ v: Any, _ depth: Int) {
            guard depth < 32, names.count < 5000 else { return }
            if let dict = v as? [String: Any] {
                if let path = dict["path"] as? String, path.lowercased().hasPrefix("artboard"), let n = dict["name"] as? String { names.append(n) }
                for (_, c) in dict { walk(c, depth + 1) }
            } else if let arr = v as? [Any] {
                for c in arr { walk(c, depth + 1) }
            }
        }
        walk(manifest, 0)
        if let m = manifest as? [String: Any], let n = m["name"] as? String, !n.isEmpty { doc.title = n }
        doc.facts.append((L10n.t("Artboards"), "\(names.count)"))
        doc.sections.append(.capped(L10n.t("Artboards"), names.map { InfoText.Item($0) }))
    }

    // MARK: XMind (content.json for XMind 2020+, content.xml for XMind 8)

    static func xmind(_ pkg: PackageReader, _ doc: inout DesignDocument, deadline: Deadline = .never) {
        var sheets: [(String, [InfoText.Item])] = []
        var raw = "" // titles as written: the embedded image shows them all, the lists only some
        func title(_ s: String) -> String {
            if raw.utf8.count < Caps.sniffOnly { raw += s.prefix(Caps.sniffOnly) + "\n" }
            return Fmt.clean(String(s.prefix(2000)))
        }
        if let d = try? pkg.data("content.json", maxBytes: Caps.json),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for sheet in arr {
                var items: [InfoText.Item] = []
                func topic(_ t: [String: Any], _ depth: Int) {
                    guard depth < 64, items.count < 20_000 else { return }
                    items.append(InfoText.Item(title(t["title"] as? String ?? ""), depth: depth))
                    if let ch = t["children"] as? [String: Any] {
                        for key in ["attached", "detached"] {
                            for c in ch[key] as? [[String: Any]] ?? [] { topic(c, depth + 1) }
                        }
                    }
                }
                if let root = sheet["rootTopic"] as? [String: Any] { topic(root, 0) }
                sheets.append(((sheet["title"] as? String).map(title) ?? L10n.t("Untitled"), items))
            }
        } else if let xml = pkg.bytes("content.xml", maxBytes: Caps.xml) {
            var stack: [String] = []
            var topicDepth = 0
            var current: [InfoText.Item] = []
            var sheetTitle = ""
            var text = ""
            Markup.scan(xml, deadline: deadline) { ev in
                switch ev {
                case .start(let t):
                    if t.name == "sheet" { current = []; sheetTitle = ""; topicDepth = 0 }
                    if t.name == "topic" { topicDepth += 1 }
                    if t.name == "title" { text = "" }
                    stack.append(t.name)
                case .end(_, let name):
                    if !stack.isEmpty { stack.removeLast() }
                    if name == "title" {
                        let parent = stack.last ?? ""
                        if parent == "topic" { current.append(InfoText.Item(title(text), depth: max(0, topicDepth - 1))) }
                        else if parent == "sheet" { sheetTitle = title(text) }
                    }
                    if name == "topic" { topicDepth = max(0, topicDepth - 1) }
                    if name == "sheet" { sheets.append((sheetTitle.isEmpty ? L10n.t("Untitled") : sheetTitle, current)) }
                case .text(let s):
                    if stack.last == "title" { text += s }
                }
                return true
            }
        }
        let topics = sheets.reduce(0) { $0 + $1.1.count }
        doc.facts.append((L10n.t("Sheets"), "\(sheets.count)"))
        doc.facts.append((L10n.t("Topics"), "\(topics)"))
        if let first = sheets.first?.1.first?.text, !first.isEmpty { doc.title = first }
        for (title, items) in sheets.prefix(20) { doc.sections.append(.capped(title, items)) }
        doc.sniffOnlyText = raw
    }
}
