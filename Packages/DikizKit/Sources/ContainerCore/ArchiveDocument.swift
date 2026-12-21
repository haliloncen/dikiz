import AppKit
import Core
import Foundation
import ImageIO
import SecretSniff
import TextCore

/// What the container is, decided by magic bytes (the extension is only a hint).
public enum ContainerKind: Equatable, Sendable {
    case zip, tar, cpio, sevenZip, rar, deb, rpm, ar, xar, appleArchive, compressed, unknown
}

/// A listed archive or a single compressed file, plus everything the preview needs.
public final class ArchiveDocument {
    public let displayName: String
    public let kind: ContainerKind
    public let formatName: String
    public let listing: ArchiveListing
    public let warnings: [ArchiveWarning]
    public internal(set) var summary: SummaryCard?
    public let fileSize: UInt64?
    /// 0 = the previewed file, 1/2 = nested archives opened in memory.
    public let depth: Int
    /// Codec of a single compressed file (kind == .compressed) and its first decoded bytes.
    public internal(set) var singleCodec: Codec?
    public internal(set) var singleHead: EntryData?
    public internal(set) var gzipInfo: GzipInfo?
    public internal(set) var singleError: String?
    /// Decoding the head stopped at the time budget (the file is slow to decode, not damaged).
    public internal(set) var singleTimedOut = false
    let backend: ContainerBackend?
    /// Folder tree without macOS metadata. Built on first use: ask for it off the main thread.
    private(set) lazy var tree = TreeNode.build(listing.items, includeMeta: false)

    init(displayName: String, kind: ContainerKind, formatName: String, listing: ArchiveListing,
         summary: SummaryCard?, fileSize: UInt64?, depth: Int, backend: ContainerBackend?, extraWarnings: [ArchiveWarning] = []) {
        var listing = listing
        listing.items.removeAll { $0.kind == .directory && ($0.path.isEmpty || $0.path == ".") }    // the "./" root itself
        // The comment and the manifest rows are file text shown on their own (details card, comic
        // header, badge thumbnail): the same masking as the entries.
        listing.comment = listing.comment.map(TextMasking.label)
        self.displayName = displayName; self.kind = kind; self.formatName = formatName; self.listing = listing
        self.summary = summary?.masked(); self.fileSize = fileSize; self.depth = depth; self.backend = backend
        self.warnings = ArchiveSafety.analyze(listing, fileSize: fileSize, kind: kind) + extraWarnings
    }

    /// Bytes of an entry (prefix when larger than `limit`), in memory only.
    public func read(_ item: ArchiveItem, limit: Int, time: TimeInterval = ArchiveLimits.entryPreviewTime) throws -> EntryData {
        guard let backend else { throw ContainerError.notFound }
        return try backend.read(item, limit: limit, budget: ScanBudget(time: time))
    }

    /// Entries can only be reached by decoding the ones before them.
    var isSequential: Bool { backend?.isSequential ?? false }

    /// Several whole entries in one pass; `body` returns false to stop.
    func read(_ items: [ArchiveItem], limit: Int, deadline: Date, body: (ArchiveItem, EntryData) -> Bool) throws {
        guard let backend else { throw ContainerError.notFound }
        try backend.read(items, limit: limit, budget: ScanBudget(time: deadline.timeIntervalSinceNow), body: body)
    }

    /// Inner preview of the selected entry (plan: text/image in memory, nested archives up to
    /// `Limits.archiveMaxNesting` levels, secrets never shown). Everything stops at `deadline`.
    public func content(for item: ArchiveItem, deadline: Date = Date().addingTimeInterval(ArchiveLimits.entryPreviewTime)) -> EntryContent {
        EntryContent.make(for: item, in: self, deadline: deadline)
    }
}

