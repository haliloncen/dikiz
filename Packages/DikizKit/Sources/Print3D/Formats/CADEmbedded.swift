import Core
import ContainerCore
import Foundation

/// CAD files that carry their own preview image: SolidWorks (2015+ section stream and older
/// OLE compound files), FreeCAD (zip), Blender (.blend TEST block).
public struct EmbeddedPreview: Sendable {
    public var format: String
    public var image: EmbeddedImage?
    public var sections: [InfoSection] = []
    public var notes: [String] = []
}

public enum SolidWorks {
    static let marker: [UInt8] = [0x14, 0x00, 0x06, 0x00, 0x08, 0x00]

    public static func read(url: URL, deadline: Deadline = .none) throws -> EmbeddedPreview {
        let data = try FileReading.mappedForParsing(url, maxBytes: 2 * 1024 * 1024 * 1024)
        return try read(data, ext: url.pathExtension.lowercased(), deadline: deadline)
    }

    public static func read(_ data: Data, ext: String, deadline: Deadline = .none) throws -> EmbeddedPreview {
        let kind = ext == "sldasm" ? "SolidWorks assembly" : ext == "slddrw" ? "SolidWorks drawing" : "SolidWorks part"
        var out = EmbeddedPreview(format: kind)
        if data.hasPrefix(CFB.signature) {
            let cfb = try CFB(data)
            let names = cfb.streamNames()
            if let png = cfb.stream(named: "PreviewPNG"), png.hasPrefix(ImageDecoding.pngSignature) {
                out.image = EmbeddedImage(format: .png, data: png, source: "PreviewPNG").withMeasuredSize()
            } else if let dib = cfb.stream(named: "Preview"), let bmp = ImageDecoding.bmpFromDIB(dib) {
                out.image = EmbeddedImage(format: .bmp, data: bmp, source: "Preview (DIB)").withMeasuredSize()
            }
            out.sections.append(InfoSection(L10n.t("File"), [(L10n.t("Format"), "\(kind) (OLE)"), (L10n.t("Sections"), "\(names.count)")]))
            out.sections.append(sectionList(names))
            if out.image == nil { out.notes.append(L10n.t("No embedded preview image.")) }
            return out
        }
        // 2015+ layout: records "14 00 06 00 08 00" + ... + sizes at +14 and a nibble-swapped name at +26.
        var names: [String] = []
        var image: EmbeddedImage?
        var configurations = Set<String>()
        data.withUnsafeBytes { raw in
            guard let b = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let end = raw.count
            var i = 0
            var probes = 0
            while i + 26 < end {
                probes &+= 1
                if probes & 0xFFFF == 0 && deadline.expired { break }
                guard let f = memchr(b + i, 0x14, end - i - 25) else { break }
                let j = UnsafePointer<UInt8>(f.assumingMemoryBound(to: UInt8.self)) - b
                i = j + 1
                guard j + 26 <= end, b[j + 1] == 0, b[j + 2] == 6, b[j + 3] == 0, b[j + 4] == 8, b[j + 5] == 0 else { continue }
                let r = ByteReader(UnsafeRawBufferPointer(start: b, count: end))
                guard let cs = r.u32le(j + 14), let us = r.u32le(j + 18), let nl = r.u32le(j + 22),
                      nl > 0, nl <= 256, j + 26 + Int(nl) <= end else { continue }
                var nameBytes = [UInt8]()
                for k in 0..<Int(nl) { let v = b[j + 26 + k]; nameBytes.append((v << 4) | (v >> 4)) }
                let name = String(decoding: nameBytes, as: UTF8.self)
                guard name.allSatisfy({ !$0.isASCII || ($0.asciiValue! >= 32 && $0.asciiValue! < 127) }) else { continue }
                names.append(name)
                if name.hasPrefix("Contents/Config-"), let cfg = name.split(separator: "/").dropFirst().first {
                    configurations.insert(String(cfg.split(separator: "-").prefix(2).joined(separator: "-")))
                }
                let payloadStart = j + 26 + Int(nl)
                if image == nil, name.hasSuffix("PreviewPNG"), Int(cs) <= end - payloadStart, us > 0, us < 32 << 20 {
                    let payload = Data(bytes: b + payloadStart, count: Int(cs))
                    if let png = try? Inflate.raw(payload, maxOutput: Int(us), expected: Int(us)), png.hasPrefix(ImageDecoding.pngSignature) {
                        image = EmbeddedImage(format: .png, data: png, source: "PreviewPNG")
                    } else if payload.hasPrefix(ImageDecoding.pngSignature) {
                        image = EmbeddedImage(format: .png, data: payload, source: "PreviewPNG")
                    }
                }
                if names.count > 5000 || deadline.expired { break }
                i = payloadStart
            }
        }
        guard !names.isEmpty else { throw Print3DError.notRecognized("SolidWorks sections") }
        out.image = image?.withMeasuredSize()
        var file: [(String, String)] = [(L10n.t("Format"), "\(kind) (2015+)"), (L10n.t("Sections"), "\(names.count)")]
        if !configurations.isEmpty { file.append((L10n.t("Configurations"), "\(configurations.count)")) }
        out.sections.append(InfoSection(L10n.t("File"), file))
        out.sections.append(sectionList(names))
        if out.image == nil { out.notes.append(L10n.t("No embedded preview image.")) }
        return out
    }

