import AppKit
import Core
import RenderKit
import SecretSniff

/// EPS / PostScript without an interpreter (Ghostscript is AGPL): the embedded preview images
/// (DOS EPS TIFF, EPSI bitmap, Photoshop JPEG thumbnail, the JPEG thumbnail in an XMP packet that
/// Illustrator writes) plus the DSC header comments. Everything is parsed on bytes with the line
/// ends normalised first, because CRLF and CR files are as common as LF ones.
struct EPSFile {
    enum PreviewSource: String { case tiff = "TIFF", epsi = "EPSI", photoshop = "Photoshop", xmp = "XMP", wmf = "WMF" }

    var isDOSBinary = false
    var dsc: [(String, String)] = []
    var boundingBox: (Double, Double, Double, Double)?
    var preview: CGImage?
    var previewSource: PreviewSource?
    var hasUndecodablePreview: PreviewSource?
    var postScriptHead = ""
    var isEPSF = false
    /// Start of the PostScript text: every row and line we show comes from here.
    var shownSource: [UInt8] = []

    static let maxHeaderBytes = 4 * 1024 * 1024
    static let maxShownBytes = 256 * 1024

    static func read(url: URL) throws -> EPSFile {
        let size = FileReading.size(of: url) ?? 0
        let head = try FileReading.prefix(of: url, maxBytes: maxHeaderBytes)
        var file = try parse(head: head, fileName: url.lastPathComponent) { offset, length in
            // DOS EPS sections can sit anywhere in the file.
            guard offset >= 0, length > 0, Int64(offset) + Int64(length) <= size, length <= 64 * 1024 * 1024 else { return nil }
            if offset + length <= head.count { return head.subdata(in: offset..<(offset + length)) }
            let h = try? FileHandle(forReadingFrom: url)
            defer { try? h?.close() }
            try? h?.seek(toOffset: UInt64(offset))
            return try? h?.read(upToCount: length)
        }
        if file.preview == nil, size > Int64(head.count) {
            // Photoshop/EPSI previews are near the start; nothing more to do for huge files.
            file.dsc.append((L10n.t("Note"), L10n.t("header read from the first 4 MB")))
        }
        return file
    }

    /// `section(offset, length)` returns a byte range of the file (DOS EPS sections).
    static func parse(head: Data, fileName: String = "", section: (Int, Int) -> Data?) throws -> EPSFile {
        var file = EPSFile()
        var ps = head
        if head.hasPrefixBytes([0xC5, 0xD0, 0xD3, 0xC6]) {
            file.isDOSBinary = true
            var r = BinaryReader(head)
            try r.skip(4)
            let psStart = Int(try r.u32le()), psLength = Int(try r.u32le())
            let wmfStart = Int(try r.u32le()), wmfLength = Int(try r.u32le())
            let tiffStart = Int(try r.u32le()), tiffLength = Int(try r.u32le())
            if let p = section(psStart, min(psLength, maxHeaderBytes)) { ps = p } else { throw MediaParseError.truncated }
            if tiffLength > 0, let tiff = section(tiffStart, tiffLength), let img = ImageIOHelper.image(from: tiff) {
                file.preview = img; file.previewSource = .tiff
            } else if wmfLength > 0, wmfStart > 0 {
                file.hasUndecodablePreview = .wmf
            }
        } else if !head.hasPrefixBytes(Array("%!".utf8)) {
            throw MediaParseError.badMagic("PostScript")
        }
        let text = Bytes.normalizedNewlines([UInt8](ps))
        file.shownSource = Array(text.prefix(maxShownBytes))
        let lines = file.shownSource.split(separator: 0x0A, maxSplits: 400, omittingEmptySubsequences: false).prefix(400)
        file.parseDSC(lines)
        if file.preview == nil, let img = epsiPreview(text) { file.preview = img; file.previewSource = .epsi }
        if file.preview == nil, let img = photoshopThumbnail(text) { file.preview = img; file.previewSource = .photoshop }
        if file.preview == nil, let img = xmpThumbnail(text) { file.preview = img; file.previewSource = .xmp }
        // A short excerpt of the PostScript program for the "no preview" card.
        file.postScriptHead = lines.prefix(60).map { String(decoding: $0.prefix(200), as: UTF8.self) }.joined(separator: "\n")
        file.maskText(fileName: fileName)
        return file
    }