/// What the detail pane shows for an entry.
public enum EntryContent {
    case directory
    case link(String?)
    case encrypted
    case secret
    case tooLarge(UInt64)
    case text(EntryText)
    case image(CGImage)
    case nested(ArchiveDocument)
    case nestedTooDeep
    case binary(hex: String, totalBytes: UInt64?)
    case failed(String)

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp",
                                               "ico", "icns", "jp2", "avif", "tga", "psd", "dng", "cr2", "nef", "arw"]
    static let archiveExtensions: Set<String> = ["zip", "jar", "war", "ear", "aar", "apk", "whl", "nupkg", "vsix", "xpi",
                                                 "crx", "cbz", "cbr", "cb7", "cbt", "tar", "tgz", "tbz", "tbz2", "txz",
                                                 "tzst", "gz", "bz2", "xz", "zst", "lz4", "lzma", "z", "br", "7z", "rar",
                                                 "deb", "rpm", "xar", "xip", "cpio", "cpgz", "gem", "crate", "ipsw", "zipx"]

    static func make(for item: ArchiveItem, in doc: ArchiveDocument, deadline: Date) -> EntryContent {
        switch item.kind {
        case .directory: return .directory
        case .symlink, .hardlink: return .link(item.linkTarget)
        case .device, .fifo, .other: return .binary(hex: "", totalBytes: nil)
        case .file: break
        }
        if item.isEncrypted { return .encrypted }
        let name = item.name
        // Every name the content goes by: id_rsa.gz or .env.gz may carry another name in the gzip header.
        var names = [name]
        if doc.kind == .compressed { names += [doc.displayName, (doc.displayName as NSString).deletingPathExtension] }
        // Secret names never show content, even when binary.
        if names.contains(where: { SecretSniff.check(fileName: $0, prefix: Data()).isSecret }) { return .secret }
        let isEnv = names.contains { EnvMasking.dialect(forFileName: $0) != nil }
        let ext = (name as NSString).pathExtension.lowercased()
        let wantsArchive = !isEnv && archiveExtensions.contains(ext)
        let wantsImage = !isEnv && (imageExtensions.contains(ext) || ext == "pdf")
        let size = item.size
        var limit = ArchiveLimits.entryTextBytes
        if wantsArchive { limit = ArchiveLimits.nestedArchiveBytes }
        if wantsImage { limit = ArchiveLimits.entryImageBytes }
        if (wantsArchive || wantsImage), let s = size, s > UInt64(limit) { return .tooLarge(s) }
        if wantsArchive && doc.depth >= Limits.archiveMaxNesting { return .nestedTooDeep }
        let entry: EntryData
        do { entry = try doc.read(item, limit: limit, time: deadline.timeIntervalSinceNow) } catch {
            switch error {
            case ContainerError.encrypted, ZipArchive.ZipError.encrypted: return .encrypted
            case ContainerError.tooLarge(let n): return .tooLarge(n)
            case ContainerError.budgetExceeded: return .failed(L10n.t("Preview took too long and was stopped."))
            default: return .failed(L10n.error(error))
            }
        }
        let data = entry.data
        if SecretSniff.check(fileName: name, prefix: data.prefix(SecretSniff.sniffBytes)).isSecret { return .secret }
        if entry.complete && !isEnv {
            if wantsArchive || ArchiveInspector.looksLikeArchive(data.prefix(4096)) {
                if doc.depth >= Limits.archiveMaxNesting { return .nestedTooDeep }
                let budget = ScanBudget(time: min(ArchiveLimits.listingTime, max(0.2, deadline.timeIntervalSinceNow)))
                if let nested = try? ArchiveInspector.open(data: data, name: name, depth: doc.depth + 1, budget: budget), nested.kind != .unknown {
                    // notes.txt.gz inside an archive: show the text itself, not a one-row list.
                    if nested.kind == .compressed, let inner = nested.listing.items.first { return nested.content(for: inner, deadline: deadline) }
                    _ = nested.tree
                    return .nested(nested)
                }
            }
            if let img = Self.image(from: data, maxPixels: 2048) { return .image(img) }
        }
        let textData = data.prefix(ArchiveLimits.entryTextBytes)
        // The check above saw the first 16 KB; the text view shows up to entryTextBytes.
        if SecretSniff.checkShown(Data(textData), fileName: name).isSecret { return .secret }
        let truncated = !entry.complete || data.count > textData.count
        if let decoded = TextDecoding.decode(Data(textData), truncated: truncated, totalBytes: size.map { Int64(clamping: $0) }) {
            // TextMasking, the entry point of every text viewer, in its strict form: env files always
            // get the strict `.env` rules (also `.envrc`), nothing here can reveal a value again.
            let masked = TextMasking.mask(decoded.text, fileName: isEnv ? (names.first { EnvMasking.dialect(forFileName: $0) != nil } ?? name) : name,
                                          form: .strict)
            var text = EntryText(decoded: masked?.text ?? decoded.text, name: name, encoding: decoded.encodingName,
                                 shownBytes: textData.count, totalBytes: size, truncated: truncated)
            text.masked = isEnv || (masked?.maskedValues ?? 0) > 0
            return .text(text)
        }
        if isEnv { return .secret }         // no hex dump of it either
        // The ASCII column goes through TextMasking like any text: credentials are dotted out.
        let head = data.prefix(512)
        switch TextMasking.hexMask([UInt8](head), fileName: name) {
        case .secret: return .secret
        case .ranges(let hidden): return .binary(hex: Self.hexDump(head, hidden: hidden), totalBytes: size ?? UInt64(data.count))
        case .none: return .binary(hex: Self.hexDump(head), totalBytes: size ?? UInt64(data.count))
        }
    }

    /// Decodes an image (or the first page of a PDF) in memory, downsampled.
    public static func image(from data: Data, maxPixels: Int) -> CGImage? {
        if data.hasPrefixBytes(Array("%PDF".utf8)) {
            guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider),
                  let page = pdf.page(at: 1) else { return nil }
            let box = page.getBoxRect(.cropBox)
            guard box.width > 0, box.height > 0 else { return nil }
            let scale = min(CGFloat(maxPixels) / max(box.width, box.height), 4)
            let w = Int(box.width * scale), h = Int(box.height * scale)
            guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.drawPDFPage(page)
            return ctx.makeImage()
        }
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary),
              CGImageSourceGetType(src) != nil, CGImageSourceGetCount(src) > 0 else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary)
    }

    /// `hidden`: byte ranges shown as dots in both columns (`TextMasking.hexMask`).
    public static func hexDump(_ d: Data, hidden: [Range<Int>] = []) -> String {
        var lines: [String] = []
        var i = 0
        let bytes = [UInt8](d)
        let isHidden: (Int) -> Bool = { k in hidden.contains { $0.contains(k) } }
        while i < bytes.count {
            let row = bytes[i..<min(i + 16, bytes.count)]
            let hex = row.indices.map { isHidden($0) ? "••" : String(format: "%02x", bytes[$0]) }.joined(separator: " ")
            let ascii = String(row.indices.map { isHidden($0) ? "•" : (0x20..<0x7F).contains(bytes[$0]) ? Character(UnicodeScalar(bytes[$0])) : "." })
            lines.append(String(format: "%08x  ", i) + hex.padding(toLength: 48, withPad: " ", startingAt: 0) + "  " + ascii)
            i += 16
        }
        return lines.joined(separator: "\n")
    }
}