    static func sectionList(_ names: [String]) -> InfoSection {
        // Group by the top-level folder ("Contents", "Header2", ...).
        var groups: [String: Int] = [:]
        for n in names { groups[String(n.split(separator: "/").first ?? Substring(n)), default: 0] += 1 }
        var rows = groups.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(14).map { ($0.key, "\($0.value)") }
        if groups.count > 14 { rows.append(("+\(groups.count - 14) \(L10n.t("more"))", "")) }
        return InfoSection(L10n.t("Sections"), rows)
    }
}

/// Minimal read-only OLE2 / Compound File Binary reader (MS-CFB): FAT, mini FAT, directory.
struct CFB {
    static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    struct DirEntry { var name: String; var type: UInt8; var start: UInt32; var size: UInt64 }

    let data: Data
    let sectorSize: Int
    let miniSectorSize: Int
    let miniCutoff: UInt32
    var fat: [UInt32] = []
    var miniFat: [UInt32] = []
    var entries: [DirEntry] = []
    var miniStream = Data()

    init(_ data: Data) throws {
        self.data = data
        let r0: (Int, Int, UInt32, UInt32, UInt32, UInt32, UInt32) = try data.withReader { r in
            guard r.count >= 512, r.matches(String(decoding: CFB.signature, as: UTF8.self), at: 0) || data.hasPrefix(CFB.signature),
                  let shift = r.u16le(30), let miniShift = r.u16le(32), let dirStart = r.u32le(48),
                  let cutoff = r.u32le(56), let miniFatStart = r.u32le(60), let difatStart = r.u32le(68), let numFat = r.u32le(44)
            else { throw Print3DError.notRecognized("CFB header") }
            guard shift == 9 || shift == 12, miniShift == 6 else { throw Print3DError.unsupported("CFB sector size") }
            _ = difatStart
            return (1 << Int(shift), 1 << Int(miniShift), dirStart, cutoff, miniFatStart, numFat, difatStart)
        }
        sectorSize = r0.0; miniSectorSize = r0.1; miniCutoff = r0.3
        // DIFAT: 109 entries in the header, more in a DIFAT chain.
        var fatSectors: [UInt32] = []
        data.withReader { r in
            for k in 0..<109 { if let s = r.u32le(76 + k * 4), s < 0xFFFF_FFFA { fatSectors.append(s) } }
        }
        var difat = r0.6
        var guardCount = 0
        // A chain cannot be longer than the file has sectors; anything longer is a cycle.
        let sectorCount = data.count / sectorSize
        while difat < 0xFFFF_FFFA && guardCount < sectorCount && fatSectors.count <= sectorCount {
            guardCount += 1
            let off = offset(ofSector: difat)
            let per = sectorSize / 4 - 1
            let next: UInt32? = data.withReader { r in
                for k in 0..<per { if let s = r.u32le(off + k * 4), s < 0xFFFF_FFFA { fatSectors.append(s) } }
                return r.u32le(off + per * 4)
            }
            guard let n = next else { break }
            difat = n
        }
        guard fatSectors.count <= sectorCount + 109 else { throw Print3DError.corrupt("CFB FAT") }
        var fatTable: [UInt32] = []
        data.withReader { r in
            for s in fatSectors {
                let off = offset(ofSector: s)
                for k in 0..<(sectorSize / 4) { fatTable.append(r.u32le(off + k * 4) ?? 0xFFFF_FFFE) }
            }
        }
        fat = fatTable
        // Directory
        let dir = chain(start: r0.2, maxBytes: 64 << 20)
        var list: [DirEntry] = []
        dir.withReader { r in
            var off = 0
            while off + 128 <= r.count && list.count < 100_000 {
                let nameLen = Int(r.u16le(off + 64) ?? 0)
                var units: [UInt16] = []
                for k in 0..<max(0, min(32, nameLen / 2 - 1)) { units.append(r.u16le(off + k * 2) ?? 0) }
                let type = r.u8(off + 66) ?? 0
                let start = r.u32le(off + 116) ?? 0
                let size = UInt64(r.u32le(off + 120) ?? 0)
                list.append(DirEntry(name: String(decoding: units, as: UTF16.self), type: type, start: start, size: size))
                off += 128
            }
        }
        entries = list
        if let root = list.first, root.type == 5 {
            miniStream = chain(start: root.start, maxBytes: Int(min(root.size, 256 << 20)))
            miniFat = []
            let mf = chain(start: r0.4, maxBytes: 64 << 20)
            mf.withReader { r in var k = 0; while k + 4 <= r.count { miniFat.append(r.u32le(k)!); k += 4 } }
        }
    }