    mutating func parseDSC(_ lines: ArraySlice<ArraySlice<UInt8>>) {
        let keys: [(String, String)] = [
            ("%%Title:", L10n.t("Title")), ("%%Creator:", L10n.t("Creator")),
            ("%%CreationDate:", L10n.t("Created")), ("%%For:", L10n.t("For")),
            ("%%Pages:", L10n.t("Pages")), ("%%LanguageLevel:", L10n.t("Language level")),
            ("%%DocumentData:", L10n.t("Data")),
        ]
        var isFirst = true
        for raw in lines where !raw.isEmpty {
            let line = String(decoding: raw.prefix(1000), as: UTF8.self).trimmingCharacters(in: .whitespaces)
            if isFirst {
                isFirst = false
                isEPSF = line.contains("EPSF")
                dsc.append((L10n.t("Header"), String(line.prefix(100))))
                continue
            }
            if line.hasPrefix("%%EndComments") { break }
            if line.hasPrefix("%%BoundingBox:") || line.hasPrefix("%%HiResBoundingBox:") {
                let nums = line.split(separator: ":", maxSplits: 1).last?.split(separator: " ").compactMap { Double($0) }.filter(\.isFinite) ?? []
                if nums.count == 4, boundingBox == nil || line.hasPrefix("%%HiRes") {
                    boundingBox = (nums[0], nums[1], nums[2], nums[3])
                }
                continue
            }
            for (k, label) in keys where line.hasPrefix(k) {
                var v = line.dropFirst(k.count).trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("(") && v.hasSuffix(")") { v = String(v.dropFirst().dropLast()) }
                if !v.isEmpty { dsc.append((label, String(v.prefix(200)))) }
            }
        }
        if let b = boundingBox {
            let w = b.2 - b.0, h = b.3 - b.1
            dsc.append((L10n.t("Bounding box"), String(format: "%g × %g pt (%.1f × %.1f mm)", w, h, w / 72 * 25.4, h / 72 * 25.4)))
        }
    }

    /// The rest of the line after `marker` and the offset of the next line, nil when the marker is absent.
    static func line(after marker: String, in b: [UInt8]) -> (rest: String, next: Int)? {
        guard let start = Bytes.find(marker, in: b) else { return nil }
        let from = start + marker.utf8.count
        let end = b[from...].firstIndex(of: 0x0A) ?? b.count
        return (String(decoding: b[from..<min(end, from + 1000)], as: UTF8.self), end)
    }

    /// `%%BeginPreview: w h depth lines` + hex lines (`% 0F3C...`). 0 = white, max = black.
    static func epsiPreview(_ b: [UInt8]) -> CGImage? {
        guard let header = line(after: "%%BeginPreview:", in: b) else { return nil }
        let nums = header.rest.split(separator: " ").compactMap { Int($0) }
        guard nums.count >= 3 else { return nil }
        let (w, h, depth) = (nums[0], nums[1], nums[2])
        guard w > 0, h > 0, w <= 4096, h <= 4096, [1, 2, 4, 8].contains(depth) else { return nil }
        // Searched from the line after the header, so the range below can never be inverted.
        let end = Bytes.find("%%EndPreview", in: b, from: header.next) ?? b.count
        let rowBytes = (w * depth + 7) / 8
        let hex = Bytes.hex(b[header.next..<end], limit: rowBytes * h)
        guard hex.count >= rowBytes * h, var img = try? RGBAImage(width: w, height: h) else { return nil }
        let maxV = (1 << depth) - 1
        for y in 0..<h {
            for x in 0..<w {
                let bit = x * depth
                let byte = hex[y * rowBytes + bit / 8]
                let v = Int(byte >> UInt8(8 - depth - bit % 8)) & maxV
                let g = UInt8(255 - v * 255 / maxV)
                img.set(x, y, g, g, g)
            }
        }
        return img.cgImage()
    }

    /// Photoshop EPS: `%BeginPhotoshop: n` + hex image resources; resource 1036/1033 = JPEG thumbnail.
    static func photoshopThumbnail(_ b: [UInt8]) -> CGImage? {
        guard let header = line(after: "%BeginPhotoshop:", in: b) else { return nil }
        let end = Bytes.find("%EndPhotoshop", in: b, from: header.next) ?? b.count
        return photoshopResourcesThumbnail(Bytes.hex(b[header.next..<end]))
    }

    /// Illustrator (and other Adobe apps) put an XMP packet into the EPS; its `xmpGImg:image` is a
    /// base64 JPEG whose lines end with the character reference `&#xA;`.
    static func xmpThumbnail(_ b: [UInt8]) -> CGImage? {
        let open = "<xmpGImg:image>", close = "</xmpGImg:image>"
        guard let start = Bytes.find(open, in: b), let end = Bytes.find(close, in: b, from: start), end - start <= 2 * 1024 * 1024 else { return nil }
        var base64: [UInt8] = []
        var i = start + open.utf8.count
        while i < end {
            if b[i] == UInt8(ascii: "&") { // a reference, not data: skip up to its ";"
                while i < end && b[i] != UInt8(ascii: ";") { i += 1 }
            } else { base64.append(b[i]) }
            i += 1
        }
        guard let jpeg = Data(base64Encoded: Data(base64), options: .ignoreUnknownCharacters) else { return nil }
        return ImageIOHelper.image(from: jpeg)
    }