/// Opens files and in-memory data, picks the reader by magic bytes and lists within budget.
public enum ArchiveInspector {
    /// Quick magic check used for nested archives.
    public static func looksLikeArchive(_ head: Data) -> Bool {
        detect(head, ext: "") != .unknown
    }

    static func detect(_ head: Data, ext: String) -> ContainerKind {
        if head.hasPrefixBytes([0x50, 0x4B, 0x03, 0x04]) || head.hasPrefixBytes([0x50, 0x4B, 0x05, 0x06])
            || head.hasPrefixBytes([0x50, 0x4B, 0x07, 0x08]) || head.hasPrefixBytes(Array("Cr24".utf8)) { return .zip }
        if head.hasPrefixBytes([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .sevenZip }
        if head.hasPrefixBytes([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07]) { return .rar }
        if head.hasPrefixBytes(ArReader.magic) {
            return head.hasPrefixBytes(Array("debian-binary".utf8), at: 8) ? .deb : .ar
        }
        if head.hasPrefixBytes([0xED, 0xAB, 0xEE, 0xDB]) { return .rpm }
        if head.hasPrefixBytes(Array("xar!".utf8)) { return .xar }
        if head.hasPrefixBytes(Array("AA01".utf8)) || head.hasPrefixBytes(Array("YAA1".utf8)) { return .appleArchive }
        if head.hasPrefixBytes(Array("pbz".utf8)), head.count > 3, "e4xzb".utf8.contains(head.u8(3)),
           ext == "aar" || ext == "yaa" || ext.isEmpty { return .appleArchive }
        if CpioScanner.isCpio(head) { return .cpio }
        if head.count >= 512, TarScanner.isHeader(head.prefix(512)) { return .tar }
        if Codec.sniff(head) != nil { return .compressed }
        if ext == "br" { return .compressed }
        return .unknown
    }

    /// Opens the previewed file.
    public static func open(url: URL, budget: ScanBudget = ScanBudget()) throws -> ArchiveDocument {
        let src = try FileSource(url: url)
        return try open(source: src, origin: .file(url), name: url.lastPathComponent, depth: 0, budget: budget)
    }

    /// Opens a nested archive held in memory.
    public static func open(data: Data, name: String, depth: Int, budget: ScanBudget = ScanBudget()) throws -> ArchiveDocument {
        try open(source: DataSource(data), origin: .memory(data), name: name, depth: depth, budget: budget)
    }

    static func open(source src: RandomAccessSource, origin: ContainerOrigin, name: String, depth: Int,
                     budget: ScanBudget) throws -> ArchiveDocument {
        let ext = (name as NSString).pathExtension.lowercased()
        let head = try src.readUpTo(at: 0, count: 4096)
        var kind = detect(head, ext: ext)
        // Zip with a stub in front (self-extractors): no magic at 0, but a valid central directory.
        let deadline = budget.deadline, maxEntries = min(budget.maxEntries, ZipArchive.maxEntries)
        if kind == .unknown, src.size >= 22, let z = try? ZipArchive(source: src, name: name, maxEntries: 1), !z.entries.isEmpty { kind = .zip }
        let size = src.size
        func doc(_ k: ContainerKind, _ format: String, _ backend: ContainerBackend, summary: SummaryCard? = nil,
                 listing: ArchiveListing? = nil, extra: [ArchiveWarning] = []) throws -> ArchiveDocument {
            let l = try listing ?? backend.list(budget: budget)
            return ArchiveDocument(displayName: name, kind: k, formatName: format, listing: l, summary: summary,
                                   fileSize: size, depth: depth, backend: backend, extraWarnings: extra)
        }
        switch kind {
        case .zip:
            var zipSource: RandomAccessSource = src
            var crxVersion: UInt32?
            if head.hasPrefixBytes(Array("Cr24".utf8)), head.count >= 16 {
                crxVersion = head.u32(4)
                let offset: UInt64 = crxVersion == 2 ? 16 + UInt64(head.u32(8)) + UInt64(head.u32(12)) : 12 + UInt64(head.u32(8))
                zipSource = SubrangeSource(src, offset: offset, length: size - min(offset, size))
            }
            let zip: ZipArchive
            do { zip = try ZipArchive(source: zipSource, name: name, maxEntries: maxEntries) } catch {
                // Cut or damaged at the end: list what the local headers still tell.
                guard let z = try? ZipArchive(recovering: zipSource, name: name, maxEntries: maxEntries, deadline: deadline), !z.entries.isEmpty else {
                    if case ZipArchive.ZipError.notZip = error { throw ContainerError.truncated }
                    throw error
                }
                zip = z
            }
            let backend = ZipBackend(zip, formatName: zipFormatName(ext))
            let summary = Manifests.zipSummary(zip, ext: ext, crxVersion: crxVersion, deadline: deadline) ?? ComicBook.summary(zip: zip, ext: ext)
            return try doc(.zip, backend.formatName, backend, summary: summary, extra: zip.hasOverlappingEntries ? [.overlappingEntries] : [])
        case .sevenZip, .rar:
            let backend = LibarchiveBackend(format: kind == .sevenZip ? .sevenZip : .rar, origin: origin)
            var listing = try backend.list(budget: budget)
            var format = backend.formatName
            if kind == .rar {
                let v = LibarchiveBackend.rarVolume(head)
                listing.volume = v.volume
                listing.isSolid = v.solid
                if v.encryptedHeaders { listing.encryptedHeaders = true }
                format = head.u8(6) == 1 ? "RAR 5" : "RAR 4"
            }
            return try doc(kind, format, backend, listing: listing)
        case .deb:
            let deb = try DebReader(src, deadline: deadline)
            let summary = deb.summary()
            if let m = deb.dataMember {
                let backend = StreamBackend(kind: .tar, codec: DebReader.codec(forMember: m.name), formatName: "Debian") {
                    SubrangeSource(try origin.source(), offset: m.offset, length: m.size)
                }
                return try doc(.deb, "Debian (\(m.name))", backend, summary: summary)
            }
            return try doc(.deb, "Debian", arBackend(deb.members, src: src), summary: summary)
        case .ar:
            return try doc(.ar, "ar", arBackend(try ArReader.members(src), src: src))
        case .rpm:
            let rpm = try RpmReader(src)
            var l = rpm.listing(budget: budget)
            if l.items.isEmpty, let codec = rpm.payloadCodec {
                let off = rpm.payloadOffset
                let sb = StreamBackend(kind: .cpio, codec: codec, formatName: "RPM") {
                    let s = try origin.source(); return SubrangeSource(s, offset: off, length: s.size - min(off, s.size))
                }
                return try doc(.rpm, "RPM", sb, summary: rpm.summary())
            }
            let backend = ListBackend(formatName: "RPM", listing: l) { item, limit, b in
                try rpm.read(path: item.path, limit: limit, budget: b)
            }
            l.comment = nil
            return try doc(.rpm, "RPM", backend, summary: rpm.summary(), listing: l)
        case .xar:
            let xar = try XarReader(src, deadline: deadline)
            let l = xar.listing()
            let backend = ListBackend(formatName: "xar", listing: l) { item, limit, b in
                try xar.data(of: xar.files[item.index], limit: limit, deadline: b.deadline)
            }
            return try doc(.xar, ext == "xip" ? "XIP" : "xar", backend, summary: xarSummary(xar, ext: ext, size: size), listing: l)
        case .appleArchive:
            guard case .file(let url) = origin else { throw ContainerError.unsupported("nested Apple Archive") }
            let backend = AppleArchiveBackend(url: url, compressed: head.hasPrefixBytes(Array("pbz".utf8)))
            return try doc(.appleArchive, "Apple Archive", backend)
        case .cpio:
            let backend = StreamBackend(kind: .cpio, codec: nil, formatName: "cpio") { try origin.source() }
            return try doc(.cpio, "cpio", backend)
        case .tar:
            let backend = StreamBackend(kind: .tar, codec: nil, formatName: "tar") { try origin.source() }
            return try doc(.tar, "tar", backend, summary: try tarSummary(backend, ext: ext, name: name))
        case .compressed:
            let codec = Codec.sniff(head) ?? .brotli
            return try openCompressed(src: src, origin: origin, codec: codec, name: name, ext: ext, depth: depth, budget: budget)
        case .unknown:
            return ArchiveDocument(displayName: name, kind: .unknown, formatName: L10n.t("Unrecognised archive"),
                                   listing: ArchiveListing(), summary: nil, fileSize: size, depth: depth, backend: nil)
        }
    }

    static func zipFormatName(_ ext: String) -> String {
        switch ext {
        case "zipx": return "ZIPX"
        case "ipsw": return "IPSW (ZIP)"
        case "crx": return "CRX (ZIP)"
        case "cbz": return "CBZ (ZIP)"
        case "", "zip": return "ZIP"
        default: return "\(ext.uppercased()) (ZIP)"
        }
    }

    static func arBackend(_ members: [ArMember], src: RandomAccessSource) -> ContainerBackend {
        var l = ArchiveListing()
        for (i, m) in members.enumerated() {
            l.items.append(ArchiveItem(index: i, path: m.name, kind: .file, size: m.size, modified: m.modified, mode: m.mode))
        }
        return ListBackend(formatName: "ar", listing: l) { item, limit, _ in
            let m = members[item.index]
            let n = Int(min(m.size, UInt64(limit)))
            return EntryData(data: try src.read(at: m.offset, count: n), complete: UInt64(n) == m.size)
        }
    }

    static func xarSummary(_ xar: XarReader, ext: String, size: UInt64) -> SummaryCard {
        var rows: [SummaryCard.Row] = []
        let signers = xar.signers
        if !signers.isEmpty { rows.append(.init(L10n.t("Signed by"), signers.joined(separator: " ← "))) }
        else { rows.append(.init(L10n.t("Signature"), xar.signatureStyles.isEmpty ? L10n.t("Not signed") : xar.signatureStyles.joined(separator: ", "))) }
        if let c = xar.creationTime { rows.append(.init(L10n.t("Created"), c)) }
        if let c = xar.checksumStyle { rows.append(.init(L10n.t("Checksum"), c)) }
        rows.append(.init(L10n.t("Files"), "\(xar.files.filter { $0.type != "directory" }.count)"))
        if ext == "xip", let meta = xar.files.firstIndex(where: { $0.path == "Metadata" }),
           let d = try? xar.data(of: xar.files[meta], limit: 1 << 20).data,
           let plist = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] {
            for (k, v) in plist.sorted(by: { $0.key < $1.key }).prefix(8) { rows.append(.init(k, "\(v)")) }
        }
        return SummaryCard(title: L10n.t(ext == "xip" ? "Xcode archive (xip)" : "xar archive"), rows: rows)
    }