    /// The header takes the first sector, also when sectors are 4096 bytes (version 4).
    private func offset(ofSector s: UInt32) -> Int { (Int(s) + 1) * sectorSize }

    func chain(start: UInt32, maxBytes: Int) -> Data {
        var out = Data()
        var s = start
        var steps = 0
        let limit = data.count / sectorSize
        while s < 0xFFFF_FFFA && Int(s) < fat.count && out.count < maxBytes && steps < limit {
            let off = offset(ofSector: s)
            guard off >= 0, off + sectorSize <= data.count else { break }
            out.append(data.subdata(in: (data.startIndex + off)..<(data.startIndex + off + sectorSize)))
            s = fat[Int(s)]
            steps += 1
        }
        return out.count > maxBytes ? out.prefix(maxBytes) : out
    }

    func miniChain(start: UInt32, size: Int) -> Data {
        var out = Data()
        var s = start
        var steps = 0
        while s < 0xFFFF_FFFA && Int(s) < miniFat.count && out.count < size && steps < miniFat.count {
            let off = Int(s) * miniSectorSize
            guard off + miniSectorSize <= miniStream.count else { break }
            out.append(miniStream.subdata(in: (miniStream.startIndex + off)..<(miniStream.startIndex + off + miniSectorSize)))
            s = miniFat[Int(s)]
            steps += 1
        }
        return out.prefix(size)
    }

    func streamNames() -> [String] { entries.filter { $0.type == 2 }.map(\.name) }

    func stream(named name: String) -> Data? {
        guard let e = entries.first(where: { $0.type == 2 && $0.name == name }) else { return nil }
        let size = Int(min(e.size, 64 << 20))
        if e.size < UInt64(miniCutoff) { return miniChain(start: e.start, size: size) }
        return chain(start: e.start, maxBytes: size).prefix(size)
    }
}

public enum FreeCAD {
    public static func read(url: URL) throws -> EmbeddedPreview {
        let zip: ZipArchive
        do { zip = try ZipArchive(url: url) } catch { throw Print3DError.notRecognized("FreeCAD zip: \(error)") }
        var out = EmbeddedPreview(format: "FreeCAD")
        if let e = zip.entry(named: "thumbnails/Thumbnail.png"), let png = try? zip.data(for: e, maxBytes: 16 << 20),
           png.hasPrefix(ImageDecoding.pngSignature) {
            out.image = EmbeddedImage(format: .png, data: png, source: "thumbnails/Thumbnail.png").withMeasuredSize()
        }
        guard let doc = zip.entry(named: "Document.xml"), let xml = try? zip.data(for: doc, maxBytes: 128 << 20) else {
            if out.image == nil { throw Print3DError.notRecognized("FreeCAD without Document.xml") }
            return out
        }
        var version: String?
        var objects: [(name: String, type: String)] = []
        var labels: [String: String] = [:]
        xml.withReader { r in
            var s = XMLScanner(r)
            var tag = XMLTag()
            var inObjectData = false
            var currentObject: String?
            var inLabel = false
            while s.next(&tag) {
                if tag.closing {
                    if s.nameIs(tag, "ObjectData") { inObjectData = false }
                    if s.nameIs(tag, "Property") { inLabel = false }
                    continue
                }
                if s.nameIs(tag, "Document") { version = s.attribute(tag, "ProgramVersion") }
                else if s.nameIs(tag, "ObjectData") { inObjectData = true }
                else if s.nameIs(tag, "Object") {
                    let name = s.attribute(tag, "name") ?? "?"
                    if inObjectData { currentObject = name }
                    else if let type = s.attribute(tag, "type"), objects.count < 10_000 { objects.append((name, type)) }
                } else if s.nameIs(tag, "Property"), inObjectData {
                    inLabel = s.attribute(tag, "name") == "Label"
                } else if s.nameIs(tag, "String"), inLabel, let obj = currentObject, labels[obj] == nil {
                    labels[obj] = s.attribute(tag, "value")
                }
            }
        }
        var file: [(String, String)] = [(L10n.t("Format"), "FreeCAD (FCStd)")]
        if let v = version { file.append((L10n.t("Version"), v)) }
        file.append((L10n.t("Objects"), "\(objects.count)"))
        out.sections.append(InfoSection(L10n.t("File"), file))
        if !objects.isEmpty {
            var rows = objects.prefix(20).map { (labels[$0.name] ?? $0.name, $0.type) }
            if objects.count > 20 { rows.append(("+\(objects.count - 20) \(L10n.t("more"))", "")) }
            out.sections.append(InfoSection(L10n.t("Objects"), rows))
        }
        if out.image == nil { out.notes.append(L10n.t("No embedded preview image.")) }
        return out
    }
}

