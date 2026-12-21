import Foundation

/// Facts of a Matroska/WebM file from its EBML header elements: Info, Tracks, Tags, Chapters
/// and Attachments (cover art). Clusters are never read. Elements the SeekHead places later in
/// the file are fetched with bounded reads.
struct MatroskaInfo {
    struct Track: Equatable {
        var number = 0
        var type = 0          // 1 video, 2 audio, 17 subtitle
        var codec = ""
        var name: String?
        var language: String?
        var width = 0, height = 0, displayWidth = 0, displayHeight = 0
        var sampleRate = 0.0
        var channels = 0
        var bitDepth = 0
        var defaultDuration: UInt64 = 0
        var isDefault = true

        var kindName: String {
            switch type {
            case 1: return L10n.t("Video")
            case 2: return L10n.t("Audio")
            case 17: return L10n.t("Subtitles")
            default: return L10n.t("Other")
            }
        }
    }

    struct Attachment { var name: String; var mime: String; var description: String?; var size: Int; var data: Data? }

    var docType = ""
    var docTypeVersion = 0
    var timestampScale: UInt64 = 1_000_000
    var durationTicks: Double?
    var title: String?
    var muxingApp: String?
    var writingApp: String?
    var dateUTC: Date?
    var tracks: [Track] = []
    var tags: [(String, String)] = []
    var chapters = 0
    var attachments: [Attachment] = []
    /// File range of the Attachments element (the player blanks it, see `WebMediaPlayer`).
    var attachmentsElement: (offset: Int, length: Int)?

    var duration: Double? { durationTicks.map { $0 * Double(timestampScale) / 1e9 } }
    var hasVideo: Bool { tracks.contains { $0.type == 1 } }
    var cover: Attachment? {
        attachments.first { $0.mime.hasPrefix("image/") && $0.name.lowercased().hasPrefix("cover") && $0.data != nil }
            ?? attachments.first { $0.mime.hasPrefix("image/") && $0.data != nil }
    }

    static let headBytes = 2 * 1024 * 1024

    // Element ids.
    static let idEBML: UInt32 = 0x1A45DFA3, idSegment: UInt32 = 0x18538067, idSeekHead: UInt32 = 0x114D9B74
    static let idInfo: UInt32 = 0x1549A966, idTracks: UInt32 = 0x1654AE6B, idTags: UInt32 = 0x1254C367
    static let idAttachments: UInt32 = 0x1941A469, idChapters: UInt32 = 0x1043A770, idCluster: UInt32 = 0x1F43B675
    static let idCues: UInt32 = 0x1C53BB6B

    struct Element { let id: UInt32; let dataStart: Int; let size: Int?; var end: Int? { size.map { dataStart + $0 } } }

    /// Reads an element header at `offset` of `b`.
    static func element(_ b: [UInt8], at offset: Int) -> Element? {
        guard offset < b.count else { return nil }
        let first = b[offset]
        guard first != 0 else { return nil }
        let idLen = first.leadingZeroBitCount + 1
        guard idLen <= 4, offset + idLen < b.count else { return nil }
        var id: UInt32 = 0
        for i in 0..<idLen { id = id << 8 | UInt32(b[offset + i]) }
        let sOff = offset + idLen
        let s0 = b[sOff]
        guard s0 != 0 else { return nil }
        let sLen = s0.leadingZeroBitCount + 1
        guard sLen <= 8, sOff + sLen <= b.count else { return nil }
        var size = UInt64(s0 & (0xFF >> UInt8(sLen)))
        var allOnes = size == UInt64(0xFF >> UInt8(sLen))
        for i in 1..<sLen {
            size = size << 8 | UInt64(b[sOff + i])
            if b[sOff + i] != 0xFF { allOnes = false }
        }
        let dataStart = sOff + sLen
        if allOnes { return Element(id: id, dataStart: dataStart, size: nil) }
        guard size < UInt64(Int.max / 2) else { return nil }
        return Element(id: id, dataStart: dataStart, size: Int(size))
    }

