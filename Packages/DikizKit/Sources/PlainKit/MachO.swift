import Foundation

/// Code signature facts read from the CodeDirectory (no Security.framework, no validation).
struct CodeSignatureInfo: Equatable {
    var identifier: String?
    var teamID: String?
    var adHoc = false
    var hardenedRuntime = false
}

struct MachOSegment: Equatable {
    var name: String
    var fileSize: UInt64
}

/// Summary of one Mach-O image (a thin file or one slice of a universal file).
struct MachOSlice: Equatable {
    var cpu: String
    var is64: Bool
    var fileType: UInt32
    var platform: String?
    var minOS: String?
    var sdk: String?
    var dylibs: [String] = []
    var installName: String?
    var rpaths: [String] = []
    var uuid: String?
    var hasSignature = false
    var signature: CodeSignatureInfo?
    var encrypted = false
    var segments: [MachOSegment] = []
    /// Load commands ran past the bytes we read or were malformed.
    var truncated = false
}

struct MachOFile: Equatable {
    var universal: Bool
    /// Architectures in file order (universal) or the single one.
    var architectures: [String]
    var slices: [MachOSlice]

    /// Slice shown in detail: arm64e/arm64 (this Mac), else the first.
    var primary: MachOSlice? {
        slices.first { $0.cpu == "arm64e" } ?? slices.first { $0.cpu == "arm64" } ?? slices.first
    }
}

/// Pure-Swift Mach-O reader on SDK layouts (mach-o/loader.h, fat.h, cs_blobs.h).
/// Bounded: at most 8 slices, 4,096 load commands, 1 MB of load commands per slice and
/// 512 KB of signature data. Never follows content anywhere else.
enum MachO {
    typealias Source = (_ offset: UInt64, _ length: Int) -> Data

    static let maxSlices = 8
    static let maxLoadCommandBytes = 1 << 20
    static let maxSignatureBytes = 512 * 1024

    enum Magic { case thin64LE, thin64BE, thin32LE, thin32BE, fat32, fat64, javaClass }

    static func magic(_ r: ByteReader) -> Magic? {
        guard let be = r.u32(0, bigEndian: true) else { return nil }
        switch be {
        case 0xCFFA_EDFE: return .thin64LE
        case 0xFEED_FACF: return .thin64BE
        case 0xCEFA_EDFE: return .thin32LE
        case 0xFEED_FACE: return .thin32BE
        case 0xCAFE_BABF: return .fat64
        case 0xCAFE_BABE:
            // Java class files share the magic: there the next word is (minor << 16 | major),
            // major >= 45; universal files have a handful of slices.
            guard let n = r.u32(4, bigEndian: true) else { return nil }
            return (n > 0 && n <= 20) ? .fat32 : .javaClass
        default: return nil
        }
    }

    static func isMachO(_ head: Data) -> Bool {
        guard let m = magic(ByteReader(head)) else { return false }
        return m != .javaClass
    }

    /// Java class version ("52 (Java 8)") for a CAFEBABE class file.
    static func javaClassVersion(_ r: ByteReader) -> String? {
        guard let major = r.u16(6, bigEndian: true), major >= 45 else { return nil }
        let java = major >= 49 ? "Java \(Int(major) - 44)" : "Java 1.\(Int(major) - 44)"
        return "\(major) (\(java))"
    }

    /// Source over an in-memory buffer (tests, head-only parsing).
    static func memorySource(_ data: Data) -> Source {
        return { offset, length in
            guard offset < UInt64(data.count), length > 0 else { return Data() }
            let start = data.startIndex + Int(offset)
            let end = min(data.endIndex, start + length)
            return Data(data[start..<end])
        }
    }

    static func fileSource(_ url: URL) -> Source {
        return { offset, length in FileSlice.read(url, offset: offset, length: length) }
    }

    static func parse(head: Data, fileSize: Int64, source: Source) -> MachOFile? {
        let r = ByteReader(head)
        guard let m = magic(r) else { return nil }
        switch m {
        case .javaClass:
            return nil
        case .fat32, .fat64:
            guard let n = r.u32(4, bigEndian: true) else { return nil }
            let entrySize = m == .fat64 ? 32 : 20
            var archs: [String] = []
            var slices: [MachOSlice] = []
            for i in 0..<min(Int(n), maxSlices) {
                let at = 8 + i * entrySize
                guard let cpu = r.u32(at, bigEndian: true), let sub = r.u32(at + 4, bigEndian: true) else { break }
                archs.append(cpuName(cpu, sub))
                let offset: UInt64?
                let size: UInt64?
                if m == .fat64 {
                    offset = r.u64(at + 8, bigEndian: true); size = r.u64(at + 16, bigEndian: true)
                } else {
                    offset = r.u32(at + 8, bigEndian: true).map(UInt64.init); size = r.u32(at + 12, bigEndian: true).map(UInt64.init)
                }
                guard let offset, let size, offset < UInt64(max(fileSize, 0)) else { continue }
                if let slice = parseThin(at: offset, size: size, source: source) { slices.append(slice) }
            }
            if archs.isEmpty { return nil }
            return MachOFile(universal: true, architectures: archs, slices: slices)
        default:
            guard let slice = parseThin(at: 0, size: UInt64(max(fileSize, 0)), source: source, head: head) else { return nil }
            return MachOFile(universal: false, architectures: [slice.cpu], slices: [slice])
        }
    }