    /// Gem / crate manifests live inside the tar stream.
    static func tarSummary(_ backend: StreamBackend, ext: String, name: String) throws -> SummaryCard? {
        guard ext == "gem" || ext == "crate" else { return nil }
        let listing = try backend.list(budget: ScanBudget(time: 0.5, maxEntries: 5000))
        if ext == "gem", let meta = listing.items.first(where: { $0.path == "metadata.gz" }),
           let d = try? backend.read(meta, limit: ArchiveLimits.manifestBytes, budget: ScanBudget(time: 0.5)) {
            return Manifests.gemSummary(metadataGz: d.data, deadline: Date().addingTimeInterval(0.5))
        }
        if ext == "crate", let cargo = listing.items.first(where: { $0.path.hasSuffix("/Cargo.toml") && $0.path.split(separator: "/").count == 2 }),
           let d = try? backend.read(cargo, limit: ArchiveLimits.manifestBytes, budget: ScanBudget(time: 0.5)) {
            return Manifests.crateSummary(cargoToml: String(decoding: d.data, as: UTF8.self))
        }
        return nil
    }

    /// Single compressed stream: peek at the decoded head; a tar/cpio inside becomes a listing.
    static func openCompressed(src: RandomAccessSource, origin: ContainerOrigin, codec: Codec, name: String, ext: String,
                               depth: Int, budget: ScanBudget) throws -> ArchiveDocument {
        let size = src.size
        let makeDecoder = { (deadline: Date) in try codec.decoder(over: SourceStream(src, deadline: deadline), deadline: deadline) }
        var gz: GzipInfo?
        var head = Data()
        var failure: Error?
        var decoder: ByteStream?
        do {
            let dec = try makeDecoder(budget.deadline)
            decoder = dec
            (head, failure) = readTolerant(dec, max: 4096)
        } catch { failure = error }
        let isTar = head.count >= 512 && TarScanner.isHeader(head.prefix(512))
        if isTar || CpioScanner.isCpio(head) {
            let backend = StreamBackend(kind: isTar ? .tar : .cpio, codec: codec, formatName: "") { try origin.source() }
            let format = (isTar ? "tar" : "cpio") + " + " + codec.displayName
            let l = try backend.list(budget: budget)
            var summary: SummaryCard?
            if ext == "crate" || ext == "gem" { summary = try? tarSummary(backend, ext: ext, name: name) }
            return ArchiveDocument(displayName: name, kind: isTar ? .tar : .cpio, formatName: format, listing: l,
                                   summary: summary, fileSize: size, depth: depth, backend: backend)
        }
        // Single file: go on until the part the preview shows is there (keep what decoded before an error).
        let most = ArchiveLimits.singleFileHeadBytes
        if failure == nil, let dec = decoder {
            let (more, e) = readTolerant(dec, max: most + 1 - head.count)
            head.append(more)
            failure = e
        }
        gz = (decoder as? GzipDecoder)?.info
        let shown = EntryData(data: head.prefix(most), complete: failure == nil && head.count <= most)
        let timedOut = failure as? ContainerError == .budgetExceeded
        let innerName = (name as NSString).deletingPathExtension
        var total: UInt64? = shown.complete ? UInt64(shown.data.count) : nil
        if total == nil, failure == nil { total = uncompressedSize(codec, src: src, decoded: head.count, members: gz?.members ?? 1) }
        var l = ArchiveListing()
        l.items = [ArchiveItem(index: 0, path: gz?.originalName ?? innerName, kind: .file, size: total, packedSize: size, modified: gz?.modified)]
        let backend = ListBackend(formatName: codec.displayName, listing: l) { _, limit, b in
            // The head is usually all that is asked for: do not decode it again.
            if shown.complete || timedOut || limit <= shown.data.count {
                if shown.data.isEmpty, let failure { throw failure }
                return EntryData(data: shown.data.prefix(limit), complete: shown.complete && shown.data.count <= limit)
            }
            let (d, e) = readTolerant(try makeDecoder(b.deadline), max: limit + 1)     // damaged tail: still show what decoded
            if let e, d.isEmpty { throw e }
            return EntryData(data: d.prefix(limit), complete: e == nil && d.count <= limit)
        }
        let doc = ArchiveDocument(displayName: name, kind: .compressed, formatName: codec.displayName, listing: l,
                                  summary: nil, fileSize: size, depth: depth, backend: backend)
        doc.singleCodec = codec
        doc.singleHead = shown
        doc.gzipInfo = gz.map { var g = $0; g.comment = g.comment.map(TextMasking.label); return g }
        doc.singleTimedOut = timedOut
        if !timedOut { doc.singleError = failure.map(L10n.error) }
        return doc
    }

