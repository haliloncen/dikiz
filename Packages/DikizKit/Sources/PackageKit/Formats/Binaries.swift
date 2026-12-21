import Foundation

// MARK: - ELF

struct ELFInfo: Equatable {
    private struct Sh { var name: UInt32; var type: UInt32; var offset: Int; var size: Int; var link: Int; var entsize: Int }

    var bits = 64
    var littleEndian = true
    var osABI = ""
    var type = ""
    var machine = ""
    var soname: String?
    var needed: [String] = []
    var runpath: [String] = []
    var sections: [String] = []
    var buildID: String?
    var interpreter: String?

    static func sniff(_ head: Data) -> Bool { ByteReader(head).hasPrefix([0x7F, 0x45, 0x4C, 0x46]) }

    /// The section table refers to bytes that are not there (incomplete file).
    var incomplete = false

    static func parse(_ d: Data) throws -> ELFInfo { try parse(ByteReader(d)) }

    /// The section table, string tables and the dynamic section sit anywhere (usually at the end),
    /// so they are read at their offsets.
    static func parse<R: ByteReading>(_ r: R) throws -> ELFInfo {
        guard r.hasPrefix([0x7F, 0x45, 0x4C, 0x46]) else { throw ParseError.invalid("elf magic") }
        var e = ELFInfo()
        let cls = try r.u8(4), data = try r.u8(5)
        guard cls == 1 || cls == 2, data == 1 || data == 2 else { throw ParseError.invalid("elf class") }
        e.bits = cls == 1 ? 32 : 64
        e.littleEndian = data == 1
        let big = !e.littleEndian
        let is64 = cls == 2
        let abi = try r.u8(7)
        e.osABI = [0: "System V", 3: "Linux", 6: "Solaris", 9: "FreeBSD", 12: "OpenBSD", 2: "NetBSD"][abi] ?? "ABI \(abi)"
        let type = try r.u16(16, bigEndian: big)
        e.type = [1: "relocatable", 2: "executable", 3: "shared object", 4: "core dump"][type] ?? "type \(type)"
        let m = try r.u16(18, bigEndian: big)
        e.machine = [3: "x86", 0x3E: "x86-64", 0x28: "ARM", 0xB7: "AArch64", 0xF3: "RISC-V", 8: "MIPS", 0x14: "PowerPC",
                     0x15: "PowerPC64", 2: "SPARC", 0x2B: "SPARC V9", 0x16: "S/390", 0x102: "LoongArch", 0xF7: "BPF"][m] ?? "machine \(m)"
        func word(_ o: Int) throws -> UInt64 { is64 ? try r.u64(o, bigEndian: big) : UInt64(try r.u32(o, bigEndian: big)) }
        /// Offsets and sizes, capped far below Int.max so later sums cannot overflow.
        func int(_ o: Int) throws -> Int { Int(min(try word(o), 1 << 48)) }
        let phoff = try int(is64 ? 32 : 28)
        let shoff = try int(is64 ? 40 : 32)
        let phentsize = Int(try r.u16(is64 ? 54 : 42, bigEndian: big))
        let phnum = Int(try r.u16(is64 ? 56 : 44, bigEndian: big))
        let shentsize = Int(try r.u16(is64 ? 58 : 46, bigEndian: big))
        let shnum = Int(try r.u16(is64 ? 60 : 48, bigEndian: big))
        let shstrndx = Int(try r.u16(is64 ? 62 : 50, bigEndian: big))
        // Interpreter (PT_INTERP).
        if phoff > 0, phentsize >= (is64 ? 56 : 32) {
            for i in 0..<min(phnum, 256) {
                let o = phoff + i * phentsize
                guard (try? r.u32(o, bigEndian: big)) == 3 else { continue }
                guard let off = try? int(is64 ? o + 8 : o + 4) else { continue }
                e.interpreter = (try? r.cString(off, max: 256)).map { Fmt.clean($0) }
            }
        }
        guard shoff > 0, shnum > 0, shentsize >= (is64 ? 64 : 40) else { return e }
        var shs: [Sh] = []
        for i in 0..<shnum {
            let o = shoff + i * shentsize
            guard let name = try? r.u32(o, bigEndian: big) else { e.incomplete = true; break }
            let type = try r.u32(o + 4, bigEndian: big)
            let offset = try int(is64 ? o + 24 : o + 16)
            let size = try int(is64 ? o + 32 : o + 20)
            let link = Int(try r.u32(is64 ? o + 40 : o + 24, bigEndian: big))
            let entsize = try int(is64 ? o + 56 : o + 36)
            shs.append(Sh(name: name, type: type, offset: offset, size: size, link: link, entsize: entsize))
        }
        if shstrndx < shs.count {
            let strtab = shs[shstrndx]
            e.sections = shs.compactMap { sh -> String? in
                guard let n = try? r.cString(strtab.offset + Int(sh.name), max: 128), !n.isEmpty else { return nil }
                return Fmt.clean(n)
            }
        }
        for sh in shs where sh.type == 6 && sh.link < shs.count {     // SHT_DYNAMIC
            let str = shs[sh.link]
            let ent = is64 ? 16 : 8
            var o = sh.offset
            var n = 0
            while o + ent <= sh.offset + sh.size, n < 4096 {
                let tag = try word(o)
                let val = try int(o + (is64 ? 8 : 4))
                if tag == 0 { break }
                if [1, 14, 15, 29].contains(tag), val >= 0, val < str.size {
                    let s = Fmt.clean(try r.cString(str.offset + val, max: str.size - val))
                    switch tag {
                    case 1: e.needed.append(s)
                    case 14: e.soname = s
                    default: e.runpath.append(s)
                    }
                }
                o += ent
                n += 1
            }
        }
        for sh in shs where sh.type == 7 && sh.size >= 16 && sh.size < 4096 {   // SHT_NOTE: GNU build id
            let namesz = Int(try r.u32(sh.offset, bigEndian: big)), descsz = Int(try r.u32(sh.offset + 4, bigEndian: big))
            let ntype = try r.u32(sh.offset + 8, bigEndian: big)
            if ntype == 3, namesz == 4, (try? r.cString(sh.offset + 12, max: 4)) == "GNU" {
                e.buildID = Fmt.hexBytes(try r.bytes(sh.offset + 16, min(descsz, 64)), max: 64)
            }
        }
        return e
    }

