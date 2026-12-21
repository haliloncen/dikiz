import Foundation

/// One key/value line of a card or header. `value` may span several lines.
public struct PlainRow: Equatable, Sendable {
    public let key: String
    public let value: String
    public init(_ key: String, _ value: String) { self.key = key; self.value = value }
}

/// What the catch-all knows about a binary file: a title (format name) and detail rows.
struct BinaryInfo: Equatable {
    var title: String
    var rows: [PlainRow]
    var machO: MachOFile?
}

/// Magic-byte names (plan: "ikili → hex dökümü ve sihirli bayt adı").
enum MagicBytes {
    struct Signature {
        let offset: Int
        let bytes: [UInt8]
        let en: String
    }

    static func b(_ s: String) -> [UInt8] { Array(s.utf8) }

    /// Ordered: the first match wins. Formats with a dedicated parser (Mach-O, ELF, PE) are
    /// named by `BinaryInspector`.
    static let table: [Signature] = [
        Signature(offset: 0, bytes: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], en: "PNG image"),
        Signature(offset: 0, bytes: [0xFF, 0xD8, 0xFF], en: "JPEG image"),
        Signature(offset: 0, bytes: b("GIF87a"), en: "GIF image"),
        Signature(offset: 0, bytes: b("GIF89a"), en: "GIF image"),
        Signature(offset: 0, bytes: [0x49, 0x49, 0x2A, 0x00], en: "TIFF image"),
        Signature(offset: 0, bytes: [0x4D, 0x4D, 0x00, 0x2A], en: "TIFF image"),
        Signature(offset: 0, bytes: b("8BPS"), en: "Photoshop document"),
        Signature(offset: 0, bytes: b("icns"), en: "Apple icon image"),
        Signature(offset: 0, bytes: b("%PDF-"), en: "PDF document"),
        Signature(offset: 0, bytes: [0x50, 0x4B, 0x03, 0x04], en: "ZIP archive"),
        Signature(offset: 0, bytes: [0x50, 0x4B, 0x05, 0x06], en: "ZIP archive (empty)"),
        Signature(offset: 0, bytes: [0x1F, 0x8B], en: "gzip compressed data"),
        Signature(offset: 0, bytes: b("BZh"), en: "bzip2 compressed data"),
        Signature(offset: 0, bytes: [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00], en: "xz compressed data"),
        Signature(offset: 0, bytes: [0x28, 0xB5, 0x2F, 0xFD], en: "Zstandard compressed data"),
        Signature(offset: 0, bytes: [0x04, 0x22, 0x4D, 0x18], en: "LZ4 compressed data"),
        Signature(offset: 0, bytes: [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C], en: "7-Zip archive"),
        Signature(offset: 0, bytes: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07], en: "RAR archive"),
        Signature(offset: 257, bytes: b("ustar"), en: "tar archive"),
        Signature(offset: 0, bytes: b("xar!"), en: "XAR archive (installer package)"),
        Signature(offset: 0, bytes: b("!<arch>\n"), en: "Static library (ar archive)"),
        Signature(offset: 0, bytes: [0x00, 0x61, 0x73, 0x6D], en: "WebAssembly module"),
        Signature(offset: 0, bytes: b("dex\n"), en: "Android DEX bytecode"),
        Signature(offset: 0, bytes: [0x42, 0x43, 0xC0, 0xDE], en: "LLVM bitcode"),
        Signature(offset: 0, bytes: [0xDE, 0xC0, 0x17, 0x0B], en: "LLVM bitcode (wrapped)"),
        Signature(offset: 0, bytes: b("SQLite format 3\u{0}"), en: "SQLite 3 database"),
        Signature(offset: 0, bytes: b("bplist0"), en: "Binary property list"),
        Signature(offset: 0, bytes: [0x00, 0x00, 0x00, 0x01, 0x42, 0x75, 0x64, 0x31], en: "Finder metadata (.DS_Store)"),
        Signature(offset: 0, bytes: b("BOMStore"), en: "Bill of materials (BOM)"),
        Signature(offset: 0, bytes: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1], en: "Microsoft compound document (OLE2)"),
        Signature(offset: 0, bytes: b("ID3"), en: "MP3 audio"),
        Signature(offset: 0, bytes: b("fLaC"), en: "FLAC audio"),
        Signature(offset: 0, bytes: b("OggS"), en: "Ogg media"),
        Signature(offset: 0, bytes: [0x1A, 0x45, 0xDF, 0xA3], en: "Matroska/WebM media"),
        Signature(offset: 4, bytes: b("ftyp"), en: "MPEG-4/QuickTime media"),
        Signature(offset: 0, bytes: b("OTTO"), en: "OpenType font"),
        Signature(offset: 0, bytes: [0x00, 0x01, 0x00, 0x00, 0x00], en: "TrueType font"),
        Signature(offset: 0, bytes: b("true"), en: "TrueType font"),
        Signature(offset: 0, bytes: b("wOFF"), en: "WOFF font"),
        Signature(offset: 0, bytes: b("wOF2"), en: "WOFF2 font"),
        Signature(offset: 0, bytes: b("PACK"), en: "Git pack file"),
        Signature(offset: 0, bytes: b("DIRC"), en: "Git index"),
        Signature(offset: 0, bytes: b("RIFF"), en: "RIFF container"),
    ]

    /// Name of the format, or nil when unknown.
    static func name(of r: ByteReader) -> String? {
        if r.hasPrefix(b("RIFF")) {
            if r.hasPrefix(b("WEBP"), at: 8) { return PlainStrings.t("WebP image") }
            if r.hasPrefix(b("WAVE"), at: 8) { return PlainStrings.t("WAV audio") }
            if r.hasPrefix(b("AVI "), at: 8) { return PlainStrings.t("AVI video") }
        }
        for s in table where r.hasPrefix(s.bytes, at: s.offset) { return PlainStrings.t(s.en) }
        return nil
    }
}