    /// Reads up to `max` bytes; on a decoding error returns what was decoded before it.
    static func readTolerant(_ stream: ByteStream, max: Int) -> (Data, Error?) {
        var out = Data()
        do {
            while out.count < max {
                let d = try stream.read(max: min(256 * 1024, max - out.count))
                if d.isEmpty { break }
                out.append(d)
            }
        } catch { return (out, error) }
        return (out, nil)
    }

    /// Uncompressed size from the container when recorded (gzip ISIZE, zstd frame header), or nil when
    /// it cannot be right. The gzip field counts only the last member, modulo 2^32.
    static func uncompressedSize(_ codec: Codec, src: RandomAccessSource, decoded: Int, members: Int) -> UInt64? {
        var total: UInt64?
        switch codec {
        case .gzip:
            guard members == 1, src.size >= 18, let t = try? src.read(at: src.size - 4, count: 4) else { return nil }
            total = UInt64(t.u32(0))
            // DEFLATE adds at most 5 bytes per 16 KB, so a larger file has more members (or over 4 GB of data).
            if let n = total, src.size > n + n / 1024 + 70_000 { total = nil }
        case .zstd:
            total = (try? src.readUpTo(at: 0, count: 32)).flatMap(ZstdDecoder.contentSize)
        default: break
        }
        return total.flatMap { $0 >= UInt64(decoded) ? $0 : nil }
    }
}
