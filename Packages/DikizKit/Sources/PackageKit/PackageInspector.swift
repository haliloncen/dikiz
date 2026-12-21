import ContainerCore
import Core
import Foundation

/// Picks the inspector for a path: by content first (magic bytes), then by extension.
/// Public so other modules can route a file here (e.g. extensionless Mach-O executables from the
/// Plain preview): `PackageInspector.canInspectBinary(_:)` + `PackagePreview.makeView`.
public enum PackageInspector {
    /// True when the first bytes are a Mach-O, ELF, PE, Java class, static library or wasm module.
    public static func canInspectBinary(_ url: URL) -> Bool {
        guard let head = try? FileWindow(resolve(url)).head(64) else { return false }
        return MachOFile.sniff(head) || ELFInfo.sniff(head) || JavaClass.sniff(head) || ArArchive.sniff(head)
            || WasmModule.sniff(head) || (PEInfo.sniff(head) && url.pathExtension.lowercased() != "com")
    }

    /// Finder may hand us the link itself (Safari.app and Homebrew libraries are links): follow it
    /// once, here. Links found inside a bundle are not followed by the readers.
    static func resolve(_ url: URL) -> URL {
        let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        return isLink ? url.resolvingSymlinksInPath() : url
    }

    public static func inspect(url: URL) throws -> Inspection {
        let target = resolve(url)
        // The name the user sees decides the type; a link without an extension takes the target's.
        let ext = (url.pathExtension.isEmpty ? target : url).pathExtension.lowercased()
        var i = FileReading.isDirectory(target) ? try inspectDirectory(target, ext: ext) : try inspectFile(target, ext: ext)
        if target != url {              // titles taken from the file name keep the name the user sees
            for name in [{ (u: URL) in u.lastPathComponent }, { $0.deletingPathExtension().lastPathComponent }] where i.report.title == name(target) {
                i.report.title = name(url)
                break
            }
        }
        return i
    }

    static func inspectDirectory(_ url: URL, ext: String) throws -> Inspection {
        switch ext {
        case "app", "appex", "framework", "bundle", "plugin", "kext", "xpc", "prefpane", "qlgenerator", "mdimporter", "saver":
            return try AppleInspector.inspectBundle(url: url, ext: ext)
        case "xcarchive": return try AppleInspector.inspectXcarchive(url: url)
        case "dsym": return try AppleInspector.inspectDSYM(url: url)
        case "xcodeproj": return try DevInspector.inspectXcodeProject(url: url)
        case "xcworkspace": return try DevInspector.inspectWorkspace(url: url)
        case "utm": return try VMInspector.inspectUTM(url: url)
        case "vmwarevm": return try VMInspector.inspectVMware(url: url)
        case "pvm": return try VMInspector.inspectParallels(url: url)
        case "pkpass": return try PassInspector.inspect(url: url)
        case "sparsebundle": return try DiskImageInspector.inspect(url: url)
        case "pkg", "mpkg": return try PkgInspector.inspectBundlePackage(url: url)
        default:
            if AppleInspector.layout(of: url).infoURL != nil { return try AppleInspector.inspectBundle(url: url, ext: ext) }
            throw ParseError.unsupported("directory .\(ext)")
        }
    }

    static func inspectFile(_ url: URL, ext: String) throws -> Inspection {
        let w = try FileWindow(url)
        let head = try w.head(4096)
        if XarArchive.sniff(head) { return try PkgInspector.inspect(url: url) }
        if JavaClass.sniff(head) { return try DevInspector.inspectClass(url: url) }
        let name = url.lastPathComponent
        if MachOFile.sniff(head) { return Inspection(report: try MachOFile.read(window: w).report(fileName: name, size: w.size)) }
        if ELFInfo.sniff(head) { return Inspection(report: try ELFInfo.parse(try PagedReader(w)).report(fileName: name, size: w.size)) }
        if ArArchive.sniff(head) { return Inspection(report: try ArArchive.parse(try PagedReader(w)).report(fileName: name, size: w.size)) }
        if WasmModule.sniff(head) { return try DevInspector.inspectWasm(url: url) }
        if PEInfo.sniff(head), ["exe", "dll", "sys", "efi", "scr", "ocx"].contains(ext) || (try? ByteReader(head).u32le(0x3C)).map({ $0 < 4096 }) == true {
            return Inspection(report: try PEInfo.parse(try PagedReader(w)).report(fileName: name, size: w.size))
        }
        if ByteReader(head).hasPrefix([0x50, 0x4B, 0x03, 0x04]) || ByteReader(head).hasPrefix([0x50, 0x4B, 0x05, 0x06]) {
            return try zipBased(url, ext: ext)
        }
        if Tar.sniff(head) || ext == "ova" { return try VMInspector.inspectOVA(url: url) }
        switch ext {
        case "pbxproj": return try DevInspector.inspectXcodeProject(url: url)
        case "ovf": return try VMInspector.inspectOVF(url: url)
        case "wat": return try DevInspector.inspectWat(url: url)
        case "dmg", "iso", "img", "cdr", "toast", "sparseimage": return try DiskImageInspector.inspect(url: url)
        default: break
        }
        // Unknown extension: try disk-image signatures before giving up.
        if w.size >= 512, let tail = try? w.tail(512), ByteReader(tail).hasPrefix(Array("koly".utf8)) { return try DiskImageInspector.inspect(url: url) }
        throw ParseError.unsupported("content of .\(ext)")
    }

