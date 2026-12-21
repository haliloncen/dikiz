import Foundation

/// Mach-O (thin or universal) reader: header, load commands, linked libraries, code signature.
/// Reads only the headers and the signature blob; never maps or runs code.
struct MachOFile {
    struct Slice: Equatable {
        var cpu: String
        var fileType: String
        var flags: [String] = []
        var uuid: String?
        var platform: String?
        var minOS: String?
        var sdk: String?
        var installName: String?
        var currentVersion: String?
        var libraries: [String] = []
        var rpaths: [String] = []
        var segments: [String] = []
        var loadCommandCount = 0
        var encrypted = false
        var codeSignature: CodeSignatureInfo?
        /// There is a signature, but it could not be read (never shown as "Not signed").
        var signatureUnread = false
        var sourceVersion: String?
        var size: UInt64 = 0
        /// Set when the slice is a static library (`ar`), not a Mach-O image.
        var archive: ArArchive?
        /// Technical reason why this slice of a universal file could not be read.
        var problem: String?
    }

    var slices: [Slice] = []
    var isUniversal = false

    static let magics: Set<UInt32> = [0xFEEDFACE, 0xFEEDFACF, 0xCEFAEDFE, 0xCFFAEDFE]

    /// True for thin Mach-O headers and for fat headers that are not Java class files.
    static func sniff(_ head: Data) -> Bool {
        let r = ByteReader(head)
        guard let le = try? r.u32le(0) else { return false }
        if magics.contains(le) { return true }
        guard let be = try? r.u32be(0) else { return false }
        if be == 0xCAFEBABF { return true }
        if be == 0xCAFEBABE, let n = try? r.u32be(4) { return n > 0 && n < 45 }   // class files: major >= 45
        return false
    }

    static func read(_ url: URL) throws -> MachOFile { try read(window: try FileWindow(url)) }

    /// Reads headers, load commands and the signature blob only, wherever they are in the file.
    static func read(window w: FileWindow) throws -> MachOFile { try parse(try PagedReader(w)) }

    /// Parses an in-memory Mach-O (e.g. an iOS binary read from inside a zip).
    static func read(data: Data) throws -> MachOFile { try parse(ByteReader(data)) }

    static func parse<R: ByteReading>(_ r: R) throws -> MachOFile {
        var file = MachOFile()
        let be = try r.u32be(0)
        guard be == 0xCAFEBABE || be == 0xCAFEBABF else {
            file.slices.append(try readSlice(r))
            return file
        }
        file.isUniversal = true
        let is64 = be == 0xCAFEBABF
        let n = Int(try r.u32be(4))
        guard n > 0, n <= 32 else { throw ParseError.invalid("fat arch count") }
        var firstError: Error?
        for i in 0..<n {
            let o = 8 + i * (is64 ? 32 : 20)
            // Past the end of the table: keep the architectures read so far.
            guard let type = try? r.u32be(o), let sub = try? r.u32be(o + 4),
                  let offset = is64 ? try? r.u64be(o + 8) : (try? r.u32be(o + 8)).map(UInt64.init),
                  let size = is64 ? try? r.u64be(o + 16) : (try? r.u32be(o + 12)).map(UInt64.init) else { firstError = firstError ?? ParseError.truncated; break }
            // One damaged slice must not hide the others: the fat table still names its architecture.
            do {
                file.slices.append(try readSlice(try r.part(Int(clamping: offset), Int(clamping: size)), cpu: cpuName(type, sub)))
            } catch {
                firstError = firstError ?? error
                file.slices.append(Slice(cpu: cpuName(type, sub), fileType: "?", size: size, problem: "\(error)"))
            }
        }
        if file.slices.allSatisfy({ $0.problem != nil }) { throw firstError ?? ParseError.invalid("no slices") }
        return file
    }

    /// `cpu` is the architecture named by the fat table; static libraries do not name one themselves.
    static func readSlice<R: ByteReading>(_ r: R, cpu: String? = nil) throws -> Slice {
        if r.hasPrefix(ArArchive.magic) {
            let archive = try ArArchive.parse(r)
            return Slice(cpu: cpu ?? archive.architecture ?? "?", fileType: "static library", size: UInt64(r.count), archive: archive)
        }
        return try readObject(r)
    }

