import Foundation

/// Builds small, fully synthetic binaries for the tests (no compiler, no real programs).
enum SyntheticBinaries {
    struct Writer {
        var bytes: [UInt8] = []
        let bigEndian: Bool
        init(bigEndian: Bool = false) { self.bigEndian = bigEndian }
        mutating func u8(_ v: UInt8) { bytes.append(v) }
        mutating func u16(_ v: UInt16) { bigEndian ? bytes.append(contentsOf: [UInt8(v >> 8), UInt8(v & 0xFF)]) : bytes.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8)]) }
        mutating func u32(_ v: UInt32) {
            let b = (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 0xFF) }
            bytes.append(contentsOf: bigEndian ? b.reversed() : b)
        }
        mutating func u64(_ v: UInt64) {
            let b = (0..<8).map { UInt8((v >> (8 * UInt64($0))) & 0xFF) }
            bytes.append(contentsOf: bigEndian ? b.reversed() : b)
        }
        mutating func string(_ s: String, padTo: Int) {
            var b = Array(s.utf8); b.append(0)
            while b.count % padTo != 0 { b.append(0) }
            bytes.append(contentsOf: b)
        }
        mutating func fixed(_ s: String, _ length: Int) {
            var b = Array(s.utf8.prefix(length)); while b.count < length { b.append(0) }
            bytes.append(contentsOf: b)
        }
        mutating func pad(to count: Int) { while bytes.count < count { bytes.append(0) } }
    }

    static let arm64: UInt32 = 0x0100_000C
    static let x86_64: UInt32 = 0x0100_0007

    /// Mach-O 64-bit little-endian image with typical load commands and a signature blob.
    static func machO(cpu: UInt32 = arm64, subtype: UInt32 = 0, fileType: UInt32 = 2,
                      dylibs: [String] = ["/usr/lib/libSystem.B.dylib", "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"],
                      rpath: String? = "@executable_path/../Frameworks", installName: String? = nil,
                      identifier: String? = "works.example.tool", team: String? = "FAKETEAM01",
                      codeDirectoryFlags: UInt32 = 0x1_0000, minOS: UInt32 = 0x000F_0000, sdk: UInt32 = 0x001A_0200) -> Data {
        var cmds = Writer()
        var ncmds: UInt32 = 0
        // LC_SEGMENT_64 __PAGEZERO and __TEXT
        for (name, size) in [("__PAGEZERO", UInt64(0)), ("__TEXT", UInt64(0x4000))] {
            cmds.u32(0x19); cmds.u32(72); cmds.fixed(name, 16)
            cmds.u64(0); cmds.u64(size); cmds.u64(0); cmds.u64(size); cmds.u32(5); cmds.u32(5); cmds.u32(0); cmds.u32(0)
            ncmds += 1
        }
        // LC_UUID
        cmds.u32(0x1B); cmds.u32(24); cmds.bytes.append(contentsOf: (0..<16).map { UInt8(0x10 + $0) }); ncmds += 1
        // LC_BUILD_VERSION (macOS)
        cmds.u32(0x32); cmds.u32(24); cmds.u32(1); cmds.u32(minOS); cmds.u32(sdk); cmds.u32(0); ncmds += 1
        if let installName {
            var c = Writer(); c.string(installName, padTo: 8)
            cmds.u32(0xD); cmds.u32(UInt32(24 + c.bytes.count)); cmds.u32(24); cmds.u32(2); cmds.u32(0x10000); cmds.u32(0x10000)
            cmds.bytes.append(contentsOf: c.bytes); ncmds += 1
        }
        for d in dylibs {
            var c = Writer(); c.string(d, padTo: 8)
            cmds.u32(0xC); cmds.u32(UInt32(24 + c.bytes.count)); cmds.u32(24); cmds.u32(2); cmds.u32(0x10000); cmds.u32(0x10000)
            cmds.bytes.append(contentsOf: c.bytes); ncmds += 1
        }
        if let rpath {
            var c = Writer(); c.string(rpath, padTo: 8)
            cmds.u32(0x8000_001C); cmds.u32(UInt32(12 + c.bytes.count)); cmds.u32(12)
            cmds.bytes.append(contentsOf: c.bytes); ncmds += 1
        }
        // Signature blob after the load commands.
        var blob = Writer(bigEndian: true)
        if let identifier {
            var cd = Writer(bigEndian: true)
            var strings = Writer(bigEndian: true)
            strings.string(identifier, padTo: 1)
            let teamOffset = team != nil ? UInt32(52 + strings.bytes.count) : 0
            if let team { strings.string(team, padTo: 1) }
            cd.u32(0xFADE_0C02); cd.u32(UInt32(52 + strings.bytes.count)); cd.u32(0x20200); cd.u32(codeDirectoryFlags)
            cd.u32(0); cd.u32(52); cd.u32(0); cd.u32(0); cd.u32(0); cd.u8(32); cd.u8(2); cd.u8(0); cd.u8(12)
            cd.u32(0); cd.u32(0); cd.u32(teamOffset)
            cd.bytes.append(contentsOf: strings.bytes)
            blob.u32(0xFADE_0CC0); blob.u32(UInt32(20 + cd.bytes.count)); blob.u32(1); blob.u32(0); blob.u32(20)
            blob.bytes.append(contentsOf: cd.bytes)
        }
        let headerSize = 32
        let sigCmdSize = identifier != nil ? 16 : 0
        let cmdsEnd = headerSize + cmds.bytes.count + sigCmdSize
        let sigOffset = (cmdsEnd + 15) / 16 * 16
        if identifier != nil {
            cmds.u32(0x1D); cmds.u32(16); cmds.u32(UInt32(sigOffset)); cmds.u32(UInt32(blob.bytes.count)); ncmds += 1
        }
        var out = Writer()
        out.u32(0xFEED_FACF); out.u32(cpu); out.u32(subtype); out.u32(fileType)
        out.u32(ncmds); out.u32(UInt32(cmds.bytes.count)); out.u32(0x0020_0085); out.u32(0)
        out.bytes.append(contentsOf: cmds.bytes)
        out.pad(to: sigOffset)
        out.bytes.append(contentsOf: blob.bytes)
        return Data(out.bytes)
    }

    /// Universal (fat) file with an x86_64 and an arm64 slice at 4 KB alignment.
    static func universal() -> Data {
        let a = machO(cpu: x86_64, subtype: 3, identifier: "works.example.fat", team: nil, codeDirectoryFlags: 0x2)
        let b = machO(cpu: arm64, identifier: "works.example.fat", team: nil, codeDirectoryFlags: 0x2)
        var w = Writer(bigEndian: true)
        w.u32(0xCAFE_BABE); w.u32(2)
        w.u32(x86_64); w.u32(3); w.u32(0x1000); w.u32(UInt32(a.count)); w.u32(12)
        w.u32(arm64); w.u32(0); w.u32(0x2000); w.u32(UInt32(b.count)); w.u32(14)
        w.pad(to: 0x1000); w.bytes.append(contentsOf: a)
        w.pad(to: 0x2000); w.bytes.append(contentsOf: b)
        return Data(w.bytes)
    }

    /// 32-bit big-endian (PowerPC-era) executable without a signature.
    static func machO32BE() -> Data {
        var w = Writer(bigEndian: true)
        w.u32(0xFEED_FACE); w.u32(18); w.u32(0); w.u32(2); w.u32(2); w.u32(24); w.u32(0)
        w.u32(0x24); w.u32(16); w.u32(0x000A_0400); w.u32(0x000A_0400) // LC_VERSION_MIN_MACOSX 10.4
        w.u32(0x1B); w.u32(8) // truncated-looking but valid size-8 command (no UUID payload)
        return Data(w.bytes)
    }

    static func javaClass(major: UInt16 = 52) -> Data {
        var w = Writer(bigEndian: true)
        w.u32(0xCAFE_BABE); w.u16(0); w.u16(major); w.u16(10)
        w.pad(to: 64)
        return Data(w.bytes)
    }

    static func elf(machine: UInt16 = 0xB7, type: UInt16 = 3) -> Data {
        var w = Writer()
        w.bytes.append(contentsOf: [0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0]); w.pad(to: 16)
        w.u16(type); w.u16(machine); w.u32(1); w.pad(to: 64)
        return Data(w.bytes)
    }

    /// ET_DYN file with one LOAD segment and, optionally, an interpreter (PIE) or a dynamic section
    /// with DT_FLAGS_1 (`flags1`, DF_1_PIE = 0x08000000). `dynamicOffset` places that section.
    static func elfDynamic(is64: Bool = true, bigEndian: Bool = false, interpreter: Bool = false, flags1: UInt32? = nil, dynamicOffset: Int = 0x400) -> Data {
        var w = Writer(bigEndian: bigEndian)
        func word(_ v: Int) { is64 ? w.u64(UInt64(v)) : w.u32(UInt32(v)) }
        let headerSize = is64 ? 64 : 52, entrySize = is64 ? 56 : 32
        var segments: [(type: UInt32, offset: Int, size: Int)] = [(1, 0, 0x200)]
        if interpreter { segments.append((3, 0x300, 28)) }
        if flags1 != nil { segments.append((2, dynamicOffset, 3 * 2 * (is64 ? 8 : 4))) }
        w.bytes.append(contentsOf: [0x7F, 0x45, 0x4C, 0x46, is64 ? 2 : 1, bigEndian ? 2 : 1, 1, 0]); w.pad(to: 16)
        w.u16(3); w.u16(0x3E); w.u32(1)
        word(0x1000); word(headerSize); word(0) // entry, program headers, section headers
        w.u32(0); w.u16(UInt16(headerSize)); w.u16(UInt16(entrySize)); w.u16(UInt16(segments.count)); w.u16(0); w.u16(0); w.u16(0)
        for s in segments {
            w.u32(s.type)
            if is64 { w.u32(4) }
            word(s.offset); word(s.offset); word(s.offset); word(s.size); word(s.size)
            if !is64 { w.u32(4) }
            word(8)
        }
        w.pad(to: 0x300); w.bytes.append(contentsOf: Array("/lib64/ld-linux-x86-64.so.2".utf8) + [0])
        if let flags1 {
            w.pad(to: dynamicOffset)
            word(0x15); word(0); word(0x6FFF_FFFB); word(Int(flags1)); word(0); word(0) // DT_DEBUG, DT_FLAGS_1, DT_NULL
        }
        w.pad(to: 0x600)
        return Data(w.bytes)
    }

    /// Self-extracting installer: shell text of about `textBytes`, then compressed-looking data.
    static func selfExtracting(textBytes: Int, payloadBytes: Int) -> (data: Data, textLength: Int) {
        var text = "#!/bin/sh\n# synthetic installer\n"
        while text.utf8.count < textBytes { text += "echo \"unpacking step \(text.utf8.count)\" >&2\n" }
        var rng = SplitMix(seed: 7)
        return (Data(text.utf8) + Data((0..<payloadBytes).map { _ in UInt8(truncatingIfNeeded: rng.nextUInt64()) }), text.utf8.count)
    }

    static func pe(machine: UInt16 = 0xAA64, dll: Bool = true) -> Data {
        var w = Writer()
        w.bytes.append(contentsOf: Array("MZ".utf8)); w.pad(to: 0x3C); w.u32(0x80); w.pad(to: 0x80)
        w.bytes.append(contentsOf: Array("PE".utf8)); w.u16(0)
        w.u16(machine); w.u16(3); w.u32(0); w.u32(0); w.u32(0); w.u16(240); w.u16(dll ? 0x2022 : 0x0022)
        w.u16(0x20B); w.pad(to: 0x80 + 24 + 68); w.u16(3); w.pad(to: 0x200)
        return Data(w.bytes)
    }

    /// Deterministic "random" binary with NUL bytes (hex dump fixtures).
    static func blob(count: Int, seed: UInt64 = 42) -> Data {
        var rng = SplitMix(seed: seed)
        return Data((0..<count).map { i in i % 7 == 0 ? 0 : UInt8(truncatingIfNeeded: rng.nextUInt64()) })
    }
}

/// Deterministic RNG for fuzz loops (SplitMix64).
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func next(_ upper: Int) -> Int { upper <= 0 ? 0 : Int(nextUInt64() % UInt64(upper)) }
}
