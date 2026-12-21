import CoreGraphics
import DesignKit
import Foundation

/// An EPUB 2/3 book: OPF metadata, cover, table of contents (nav document or NCX) and the
/// beginning of the first real chapter, converted to native text (no WebKit, no scripts).
public struct EpubBook {
    public var title: String?
    public var authors: [String] = []
    public var publisher: String?
    public var language: String?
    public var date: String?
    public var identifier: String?
    public var version: String?
    public var cover: CGImage?
    public var toc: [InfoText.Item] = []
    public var spineCount = 0
    public var chapter: [DocBlock] = []
    public var drm = false
    /// The text contains key material: everything taken from the file was removed.
    public private(set) var isSecret = false
    public var notices: [String] = []

    public var facts: [(String, String)] {
        var f: [(String, String)] = []
        if !authors.isEmpty { f.append((L10n.t(authors.count > 1 ? "Authors" : "Author"), authors.joined(separator: ", "))) }
        if let p = publisher { f.append((L10n.t("Publisher"), p)) }
        if let l = language { f.append((L10n.t("Language"), l)) }
        if let d = date { f.append((L10n.t("Published"), String(d.prefix(10)))) }
        if let i = identifier { f.append((L10n.t("Identifier"), i)) }
        f.append((L10n.t("Chapters"), "\(spineCount)"))
        if let v = version { f.append((L10n.t("Format"), "EPUB \(v)")) }
        return f
    }

    /// Keeps nothing from the file when its text contains key material (the cover may show it too).
    mutating func maskIfSecret(fileName: String) {
        let text = InfoText.plain(title: title ?? "", kind: "", facts: facts, sections: [InfoText.Section(title: "", items: toc)], notices: []) + "\n" + DocBlocks.rawText(chapter)
        guard DocSecret.isSecret(fileName: fileName, text: text) else { return }
        self = EpubBook(spineCount: spineCount)
        isSecret = true
        chapter = [.notice(DocSecret.notice)]
    }

    public var summary: String {
        var out = InfoText.plain(title: title ?? "", kind: L10n.t("EPUB book"), facts: facts, sections: [InfoText.Section(title: "Contents", items: toc)], notices: notices)
        if let c = cover { out += "\n[cover \(c.width)x\(c.height)]" }
        return out + "\n---\n" + DocBlocks.plainText(chapter)
    }
}

public enum EpubReader {
    struct Item { var id: String; var href: String; var mediaType: String; var properties: String }

    public static let chapterTextBudget = 40_000
    public static let minChapterText = 400

    /// `wantImages: false` reads the chapter as text only (thumbnail path).
    public static func read(url: URL, wantImages: Bool = true, coverMaxPixel: Int = 900, deadline: Deadline = .preview()) throws -> EpubBook {
        var book = try readUnchecked(url: url, wantImages: wantImages, coverMaxPixel: coverMaxPixel, deadline: deadline)
        book.maskIfSecret(fileName: url.lastPathComponent)
        return book
    }

