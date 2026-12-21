import Core
import Foundation

/// Disk images: UDIF (.dmg, koly trailer), encrypted images, sparse images and bundles,
/// ISO 9660 / Joliet, raw MBR/GPT images. Nothing is ever mounted.
enum DiskImageInspector {
    static func inspect(url: URL) throws -> Inspection {
        if FileReading.isDirectory(url) { return try sparseBundle(url) }
        let w = try FileWindow(url)
        let head = try w.head(64 * 1024)
        let hr = ByteReader(head)
        if hr.hasPrefix(Array("encrcdsa".utf8)) { return encrypted(url, w, version: 2) }
        if w.size >= 8, let t = try? w.tail(8), t == Data("cdsaencr".utf8) { return encrypted(url, w, version: 1) }
        if hr.hasPrefix(Array("sprs".utf8)) { return try sparseImage(url, w, head) }
        if w.size >= 512, let tail = try? w.tail(512), ByteReader(tail).hasPrefix(Array("koly".utf8)) {
            return try udif(url, w, tail)
        }
        if w.size > 0x8006, let pvd = try? w.read(at: 0x8000, count: 6), pvd.dropFirst() == Data("CD001".utf8) {
            return try ISO9660.inspect(url, w)
        }
        if UDF.detect(w) { return UDF.inspect(url, w) }
        return try rawImage(url, w, head)
    }

    // MARK: UDIF

    static let chunkNames: [UInt32: String] = [0x0000_0000: "zero fill", 0x0000_0001: "raw", 0x0000_0002: "free",
                                               0x8000_0004: "ADC", 0x8000_0005: "zlib", 0x8000_0006: "bzip2",
                                               0x8000_0007: "LZFSE", 0x8000_0008: "LZMA", 0x7FFF_FFFE: "comment"]