/// Blender .blend: header (legacy "BLENDER-v405" and 5.x "BLENDER17-01v0500"), gzip
/// compression via Apple Compression, the TEST thumbnail block and ID block statistics.
/// zstd (Blender 3.0+ when compression is on) via facebook/zstd (BSD).
public enum Blend {
    public struct Header: Equatable { var pointerSize: Int; var littleEndian: Bool; var version: Int; var headerSize: Int; var largeBHead: Bool }

    static let idNames: [String: String] = [
        "OB": "Objects", "ME": "Meshes", "MA": "Materials", "SC": "Scenes", "CA": "Cameras", "LA": "Lights",
        "IM": "Images", "TE": "Textures", "WO": "Worlds", "GR": "Collections", "NT": "Node trees", "AC": "Actions",
        "CU": "Curves", "AR": "Armatures", "TX": "Texts", "BR": "Brushes", "GD": "Grease pencil", "CV": "Curves (new)",
        "PT": "Point clouds", "VO": "Volumes", "MB": "Metaballs", "LT": "Lattices", "SO": "Sounds", "LI": "Libraries",
    ]

    /// Enough for the thumbnail (near the start) and the object list of most files.
    static let maxDecompressed = 96 * 1024 * 1024

    public static func read(url: URL, deadline: Deadline = .none) throws -> EmbeddedPreview {
        let size = FileReading.size(of: url) ?? 0
        let head = try FileReading.prefix(of: url, maxBytes: 16)
        let out = EmbeddedPreview(format: "Blender")
        let data: Data
        var compression = L10n.t("none")
        var partial = false
        if head.hasPrefix([0x1F, 0x8B]) {
            compression = "gzip"
            let all = try FileReading.mappedForParsing(url, maxBytes: 2 * 1024 * 1024 * 1024)
            data = try Inflate.gzip(all, maxOutput: maxDecompressed, deadline: deadline)
        } else if head.hasPrefix([0x28, 0xB5, 0x2F, 0xFD]) {
            compression = "zstd"
            let all = try FileReading.mappedForParsing(url, maxBytes: 2 * 1024 * 1024 * 1024)
            let (decoded, complete) = try Zstd.decode(all, maxOutput: maxDecompressed, deadline: deadline)
            data = decoded
            partial = !complete
        } else {
            data = try FileReading.mappedForParsing(url, maxBytes: 4 * 1024 * 1024 * 1024)
        }
        return try parse(data, compression: compression, fileSize: size, partial: partial, deadline: deadline, into: out)
    }

    public static func parseHeader(_ data: Data) -> Header? {
        data.withReader { r -> Header? in
            guard r.matches("BLENDER", at: 0), let c7 = r.u8(7) else { return nil }
            if c7 == 45 || c7 == 95 { // legacy: BLENDER-v405 / BLENDER_v279
                guard let e = r.u8(8) else { return nil }
                let v = Int(r.string(9..<12)) ?? 0
                return Header(pointerSize: c7 == 45 ? 8 : 4, littleEndian: e == 118, version: v, headerSize: 12, largeBHead: false)
            }
            // Blender 5: "BLENDER" + 2-digit header size + "-" + 2-digit format version + endian + 4-digit version
            guard let hs = Int(r.string(7..<9)), hs >= 17, hs < 64, r.u8(9) == 45,
                  let fv = Int(r.string(10..<12)), let e = r.u8(12) else { return nil }
            let v = Int(r.string(13..<17)) ?? 0
            return Header(pointerSize: 8, littleEndian: e == 118, version: v, headerSize: hs, largeBHead: fv >= 1)
        }
    }