    private static func readUnchecked(url: URL, wantImages: Bool, coverMaxPixel: Int, deadline: Deadline) throws -> EpubBook {
        let pkg = try PackageReader(url: url)
        var book = EpubBook()
        guard let opfPath = rootfile(pkg), let opf = pkg.bytes(opfPath, maxBytes: 16 * 1024 * 1024) else {
            book.notices.append(L10n.t("This file is damaged or not in the expected format."))
            return book
        }
        var manifest: [String: Item] = [:]
        var order: [String] = []
        var spine: [(idref: String, linear: Bool)] = []
        var tocID: String?
        var coverMetaID: String?
        var guideCover: String?, guideText: String?
        var current: String?
        var text = ""
        Markup.scan(opf, deadline: deadline) { ev in
            switch ev {
            case .start(let t):
                current = t.name; text = ""
                switch t.name {
                case "package": book.version = t.attribute("version")
                case "item":
                    if let id = t.attribute("id"), let href = t.attribute("href"), let path = PackageReader.resolve(href, relativeTo: opfPath) {
                        if manifest[id] == nil { order.append(id) }
                        manifest[id] = Item(id: id, href: path, mediaType: (t.attribute("media-type") ?? "").lowercased(), properties: (t.attribute("properties") ?? "").lowercased())
                    }
                case "spine": tocID = t.attribute("toc")
                case "itemref": if let r = t.attribute("idref") { spine.append((r, (t.attribute("linear") ?? "yes") != "no")) }
                case "meta":
                    if t.attribute("name")?.lowercased() == "cover" { coverMetaID = t.attribute("content") }
                case "reference":
                    guard let h = t.attribute("href") else { break }
                    switch t.attribute("type")?.lowercased() {
                    case "cover": guideCover = PackageReader.resolve(h, relativeTo: opfPath)
                    case "text": guideText = guideText ?? PackageReader.resolve(h, relativeTo: opfPath)
                    default: break
                    }
                default: break
                }
            case .text(let s): text += s
            case .end(_, let name):
                let v = name == current ? Fmt2.collapse(text).trimmingCharacters(in: .whitespaces) : ""
                if !v.isEmpty {
                    switch name {
                    case "title": if book.title == nil { book.title = v }
                    case "creator": if book.authors.count < 8 { book.authors.append(v) }
                    case "publisher": book.publisher = book.publisher ?? v
                    case "language": book.language = book.language ?? v
                    case "date": book.date = book.date ?? v
                    case "identifier": book.identifier = book.identifier ?? v
                    default: break
                    }
                }
                current = nil; text = ""
            }
            return true
        }
        book.spineCount = spine.count
        book.drm = isDRMProtected(pkg)
        if book.drm { book.notices.append(L10n.t("DRM-protected book: only the cover and the details are shown.")) }

        // Cover.
        book.cover = cover(pkg, manifest: manifest, order: order, coverMetaID: coverMetaID, guideCover: guideCover, spine: spine, maxPixel: coverMaxPixel)

        // Table of contents: EPUB 3 nav, else NCX.
        let navHref = manifest.values.first { $0.properties.split(separator: " ").contains("nav") }?.href
        var bodyStart: String? // where the book says its text begins
        if !book.drm {
            if let navHref, let x = pkg.bytes(navHref, maxBytes: 8 * 1024 * 1024) {
                book.toc = navTOC(x)
                bodyStart = landmarkedStart(x, base: navHref)
            }
            if book.toc.isEmpty, let ncx = (tocID.flatMap { manifest[$0] }) ?? manifest.values.first(where: { $0.mediaType == "application/x-dtbncx+xml" }),
               let x = pkg.bytes(ncx.href, maxBytes: 8 * 1024 * 1024) {
                book.toc = ncxTOC(x)
            }
        }

        guard !book.drm else { return book }
        let docs = spine.filter(\.linear).compactMap { manifest[$0.idref] }
            .filter { ($0.mediaType.contains("html") || $0.mediaType.isEmpty) && $0.href != navHref }
        book.chapter = firstChapter(pkg, docs: docs.map(\.href), starts: [bodyStart, guideText].compactMap { $0 }, cover: guideCover,
                                    maxImages: wantImages ? 12 : 0, deadline: deadline)
        return book
    }

    // MARK: First chapter

    /// The beginning of the book's text. In order: where the landmarks (EPUB 3) or the guide
    /// (EPUB 2) say it starts; the first document marked as body matter, part or chapter; the first
    /// document with real text that is not marked as front matter.
    static func firstChapter(_ pkg: PackageReader, docs: [String], starts: [String], cover: String?, maxImages: Int, deadline: Deadline) -> [DocBlock] {
        func convert(_ href: String, _ budget: Int) -> HTMLBlocks? {
            guard !deadline.expired, let x = pkg.bytes(href, maxBytes: 16 * 1024 * 1024) else { return nil }
            var c = HTMLBlocks(package: pkg, basePath: href, textBudget: budget, maxImages: maxImages, deadline: deadline)
            c.convert(x)
            return c
        }
        /// Text from document `i` on: a part title page alone is not enough to show.
        func gather(from i: Int) -> [DocBlock]? {
            var blocks: [DocBlock] = []
            var count = 0
            for href in docs[i...].prefix(8) {
                guard let c = convert(href, chapterTextBudget - count) else { continue }
                blocks += c.blocks
                count += c.textCount
                if c.truncated { blocks.append(.notice(L10n.t("Preview shows the beginning of the book."))) }
                if c.truncated || count >= minChapterText { break }
            }
            return count > 0 ? blocks : nil
        }
        for s in starts {
            if let i = docs.firstIndex(where: { $0.lowercased() == s.lowercased() }), let b = gather(from: i) { return b }
        }
        var front = Set<String>()
        for (i, href) in docs.prefix(60).enumerated() where !deadline.expired {
            guard let x = pkg.bytes(href, maxBytes: 16 * 1024 * 1024) else { continue }
            switch matter(x, href: href) {
            case .body: if let b = gather(from: i) { return b }
            case .front: front.insert(href)
            case nil: break
            }
        }
        // The cover page goes late (some books have one document and name it as the cover too),
        // front matter last: it is shown only when the book has nothing else.
        var shortest: [DocBlock] = []
        let plain = docs.filter { !front.contains($0) }
        for group in [Array(plain.filter { $0 != cover }.prefix(16)), Array(plain.filter { $0 == cover }.prefix(1)), Array(docs.filter(front.contains).prefix(4))] {
            for href in group {
                guard let c = convert(href, chapterTextBudget) else { continue }
                if c.textCount >= minChapterText { return c.blocks + (c.truncated ? [.notice(L10n.t("Preview shows the beginning of the book."))] : []) }
                if DocBlocks.textLength(c.blocks) > DocBlocks.textLength(shortest) { shortest = c.blocks }
            }
            if !shortest.isEmpty { break }
        }
        return shortest
    }