    static func udif(_ url: URL, _ w: FileWindow, _ tail: Data) throws -> Inspection {
        let k = ByteReader(tail)
        let flags = try k.u32be(12)
        let xmlOffset = try k.u64be(0xD8), xmlLength = try k.u64be(0xE0)
        let sigOffset = try k.u64be(0x128), sigLength = try k.u64be(0x130)
        let variant = try k.u32be(0x1E8)
        let sectors = try k.u64be(0x1EC)
        let segment = (try k.u32be(0x38), try k.u32be(0x3C))
        var rep = Report(kind: L("Disk image"), title: url.lastPathComponent)
        rep.notes.append(L("Not mounted: Dikiz reads the image metadata only."))
        var summary = Report.Section(L("Summary"))
        var partitions: [String] = []
        var codecs = Set<String>()
        var licence: String?
        var hasLicence = false
        if xmlLength > 0, xmlLength <= 64 * 1024 * 1024, xmlOffset <= w.size, xmlLength <= w.size - xmlOffset,
           let plist = Plist.dict(try w.read(at: xmlOffset, count: Int(xmlLength))),
           let rf = plist["resource-fork"] as? [String: Any] {
            for b in (rf["blkx"] as? [[String: Any]] ?? []).prefix(256) {
                let name = (b["CFName"] as? String) ?? (b["Name"] as? String) ?? "?"
                var sectorCount: UInt64 = 0
                if let data = b["Data"] as? Data, let m = try? Mish.parse(data) {
                    sectorCount = m.sectorCount
                    for c in m.chunkTypes where c != 0xFFFF_FFFF && c != 0x7FFF_FFFE { codecs.insert(chunkNames[c] ?? Fmt.hex(UInt64(c))) }
                }
                partitions.append("\(Fmt.clean(name.trimmingCharacters(in: .whitespaces), max: 120))  \(Fmt.bytes(satMul(sectorCount, 512)))")
            }
            hasLicence = rf["LPic"] != nil
            if let texts = rf["TEXT"] as? [[String: Any]], let d = texts.first?["Data"] as? Data {
                licence = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .macOSRoman)
            } else if rf["RTF "] != nil {
                licence = "(RTF)"
            }
        }
        let realCodecs = codecs.subtracting(["zero fill", "free", "raw"])
        let format: String
        switch true {
        case realCodecs.contains("LZFSE"): format = "ULFO (LZFSE)"
        case realCodecs.contains("LZMA"): format = "ULMO (LZMA)"
        case realCodecs.contains("bzip2"): format = "UDBZ (bzip2)"
        case realCodecs.contains("zlib"): format = "UDZO (zlib)"
        case realCodecs.contains("ADC"): format = "UDCO (ADC)"
        default: format = codecs.contains("raw") ? "UDRO / UDRW (uncompressed)" : "UDIF"
        }
        summary.rows.append(.init(L("Format"), format))
        summary.rows.append(.init(L("Capacity"), Fmt.bytes(satMul(sectors, 512))))
        summary.rows.append(.init(L("Compressed size"), Fmt.bytesExact(w.size)))
        if sectors > 0 {
            summary.rows.append(.init(L("Compression"), String(format: "%.0f%%", Double(w.size) / (Double(sectors) * 512) * 100)))
        }
        let fs = partitions.compactMap { p -> String? in
            for t in ["Apple_APFS", "Apple_HFSX", "Apple_HFS", "DOS_FAT_32", "Windows_FAT_32", "Windows_NTFS", "Apple_UFS", "Linux"] where p.contains(t) { return t }
            return nil
        }
        if !fs.isEmpty { summary.rows.append(.init(L("Filesystem"), Array(Set(fs)).sorted().joined(separator: ", "))) }
        summary.rows.append(.init(L("Licence agreement"), Loc.yesNo(hasLicence || licence != nil)))
        if segment.1 > 1 { summary.rows.append(.init(L("Segment"), "\(segment.0) / \(segment.1)")) }
        summary.rows.append(.init(L("Flags"), [flags & 1 != 0 ? "flattened" : nil, flags & 4 != 0 ? "internet-enabled" : nil,
                                            variant == 2 ? "partition" : (variant == 1 ? "device" : nil)].compactMap { $0 }.joined(separator: ", ")))
        rep.add(summary)
        var sig = Report.Section(L("Code signature"))
        if sigLength > 0, sigLength < 16 * 1024 * 1024, sigOffset <= w.size, sigLength <= w.size - sigOffset,
           let info = try? CodeSignatureInfo.parse(try w.read(at: sigOffset, count: Int(sigLength))) {
            sig.rows = info.rows(isMac: false)            // an image has no runtime flags worth showing
            if info.signerChain.count > 1 { sig.items = info.signerChain.map(\.line) }
        } else {
            sig.rows = [.init(L("Signed by"), L("Not signed"))]
        }
        rep.add(sig)
        rep.add(Report.Section(L("Partitions"), items: partitions))
        if let licence {
            rep.add(Report.Section(L("Licence agreement"), text: PkgInspector.secretChecked(String(licence.prefix(4000)).replacingOccurrences(of: "\r", with: "\n"), name: "licence.txt", language: "plaintext")))
        }
        rep.subtitle = [format.components(separatedBy: " ").first, Fmt.bytes(satMul(sectors, 512)), fs.first].compactMap { $0 }.joined(separator: " · ")
        return Inspection(report: rep)
    }

    /// One `blkx` block table.
    struct Mish {
        var firstSector: UInt64
        var sectorCount: UInt64
        var chunkTypes: [UInt32]

        static func parse(_ d: Data) throws -> Mish {
            let r = ByteReader(d)
            guard r.hasPrefix(Array("mish".utf8)) else { throw ParseError.invalid("mish") }
            let n = Int(try r.u32be(0xC8))
            var types: [UInt32] = []
            for i in 0..<min(n, 1_000_000) {
                let o = 0xCC + i * 40
                guard o + 40 <= d.count else { break }
                types.append(try r.u32be(o))
            }
            return Mish(firstSector: try r.u64be(8), sectorCount: try r.u64be(16), chunkTypes: Array(Set(types)).sorted())
        }
    }

    static func encrypted(_ url: URL, _ w: FileWindow, version: Int) -> Inspection {
        // l10n-scan: off (a cipher name and version)
        var rep = Report(kind: L("Encrypted disk image"), title: url.lastPathComponent, subtitle: "AES · v\(version)")
        // l10n-scan: on
        rep.notes.append(L("The image is encrypted; its contents cannot be listed."))
        var s = Report.Section(L("Summary"), rows: [.init(L("Encrypted"), L("yes")), .init(L("File size"), Fmt.bytesExact(w.size))])
        if version == 2, let h = try? w.head(72) {
            // magic 8, version, IV size, mode, algorithm, key bits (24), PRNG algorithm, PRNG key size,
            // UUID 16 (36), block size (52), data size 8, data offset 8; all big endian.
            let r = ByteReader(h)
            if let blockSize = try? r.u32be(52) { s.rows.append(.init(L("Block size"), "\(blockSize)")) }
            if let keyBits = try? r.u32be(24) { s.rows.append(.init(L("Key bits"), "\(keyBits)")) }
        }
        rep.add(s)
        return Inspection(report: rep)
    }

    static func sparseImage(_ url: URL, _ w: FileWindow, _ head: Data) throws -> Inspection {
        let r = ByteReader(head)
        let version = try r.u32be(4)
        let sectorsPerBand = try r.u32be(8)
        var total = UInt64(try r.u32be(16))
        if total == 0 { total = (try? r.u64be(0x1C)) ?? 0 }
        var rep = Report(kind: L("Sparse disk image"), title: url.lastPathComponent, subtitle: Fmt.bytes(satMul(total, 512)))
        rep.notes.append(L("Not mounted: Dikiz reads the image metadata only."))
        rep.add(Report.Section(L("Summary"), rows: [
            .init(L("Format"), "UDSP (sparse) v\(version)"), .init(L("Capacity"), Fmt.bytes(satMul(total, 512))),
            .init(L("Band size"), Fmt.bytes(UInt64(sectorsPerBand) * 512)), .init(L("File size"), Fmt.bytesExact(w.size)),
        ]))
        return Inspection(report: rep)
    }

    static func sparseBundle(_ url: URL) throws -> Inspection {
        guard let info = Plist.dict(at: url.appendingPathComponent("Info.plist")) ?? Plist.dict(at: url.appendingPathComponent("Info.bckup")) else {
            throw ParseError.invalid("sparse bundle without Info.plist")
        }
        let size = (info["size"] as? NSNumber)?.uint64Value ?? 0
        let band = (info["band-size"] as? NSNumber)?.uint64Value ?? 0
        let bands = (try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("bands").path))?.count ?? 0
        var rep = Report(kind: L("Sparse bundle disk image"), title: url.lastPathComponent, subtitle: Fmt.bytes(size))
        rep.notes.append(L("Not mounted: Dikiz reads the image metadata only."))
        var s = Report.Section(L("Summary"), rows: [.init(L("Capacity"), Fmt.bytes(size)), .init(L("Band size"), Fmt.bytes(band)),
                                                    .init(L("Bands"), "\(bands)")])
        if let t = info["diskimage-bundle-type"] { s.rows.append(.init(L("Type"), Plist.summary(t))) }
        if let v = info["bundle-backingstore-version"] { s.rows.append(.init(L("Version"), Plist.summary(v))) }
        let encrypted = FileManager.default.fileExists(atPath: url.appendingPathComponent("token").path)
            && ((try? FileWindow(url.appendingPathComponent("token")).size) ?? 0) > 0
        s.rows.append(.init(L("Encrypted"), Loc.yesNo(encrypted)))
        rep.add(s)
        return Inspection(report: rep)
    }

    // MARK: Raw images (MBR / GPT)

    static func rawImage(_ url: URL, _ w: FileWindow, _ head: Data) throws -> Inspection {
        let r = ByteReader(head)
        var rep = Report(kind: L("Raw disk image"), title: url.lastPathComponent, subtitle: Fmt.bytes(w.size))
        // A filesystem without a partition table. Checked first: a FAT or NTFS boot sector ends in
        // 0xAA55 like an MBR, and its boot code must not be read as partition entries.
        let isGPT = r.hasPrefix(Array("EFI PART".utf8), at: 512)
        if !isGPT, let fs = Filesystem.detect(r, w) {
            rep.subtitle = "\(fs.name) · \(Fmt.bytes(w.size))"
            rep.notes.append(L("Not mounted: Dikiz reads the image metadata only."))
            rep.add(Report.Section(L("Summary"), rows: [.init(L("Partition scheme"), L("none")), .init(L("Filesystem"), fs.name)]
                + (fs.label.map { [.init(L("Volume label"), Fmt.clean($0))] } ?? [])
                + (fs.capacity.map { [.init(L("Capacity"), Fmt.bytes($0))] } ?? [])
                + [.init(L("File size"), Fmt.bytesExact(w.size))]))
            return Inspection(report: rep)
        }
        var summary = Report.Section(L("Summary"), rows: [.init(L("File size"), Fmt.bytesExact(w.size))])
        var parts: [String] = []
        if isGPT {
            summary.rows.insert(.init(L("Partition scheme"), "GPT"), at: 0)
            let entriesLBA = try r.u64le(512 + 72)
            let count = Int(min(try r.u32le(512 + 80), 256))
            let size = Int(try r.u32le(512 + 84))
            guard size >= 128, size <= 1024 else { throw ParseError.invalid("gpt entry size") }
            let table = try w.read(at: satMul(entriesLBA, 512), count: count * size)
            let t = ByteReader(table)
            for i in 0..<count {
                let o = i * size
                let type = try t.bytes(o, 16)
                if type.allSatisfy({ $0 == 0 }) { continue }
                let first = try t.u64le(o + 32), last = try t.u64le(o + 40)
                var units: [UInt16] = []
                for k in 0..<36 { let u = try t.u16le(o + 56 + k * 2); if u == 0 { break }; units.append(u) }
                let name = String(decoding: units, as: UTF16.self)
                let typeName = gptTypes[guidString(type)] ?? guidString(type)
                parts.append("\(Fmt.clean(name.isEmpty ? "-" : name, max: 72))  \(typeName)  \(Fmt.bytes(last >= first ? satMul(satAdd(last - first, 1), 512) : 0))")
            }
        } else if (try? r.u16le(510)) == 0xAA55 {
            // Boot code of some other format may look like this table: every status byte must be
            // valid and a partition must start inside the file.
            let valid = try (0..<4).allSatisfy { [0, 0x80].contains(try r.u8(446 + $0 * 16)) }
            for i in 0..<(valid ? 4 : 0) {
                let o = 446 + i * 16
                let status = try r.u8(o), type = try r.u8(o + 4)
                let start = UInt64(try r.u32le(o + 8)), count = UInt64(try r.u32le(o + 12))
                let sectors = (w.size + 511) / 512
                guard type != 0, count > 0, start > 0, start < sectors else { continue }
                if start + count > sectors { rep.partial(ParseError.truncated.sentence) }
                let label = (try? w.read(at: start * 512, count: 4096)).flatMap { Filesystem.fat(ByteReader($0))?.label }
                parts.append("#\(i + 1)\(status == 0x80 ? " *" : "")  \(mbrTypes[type] ?? Fmt.hex(UInt64(type), width: 2))  \(Fmt.bytes(count * 512))" + (label.map { "  “\(Fmt.clean($0))”" } ?? ""))
            }
        }
        if parts.isEmpty && summary.rows.count == 1 {
            summary.rows.insert(.init(L("Partition scheme"), L("unknown")), at: 0)
            rep.warnings.append(L("Not a file Dikiz understands; showing basic facts."))
        } else if summary.rows.count == 1 {
            summary.rows.insert(.init(L("Partition scheme"), "MBR"), at: 0)
        }
        rep.add(summary)
        rep.add(Report.Section(L("Partitions"), items: parts))
        return Inspection(report: rep)
    }

    static func guidString(_ d: Data) -> String {
        let b = [UInt8](d)
        guard b.count == 16 else { return "?" }
        let p1 = b[0..<4].reversed().map { String(format: "%02X", $0) }.joined()
        let p2 = b[4..<6].reversed().map { String(format: "%02X", $0) }.joined()
        let p3 = b[6..<8].reversed().map { String(format: "%02X", $0) }.joined()
        let p4 = b[8..<10].map { String(format: "%02X", $0) }.joined()
        let p5 = b[10..<16].map { String(format: "%02X", $0) }.joined()
        return "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
    }

    static let gptTypes = [
        "C12A7328-F81F-11D2-BA4B-00A0C93EC93B": "EFI System", "48465300-0000-11AA-AA11-00306543ECAC": "Apple HFS+",
        "7C3457EF-0000-11AA-AA11-00306543ECAC": "Apple APFS", "426F6F74-0000-11AA-AA11-00306543ECAC": "Apple Boot",
        "0FC63DAF-8483-4772-8E79-3D69D8477DE4": "Linux filesystem", "0657FD6D-A4AB-43C4-84E5-0933C84B4F4F": "Linux swap",
        "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7": "Microsoft basic data", "E3C9E316-0B5C-4DB8-817D-F92DF00215AE": "Microsoft reserved",
        "DE94BBA4-06D1-4D40-A16A-BFD50179D6AC": "Windows recovery", "21686148-6449-6E6F-744E-656564454649": "BIOS boot",
        "4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709": "Linux root (x86-64)", "B921B045-1DF0-41C3-AF44-4C6F280D3FAE": "Linux root (ARM64)",
    ]

    static let mbrTypes: [UInt8: String] = [0x01: "FAT12", 0x04: "FAT16", 0x05: "Extended", 0x06: "FAT16", 0x07: "NTFS/exFAT",
                                            0x0B: "FAT32", 0x0C: "FAT32 (LBA)", 0x0E: "FAT16 (LBA)", 0x0F: "Extended (LBA)",
                                            0x82: "Linux swap", 0x83: "Linux", 0x8E: "Linux LVM", 0xA5: "FreeBSD", 0xA8: "Apple UFS",
                                            0xAB: "Apple Boot", 0xAF: "Apple HFS", 0xEE: "GPT protective", 0xEF: "EFI System"]
}