    /// One thin Mach-O image (never an archive: `ArArchive` calls this for its first member).
    static func readObject<R: ByteReading>(_ r: R) throws -> Slice {
        let magic = try r.u32le(0)
        guard magics.contains(magic) else { throw ParseError.invalid("mach-o magic") }
        let big = magic == 0xCEFAEDFE || magic == 0xCFFAEDFE
        let is64 = magic == 0xFEEDFACF || magic == 0xCFFAEDFE
        let headerSize = is64 ? 32 : 28
        let sizeofcmds = Int(try r.u32(20, bigEndian: big))
        guard sizeofcmds <= 16 * 1024 * 1024 else { throw ParseError.tooLarge("load commands") }
        let cmds = try r.bytes(0, min(headerSize + sizeofcmds, r.count))
        var parsed = try parseHeader(ByteReader(cmds), big: big, is64: is64, headerSize: headerSize)
        if let (off, len) = parsed.codeSignatureRange, len > 0 {
            if len < 16 * 1024 * 1024, let blob = try? r.bytes(Int(off), Int(len)) {
                parsed.slice.codeSignature = try? CodeSignatureInfo.parse(blob)
            }
            parsed.slice.signatureUnread = parsed.slice.codeSignature == nil
        }
        parsed.slice.size = UInt64(r.count)
        return parsed.slice
    }

    struct Parsed { var slice: Slice; var codeSignatureRange: (UInt32, UInt32)? }

    static func parseHeader(_ r: ByteReader, big: Bool, is64: Bool, headerSize: Int) throws -> Parsed {
        let cputype = try r.u32(4, bigEndian: big)
        let cpusub = try r.u32(8, bigEndian: big)
        let filetype = try r.u32(12, bigEndian: big)
        let ncmds = Int(try r.u32(16, bigEndian: big))
        let flags = try r.u32(24, bigEndian: big)
        var s = Slice(cpu: cpuName(cputype, cpusub), fileType: fileTypeName(filetype))
        s.flags = flagNames(flags)
        s.loadCommandCount = ncmds
        var sig: (UInt32, UInt32)?
        var p = headerSize
        var seen = 0
        while seen < min(ncmds, 10_000), p + 8 <= r.count {
            let cmd = try r.u32(p, bigEndian: big)
            let size = Int(try r.u32(p + 4, bigEndian: big))
            guard size >= 8, p + size <= r.count else { break }
            func str(_ field: Int) throws -> String {
                let off = Int(try r.u32(p + field, bigEndian: big))
                guard off < size else { return "?" }
                return Fmt.clean(try r.cString(p + off, max: size - off))
            }
            switch cmd {
            case 0xC, 0x80000018, 0x8000001F, 0x20, 0x80000023:
                let kind = [0x80000018: " (weak)", 0x8000001F: " (re-export)", 0x20: " (lazy)", 0x80000023: " (upward)"][cmd] ?? ""
                s.libraries.append(try str(8) + kind)
            case 0xD:
                s.installName = try str(8)
                s.currentVersion = dylibVersion(try r.u32(p + 16, bigEndian: big))
            case 0x1B:
                s.uuid = Fmt.uuid(try r.bytes(p + 8, 16))
            case 0x8000001C:
                s.rpaths.append(try str(8))
            case 0x1D:
                sig = (try r.u32(p + 8, bigEndian: big), try r.u32(p + 12, bigEndian: big))
            case 0x32:
                s.platform = platformName(try r.u32(p + 8, bigEndian: big))
                s.minOS = version(try r.u32(p + 12, bigEndian: big))
                s.sdk = version(try r.u32(p + 16, bigEndian: big))
            case 0x24, 0x25, 0x2F, 0x30:
                s.platform = [0x24: "macOS", 0x25: "iOS", 0x2F: "tvOS", 0x30: "watchOS"][cmd]
                s.minOS = version(try r.u32(p + 8, bigEndian: big))
                s.sdk = version(try r.u32(p + 12, bigEndian: big))
            case 0x21, 0x2C:
                s.encrypted = try r.u32(p + 16, bigEndian: big) != 0
            case 0x2A:
                let v = try r.u64(p + 8, bigEndian: big)
                let parts = [v >> 40, (v >> 30) & 0x3FF, (v >> 20) & 0x3FF, (v >> 10) & 0x3FF, v & 0x3FF]
                var shown = parts
                while shown.count > 2, shown.last == 0 { shown.removeLast() }
                s.sourceVersion = shown.map(String.init).joined(separator: ".")
            case 0x19, 0x1:
                let name = try r.fixedString(p + 8, 16)
                let vmsize = cmd == 0x19 ? try r.u64(p + 32, bigEndian: big) : UInt64(try r.u32(p + 28, bigEndian: big))
                s.segments.append("\(name.isEmpty ? "(unnamed)" : name) \(Fmt.bytes(vmsize))")
            default: break
            }
            p += size
            seen += 1
        }
        return Parsed(slice: s, codeSignatureRange: sig)
    }