    func report(fileName: String, size: UInt64) -> Report {
        var rep = Report(kind: L("ELF binary"), title: fileName, subtitle: "\(machine) · \(type)")
        var s = Report.Section(L("Summary"))
        s.rows = [.init(L("File type"), type), .init(L("Machine"), "\(machine) · \(bits)-bit · \(littleEndian ? "little" : "big") endian"),
                  .init("ABI", osABI), .init(L("File size"), Fmt.bytesExact(size))]
        if let soname { s.rows.append(.init("SONAME", soname)) }
        if let interpreter { s.rows.append(.init(L("Interpreter"), interpreter)) }
        if let buildID { s.rows.append(.init(L("Build ID"), buildID)) }
        rep.add(s)
        rep.add(Report.Section(L("Needed libraries"), items: needed))
        rep.add(Report.Section(L("Run paths"), items: runpath))
        let secs = cappedList(sections, cap: 60)
        rep.add(Report.Section(L("Sections"), items: secs.items, moreItems: secs.more))
        if incomplete { rep.partial(ParseError.truncated.sentence) }
        return rep
    }
}

// MARK: - PE / COFF

struct PEInfo: Equatable {
    private struct Sec { var va: UInt32; var vsize: UInt32; var raw: UInt32; var rawSize: UInt32 }

    var machine = ""
    var isDLL = false
    var is64 = false
    var subsystem = ""
    var timestamp: Date?
    var imports: [String] = []
    var importedFunctionCount = 0
    var exports: [String] = []
    var exportName: String?
    var version: [Report.Row] = []
    var fixedVersion: String?
    var dotNet = false
    var signed = false
    var signer: String?
    var sections: [String] = []

    static func sniff(_ head: Data) -> Bool { ByteReader(head).hasPrefix([0x4D, 0x5A]) }

    static func parse(_ d: Data) throws -> PEInfo { try parse(ByteReader(d)) }