/// Filesystems that start at the first sector of an image or partition.
struct Filesystem {
    var name: String
    var label: String?
    var capacity: UInt64?

    static func detect(_ r: ByteReader, _ w: FileWindow) -> Filesystem? {
        if let f = fat(r) ?? exFAT(r, w) { return f }
        if r.hasPrefix(Array("NTFS    ".utf8), at: 3) {
            return Filesystem(name: "NTFS", capacity: (try? r.u64le(40)).map { satMul($0, UInt64((try? r.u16le(11)) ?? 512)) })
        }
        if r.hasPrefix(Array("NXSB".utf8), at: 32) {
            return Filesystem(name: "APFS", capacity: (try? r.u64le(40)).map { satMul($0, UInt64((try? r.u32le(36)) ?? 4096)) })
        }
        if r.hasPrefix(Array("H+".utf8), at: 1024) || r.hasPrefix(Array("HX".utf8), at: 1024) {
            return Filesystem(name: "HFS+", capacity: (try? r.u32be(1024 + 44)).map { satMul(UInt64($0), UInt64((try? r.u32be(1024 + 40)) ?? 4096)) })
        }
        return ext(r)
    }

    /// ext2/3/4 superblock at 1024 (Linux and Android images: `system.img`, `userdata.img`, `cache.img`).
    /// The 2-byte magic alone is too weak for a file with no partition table: the inode count, inodes
    /// per group and block count must be non-zero and the revision 0 or 1.
    static func ext(_ r: ByteReader) -> Filesystem? {
        let sb = 1024
        guard (try? r.u16le(sb + 56)) == 0xEF53, let logBlock = try? r.u32le(sb + 24), logBlock <= 6,
              let inodes = try? r.u32le(sb), inodes > 0, let perGroup = try? r.u32le(sb + 40), perGroup > 0,
              let revision = try? r.u32le(sb + 76), revision <= 1,
              let low = try? r.u32le(sb + 4), let compat = try? r.u32le(sb + 92), let incompat = try? r.u32le(sb + 96) else { return nil }
        // Extents, 64-bit or flexible block groups are ext4 features; a journal alone is ext3.
        let name = incompat & (0x40 | 0x80 | 0x200) != 0 ? "ext4" : compat & 0x4 != 0 ? "ext3" : "ext2"
        let high = incompat & 0x80 != 0 ? UInt64((try? r.u32le(sb + 0x150)) ?? 0) : 0
        let blocks = high << 32 | UInt64(low)
        guard blocks > 0 else { return nil }
        let label = (try? r.fixedString(sb + 120, 16)).flatMap { $0.isEmpty ? nil : $0 }
        return Filesystem(name: name, label: label, capacity: satMul(blocks, UInt64(1024) << UInt64(logBlock)))
    }