    // MARK: - Names

    static func cpuName(_ type: UInt32, _ sub: UInt32) -> String {
        let s = sub & 0x00FF_FFFF
        switch type {
        case 0x0100_000C:
            return [2: "arm64e", 12: "arm64e.x1"][s] ?? "arm64"
        case 0x0200_000C: return "arm64_32"
        case 12:
            return [5: "armv4t", 6: "armv6", 7: "armv5", 9: "armv7", 11: "armv7s", 12: "armv7k", 14: "armv6m", 15: "armv7m", 16: "armv7em"][s] ?? "arm"
        case 0x0100_0007: return s == 8 ? "x86_64h" : "x86_64"
        case 7: return "i386"
        case 18: return "ppc"
        case 0x0100_0012: return "ppc64"
        default: return "cpu \(Fmt.hex(UInt64(type)))"
        }
    }

    static func fileTypeName(_ t: UInt32) -> String {
        [1: "object", 2: "executable", 3: "fixed VM library", 4: "core dump", 5: "preload", 6: "dynamic library",
         7: "dynamic linker", 8: "bundle", 9: "dylib stub", 10: "debug symbols (dSYM)", 11: "kext bundle",
         12: "file set"][t] ?? "type \(t)"
    }

    static func flagNames(_ f: UInt32) -> [String] {
        let names: [(UInt32, String)] = [(0x1, "NOUNDEFS"), (0x4, "DYLDLINK"), (0x80, "TWOLEVEL"), (0x200000, "PIE"),
                                         (0x800000, "HAS_TLV_DESCRIPTORS"), (0x1000000, "NO_HEAP_EXECUTION"),
                                         (0x2000000, "APP_EXTENSION_SAFE"), (0x80000000, "DYLIB_IN_CACHE")]
        return names.filter { f & $0.0 != 0 }.map(\.1)
    }

    static func platformName(_ p: UInt32) -> String {
        [1: "macOS", 2: "iOS", 3: "tvOS", 4: "watchOS", 5: "bridgeOS", 6: "Mac Catalyst", 7: "iOS Simulator",
         8: "tvOS Simulator", 9: "watchOS Simulator", 10: "DriverKit", 11: "visionOS", 12: "visionOS Simulator"][p] ?? "platform \(p)"
    }

    static func version(_ v: UInt32) -> String {
        let z = v & 0xFF
        return "\(v >> 16).\((v >> 8) & 0xFF)" + (z != 0 ? ".\(z)" : "")
    }

    static func dylibVersion(_ v: UInt32) -> String {
        let z = v & 0xFF
        return "\(v >> 16).\((v >> 8) & 0xFF)" + (z != 0 ? ".\(z)" : "")
    }

    /// Preferred slice for details (arm64 > arm64e > x86_64 > first).
    var primary: Slice {
        let usable = slices.filter { $0.problem == nil }
        for name in ["arm64", "arm64e", "x86_64"] { if let s = usable.first(where: { $0.cpu == name }) { return s } }
        return usable.first ?? slices[0]
    }
}