    static func parse(_ data: Data, compression: String, fileSize: Int64, partial: Bool = false, deadline: Deadline, into start: EmbeddedPreview) throws -> EmbeddedPreview {
        var out = start
        guard let header = parseHeader(data) else { throw Print3DError.notRecognized("Blender header") }
        var counts: [String: Int] = [:]
        var objectNames: [String] = []
        var image: EmbeddedImage?
        var truncated = partial
        data.withReader { r in
            var p = header.headerSize
            let le = header.littleEndian
            func u32(_ i: Int) -> UInt32? { le ? r.u32le(i) : r.u32be(i) }
            func i64(_ i: Int) -> Int64? {
                guard let a = r.u32le(i), let b = r.u32le(i + 4) else { return nil }
                if le { return Int64(bitPattern: UInt64(a) | UInt64(b) << 32) }
                guard let x = r.u32be(i), let y = r.u32be(i + 4) else { return nil }
                return Int64(bitPattern: UInt64(x) << 32 | UInt64(y))
            }
            var blocks = 0
            while p + 8 <= r.count {
                let code = r.string(p..<(p + 4), encoding: .isoLatin1)
                var len: Int
                var bheadSize: Int
                if header.largeBHead {
                    // code(4) sdna(4) old(8) len(8) nr(8)
                    guard let l = i64(p + 16) else { truncated = true; break }
                    len = Int(clamping: l); bheadSize = 32
                } else {
                    guard let l = u32(p + 4) else { truncated = true; break }
                    len = Int(Int32(bitPattern: l)); bheadSize = header.pointerSize == 8 ? 24 : 20
                }
                guard len >= 0, len <= r.count - p - bheadSize else { truncated = true; break }
                let body = p + bheadSize
                if code.hasPrefix("ENDB") { break }
                if code == "TEST", image == nil, len >= 8 {
                    let w = Int(Int32(bitPattern: u32(body) ?? 0)), h = Int(Int32(bitPattern: u32(body + 4) ?? 0))
                    if w > 0, h > 0, w <= 4096, h <= 4096, w * h * 4 <= len - 8 {
                        let px = data.subdata(in: (data.startIndex + body + 8)..<(data.startIndex + body + 8 + w * h * 4))
                        image = EmbeddedImage(format: .rgba, width: w, height: h, data: px, source: "TEST block")
                    }
                }
                let bytes = Array(code.utf8)
                if bytes.count == 4, bytes[2] == 0, bytes[3] == 0, ASCII.isLetter(bytes[0]), ASCII.isLetter(bytes[1]) {
                    let id = String(code.prefix(2))
                    counts[id, default: 0] += 1
                    if id == "OB" && objectNames.count < 200 {
                        // The ID name starts with its two-letter code ("OBCube\0").
                        let limit = min(len, 512)
                        var k = body
                        while k + 2 < body + limit {
                            if r.base[k] == 79 && r.base[k + 1] == 66 {
                                var e = k + 2
                                while e < body + limit && r.base[e] != 0 && r.base[e] >= 32 { e += 1 }
                                if e < body + limit && r.base[e] == 0 && e > k + 2 {
                                    objectNames.append(r.string((k + 2)..<e))
                                    break
                                }
                            }
                            k += 1
                        }
                    }
                }
                p = body + len
                blocks += 1
                if blocks & 0x3FF == 0 && deadline.expired { truncated = true; break }
            }
        }
        out.image = image
        let v = header.version
        var file: [(String, String)] = [(L10n.t("Format"), "Blender \(v / 100).\(v % 100)"),
                                        (L10n.t("Compression"), compression),
                                        (L10n.t("Size"), Format.bytes(fileSize))]
        if header.pointerSize == 4 { file.append(("Pointer", "32-bit")) }
        out.sections.append(InfoSection(L10n.t("File"), file))
        let stats = counts.filter { idNames[$0.key] != nil }.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        if !stats.isEmpty {
            out.sections.append(InfoSection(L10n.t("Scene"), stats.prefix(12).map { (L10n.t(idNames[$0.key] ?? $0.key), "\($0.value)") }))
        }
        if !objectNames.isEmpty {
            var rows = objectNames.prefix(20).map { ($0, "") }
            if objectNames.count > 20 { rows.append(("+\(objectNames.count - 20) \(L10n.t("more"))", "")) }
            out.sections.append(InfoSection(L10n.t("Objects"), rows))
        }
        if truncated { out.notes.append(L10n.t("Time budget reached; showing a partial result.")) }
        if image == nil { out.notes.append(L10n.t("No embedded preview image.")) }
        return out
    }
}