    /// FAT12/16/32 boot sector: jump instruction plus a plausible BIOS parameter block (old floppies
    /// lack the "FAT12" text, so the geometry decides).
    static func fat(_ r: ByteReader) -> Filesystem? {
        geometry(r) ?? {
            // No usable geometry, but the type is named in the sector.
            if r.hasPrefix(Array("FAT32".utf8), at: 82) { return Filesystem(name: "FAT32", label: label(r, 71)) }
            if r.hasPrefix(Array("FAT1".utf8), at: 54) { return Filesystem(name: (try? r.fixedString(54, 5)) ?? "FAT", label: label(r, 43)) }
            return nil
        }()
    }

    private static func label(_ r: ByteReader, _ at: Int) -> String? {
        (try? r.fixedString(at, 11)).flatMap { $0.isEmpty || $0 == "NO NAME" ? nil : $0 }
    }

    private static func geometry(_ r: ByteReader) -> Filesystem? {
        guard let jump = try? r.u8(0), jump == 0xEB || jump == 0xE9,
              let sector = try? r.u16le(11), [512, 1024, 2048, 4096].contains(sector),
              let perCluster = try? r.u8(13), perCluster > 0, perCluster & (perCluster - 1) == 0,
              let reserved = try? r.u16le(14), reserved > 0, let fats = try? r.u8(16), fats == 1 || fats == 2,
              let rootEntries = try? r.u16le(17), let small = try? r.u16le(19), let media = try? r.u8(21), media >= 0xF0,
              let fatSize = try? r.u16le(22), let large = try? r.u32le(32) else { return nil }
        let is32 = fatSize == 0
        let total = small != 0 ? UInt64(small) : UInt64(large)
        guard total > 0 else { return nil }
        let tables = UInt64(fats) * (is32 ? UInt64((try? r.u32le(36)) ?? 0) : UInt64(fatSize))
        let used = UInt64(reserved) + tables + (UInt64(rootEntries) * 32 + UInt64(sector) - 1) / UInt64(sector)
        let clusters = total > used ? (total - used) / UInt64(perCluster) : 0
        let name = is32 ? "FAT32" : clusters < 4085 ? "FAT12" : "FAT16"
        let at = is32 ? 71 : 43
        // Extended boot signature 0x29: serial number, label and type text follow.
        return Filesystem(name: name, label: (try? r.u8(at - 5)) == 0x29 ? label(r, at) : nil, capacity: satMul(total, UInt64(sector)))
    }