/// Classifies a binary prefix: Mach-O (card details), ELF, PE, Java class, magic-byte names.
enum BinaryInspector {
    /// `head` = first bytes of the file (64 KB); `url` lets the Mach-O reader read the
    /// load commands and the signature of universal slices (bounded reads).
    static func inspect(head: Data, fileSize: Int64, url: URL?) -> BinaryInfo {
        let r = ByteReader(head)
        let sizeRow = PlainRow(PlainStrings.size, PlainStrings.exactBytes(fileSize))
        if let m = MachO.magic(r) {
            if m == .javaClass {
                var rows = [sizeRow]
                if let v = MachO.javaClassVersion(r) { rows.append(PlainRow(PlainStrings.version, v)) }
                return BinaryInfo(title: PlainStrings.t("Java class file"), rows: rows)
            }
            let source = url.map(MachO.fileSource) ?? MachO.memorySource(head)
            if let file = MachO.parse(head: head, fileSize: fileSize, source: source) {
                return BinaryInfo(title: machOTitle(file), rows: [sizeRow] + machORows(file), machO: file)
            }
        }
        if r.hasPrefix([0x7F, 0x45, 0x4C, 0x46]), let elf = elfRows(r, url: url) {
            return BinaryInfo(title: elf.title, rows: [sizeRow] + elf.rows)
        }
        if r.hasPrefix([0x4D, 0x5A]), let pe = peRows(r) {
            return BinaryInfo(title: pe.title, rows: [sizeRow] + pe.rows)
        }
        if let name = MagicBytes.name(of: r) {
            return BinaryInfo(title: name, rows: [sizeRow])
        }
        return BinaryInfo(title: PlainStrings.binaryFile, rows: [sizeRow])
    }

    // MARK: Mach-O

    static func machOTitle(_ file: MachOFile) -> String {
        if file.universal { return PlainStrings.t("Mach-O universal binary") }
        let bits = file.primary?.is64 == false ? "32" : "64"
        let kind = file.primary.map { MachO.fileTypeName($0.fileType) } ?? ""
        return PlainStrings.f("Mach-O %@-bit %@", "\(bits)", "\(kind)")
    }

    static let maxListedLibraries = 12