extension MachOFile {
    /// Report sections describing this binary.
    func sections(includeLibraries: Bool = true) -> [Report.Section] {
        var out: [Report.Section] = []
        let p = primary
        var summary = Report.Section(L("Summary"))
        summary.rows.append(.init(L("File type"), p.fileType))
        summary.rows.append(.init(L("Architectures"), slices.map(\.cpu).joined(separator: ", ")))
        if let platform = p.platform { summary.rows.append(.init(L("Platform"), platform)) }
        if let minOS = p.minOS { summary.rows.append(.init(L("Minimum OS"), minOS + (p.sdk.map { " (SDK \($0))" } ?? ""))) }
        if let name = p.installName { summary.rows.append(.init(L("Install name"), name + (p.currentVersion.map { " · \($0)" } ?? ""))) }
        if let v = p.sourceVersion, v != "0.0" { summary.rows.append(.init(L("Source version"), v)) }
        if p.encrypted { summary.rows.append(.init(L("Encrypted"), L("yes") + " (FairPlay)")) }
        summary.rows.append(.init(L("Load commands"), "\(p.loadCommandCount)"))
        if !p.flags.isEmpty { summary.rows.append(.init(L("Flags"), p.flags.joined(separator: " "))) }
        out.append(summary)
        if slices.count > 1 || p.uuid != nil {
            out.append(Report.Section("UUID", items: slices.map { "\($0.cpu)  \($0.uuid ?? "-")  \(Fmt.bytes($0.size))" + ($0.problem == nil ? "" : "  (\(L("could not be read")))") }))
        }
        if includeLibraries {
            let libs = cappedList(p.libraries)
            out.append(Report.Section(L("Linked libraries"), items: libs.items, moreItems: libs.more))
            out.append(Report.Section(L("Run paths"), items: p.rpaths))
        }
        if !p.segments.isEmpty { out.append(Report.Section(L("Segments"), items: p.segments)) }
        if let cs = p.codeSignature {
            let isMac = (AppleInspector.Platform(binary: self, info: [:]) ?? .macOS) == .macOS
            var sig = Report.Section(L("Code signature"), rows: cs.rows(isMac: isMac))
            if cs.signerChain.count > 1 { sig.items = cs.signerChain.map(\.line) }
            out.append(sig)
            out.append(Report.Section(L("Entitlements"), items: cs.entitlements))
        } else if p.signatureUnread {
            out.append(Report.Section(L("Code signature"), rows: [.init(L("Signed by"), L("could not be read"))]))
        } else if p.fileType != "object" && p.fileType != "debug symbols (dSYM)" {
            out.append(Report.Section(L("Code signature"), rows: [.init(L("Signed by"), L("Not signed"))]))
        }
        return out
    }
    /// Report of a file on disk: an executable, a library or a (universal) static library.
    func report(fileName: String, size: UInt64) -> Report {
        let cpus = slices.map(\.cpu).joined(separator: ", ")
        var rep: Report
        if let archive = primary.archive {
            rep = Report(kind: isUniversal ? L("Universal static library") : L("Static library"), title: fileName,
                         subtitle: "\(cpus) · \(Loc.n(archive.members.count, "%d members")) · \(Fmt.bytes(size))")
            var s = Report.Section(L("Summary"), rows: [.init(L("File type"), primary.fileType), .init(L("Architectures"), cpus),
                                                        .init(L("File size"), Fmt.bytesExact(size)), .init(L("Symbol table"), Loc.yesNo(archive.symbolTable))])
            s.items = slices.map { s in
                "\(s.cpu)  " + (s.problem != nil ? L("could not be read") : s.archive.map { Loc.n($0.members.count, "%d members") } ?? s.fileType) + "  \(Fmt.bytes(s.size))"
            }
            rep.add(s)
            let list = cappedList(archive.members.map { "\($0.name)  \(Fmt.bytes($0.size))" })
            rep.add(Report.Section(slices.count > 1 ? "\(L("Members")) (\(primary.cpu))" : L("Members"), items: list.items, moreItems: list.more))
            if archive.truncated { rep.partial(L("The list is cut off.")) }
        } else {
            rep = Report(kind: isUniversal ? L("Universal binary") : L("Mach-O binary"), title: fileName, subtitle: "\(primary.fileType) · \(cpus) · \(Fmt.bytes(size))")
            for s in sections() { rep.add(s) }
        }
        for s in slices { if let p = s.problem { rep.partial(L("An architecture could not be read."), detail: "\(s.cpu): \(p)") } }
        return rep
    }
}