    /// Children of the range; stops at the first malformed header. Sizes are clamped to the range.
    static func children(_ b: [UInt8], from: Int, to: Int, limit: Int = 100_000) -> [Element] {
        var out: [Element] = []
        var p = from
        while p < to && out.count < limit {
            // A header cut by the parent's end would give a negative size.
            guard let e = element(b, at: p), e.dataStart <= min(to, b.count) else { break }
            let end = max(e.dataStart, min(e.end ?? to, to, b.count))
            out.append(Element(id: e.id, dataStart: e.dataStart, size: end - e.dataStart))
            guard end > p else { break }
            p = end
        }
        return out
    }

    static func uint(_ b: [UInt8], _ e: Element) -> UInt64 {
        guard let n = e.size, (0...8).contains(n), e.dataStart + n <= b.count else { return 0 }
        return b[e.dataStart..<(e.dataStart + n)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    /// Unsigned values are stored in up to 8 bytes; more than Int.max only happens in damaged files.
    static func int(_ b: [UInt8], _ e: Element) -> Int { Int(clamping: uint(b, e)) }

    static func float(_ b: [UInt8], _ e: Element) -> Double? {
        let v = uint(b, e)
        switch e.size {
        case 4: return Double(Float(bitPattern: UInt32(v)))
        case 8: return Double(bitPattern: v)
        default: return nil
        }
    }

    static func string(_ b: [UInt8], _ e: Element) -> String {
        guard let n = e.size, n >= 0, e.dataStart + n <= b.count else { return "" }
        let raw = b[e.dataStart..<(e.dataStart + min(n, 4096))]
        return String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
    }

    // MARK: reading

    static func read(url: URL, includeAttachmentData: Bool = true) throws -> MatroskaInfo {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = [UInt8](try handle.read(upToCount: headBytes) ?? Data())
        let fileSize = Int((try? handle.seekToEnd()) ?? UInt64(head.count))
        return try parse(head: head, fileSize: fileSize, includeAttachmentData: includeAttachmentData) { offset, length in
            guard offset >= 0, length > 0, offset + length <= fileSize else { return nil }
            try? handle.seek(toOffset: UInt64(offset))
            return (try? handle.read(upToCount: length)).map { [UInt8]($0) }
        }
    }

    /// `fetch(offset, length)` reads a byte range of the file (elements beyond `head`).
    static func parse(head b: [UInt8], fileSize: Int, includeAttachmentData: Bool, fetch: (Int, Int) -> [UInt8]?) throws -> MatroskaInfo {
        guard let ebml = element(b, at: 0), ebml.id == idEBML, let ebmlEnd = ebml.end, ebmlEnd <= b.count else {
            throw MediaParseError.badMagic("Matroska")
        }
        var info = MatroskaInfo()
        for c in children(b, from: ebml.dataStart, to: ebmlEnd) {
            if c.id == 0x4282 { info.docType = string(b, c) }
            if c.id == 0x4287 { info.docTypeVersion = int(b, c) }
        }
        guard info.docType == "webm" || info.docType == "matroska" else { throw MediaParseError.unsupported("EBML doctype \(info.docType.prefix(32))") }
        guard let seg = element(b, at: ebmlEnd), seg.id == idSegment else { throw MediaParseError.invalid("no Segment") }
        let segStart = seg.dataStart
        let segEnd = seg.size.map { segStart + $0 } ?? fileSize
        var seen = Set<UInt32>()
        var seeks: [(UInt32, Int)] = []
        var p = segStart
        // Top level up to the first Cluster (inside the head buffer).
        while p < min(segEnd, b.count) {
            guard let e = element(b, at: p) else { break }
            if e.id == idCluster { break }
            let end = e.end ?? segEnd
            if e.id == idAttachments, e.size != nil { info.attachmentsElement = (p, end - p) }
            if end > b.count {
                // Element continues beyond the head: fetch it if it is one we want and not huge.
                if [idInfo, idTracks, idTags, idChapters, idAttachments].contains(e.id), let size = e.size, size <= 32 * 1024 * 1024,
                   let bytes = fetch(e.dataStart, size) {
                    info.parseTop(id: e.id, bytes, Element(id: e.id, dataStart: 0, size: bytes.count), includeAttachmentData: includeAttachmentData)
                    seen.insert(e.id)
                }
                break
            }
            switch e.id {
            case idSeekHead:
                for s in children(b, from: e.dataStart, to: end) where s.id == 0x4DBB {
                    var sid: UInt32 = 0, pos = -1
                    for f in children(b, from: s.dataStart, to: s.end ?? end) {
                        if f.id == 0x53AB, let n = f.size, n <= 4 { sid = UInt32(uint(b, f)) }
                        if f.id == 0x53AC { pos = int(b, f) }
                    }
                    if pos >= 0 { seeks.append((sid, pos)) }
                }
            case idInfo, idTracks, idTags, idChapters, idAttachments:
                info.parseTop(id: e.id, b, e, includeAttachmentData: includeAttachmentData)
                seen.insert(e.id)
            default: break
            }
            guard end > p else { break }
            p = end
        }
        // Elements the SeekHead places after the clusters (Tags, Attachments ...).
        for (sid, pos) in seeks where [idInfo, idTracks, idTags, idChapters, idAttachments].contains(sid) && !seen.contains(sid) {
            let (abs, overflow) = segStart.addingReportingOverflow(pos)
            guard !overflow, abs > 0, abs < fileSize, let hdr = fetch(abs, 16), let e = element(hdr, at: 0), e.id == sid, let size = e.size else { continue }
            if sid == idAttachments { info.attachmentsElement = (abs, e.dataStart + size) }
            let cap = sid == idAttachments ? (includeAttachmentData ? 32 * 1024 * 1024 : 64 * 1024) : 4 * 1024 * 1024
            guard size <= cap || sid == idAttachments, let bytes = fetch(abs + e.dataStart, min(size, cap)) else { continue }
            info.parseTop(id: sid, bytes, Element(id: sid, dataStart: 0, size: bytes.count), includeAttachmentData: includeAttachmentData)
            seen.insert(sid)
        }
        return info
    }

    mutating func parseTop(id: UInt32, _ b: [UInt8], _ e: Element, includeAttachmentData: Bool) {
        let end = min(e.end ?? b.count, b.count)
        switch id {
        case MatroskaInfo.idInfo:
            for c in MatroskaInfo.children(b, from: e.dataStart, to: end) {
                switch c.id {
                case 0x2AD7B1: let v = MatroskaInfo.uint(b, c); if v > 0 { timestampScale = v }
                case 0x4489: durationTicks = MatroskaInfo.float(b, c)
                case 0x7BA9: title = MatroskaInfo.string(b, c)
                case 0x4D80: muxingApp = MatroskaInfo.string(b, c)
                case 0x5741: writingApp = MatroskaInfo.string(b, c)
                case 0x4461:
                    let ns = Int64(bitPattern: MatroskaInfo.uint(b, c))
                    dateUTC = Date(timeIntervalSinceReferenceDate: Double(ns) / 1e9)
                default: break
                }
            }
        case MatroskaInfo.idTracks:
            for t in MatroskaInfo.children(b, from: e.dataStart, to: end) where t.id == 0xAE && tracks.count < 256 {
                var tr = Track()
                let tEnd = t.end ?? end
                for c in MatroskaInfo.children(b, from: t.dataStart, to: tEnd) {
                    switch c.id {
                    case 0xD7: tr.number = MatroskaInfo.int(b, c)
                    case 0x83: tr.type = MatroskaInfo.int(b, c)
                    case 0x86: tr.codec = MatroskaInfo.string(b, c)
                    case 0x536E: tr.name = MatroskaInfo.string(b, c)
                    case 0x22B59C, 0x22B59D: tr.language = MatroskaInfo.string(b, c)
                    case 0x88: tr.isDefault = MatroskaInfo.uint(b, c) != 0
                    case 0x23E383: tr.defaultDuration = MatroskaInfo.uint(b, c)
                    case 0xE0:
                        for v in MatroskaInfo.children(b, from: c.dataStart, to: c.end ?? tEnd) {
                            switch v.id {
                            case 0xB0: tr.width = MatroskaInfo.int(b, v)
                            case 0xBA: tr.height = MatroskaInfo.int(b, v)
                            case 0x54B0: tr.displayWidth = MatroskaInfo.int(b, v)
                            case 0x54BA: tr.displayHeight = MatroskaInfo.int(b, v)
                            default: break
                            }
                        }
                    case 0xE1:
                        for a in MatroskaInfo.children(b, from: c.dataStart, to: c.end ?? tEnd) {
                            switch a.id {
                            case 0xB5: tr.sampleRate = MatroskaInfo.float(b, a) ?? 0
                            case 0x9F: tr.channels = MatroskaInfo.int(b, a)
                            case 0x6264: tr.bitDepth = MatroskaInfo.int(b, a)
                            default: break
                            }
                        }
                    default: break
                    }
                }
                tracks.append(tr)
            }
        case MatroskaInfo.idTags:
            for tag in MatroskaInfo.children(b, from: e.dataStart, to: end) where tag.id == 0x7373 {
                collectSimpleTags(b, from: tag.dataStart, to: tag.end ?? end, depth: 0)
            }
        case MatroskaInfo.idChapters:
            func count(_ from: Int, _ to: Int, _ depth: Int) -> Int {
                guard depth < 6 else { return 0 }
                return MatroskaInfo.children(b, from: from, to: to).reduce(0) { acc, c in
                    acc + (c.id == 0xB6 ? 1 : 0) + ((c.id == 0x45B9 || c.id == 0xB6) ? count(c.dataStart, c.end ?? to, depth + 1) : 0)
                }
            }
            chapters += count(e.dataStart, end, 0)
        case MatroskaInfo.idAttachments:
            for f in MatroskaInfo.children(b, from: e.dataStart, to: end) where f.id == 0x61A7 && attachments.count < 64 {
                var a = Attachment(name: "", mime: "", description: nil, size: 0, data: nil)
                for c in MatroskaInfo.children(b, from: f.dataStart, to: f.end ?? end) {
                    switch c.id {
                    case 0x466E: a.name = MatroskaInfo.string(b, c)
                    case 0x4660: a.mime = MatroskaInfo.string(b, c)
                    case 0x467E: a.description = MatroskaInfo.string(b, c)
                    case 0x465C:
                        a.size = c.size ?? 0
                        if includeAttachmentData, let n = c.size, c.dataStart + n <= b.count, n <= 16 * 1024 * 1024 {
                            a.data = Data(b[c.dataStart..<(c.dataStart + n)])
                        }
                    default: break
                    }
                }
                attachments.append(a)
            }
        default: break
        }
    }

    mutating func collectSimpleTags(_ b: [UInt8], from: Int, to: Int, depth: Int) {
        guard depth < 4 else { return }
        for c in MatroskaInfo.children(b, from: from, to: to) where tags.count < 200 {
            if c.id == 0x67C8 {
                var name = "", value: String?
                for f in MatroskaInfo.children(b, from: c.dataStart, to: c.end ?? to) {
                    if f.id == 0x45A3 { name = MatroskaInfo.string(b, f) }
                    if f.id == 0x4487 { value = MatroskaInfo.string(b, f) }
                }
                if !name.isEmpty, let v = value, !v.isEmpty { tags.append((name, v)) }
                collectSimpleTags(b, from: c.dataStart, to: c.end ?? to, depth: depth + 1)
            }
        }
    }

    func dump() -> String {
        var s = "doctype: \(docType) v\(docTypeVersion)\nduration: \(duration.map { String(format: "%.3f", $0) } ?? "-")\n"
        s += "title: \(title ?? "-")\nmuxer: \(muxingApp ?? "-")\nwriter: \(writingApp ?? "-")\n"
        for t in tracks {
            s += "track \(t.number) type=\(t.type) codec=\(t.codec) lang=\(t.language ?? "-") \(t.width)x\(t.height) rate=\(t.sampleRate) ch=\(t.channels)\n"
        }
        for (k, v) in tags { s += "tag \(k)=\(v)\n" }
        s += "chapters: \(chapters)\n"
        for a in attachments { s += "attachment \(a.name) \(a.mime) \(a.size) bytes\n" }
        return s
    }
}