    static func exFAT(_ r: ByteReader, _ w: FileWindow) -> Filesystem? {
        guard r.hasPrefix(Array("EXFAT   ".utf8), at: 3), let sectorShift = try? r.u8(108), (9...12).contains(sectorShift),
              let clusterShift = try? r.u8(109), clusterShift <= 25 - sectorShift, let total = try? r.u64le(72) else { return nil }
        var f = Filesystem(name: "exFAT", capacity: satMul(total, 1 << UInt64(sectorShift)))
        // The label is an entry (type 0x83) of the root directory.
        if let heap = try? r.u32le(88), let root = try? r.u32le(96), root >= 2 {
            let at = satAdd(satMul(UInt64(heap), 1 << UInt64(sectorShift)), satMul(UInt64(root - 2), 1 << UInt64(sectorShift + clusterShift)))
            if let dir = (try? w.read(at: at, count: 4096)).map(ByteReader.init) {
                for o in stride(from: 0, to: dir.count - 31, by: 32) where (try? dir.u8(o)) == 0x83 {
                    let n = min(Int((try? dir.u8(o + 1)) ?? 0), 11)
                    f.label = n == 0 ? nil : String(decoding: (0..<n).compactMap { try? dir.u16le(o + 2 + $0 * 2) }, as: UTF16.self)
                    break
                }
            }
        }
        return f
    }
}