    /// Parses the image at `offset` (thin header + load commands, then the signature).
    static func parseThin(at offset: UInt64, size: UInt64, source: Source, head: Data? = nil) -> MachOSlice? {
        let first = head ?? source(offset, 32)
        let h = ByteReader(first)
        guard let m = magic(h) else { return nil }
        let be: Bool
        let is64: Bool
        switch m {
        case .thin64LE: be = false; is64 = true
        case .thin64BE: be = true; is64 = true
        case .thin32LE: be = false; is64 = false
        case .thin32BE: be = true; is64 = false
        default: return nil
        }
        guard let cpu = h.u32(4, bigEndian: be), let sub = h.u32(8, bigEndian: be),
              let fileType = h.u32(12, bigEndian: be), let ncmds = h.u32(16, bigEndian: be),
              let sizeofcmds = h.u32(20, bigEndian: be) else { return nil }
        let headerSize = is64 ? 32 : 28
        let wanted = headerSize + min(Int(sizeofcmds), maxLoadCommandBytes)
        let data = first.count >= wanted ? first : source(offset, wanted)
        let r = ByteReader(data)
        var slice = MachOSlice(cpu: cpuName(cpu, sub), is64: is64, fileType: fileType)
        let limit = min(r.count, wanted)
        var off = headerSize
        var signatureRange: (UInt64, Int)?
        for _ in 0..<min(Int(ncmds), 4096) {
            guard let cmd = r.u32(off, bigEndian: be), let cmdSize32 = r.u32(off + 4, bigEndian: be) else { slice.truncated = true; break }
            let cmdSize = Int(cmdSize32)
            guard cmdSize >= 8, off + cmdSize <= limit else { slice.truncated = true; break }
            let end = off + cmdSize
            switch cmd {
            case 0xC, 0x8000_0018, 0x8000_001F, 0x20, 0x8000_0023: // LOAD, WEAK, REEXPORT, LAZY, UPWARD
                if let nameOff = r.u32(off + 8, bigEndian: be), let name = r.cString(off + Int(nameOff), limit: end) {
                    if slice.dylibs.count < 512 { slice.dylibs.append(name) }
                }
            case 0xD: // LC_ID_DYLIB
                if let nameOff = r.u32(off + 8, bigEndian: be) { slice.installName = r.cString(off + Int(nameOff), limit: end) }
            case 0x8000_001C: // LC_RPATH
                if let pathOff = r.u32(off + 8, bigEndian: be), let p = r.cString(off + Int(pathOff), limit: end), slice.rpaths.count < 64 {
                    slice.rpaths.append(p)
                }
            case 0x1B: // LC_UUID
                if off + 24 <= end {
                    let b = r.bytes[(off + 8)..<(off + 24)].map { String(format: "%02X", $0) }
                    slice.uuid = "\(b[0..<4].joined())-\(b[4..<6].joined())-\(b[6..<8].joined())-\(b[8..<10].joined())-\(b[10..<16].joined())"
                }
            case 0x32: // LC_BUILD_VERSION
                if let p = r.u32(off + 8, bigEndian: be), let minos = r.u32(off + 12, bigEndian: be), let sdk = r.u32(off + 16, bigEndian: be) {
                    slice.platform = platformName(p); slice.minOS = version(minos); slice.sdk = version(sdk)
                }
            case 0x24, 0x25, 0x2F, 0x30: // LC_VERSION_MIN_MACOSX/IPHONEOS/TVOS/WATCHOS
                if slice.platform == nil, let v = r.u32(off + 8, bigEndian: be), let sdk = r.u32(off + 12, bigEndian: be) {
                    slice.platform = [0x24: "macOS", 0x25: "iOS", 0x2F: "tvOS", 0x30: "watchOS"][cmd]
                    slice.minOS = version(v); slice.sdk = version(sdk)
                }
            case 0x1D: // LC_CODE_SIGNATURE
                slice.hasSignature = true
                if let dataoff = r.u32(off + 8, bigEndian: be), let datasize = r.u32(off + 12, bigEndian: be) {
                    signatureRange = (UInt64(dataoff), min(Int(datasize), maxSignatureBytes))
                }
            case 0x21, 0x2C: // LC_ENCRYPTION_INFO(_64)
                if let cryptid = r.u32(off + 16, bigEndian: be), cryptid != 0 { slice.encrypted = true }
            case 0x19: // LC_SEGMENT_64
                if let name = r.fixedString(off + 8, length: 16), let fsize = r.u64(off + 48, bigEndian: be), slice.segments.count < 64 {
                    slice.segments.append(MachOSegment(name: name, fileSize: fsize))
                }
            case 0x1: // LC_SEGMENT
                if let name = r.fixedString(off + 8, length: 16), let fsize = r.u32(off + 36, bigEndian: be), slice.segments.count < 64 {
                    slice.segments.append(MachOSegment(name: name, fileSize: UInt64(fsize)))
                }
            default:
                break
            }
            off = end
        }
        if let (dataoff, length) = signatureRange, length > 0, dataoff < size {
            slice.signature = parseSignature(source(offset + dataoff, length))
        }
        return slice
    }