    static func parse<R: ByteReading>(_ r: R) throws -> PEInfo {
        guard r.hasPrefix([0x4D, 0x5A]) else { throw ParseError.invalid("MZ") }
        let pe = Int(try r.u32le(0x3C))
        guard try r.u32le(pe) == 0x0000_4550 else { throw ParseError.invalid("not a PE image (DOS program)") }
        var info = PEInfo()
        let machine = try r.u16le(pe + 4)
        info.machine = [0x14C: "x86", 0x8664: "x86-64", 0xAA64: "ARM64", 0x1C0: "ARM", 0x1C4: "ARMv7 Thumb-2",
                        0x200: "Itanium", 0xEBC: "EFI byte code", 0xA641: "ARM64EC", 0x5064: "RISC-V 64"][machine] ?? Fmt.hex(UInt64(machine), width: 4)
        let nsec = min(Int(try r.u16le(pe + 6)), 96)
        let ts = try r.u32le(pe + 8)
        if ts > 0 && ts < 0x7FFF_FFFF { info.timestamp = Date(timeIntervalSince1970: TimeInterval(ts)) }
        let optSize = Int(try r.u16le(pe + 20))
        let chars = try r.u16le(pe + 22)
        info.isDLL = chars & 0x2000 != 0
        let opt = pe + 24
        let magic = try r.u16le(opt)
        info.is64 = magic == 0x20B
        let sub = try r.u16le(opt + 68)
        info.subsystem = [1: "native", 2: "Windows GUI", 3: "Windows console", 5: "OS/2 console", 7: "POSIX console",
                          9: "Windows CE GUI", 10: "EFI application", 11: "EFI boot service driver", 12: "EFI runtime driver",
                          13: "EFI ROM", 14: "Xbox", 16: "Windows boot application"][sub] ?? "subsystem \(sub)"
        let ddBase = opt + (info.is64 ? 112 : 96)
        let ddCount = min(Int(try r.u32le(opt + (info.is64 ? 108 : 92))), 16)
        func dir(_ i: Int) -> (UInt32, UInt32)? {
            guard i < ddCount, let rva = try? r.u32le(ddBase + i * 8), let size = try? r.u32le(ddBase + i * 8 + 4), rva != 0, size != 0 else { return nil }
            return (rva, size)
        }
        var secs: [Sec] = []
        let secTable = opt + optSize
        for i in 0..<nsec {
            let o = secTable + i * 40
            let name = try r.fixedString(o, 8)
            info.sections.append(name)
            secs.append(Sec(va: try r.u32le(o + 12), vsize: try r.u32le(o + 8), raw: try r.u32le(o + 20), rawSize: try r.u32le(o + 16)))
        }
        func off(_ rva: UInt32) -> Int? {
            for s in secs where rva >= s.va && rva < s.va &+ max(s.vsize, s.rawSize) {
                return Int(rva - s.va) + Int(s.raw)
            }
            return nil
        }
        // Imports.
        if let (rva, _) = dir(1), var p = off(rva) {
            var n = 0
            while n < 1024, info.importedFunctionCount < 100_000, let nameRVA = try? r.u32le(p + 12), nameRVA != 0 {
                if let o = off(nameRVA) { info.imports.append(Fmt.clean((try? r.cString(o, max: 256)) ?? "?")) }
                let thunkRVA = (try? r.u32le(p)).flatMap { $0 != 0 ? $0 : nil } ?? (try? r.u32le(p + 16)) ?? 0
                if var t = off(thunkRVA) {
                    let step = info.is64 ? 8 : 4
                    var k = 0
                    while k < 10_000, let v = info.is64 ? try? r.u64le(t) : (try? r.u32le(t)).map(UInt64.init), v != 0 { k += 1; t += step }
                    info.importedFunctionCount += k
                }
                p += 20
                n += 1
            }
        }
        // Exports.
        if let (rva, _) = dir(0), let p = off(rva) {
            if let nameRVA = try? r.u32le(p + 12), let o = off(nameRVA) { info.exportName = (try? r.cString(o, max: 256)).map { Fmt.clean($0) } }
            let count = min(Int(try r.u32le(p + 24)), 5000)
            if let namesRVA = try? r.u32le(p + 32), let names = off(namesRVA) {
                for i in 0..<count {
                    guard let nr = try? r.u32le(names + i * 4), let o = off(nr) else { break }
                    info.exports.append(Fmt.clean((try? r.cString(o, max: 256)) ?? "?"))
                }
            }
        }
        // Version resource.
        if let (rva, _) = dir(2), let base = off(rva) {
            if let (dataRVA, size) = try? findVersionResource(r, base: base), let o = off(dataRVA) {
                if o < r.count, let blob = try? r.bytes(o, min(Int(size), r.count - o, 1 << 20)) {
                    (info.fixedVersion, info.version) = parseVersionInfo(blob)
                }
            }
        }
        info.dotNet = dir(14) != nil
        // Authenticode (directory 4 holds a FILE offset).
        if let (fileOff, size) = dir(4) {
            info.signed = true
            let o = Int(fileOff)
            if size > 8, size < 16 * 1024 * 1024, o + Int(size) <= r.count, try r.u16le(o + 6) == 2 {
                let cms = try r.bytes(o + 8, Int(size) - 8)
                info.signer = CMSInfo.decode(cms)?.signer?.line
            }
        }
        return info
    }