/// UDF discs without an ISO 9660 bridge (DVD/BD images, `hdiutil makehybrid -udf`): recognised and
/// named, files are not listed.
enum UDF {
    static func detect(_ w: FileWindow) -> Bool {
        (16..<32).contains { i in
            guard let d = try? w.read(at: UInt64(i) * 2048, count: 6), d.count == 6 else { return false }
            return [Data("NSR02".utf8), Data("NSR03".utf8)].contains(d.dropFirst())
        }
    }

    static func inspect(_ url: URL, _ w: FileWindow) -> Inspection {
        let volume = label(w)
        var rep = Report(kind: L("Optical disc image (UDF)"), title: volume.map { Fmt.clean($0) } ?? url.lastPathComponent, subtitle: Fmt.bytes(w.size))
        rep.notes = [L("Not mounted: Dikiz reads the image metadata only."), L("UDF filesystems are not listed.")]
        rep.add(Report.Section(L("Volume"), rows: (volume.map { [.init(L("Volume label"), Fmt.clean($0))] } ?? [])
            + [.init(L("Filesystem"), "UDF"), .init(L("File size"), Fmt.bytesExact(w.size))]))
        return Inspection(report: rep)
    }

    /// Anchor descriptor (tag 2, sector 256) -> volume descriptor sequence -> primary volume
    /// descriptor (tag 1) -> volume identifier (OSTA compressed string).
    static func label(_ w: FileWindow) -> String? {
        for sector in [UInt64(2048), 512] {
            guard let a = (try? w.read(at: 256 * sector, count: 32)).map(ByteReader.init), (try? a.u16le(0)) == 2,
                  let length = try? a.u32le(16), let start = try? a.u32le(20) else { continue }
            for i in 0..<min(UInt64(length) / sector, 64) {
                guard let d = (try? w.read(at: (UInt64(start) + i) * sector, count: 512)).map(ByteReader.init), (try? d.u16le(0)) == 1,
                      let id = try? d.bytes(24, 32), let used = id.last, used > 1, used < 32 else { continue }
                let text = id.dropFirst().prefix(Int(used) - 1)
                if id.first == 8 { return String(decoding: text, as: UTF8.self) }
                var units: [UInt16] = []
                for k in stride(from: text.startIndex, to: text.endIndex - 1, by: 2) { units.append(UInt16(text[k]) << 8 | UInt16(text[k + 1])) }
                return String(decoding: units, as: UTF16.self)
            }
        }
        return nil
    }
}