    /// The DSC rows and the excerpt are file text that the preview and the thumbnail draw: masked
    /// once here like every text viewer (`TextMasking`: tokens, URL passwords such as
    /// `%%For: https://ci:token@host`, sensitive assignments). Key material is `containsSecret`'s job.
    mutating func maskText(fileName: String) {
        postScriptHead = TextMasking.mask(postScriptHead, fileName: fileName, languageID: "plaintext")?.text ?? postScriptHead
        dsc = dsc.map { ($0.0, TextMasking.label($0.1)) }
    }

    /// True when the part of the file our rows and the excerpt come from holds key material.
    /// SecretSniff looks at 16 KB at a time, so the text is checked in overlapping windows.
    func containsSecret(fileName: String) -> Bool {
        let window = SecretSniff.sniffBytes, overlap = 256
        return stride(from: 0, to: max(1, shownSource.count), by: window - overlap).contains { at in
            let end = min(shownSource.count, at + window)
            return SecretSniff.check(fileName: fileName, prefix: Data(shownSource[at..<end])).isSecret
        }
    }

    /// Walks 8BIM image resource blocks and decodes the thumbnail resource's JFIF data.
    static func photoshopResourcesThumbnail(_ bytes: [UInt8]) -> CGImage? {
        var r = BinaryReader(bytes)
        while r.remaining >= 12 {
            guard (try? r.ascii(4)) == "8BIM", let id = try? r.u16be(), let nameLen = try? r.u8() else { return nil }
            let padded = (Int(nameLen) + 1 + 1) & ~1
            guard (try? r.skip(padded - 1)) != nil, let size = try? r.u32be() else { return nil }
            let len = Int(size)
            guard len >= 0, len <= r.remaining else { return nil }
            if (id == 1036 || id == 1033) && len > 28 {
                let jpeg = Data(bytes[(r.offset + 28)..<(r.offset + len)])
                return ImageIOHelper.image(from: jpeg)
            }
            guard (try? r.skip((len + 1) & ~1)) != nil else { return nil }
        }
        return nil
    }
}

enum EPSRender {
    @MainActor
    static func makeView(url: URL) throws -> NSView {
        let file = try EPSFile.read(url: url)
        // Before any row: the header line and the DSC values are file text as well.
        if file.containsSecret(fileName: url.lastPathComponent) {
            return CardView(title: SecretSniff.cardTitle, subtitle: SecretSniff.cardSubtitle, kind: .withheld)
        }
        let page = MediaPage()
        page.header(url.lastPathComponent, subtitle: file.isEPSF ? "Encapsulated PostScript" + (file.isDOSBinary ? " (DOS)" : "") : "PostScript")
        if let img = file.preview {
            let canvas = ImageCanvasView(image: img)
            canvas.allowUpscale = true
            page.add(canvas, height: 380)
            page.note(L10n.f("Embedded %@ preview. The PostScript program itself is not rendered (macOS no longer interprets PostScript).", "\(file.previewSource?.rawValue ?? "")"))
        } else {
            let why = file.hasUndecodablePreview == .wmf
                ? L10n.t("The embedded preview is a Windows Metafile (WMF), which macOS cannot draw.")
                : L10n.t("No embedded preview. macOS no longer interprets PostScript, so only the header is shown.")
            page.note(why)
        }
        page.rows(file.dsc)
        if file.preview == nil, !file.postScriptHead.isEmpty {
            page.section(L10n.t("PostScript (first lines)"), keeping: ["PostScript"])
            let text = MonospacedTextView(fontSize: 11)
            text.setPlainText(file.postScriptHead, fontSize: 11)
            page.add(text, height: 260)
        }
        return page.view
    }

    /// The embedded preview; without one, the program's first lines on a page (macOS no longer
    /// interprets PostScript, and the DSC header those lines start with names the document), like the
    /// code thumbnails. A file that looks like a secret draws nothing.
    static func thumbnail(input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let file = try EPSFile.read(url: input.url)
        guard !file.containsSecret(fileName: input.url.lastPathComponent) else { return nil }
        let badge = input.url.pathExtension.uppercased()
        if let img = file.preview { return ThumbDraw.image(img, maximumSize: input.maximumSize, badge: badge) }
        let head = file.postScriptHead
        guard head.contains(where: { !$0.isWhitespace }) else { return nil }
        let size = ThumbnailCanvas.pageSize(fitting: input.maximumSize)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ThumbnailCanvas.drawPage(in: ctx, size: size)
            ThumbnailCanvas.drawTextLines(head, in: ctx, size: size, columns: 40)
            return true
        }
    }
}