    private static func findVersionResource(_ r: some ByteReading, base: Int) throws -> (UInt32, UInt32)? {
        func entries(_ dirOff: Int) throws -> [(UInt32, UInt32)] {
            let named = Int(try r.u16le(dirOff + 12)), ids = Int(try r.u16le(dirOff + 14))
            return try (0..<min(named + ids, 512)).map { i in (try r.u32le(dirOff + 16 + i * 8), try r.u32le(dirOff + 20 + i * 8)) }
        }
        guard let typeEntry = try entries(base).first(where: { $0.0 == 16 }), typeEntry.1 & 0x8000_0000 != 0 else { return nil }
        let nameDir = base + Int(typeEntry.1 & 0x7FFF_FFFF)
        guard let nameEntry = try entries(nameDir).first, nameEntry.1 & 0x8000_0000 != 0 else { return nil }
        let langDir = base + Int(nameEntry.1 & 0x7FFF_FFFF)
        guard let langEntry = try entries(langDir).first, langEntry.1 & 0x8000_0000 == 0 else { return nil }
        let dataEntry = base + Int(langEntry.1)
        return (try r.u32le(dataEntry), try r.u32le(dataEntry + 4))
    }

    /// VS_VERSIONINFO: fixed file version + StringFileInfo pairs.
    static func parseVersionInfo(_ blob: Data) -> (String?, [Report.Row]) {
        let r = ByteReader(blob)
        var fixed: String?
        var rows: [Report.Row] = []
        func key(_ o: Int) -> (String, Int) {
            var p = o
            var units: [UInt16] = []
            while p + 2 <= blob.count, let u = try? r.u16le(p), u != 0, units.count < 128 { units.append(u); p += 2 }
            return (String(decoding: units, as: UTF16.self), p + 2)
        }
        func align(_ p: Int) -> Int { (p + 3) & ~3 }
        func walk(_ o: Int, end: Int, depth: Int) {
            var p = o
            while p + 6 <= end, depth < 6, rows.count < 64 {
                guard let len = try? r.u16le(p), len >= 6, p + Int(len) <= blob.count else { return }
                let valueLen = Int((try? r.u16le(p + 2)) ?? 0)
                let type = (try? r.u16le(p + 4)) ?? 0
                let (k, after) = key(p + 6)
                let valueStart = align(after)
                let blockEnd = p + Int(len)
                if k == "VS_VERSION_INFO" {
                    if valueLen >= 52, let sig = try? r.u32le(valueStart), sig == 0xFEEF04BD,
                       let ms = try? r.u32le(valueStart + 8), let ls = try? r.u32le(valueStart + 12) {
                        fixed = "\(ms >> 16).\(ms & 0xFFFF).\(ls >> 16).\(ls & 0xFFFF)"
                    }
                    walk(align(valueStart + valueLen), end: blockEnd, depth: depth + 1)
                } else if k == "StringFileInfo" || (depth == 2 && k.count == 8 && k.allSatisfy(\.isHexDigit)) {
                    walk(valueStart, end: blockEnd, depth: depth + 1)
                } else if type == 1, depth == 3, valueLen > 0 {
                    let (v, _) = key(valueStart)
                    rows.append(.init(k, Fmt.clean(v)))
                }
                p = align(blockEnd)
            }
        }
        walk(0, end: blob.count, depth: 0)
        return (fixed, rows)
    }