    /// Embedded signature SuperBlob → CodeDirectory identifier, team, flags (all big-endian).
    static func parseSignature(_ data: Data) -> CodeSignatureInfo? {
        let r = ByteReader(data)
        guard r.u32(0, bigEndian: true) == 0xFADE_0CC0, let count = r.u32(8, bigEndian: true) else { return nil }
        for i in 0..<min(Int(count), 64) {
            guard let type = r.u32(12 + i * 8, bigEndian: true), let at32 = r.u32(16 + i * 8, bigEndian: true) else { break }
            guard type == 0 else { continue } // CSSLOT_CODEDIRECTORY
            let at = Int(at32)
            guard r.u32(at, bigEndian: true) == 0xFADE_0C02, let length = r.u32(at + 4, bigEndian: true),
                  let version = r.u32(at + 8, bigEndian: true), let flags = r.u32(at + 12, bigEndian: true),
                  let identOffset = r.u32(at + 20, bigEndian: true) else { return nil }
            let end = at + Int(length)
            var info = CodeSignatureInfo()
            info.identifier = r.cString(at + Int(identOffset), limit: end, maxLength: 256)
            if version >= 0x20200, let teamOffset = r.u32(at + 48, bigEndian: true), teamOffset != 0 {
                info.teamID = r.cString(at + Int(teamOffset), limit: end, maxLength: 64)
            }
            info.adHoc = flags & 0x2 != 0
            info.hardenedRuntime = flags & 0x1_0000 != 0
            return info
        }
        return nil
    }

    static func cpuName(_ type: UInt32, _ subtype: UInt32) -> String {
        let sub = subtype & 0x00FF_FFFF
        switch type {
        case 0x0100_000C: return sub == 2 ? "arm64e" : "arm64"
        case 0x0200_000C: return "arm64_32"
        case 12:
            switch sub {
            case 6: return "armv6"
            case 9: return "armv7"
            case 11: return "armv7s"
            case 12: return "armv7k"
            default: return "arm"
            }
        case 0x0100_0007: return sub == 8 ? "x86_64h" : "x86_64"
        case 7: return "i386"
        case 18: return "ppc"
        case 0x0100_0012: return "ppc64"
        default: return String(format: "cpu 0x%X", type)
        }
    }

    static func platformName(_ p: UInt32) -> String {
        let names: [UInt32: String] = [
            1: "macOS", 2: "iOS", 3: "tvOS", 4: "watchOS", 5: "bridgeOS", 6: "Mac Catalyst",
            7: "iOS Simulator", 8: "tvOS Simulator", 9: "watchOS Simulator", 10: "DriverKit",
            11: "visionOS", 12: "visionOS Simulator",
        ]
        return names[p] ?? "platform \(p)"
    }

    /// X.Y.Z nibble-encoded version (xxxx.yy.zz).
    static func version(_ v: UInt32) -> String {
        let major = v >> 16, minor = (v >> 8) & 0xFF, patch = v & 0xFF
        return patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }

    static func fileTypeName(_ t: UInt32) -> String {
        switch t {
        case 1: return PlainStrings.t("object file")
        case 2: return PlainStrings.t("executable")
        case 3: return PlainStrings.t("fixed VM library")
        case 4: return PlainStrings.t("core dump")
        case 5: return PlainStrings.t("preloaded executable")
        case 6: return PlainStrings.t("dynamic library")
        case 7: return PlainStrings.t("dynamic linker")
        case 8: return PlainStrings.t("bundle (plug-in)")
        case 9: return PlainStrings.t("dynamic library stub")
        case 10: return PlainStrings.t("debug symbols (dSYM)")
        case 11: return PlainStrings.t("kernel extension")
        case 12: return PlainStrings.t("file set")
        default: return PlainStrings.f("type %@", "\(t)")
        }
    }
}