    enum Matter { case front, body }

    private static let bodyTypes: Set<String> = ["bodymatter", "volume", "part", "chapter"]
    private static let frontTypes: Set<String> = ["frontmatter", "backmatter", "cover", "titlepage", "halftitlepage", "copyright-page", "imprint", "imprimatur",
                                                  "colophon", "dedication", "epigraph", "foreword", "preface", "acknowledgments", "contributors",
                                                  "other-credits", "seriespage", "toc", "toc-brief", "landmarks", "loi", "lot", "lov", "index", "pagelist", "page-list"]
    private static let frontNames = ["copyright", "titlepage", "title-page", "title_page", "halftitle", "dedication", "imprint", "colophon", "epigraph"]

    /// What a spine document says it is: the first `epub:type` (or ARIA `doc-` role) on its body or
    /// a section, else a telling file name. nil = not marked.
    static func matter(_ x: [UInt8], href: String) -> Matter? {
        var found: Matter?
        var tags = 0
        Markup.scan(x) { ev in
            guard case .start(let t) = ev else { return true }
            tags += 1
            if ["body", "section", "div", "article"].contains(t.name) {
                let types = (t.attribute("type") ?? "").lowercased().split(separator: " ").map(String.init)
                let roles = (t.attribute("role") ?? "").lowercased().split(separator: " ").filter { $0.hasPrefix("doc-") }.map { String($0.dropFirst(4)) }
                for name in types + roles where found == nil { found = bodyTypes.contains(name) ? .body : frontTypes.contains(name) ? .front : nil }
            }
            return found == nil && tags < 200
        }
        if let found { return found }
        let file = (href as NSString).lastPathComponent.lowercased()
        return frontNames.contains(where: file.contains) ? .front : nil
    }

    /// The `bodymatter` entry of the EPUB 3 landmarks, as an entry name.
    static func landmarkedStart(_ x: [UInt8], base: String) -> String? {
        var inLandmarks = false
        var start: String?
        func types(_ t: MarkupTag) -> [Substring] { (t.attribute("type") ?? "").lowercased().split(separator: " ") }
        Markup.scan(x) { ev in
            switch ev {
            case .start(let t):
                if t.name == "nav" { inLandmarks = types(t).contains("landmarks") }
                if inLandmarks, t.name == "a", types(t).contains("bodymatter"), let h = t.attribute("href") { start = PackageReader.resolve(h, relativeTo: base) }
            case .end(_, let name): if name == "nav" { inLandmarks = false }
            case .text: break
            }
            return start == nil
        }
        return start
    }

    /// META-INF/container.xml → OPF path (fallback: the first .opf entry).
    static func rootfile(_ pkg: PackageReader) -> String? {
        if let x = pkg.bytes("META-INF/container.xml", maxBytes: 1 << 20) {
            var path: String?
            Markup.scan(x) { ev in
                if case .start(let t) = ev, t.name == "rootfile", let p = t.attribute("full-path") {
                    let mt = t.attribute("media-type") ?? "application/oebps-package+xml"
                    if mt.contains("oebps") || path == nil { path = PackageReader.resolve(p, relativeTo: "") }
                    if mt.contains("oebps") { return false }
                }
                return true
            }
            if let path, pkg.contains(path) { return pkg.find(path) }
        }
        return pkg.names.first { $0.lowercased().hasSuffix(".opf") }
    }

    /// True when META-INF/encryption.xml encrypts something other than fonts (font obfuscation
    /// is not DRM), or when rights/sinf files of a DRM scheme are present.
    static func isDRMProtected(_ pkg: PackageReader) -> Bool {
        if pkg.contains("META-INF/rights.xml") || pkg.contains("META-INF/sinf.xml") { return true }
        guard let x = pkg.bytes("META-INF/encryption.xml", maxBytes: 4 * 1024 * 1024) else { return false }
        var drm = false
        Markup.scan(x) { ev in
            if case .start(let t) = ev, t.name == "encryptionmethod", let alg = t.attribute("algorithm") {
                let fontObfuscation = alg.contains("idpf.org/2008/embedding") || alg.contains("ns.adobe.com/pdf/enc#RC")
                if !fontObfuscation { drm = true; return false }
            }
            return true
        }
        return drm
    }

    static func isImage(_ item: Item) -> Bool {
        item.mediaType.hasPrefix("image/") || ["jpg", "jpeg", "png", "gif", "webp", "svg"].contains((item.href as NSString).pathExtension.lowercased())
    }