    func report(fileName: String, size: UInt64) -> Report {
        let kind = isDLL ? "DLL" : "EXE"
        var rep = Report(kind: L("Windows executable"), title: fileName, subtitle: "PE\(is64 ? "32+" : "32") \(kind) · \(machine)")
        var s = Report.Section(L("Summary"))
        s.rows = [.init(L("Machine"), machine), .init(L("Subsystem"), subsystem), .init(L("File size"), Fmt.bytesExact(size))]
        if let timestamp { s.rows.append(.init(L("Linked"), Fmt.date(timestamp))) }
        if let fixedVersion { s.rows.append(.init(L("Version"), fixedVersion)) }
        if dotNet { s.rows.append(.init(".NET", L("yes"))) }
        s.rows.append(.init(L("Signature"), signed ? (signer ?? "Authenticode") : L("Not signed")))
        rep.add(s)
        rep.add(Report.Section(L("Version information"), rows: version))
        var imp = Report.Section(L("Imports"), items: imports)
        if importedFunctionCount > 0 { imp.rows = [.init(L("Functions"), "\(importedFunctionCount)")] }
        rep.add(imp)
        let ex = cappedList(exports, cap: 200)
        var exSec = Report.Section(L("Exports"), items: ex.items, moreItems: ex.more)
        if let exportName { exSec.rows = [.init(L("Name"), exportName)] }
        rep.add(exSec)
        rep.add(Report.Section(L("Sections"), items: sections))
        return rep
    }
}

// MARK: - ar (static libraries)

struct ArArchive: Equatable {
    struct Member: Equatable { var name: String; var size: Int; var offset: Int }
    var members: [Member] = []
    var symbolTable = false
    /// CPU of the first object file ("arm64", "x86-64"…).
    var architecture: String?
    /// The member list stops early: damaged or cut-off file, or out of time.
    var truncated = false

    static let magic = Array("!<arch>\n".utf8)

    static func sniff(_ head: Data) -> Bool { ByteReader(head).hasPrefix(magic) }

    static func parse(_ d: Data) throws -> ArArchive { try parse(ByteReader(d)) }

    static func parse<R: ByteReading>(_ r: R, maxMembers: Int = 100_000) throws -> ArArchive {
        guard r.hasPrefix(magic) else { throw ParseError.invalid("ar magic") }
        var a = ArArchive()
        var gnuNames: Data?
        var p = 8
        let deadline = Deadline(seconds: Caps.parseSeconds)
        while p + 60 <= r.count {
            guard a.members.count < maxMembers, !deadline.expired else { a.truncated = true; break }
            let rawName = try r.fixedString(p, 16)
            guard let size = Int(try r.fixedString(p + 48, 10)), size >= 0 else {
                if a.members.isEmpty { throw ParseError.invalid("ar size") }
                a.truncated = true
                break
            }
            var name = rawName
            var dataStart = p + 60
            var dataSize = size
            if rawName.hasPrefix("#1/"), let n = Int(rawName.dropFirst(3)), n >= 0, n <= size {
                name = try r.cString(dataStart, max: min(n, 4096))
                dataStart += n
                dataSize -= n
            } else if rawName == "//" {
                gnuNames = try r.bytes(dataStart, min(size, r.count - dataStart, 64 * 1024 * 1024))
                name = ""
            } else if rawName.hasPrefix("/"), let off = Int(rawName.dropFirst()), let table = gnuNames, off >= 0, off < table.count {
                name = String(decoding: table[(table.startIndex + off)...].prefix { $0 != 0x2F && $0 != 0x0A }, as: UTF8.self)
            } else if name.hasSuffix("/") {
                name.removeLast()
            }
            if name == "" || name == "/" || name.hasPrefix("__.SYMDEF") || name == "/SYM64/" {
                if !name.isEmpty || rawName == "/" { a.symbolTable = true }
            } else {
                a.members.append(Member(name: Fmt.clean(name), size: dataSize, offset: dataStart))
            }
            if size > r.count - min(p + 60, r.count) { a.truncated = true }        // last member cut off
            p += 60 + size + (size & 1)
        }
        if let first = a.members.first(where: { $0.size > 20 }), let head = try? r.part(first.offset, min(first.size, 4 * 1024 * 1024)) {
            a.architecture = (try? MachOFile.readObject(head))?.cpu ?? (try? ELFInfo.parse(head))?.machine
        }
        return a
    }