    static func machORows(_ file: MachOFile) -> [PlainRow] {
        var rows: [PlainRow] = []
        if file.universal {
            rows.append(PlainRow(PlainStrings.architectures, file.architectures.joined(separator: ", ")))
        } else {
            rows.append(PlainRow(PlainStrings.architecture, file.architectures.first ?? "?"))
        }
        guard let s = file.primary else { return rows }
        if file.universal { rows.append(PlainRow(PlainStrings.fileType, MachO.fileTypeName(s.fileType))) }
        if let platform = s.platform {
            var v = platform
            if let minOS = s.minOS { v += " \(minOS)" }
            rows.append(PlainRow(PlainStrings.minimumOS, v))
        }
        if let sdk = s.sdk, sdk != "0.0" { rows.append(PlainRow(PlainStrings.sdk, sdk)) }
        if let name = s.installName { rows.append(PlainRow(PlainStrings.installName, name)) }
        if let uuid = s.uuid { rows.append(PlainRow(PlainStrings.uuid, uuid)) }
        rows.append(PlainRow(PlainStrings.signature, signatureText(s)))
        if s.encrypted { rows.append(PlainRow(PlainStrings.encrypted, PlainStrings.yes)) }
        if !s.segments.isEmpty {
            let list = s.segments.filter { !$0.name.isEmpty && $0.name != "__PAGEZERO" }
                .map { "\($0.name) \(PlainStrings.byteString(Int64(clamping: $0.fileSize)))" }
            if !list.isEmpty { rows.append(PlainRow(PlainStrings.segments, list.joined(separator: ", "))) }
        }
        if !s.dylibs.isEmpty {
            var lines = Array(s.dylibs.prefix(maxListedLibraries))
            if s.dylibs.count > maxListedLibraries {
                lines.append(PlainStrings.andMore(s.dylibs.count - maxListedLibraries))
            }
            rows.append(PlainRow("\(PlainStrings.linkedLibraries) (\(s.dylibs.count))", lines.joined(separator: "\n")))
        }
        if !s.rpaths.isEmpty { rows.append(PlainRow(PlainStrings.rpaths, s.rpaths.prefix(6).joined(separator: "\n"))) }
        return rows
    }

    static func signatureText(_ s: MachOSlice) -> String {
        guard s.hasSignature else { return PlainStrings.unsigned }
        guard let sig = s.signature else { return PlainStrings.yes }
        var parts: [String] = []
        if let id = sig.identifier { parts.append(id) }
        if sig.adHoc { parts.append(PlainStrings.adHoc) }
        if let team = sig.teamID, !team.isEmpty, team != "not set" { parts.append("\(PlainStrings.team) \(team)") }
        if sig.hardenedRuntime { parts.append(PlainStrings.hardenedRuntime) }
        return parts.isEmpty ? PlainStrings.yes : parts.joined(separator: " · ")
    }

    // MARK: ELF

    /// A position-independent executable has the type of a shared object (ET_DYN). It differs by a
    /// program interpreter (PT_INTERP) or, when linked statically, by DF_1_PIE in the dynamic section.
    static func isPositionIndependentExecutable(_ r: ByteReader, is64: Bool, bigEndian be: Bool, url: URL?) -> Bool {
        func word(_ at: Int, in r: ByteReader) -> Int? {
            is64 ? r.u64(at, bigEndian: be).flatMap { Int(exactly: $0) } : r.u32(at, bigEndian: be).map { Int($0) }
        }
        guard let table = word(is64 ? 32 : 28, in: r), let entrySize = r.u16(is64 ? 54 : 42, bigEndian: be),
              let count = r.u16(is64 ? 56 : 44, bigEndian: be), entrySize >= (is64 ? 56 : 32), table < r.count else { return false }
        var dynamic: (offset: Int, size: Int)?
        for i in 0..<min(Int(count), 128) {
            let entry = table + i * Int(entrySize)
            guard let type = r.u32(entry, bigEndian: be) else { break }
            if type == 3 { return true } // PT_INTERP
            if type == 2, let offset = word(entry + (is64 ? 8 : 4), in: r), let size = word(entry + (is64 ? 32 : 16), in: r) { // PT_DYNAMIC
                dynamic = (offset, min(size, 16 * 1024))
            }
        }
        guard let dynamic else { return false }
        let section: ByteReader
        if dynamic.offset <= r.count - dynamic.size {
            section = ByteReader(bytes: Array(r.bytes[dynamic.offset..<(dynamic.offset + dynamic.size)]))
        } else if let url {
            section = ByteReader(FileSlice.read(url, offset: UInt64(dynamic.offset), length: dynamic.size))
        } else {
            return false
        }
        let width = is64 ? 8 : 4
        var at = 0
        while let tag = word(at, in: section), let value = word(at + width, in: section), tag != 0 {
            if tag == 0x6FFF_FFFB { return value & 0x0800_0000 != 0 } // DT_FLAGS_1, DF_1_PIE
            at += 2 * width
        }
        return false
    }