    /// Zip containers: decided by content (names in the central directory), not by extension.
    static func zipBased(_ url: URL, ext: String) throws -> Inspection {
        let zip = try ZipArchive(url: url)
        let names = Set(zip.entries.map(\.name))
        if names.contains("pass.json") { return try PassInspector.inspect(url: url) }
        if names.contains("AndroidManifest.xml") { return try AndroidInspector.inspectAPK(url: url) }
        if names.contains("base/manifest/AndroidManifest.xml") { return try AndroidInspector.inspectAAB(url: url) }
        if names.contains("manifest.json"), names.contains(where: { $0.hasSuffix(".apk") }) { return try AndroidInspector.inspectXAPK(url: url) }
        if names.contains(where: { $0.hasPrefix("Payload/") && $0.hasSuffix(".app/Info.plist") }) { return try AppleInspector.inspectIPA(url: url) }
        if ext == "jar" || names.contains("META-INF/MANIFEST.MF") { return try DevInspector.inspectJar(url: url) }
        throw ParseError.unsupported("zip content")
    }

    /// Card shown when a file is ours by name but cannot be parsed (truncated, damaged, unknown
    /// variant): basic facts plus the reason, instead of Quick Look's generic icon.
    static func fallback(url: URL, error: Error) -> Inspection {
        let target = resolve(url)
        var rep = Report(kind: url.pathExtension.isEmpty ? L("unknown") : ".\(url.pathExtension.lowercased())", title: url.lastPathComponent)
        rep.warnings.append(L("Content could not be read completely."))
        var s = Report.Section(L("Summary"))
        if let w = try? FileWindow(target) {
            s.rows.append(.init(L("File size"), Fmt.bytesExact(w.size)))
            if let head = try? w.head(16), !head.isEmpty { s.rows.append(.init("Magic", Fmt.hexBytes(head, max: 16))) }
        }
        let (sentence, detail) = explain(error, target)
        s.rows.append(.init(L("Problems"), sentence))
        if let detail { s.rows.append(.init(L("Details"), Fmt.clean(detail, max: 160))) }
        rep.add(s)
        return Inspection(report: rep)
    }

    /// Why a file could not be shown: a localised sentence, plus the technical text as a detail.
    static func explain(_ error: Error, _ url: URL) -> (String, String?) {
        if !FileManager.default.fileExists(atPath: url.path) { return (L("The file or the target of the link was not found."), nil) }
        if !FileManager.default.isReadableFile(atPath: url.path) { return (L("No permission to read the file."), nil) }
        switch error {
        case let e as ParseError: return (e.sentence, e.description)
        case ZipArchive.ZipError.truncated, ZipArchive.ZipError.notZip: return (ParseError.truncated.sentence, "zip: \(error)")
        case ZipArchive.ZipError.encrypted: return (L("The content is encrypted."), "zip")
        case ZipArchive.ZipError.unsupportedMethod: return (ParseError.unsupported("").sentence, "zip: \(error)")
        case ZipArchive.ZipError.tooLarge, ZipArchive.ZipError.suspiciousRatio: return (ParseError.tooLarge("").sentence, "zip: \(error)")
        default: return (ParseError.invalid("").sentence, "\(type(of: error))")
        }
    }
}