    func report(fileName: String, size: UInt64) -> Report {
        var rep = Report(kind: L("Static library"), title: fileName, subtitle: "ar · \(Loc.n(members.count, "%d members"))")
        var s = Report.Section(L("Summary"), rows: [.init(L("Members"), "\(members.count)"), .init(L("File size"), Fmt.bytesExact(size)),
                                                    .init(L("Symbol table"), Loc.yesNo(symbolTable))])
        if let architecture { s.rows.append(.init(L("Architectures"), architecture)) }
        rep.add(s)
        let list = cappedList(members.map { "\($0.name)  \(Fmt.bytes($0.size))" })
        rep.add(Report.Section(L("Members"), items: list.items, moreItems: list.more))
        if truncated { rep.partial(L("The list is cut off.")) }
        return rep
    }
}

// MARK: - Java class files and JARs

struct JavaClass: Equatable {
    var major = 0
    var minor = 0
    var name = ""
    var superName: String?
    var interfaces: [String] = []
    var fieldCount = 0
    var methodCount = 0
    var access: [String] = []

    var javaVersion: String {
        major >= 49 ? "Java \(major - 44)" : ["45": "Java 1.1", "46": "Java 1.2", "47": "Java 1.3", "48": "Java 1.4"]["\(major)"] ?? "?"
    }

    static func sniff(_ head: Data) -> Bool {
        let r = ByteReader(head)
        guard (try? r.u32be(0)) == 0xCAFEBABE, let major = try? r.u16be(6) else { return false }
        return major >= 45 && major < 200
    }

    static func parse(_ d: Data) throws -> JavaClass {
        let r = ByteReader(d)
        guard sniff(d) else { throw ParseError.invalid("class magic") }
        var c = JavaClass()
        c.minor = Int(try r.u16be(4))
        c.major = Int(try r.u16be(6))
        let cpCount = Int(try r.u16be(8))
        guard cpCount > 0, cpCount < 65_536 else { throw ParseError.invalid("constant pool") }
        var utf8: [Int: String] = [:]
        var classRef: [Int: Int] = [:]
        var p = 10
        var i = 1
        while i < cpCount {
            let tag = try r.u8(p)
            switch tag {
            case 1:
                let len = Int(try r.u16be(p + 1))
                utf8[i] = String(decoding: try r.bytes(p + 3, len), as: UTF8.self)
                p += 3 + len
            case 7: classRef[i] = Int(try r.u16be(p + 1)); p += 3
            case 8, 16, 19, 20: p += 3
            case 3, 4, 9, 10, 11, 12, 17, 18: p += 5
            case 5, 6: p += 9; i += 1
            case 15: p += 4
            default: throw ParseError.invalid("constant pool tag \(tag)")
            }
            i += 1
        }
        let flags = try r.u16be(p)
        c.access = [(0x0001, "public"), (0x0010, "final"), (0x0200, "interface"), (0x0400, "abstract"),
                    (0x1000, "synthetic"), (0x2000, "annotation"), (0x4000, "enum"), (0x8000, "module")]
            .filter { flags & $0.0 != 0 }.map(\.1)
        func className(_ idx: Int) -> String? { classRef[idx].flatMap { utf8[$0] }.map { $0.replacingOccurrences(of: "/", with: ".") } }
        c.name = className(Int(try r.u16be(p + 2))) ?? "?"
        c.superName = className(Int(try r.u16be(p + 4)))
        let ifCount = Int(try r.u16be(p + 6))
        p += 8
        for k in 0..<min(ifCount, 256) { if let n = className(Int(try r.u16be(p + k * 2))) { c.interfaces.append(n) } }
        p += ifCount * 2
        c.fieldCount = Int(try r.u16be(p))
        // Skip fields to reach the method count.
        p += 2
        for _ in 0..<min(c.fieldCount, 65_535) {
            let attrs = Int(try r.u16be(p + 6))
            p += 8
            for _ in 0..<attrs { p += 6 + Int(try r.u32be(p + 2)) }
        }
        c.methodCount = Int(try r.u16be(p))
        return c
    }

    func rows() -> [Report.Row] {
        var rows: [Report.Row] = [.init(L("Name"), name), .init(L("Java version"), "\(javaVersion) (\(major).\(minor))")]
        if let superName { rows.append(.init(L("Superclass"), superName)) }
        if !interfaces.isEmpty { rows.append(.init(L("Interfaces"), interfaces.joined(separator: ", "))) }
        rows.append(.init(L("Fields"), "\(fieldCount)"))
        rows.append(.init(L("Methods"), "\(methodCount)"))
        if !access.isEmpty { rows.append(.init(L("Access"), access.joined(separator: " "))) }
        return rows
    }
}