/// ISO 9660 with Joliet names. Lists directories breadth-first under caps.
enum ISO9660 {
    struct Volume { var id = ""; var systemID = ""; var publisher = ""; var preparer = ""; var application = ""
        var blocks: UInt32 = 0; var blockSize: UInt16 = 2048; var created: String?; var rootExtent: UInt32 = 0; var rootSize: UInt32 = 0 }

    static func inspect(_ url: URL, _ w: FileWindow) throws -> Inspection {
        var primary: Volume?
        var joliet: Volume?
        var boot = false
        var udf = false
        for i in 0..<32 {
            let off = UInt64(16 + i) * 2048
            guard off + 2048 <= w.size, let d = try? w.read(at: off, count: 2048) else { break }
            let r = ByteReader(d)
            let id = try r.fixedString(1, 5)
            if id == "BEA01" || id == "NSR02" || id == "NSR03" { udf = true; continue }
            guard id == "CD001" else { if i > 0 { continue } else { break } }
            let type = try r.u8(0)
            if type == 255 { continue }
            if type == 0 { boot = true; continue }
            let escape = String(decoding: try r.bytes(88, 3), as: UTF8.self)
            let isJoliet = type == 2 && ["%/@", "%/C", "%/E"].contains(escape)
            var v = Volume()
            func text(_ o: Int, _ n: Int) throws -> String {
                if isJoliet && type == 2 {
                    let b = try r.bytes(o, n)
                    var units: [UInt16] = []
                    var k = 0
                    while k + 1 < b.count { units.append(UInt16(b[b.startIndex + k]) << 8 | UInt16(b[b.startIndex + k + 1])); k += 2 }
                    return String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespaces.union(.controlCharacters))
                }
                return try r.fixedString(o, n)
            }
            v.systemID = try text(8, 32)
            v.id = try text(40, 32)
            v.blocks = try r.u32le(80)
            v.blockSize = try r.u16le(128)
            v.publisher = try text(318, 128)
            v.preparer = try text(446, 128)
            v.application = try text(574, 128)
            let date = try r.fixedString(813, 16)
            if date.count >= 12, Int(date) != 0 {
                let c = Array(date)
                v.created = "\(String(c[0..<4]))-\(String(c[4..<6]))-\(String(c[6..<8])) \(String(c[8..<10])):\(String(c[10..<12]))"
            }
            v.rootExtent = try r.u32le(156 + 2)
            v.rootSize = try r.u32le(156 + 10)
            if type == 1 { primary = v } else if type == 2 && isJoliet { joliet = v }
        }
        guard let pvd = primary ?? joliet else { throw ParseError.invalid("iso without volume descriptor") }
        guard pvd.blockSize >= 512 else { throw ParseError.invalid("iso block size") }
        let names = joliet ?? pvd
        var rep = Report(kind: L("Optical disc image (ISO 9660)"), title: pvd.id.isEmpty ? url.lastPathComponent : Fmt.clean(names.id),
                         subtitle: Fmt.bytes(UInt64(pvd.blocks) * UInt64(pvd.blockSize)))
        rep.notes.append(L("Not mounted: Dikiz reads the image metadata only."))
        if udf { rep.notes.append(L("UDF filesystems are not listed.")) }
        var s = Report.Section(L("Volume"))
        s.rows.append(.init(L("Volume label"), Fmt.clean(pvd.id)))
        if let j = joliet, j.id != pvd.id { s.rows.append(.init(L("Joliet names"), Fmt.clean(j.id))) } else { s.rows.append(.init(L("Joliet names"), Loc.yesNo(joliet != nil))) }
        if !pvd.systemID.isEmpty { s.rows.append(.init(L("System"), Fmt.clean(pvd.systemID))) }
        if !names.publisher.isEmpty { s.rows.append(.init(L("Publisher"), Fmt.clean(names.publisher))) }
        if !names.preparer.isEmpty { s.rows.append(.init(L("Preparer"), Fmt.clean(names.preparer))) }
        if !names.application.isEmpty { s.rows.append(.init(L("Application"), Fmt.clean(names.application))) }
        if let c = pvd.created { s.rows.append(.init(L("Created"), c)) }
        s.rows.append(.init(L("Capacity"), Fmt.bytes(UInt64(pvd.blocks) * UInt64(pvd.blockSize))))
        s.rows.append(.init(L("Bootable"), boot ? L("yes") + " (El Torito)" : L("no")))
        s.rows.append(.init(L("File size"), Fmt.bytesExact(w.size)))
        rep.add(s)
        let listing = try list(w, root: names, joliet: joliet != nil, blockSize: Int(pvd.blockSize))
        let capped = cappedList(listing.lines)
        if !listing.complete { rep.partial(L("The list is cut off.")) }
        let atLeast = listing.complete ? "" : L("at least") + " "
        rep.add(Report.Section(L("Files"), rows: [.init(L("Files"), atLeast + "\(listing.files)"), .init(L("Size"), atLeast + Fmt.bytes(listing.bytes))],
                               items: capped.items, moreItems: capped.more))
        return Inspection(report: rep)
    }

    /// `complete` is false when a cap, the time limit or an unreadable folder cut the list off.
    struct Listing { var lines: [String] = []; var files = 0; var bytes: UInt64 = 0; var complete = true }

    static func list(_ w: FileWindow, root: Volume, joliet: Bool, blockSize: Int, maxLines: Int = Caps.isoLines) throws -> Listing {
        var out = Listing()
        var queue: [(UInt32, UInt32, String, Int)] = [(root.rootExtent, root.rootSize, "", 0)]
        var seen = Set<UInt32>()
        let deadline = Deadline(seconds: Caps.parseSeconds)
        while !queue.isEmpty {
            guard out.lines.count < maxLines, !deadline.expired else { out.complete = false; break }
            let (extent, size, prefix, depth) = queue.removeFirst()
            guard seen.insert(extent).inserted, size > 0 else { continue }
            guard depth < 16, size <= 16 * 1024 * 1024, let d = try? w.read(at: UInt64(extent) * UInt64(blockSize), count: Int(size)), d.count == Int(size) else {
                out.complete = false
                continue
            }
            let r = ByteReader(d)
            var p = 0
            while p < d.count {
                let len = Int((try? r.u8(p)) ?? 0)
                if len == 0 {
                    p = (p / blockSize + 1) * blockSize      // records do not cross sector boundaries
                    continue
                }
                guard len >= 34, p + len <= d.count else { break }
                let ext = try r.u32le(p + 2), dataLen = try r.u32le(p + 10)
                let flags = try r.u8(p + 25)
                let nameLen = Int(try r.u8(p + 32))
                let raw = try r.bytes(p + 33, min(nameLen, len - 33))
                p += len
                if raw == Data([0]) || raw == Data([1]) { continue }
                var name: String
                if joliet {
                    var units: [UInt16] = []
                    var k = raw.startIndex
                    while k + 1 < raw.endIndex { units.append(UInt16(raw[k]) << 8 | UInt16(raw[k + 1])); k += 2 }
                    name = String(decoding: units, as: UTF16.self)
                } else {
                    name = String(decoding: raw, as: UTF8.self)
                }
                if let semi = name.firstIndex(of: ";") { name = String(name[..<semi]) }
                if name.hasSuffix(".") { name.removeLast() }
                let path = prefix.isEmpty ? Fmt.clean(name, max: 255) : "\(prefix)/\(Fmt.clean(name, max: 255))"
                if flags & 2 != 0 {
                    out.lines.append(path + "/")
                    queue.append((ext, dataLen, path, depth + 1))
                } else {
                    out.files += 1
                    out.bytes += UInt64(dataLen)
                    out.lines.append("\(path)  \(Fmt.bytes(UInt64(dataLen)))")
                }
            }
        }
        out.lines.sort()
        return out
    }
}