    static func elfRows(_ r: ByteReader, url: URL? = nil) -> (title: String, rows: [PlainRow])? {
        guard let cls = r.u8(4), let data = r.u8(5), cls == 1 || cls == 2, data == 1 || data == 2 else { return nil }
        let be = data == 2
        guard let type = r.u16(16, bigEndian: be), let machine = r.u16(18, bigEndian: be) else { return nil }
        let typeName: String
        switch type {
        case 1: typeName = PlainStrings.t("relocatable object")
        case 2: typeName = PlainStrings.t("executable")
        case 3 where isPositionIndependentExecutable(r, is64: cls == 2, bigEndian: be, url: url):
            typeName = PlainStrings.t("executable (PIE)")
        case 3: typeName = PlainStrings.t("shared object")
        case 4: typeName = PlainStrings.t("core dump")
        default: typeName = PlainStrings.f("type %@", "\(type)")
        }
        let machines: [UInt16: String] = [
            0x02: "SPARC", 0x03: "x86", 0x08: "MIPS", 0x14: "PowerPC", 0x15: "PowerPC64", 0x16: "s390",
            0x28: "ARM", 0x2B: "SPARC V9", 0x32: "IA-64", 0x3E: "x86-64", 0xB7: "AArch64", 0xF3: "RISC-V",
            0xF7: "BPF", 0x102: "LoongArch",
        ]
        let bits = cls == 2 ? "64" : "32"
        let title = PlainStrings.f("ELF %@-bit %@", "\(bits)", "\(typeName)")
        return (title, [
            PlainRow(PlainStrings.machine, machines[machine] ?? String(format: "0x%X", machine)),
            PlainRow(PlainStrings.endianness, be ? PlainStrings.bigEndian : PlainStrings.littleEndian),
        ])
    }

    // MARK: PE

    static func peRows(_ r: ByteReader) -> (title: String, rows: [PlainRow])? {
        guard let lfanew32 = r.u32(0x3C) else {
            return (PlainStrings.t("DOS executable"), [])
        }
        let pe = Int(lfanew32)
        guard pe > 0, pe < 1 << 20, r.hasPrefix([0x50, 0x45, 0x00, 0x00], at: pe),
              let machine = r.u16(pe + 4), let characteristics = r.u16(pe + 22) else {
            return (PlainStrings.t("DOS executable"), [])
        }
        let machines: [UInt16: String] = [0x14C: "x86", 0x8664: "x64", 0xAA64: "ARM64", 0x1C0: "ARM", 0x1C4: "ARMv7 (Thumb-2)", 0x200: "IA-64"]
        let isDLL = characteristics & 0x2000 != 0
        let optMagic = r.u16(pe + 24)
        let format = optMagic == 0x20B ? "PE32+" : "PE32"
        var rows = [PlainRow(PlainStrings.machine, machines[machine] ?? String(format: "0x%X", machine))]
        if let subsystem = r.u16(pe + 24 + 68) {
            let names: [UInt16: String] = [1: "native", 2: "Windows GUI", 3: "Windows console", 9: "Windows CE", 10: "EFI application", 11: "EFI boot driver", 12: "EFI runtime driver"]
            if let n = names[subsystem] { rows.append(PlainRow(PlainStrings.t("Subsystem"), n)) }
        }
        let kind = isDLL ? (PlainStrings.t("Windows DLL")) : (PlainStrings.t("Windows executable"))
        return ("\(kind) (\(format))", rows)
    }
}