    static func cover(_ pkg: PackageReader, manifest: [String: Item], order: [String], coverMetaID: String?, guideCover: String?,
                      spine: [(idref: String, linear: Bool)], maxPixel: Int) -> CGImage? {
        var tries = 0
        func decode(_ path: String) -> CGImage? {
            tries += 1
            guard tries <= 8, let d = try? pkg.data(path, maxBytes: 24 * 1024 * 1024) else { return nil }
            return ImageDecode.image(d, maxPixel: maxPixel, maxSourcePixels: ImageDecode.inlineMaxSourcePixels)
        }
        func firstImage(inPage path: String) -> CGImage? {
            guard let x = pkg.bytes(path, maxBytes: 4 * 1024 * 1024) else { return nil }
            var src: String?
            Markup.scan(x) { ev in
                if case .start(let t) = ev, t.name == "img" || t.name == "image" {
                    src = t.attribute("src") ?? t.attribute("href")
                    return src == nil
                }
                return true
            }
            guard let src, let p = PackageReader.resolve(src, relativeTo: path) else { return nil }
            return decode(p)
        }
        // 1. EPUB 3 cover-image property.
        if let item = manifest.values.first(where: { $0.properties.split(separator: " ").contains("cover-image") }), let img = decode(item.href) { return img }
        // 2. EPUB 2 <meta name="cover" content="id"> (sometimes an href).
        if let id = coverMetaID {
            if let item = manifest[id], isImage(item), let img = decode(item.href) { return img }
            if let item = manifest.values.first(where: { $0.href.hasSuffix(id) }), isImage(item), let img = decode(item.href) { return img }
        }
        // 3. Guide cover page → its first image.
        if let g = guideCover, let img = firstImage(inPage: g) { return img }
        // 4. An image item named like a cover.
        for id in order where tries < 8 {
            guard let item = manifest[id], isImage(item) else { continue }
            if id.lowercased().contains("cover") || item.href.lowercased().contains("cover"), let img = decode(item.href) { return img }
        }
        // 5. First spine page if it shows an image.
        if let first = spine.first, let item = manifest[first.idref], let img = firstImage(inPage: item.href) { return img }
        return nil
    }

    /// EPUB 3 navigation document: <nav epub:type="toc"> nested <ol>/<li>/<a>.
    static func navTOC(_ x: [UInt8]) -> [InfoText.Item] {
        var items: [InfoText.Item] = []
        var inToc = 0, navDepth = 0, olDepth = 0
        var label: String?
        Markup.scan(x) { ev in
            switch ev {
            case .start(let t):
                if t.name == "nav" {
                    navDepth += 1
                    let type = (t.attribute("type") ?? "").lowercased()
                    if inToc == 0 && (type.split(separator: " ").contains("toc") || items.isEmpty && type.isEmpty) { inToc = navDepth }
                }
                guard inToc > 0 else { return true }
                if t.name == "ol" || t.name == "ul" { olDepth += 1 }
                if t.name == "a" || t.name == "span" { label = "" }
            case .text(let s): if label != nil { label? += s }
            case .end(_, let name):
                if name == "nav" { if navDepth == inToc { return false }; navDepth -= 1 }
                guard inToc > 0 else { return true }
                if name == "ol" || name == "ul" { olDepth = max(0, olDepth - 1) }
                if (name == "a" || name == "span"), let l = label {
                    let clean = l.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                    if !clean.isEmpty { items.append(InfoText.Item(clean, depth: max(0, olDepth - 1))) }
                    label = nil
                }
            }
            return items.count < 5000
        }
        return items
    }

    /// EPUB 2 NCX: navMap/navPoint (nested) with navLabel/text.
    static func ncxTOC(_ x: [UInt8]) -> [InfoText.Item] {
        var items: [InfoText.Item] = []
        var depth = 0
        var inLabel = false
        var text = ""
        Markup.scan(x) { ev in
            switch ev {
            case .start(let t):
                if t.name == "navpoint" { depth += 1 }
                if t.name == "navlabel" { inLabel = true; text = "" }
            case .text(let s): if inLabel { text += s }
            case .end(_, let name):
                if name == "navpoint" { depth = max(0, depth - 1) }
                if name == "navlabel" {
                    inLabel = false
                    let clean = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                    if !clean.isEmpty && depth > 0 { items.append(InfoText.Item(clean, depth: depth - 1)) }
                }
            }
            return items.count < 5000
        }
        return items
    }

    /// Cover for a thumbnail; nil when the book's text contains key material.
    public static func coverImage(url: URL, maxPixel: Int) -> CGImage? {
        (try? read(url: url, wantImages: false, coverMaxPixel: maxPixel, deadline: .thumbnail()))?.cover
    }
}
