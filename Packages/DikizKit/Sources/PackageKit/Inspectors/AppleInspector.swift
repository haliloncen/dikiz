import AppKit
import ContainerCore
import CoreGraphics
import Foundation
import Security

/// iOS apps (.ipa), macOS bundles (.app, .appex, .framework, .bundle, .plugin, .kext),
/// Xcode archives and dSYM bundles.
enum AppleInspector {
    // MARK: - Info.plist summary shared by every bundle kind

    /// Entries of a list that is shown in one row (device families, platforms, architectures).
    static let maxShortList = 20

    static func infoRows(_ info: [String: Any]) -> [Report.Row] {
        var rows: [Report.Row] = []
        func s(_ k: String) -> String? { info[k].map { Fmt.clean(Plist.summary($0)) } }
        if let id = s("CFBundleIdentifier") { rows.append(.init(L("Bundle ID"), id)) }
        let version = [s("CFBundleShortVersionString"), s("CFBundleVersion").map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        if !version.isEmpty { rows.append(.init(L("Version"), version)) }
        if let v = s("MinimumOSVersion") ?? s("LSMinimumSystemVersion") { rows.append(.init(L("Minimum OS"), v)) }
        if let fam = info["UIDeviceFamily"] as? [Any] {
            let names = fam.prefix(maxShortList).compactMap { ($0 as? NSNumber)?.intValue }.map { [1: "iPhone", 2: "iPad", 3: "Apple TV", 4: "Apple Watch", 6: "Mac", 7: "Apple Vision"][$0] ?? "\($0)" }
            rows.append(.init(L("Devices"), names.joined(separator: ", ")))
        }
        if let p = s("CFBundlePackageType") { rows.append(.init(L("Type"), p)) }
        if let c = s("LSApplicationCategoryType") { rows.append(.init(L("Category"), c.replacingOccurrences(of: "public.app-category.", with: ""))) }
        if let c = s("NSHumanReadableCopyright") { rows.append(.init(L("Copyright"), c)) }
        if let sdk = s("DTSDKName") { rows.append(.init("SDK", sdk + (s("DTXcode").map { " · Xcode \(xcodeVersion($0))" } ?? ""))) }
        if let ext = info["NSExtension"] as? [String: Any], let point = ext["NSExtensionPointIdentifier"] as? String {
            rows.append(.init(L("Extension point"), Fmt.clean(point)))
        }
        if let feed = s("SUFeedURL") { rows.append(.init(L("Update feed"), feed)) }
        return rows
    }

    /// DTXcode "1640" -> "16.4", "0941" -> "9.4.1".
    static func xcodeVersion(_ s: String) -> String {
        guard s.count == 4, let n = Int(s) else { return s }
        return "\(n / 100).\(n / 10 % 10)" + (n % 10 == 0 ? "" : ".\(n % 10)")
    }

    static func privacySection(_ info: [String: Any]) -> Report.Section {
        let keys = cappedList(info.keys.filter { $0.hasPrefix("NS") && $0.hasSuffix("UsageDescription") }.sorted()) {
            "\($0.dropFirst(2).dropLast("UsageDescription".count)): \(Fmt.clean(Plist.summary(info[$0]!), max: 160))"
        }
        return Report.Section(L("Privacy usage strings"), items: keys.items, moreItems: keys.more)
    }

    /// A binary plist can hold one list many times, so the lists are counted and only read as far as
    /// they are shown.
    static func urlSchemeSection(_ info: [String: Any]) -> Report.Section {
        var s = Report.Section(L("URL schemes"))
        for type in info["CFBundleURLTypes"] as? NSArray ?? [] {
            guard let schemes = (type as? NSDictionary)?["CFBundleURLSchemes"] as? NSArray else { continue }
            let shown = min(schemes.count, Caps.listItems - s.items.count)
            s.items += (0..<shown).compactMap { schemes[$0] as? String }.map { Fmt.clean($0) }
            s.moreItems += schemes.count - shown
        }
        return s
    }

    static func displayName(_ info: [String: Any], fallback: String) -> String {
        Fmt.clean((info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? fallback)
    }

    // MARK: - IPA

    static func inspectIPA(url: URL) throws -> Inspection {
        let zip = try ZipArchive(url: url)
        let infoEntry = zip.entries.first { e in
            let parts = e.name.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }
        guard let infoEntry else { throw ParseError.invalid("ipa without Payload/*.app/Info.plist") }
        let appDir = String(infoEntry.name.dropLast("Info.plist".count))
        guard let info = Plist.dict(try zip.data(for: infoEntry, maxBytes: 4 * 1024 * 1024)) else { throw ParseError.invalid("Info.plist") }
        let name = displayName(info, fallback: url.deletingPathExtension().lastPathComponent)
        let version = [(info["CFBundleShortVersionString"] as? String), (info["CFBundleVersion"] as? String).map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        var rep = Report(kind: L("iOS app"), title: name,
                         subtitle: [version, info["CFBundleIdentifier"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.map { Fmt.clean($0) }.joined(separator: " · "))
        var summary = Report.Section(L("Summary"), rows: infoRows(info))
        if let caps = info["UIRequiredDeviceCapabilities"] { summary.rows.append(.init(L("Required capabilities"), Plist.summary(caps))) }
        let total = zip.entries.reduce(UInt64(0)) { satAdd($0, $1.uncompressedSize) }
        summary.rows.append(.init(L("Size"), "\(Fmt.bytes(total)) (\(L("File size").lowercased()) \(Fmt.bytes((try? FileWindow(url).size) ?? 0)))"))
        // Executable. Over the cap only its beginning is unpacked: enough for the architectures,
        // not for the signature and entitlements at its end.
        var binary: MachOFile?
        if let exe = info["CFBundleExecutable"] as? String, let e = zip.entry(named: appDir + exe) {
            let whole = e.uncompressedSize <= UInt64(Caps.ipaExecutableBytes)
            let d = whole ? try? zip.data(for: e, maxBytes: Caps.ipaExecutableBytes) : try? zipPrefix(url, e, maxBytes: 4 * 1024 * 1024)
            binary = d.flatMap { try? MachOFile.read(data: $0) }
            if !whole {
                rep.partial(L("The executable is very large; its signature and entitlements were not read."), detail: Fmt.bytes(e.uncompressedSize))
            } else if binary == nil {
                rep.partial(L("The executable could not be read."))
            }
        }
        if let b = binary {
            summary.rows.append(.init(L("Architectures"), b.slices.map(\.cpu).joined(separator: ", ")))
            if b.primary.encrypted { summary.rows.append(.init(L("Encrypted"), L("yes") + " (FairPlay)")) }
        }
        rep.add(summary)
        // Provisioning profile.
        if let pe = zip.entry(named: appDir + "embedded.mobileprovision"), let d = try? zip.data(for: pe, maxBytes: 1024 * 1024) {
            rep.add(profileSection(d))
        }
        if let cs = binary?.primary.codeSignature {
            rep.add(Report.Section(L("Code signature"), rows: cs.rows(isMac: false)))
            rep.add(Report.Section(L("Entitlements"), items: cs.entitlements))
        }
        rep.add(urlSchemeSection(info))
        rep.add(privacySection(info))
        let embedded = Set(zip.entries.compactMap { e -> String? in
            guard e.name.hasPrefix(appDir) else { return nil }
            let rest = e.name.dropFirst(appDir.count).split(separator: "/", maxSplits: 2)
            guard rest.count >= 2, ["PlugIns", "Frameworks", "Extensions", "Watch", "AppClips"].contains(String(rest[0])) else { return nil }
            return "\(rest[0])/\(rest[1])"
        }).sorted()
        let extensions = cappedList(embedded.filter { !$0.hasPrefix("Frameworks/") })
        rep.add(Report.Section(L("Embedded extensions"), items: extensions.items, moreItems: extensions.more))
        let frameworks = cappedList(embedded.filter { $0.hasPrefix("Frameworks/") }) { String($0.dropFirst("Frameworks/".count)) }
        rep.add(Report.Section(L("Embedded frameworks"), items: frameworks.items, moreItems: frameworks.more))
        let icon = iosIcon(info: info, names: zip.entries.map(\.name), appDir: appDir) { path in
            zip.entry(named: path).flatMap { try? zip.data(for: $0, maxBytes: 4 * 1024 * 1024) }
        } ?? zip.entry(named: "iTunesArtwork").flatMap { try? zip.data(for: $0, maxBytes: 8 * 1024 * 1024) }.flatMap { Images.decode($0, maxPixel: 512) }
        return Inspection(report: rep, icon: icon)
    }

    /// First `maxBytes` of a zip member (`ZipArchive` unpacks whole members only).
    static func zipPrefix(_ url: URL, _ e: ZipArchive.Entry, maxBytes: Int) throws -> Data {
        let w = try FileWindow(url)
        let h = ByteReader(try w.read(at: e.localHeaderOffset, count: 30))
        guard try h.u32le(0) == 0x0403_4B50, !e.isEncrypted else { throw ParseError.invalid("zip local header") }
        let start = e.localHeaderOffset + 30 + UInt64(try h.u16le(26)) + UInt64(try h.u16le(28))
        let raw = try w.read(at: start, count: Int(min(e.compressedSize, UInt64(maxBytes))))
        switch e.method {
        case 0: return raw
        case 8: return try Decompress.rawDeflate(raw, maxOutput: maxBytes)
        default: throw ParseError.unsupported("zip method \(e.method)")
        }
    }

    /// iOS icon: CFBundleIcons -> CFBundleIconFiles -> AppIcon*.png; largest file wins.
    static func iosIcon(info: [String: Any], names: [String], appDir: String, read: (String) -> Data?) -> CGImage? {
        for path in iosIconCandidates(names: names, appDir: appDir, bases: iconNames(info)).prefix(Caps.iconCandidates) {
            if let d = read(path), let img = Images.decode(d, maxPixel: 512) { return img }
        }
        return nil
    }

    /// Beginnings of the icon file names an Info.plist mentions, each once, and "AppIcon".
    static func iconNames(_ info: [String: Any]) -> [String] {
        var names: [String] = []
        var seen: Set<String> = ["AppIcon"]
        func add(_ value: Any?) {
            for case let name as NSString in value as? NSArray ?? [value as Any] where names.count < Caps.iconNames - 1 && name.length <= Int(NAME_MAX) {
                let name = name as String
                if seen.insert(name).inserted { names.append(name) }
            }
        }
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let primary = (info[key] as? NSDictionary)?["CFBundlePrimaryIcon"] as? NSDictionary
            add(primary?["CFBundleIconFiles"])
            add(primary?["CFBundleIconName"])
        }
        add(info["CFBundleIconFiles"])
        add(info["CFBundleIconFile"])
        return names + ["AppIcon"]
    }

    /// Icon files directly in the app folder, each once with its best score, largest first.
    static func iosIconCandidates(names: [String], appDir: String, bases: [String]) -> [String] {
        var candidates: [(path: String, score: Int)] = []
        var seen = Set<String>()
        for p in names where p.hasPrefix(appDir) && p.utf8.count - appDir.utf8.count <= Int(NAME_MAX) {
            let file = p.dropFirst(appDir.count)
            guard !file.contains("/"), file.lowercased().hasSuffix(".png") else { continue }
            let scale = file.contains("@3x") ? 3 : (file.contains("@2x") ? 2 : 1)
            let points = bases.lazy.filter { file.hasPrefix($0) }.map { base in
                min(max(Int(file.dropFirst(base.count).prefix { $0.isNumber }) ?? 0, 1), 1_000_000)
            }.max()
            if let points, seen.insert(p).inserted { candidates.append((p, scale * points * 10 + scale)) }
        }
        return candidates.sorted { $0.score > $1.score }.map(\.path)
    }

    static func profileSection(_ der: Data) -> Report.Section {
        var s = Report.Section(L("Provisioning profile"))
        guard let cms = CMSInfo.decode(der), let content = cms.content, let p = Plist.dict(content) else {
            s.rows = [.init(L("Format"), "CMS (unreadable)")]
            return s
        }
        if let n = p["Name"] as? String { s.rows.append(.init(L("Name"), Fmt.clean(n))) }
        let team = [(p["TeamName"] as? String), (p["TeamIdentifier"] as? [String])?.first].compactMap { $0 }.map { Fmt.clean($0) }
        if !team.isEmpty { s.rows.append(.init(L("Team"), team.joined(separator: " · "))) }
        let ents = p["Entitlements"] as? [String: Any] ?? [:]
        let devices = (p["ProvisionedDevices"] as? [Any])?.count
        let type: String
        if (p["ProvisionsAllDevices"] as? Bool) == true { type = L("Enterprise") }
        else if devices != nil { type = (ents["get-task-allow"] as? Bool) == true ? L("Development") : L("Ad Hoc") }
        else { type = L("App Store") }
        s.rows.append(.init(L("Profile type"), type))
        if let devices { s.rows.append(.init(L("Provisioned devices"), "\(devices)")) }
        if let exp = p["ExpirationDate"] as? Date {
            s.rows.append(.init(L("Expires"), Fmt.date(exp) + (exp < Date() ? " (\(L("expired")))" : "")))
        }
        if let platforms = p["Platform"] as? [String] { s.rows.append(.init(L("Platforms"), platforms.prefix(maxShortList).joined(separator: ", "))) }
        if let signer = cms.signer { s.rows += [.init(L("Signed by"), signer.line), .init(L("Signature check"), L("signer as stated in the file, not verified"))] }
        s.items = Entitlements.lines(ents)
        return s
    }

    // MARK: - Bundles on disk

    /// What the code runs on, from the binary (simulators count as their platform) or Info.plist.
    enum Platform {
        case macOS, iOS, tvOS, watchOS, visionOS

        init?(binary: MachOFile?, info: [String: Any]) {
            let names = [binary?.primary.platform, (info["CFBundleSupportedPlatforms"] as? [String])?.first, info["DTPlatformName"] as? String]
            let table: [(String, Platform)] = [("mac", .macOS), ("driverkit", .macOS), ("ios", .iOS), ("iphone", .iOS), ("tvos", .tvOS), ("appletv", .tvOS),
                                               ("watch", .watchOS), ("visionos", .visionOS), ("xr", .visionOS)]
            for name in names.compactMap({ $0?.lowercased() }) {
                if let hit = table.first(where: { name.hasPrefix($0.0) }) { self = hit.1; return }
            }
            return nil
        }

        var appKind: String {
            switch self {
            case .macOS: return L("macOS app")
            case .iOS: return L("iOS app")
            case .tvOS: return L("tvOS app")
            case .watchOS: return L("watchOS app")
            case .visionOS: return L("visionOS app")
            }
        }
    }

    struct BundleLayout {
        var infoURL: URL?
        var executableURL: URL?
        var resources: URL
        var contents: URL
        /// Info.plist next to the executable: the layout of iOS, tvOS, watchOS and visionOS bundles.
        var isFlat = false
    }

    static func layout(of url: URL) -> BundleLayout {
        let fm = FileManager.default
        let contents = url.appendingPathComponent("Contents")
        if fm.fileExists(atPath: contents.appendingPathComponent("Info.plist").path) {
            return BundleLayout(infoURL: contents.appendingPathComponent("Info.plist"), executableURL: nil,
                                resources: contents.appendingPathComponent("Resources"), contents: contents)
        }
        for candidate in ["Versions/Current/Resources/Info.plist", "Resources/Info.plist", "Info.plist"] {
            let u = url.appendingPathComponent(candidate)
            if fm.fileExists(atPath: u.path) {
                return BundleLayout(infoURL: u, executableURL: nil, resources: u.deletingLastPathComponent(), contents: url,
                                    isFlat: candidate == "Info.plist")
            }
        }
        return BundleLayout(infoURL: nil, executableURL: nil, resources: contents.appendingPathComponent("Resources"), contents: contents)
    }

    static func executable(of url: URL, layout: BundleLayout, info: [String: Any]) -> URL? {
        guard let exe = info["CFBundleExecutable"] as? String, !exe.contains("/") else { return nil }
        let fm = FileManager.default
        for c in [layout.contents.appendingPathComponent("MacOS/\(exe)"), url.appendingPathComponent("Versions/Current/\(exe)"),
                  url.appendingPathComponent(exe)] where fm.fileExists(atPath: c.path) {
            return c
        }
        return nil
    }

    static func bundleKind(_ ext: String, _ platform: Platform) -> String {
        switch ext.lowercased() {
        case "app": return platform.appKind
        case "appex": return L("App extension")
        case "framework": return L("Framework")
        case "plugin", "qlgenerator", "mdimporter": return L("Plug-in")
        case "kext": return L("Kernel extension")
        default: return L("Bundle")
        }
    }

    static func inspectBundle(url: URL, ext: String? = nil) throws -> Inspection {
        let lay = layout(of: url)
        let info = lay.infoURL.flatMap { Plist.dict(at: $0) } ?? [:]
        let exeURL = executable(of: url, layout: lay, info: info)
        let binary = exeURL.flatMap { try? MachOFile.read($0) }
        let platform = Platform(binary: binary, info: info) ?? (lay.isFlat && (ext ?? url.pathExtension).lowercased() == "app" ? .iOS : .macOS)
        var rep = Report(kind: bundleKind(ext ?? url.pathExtension, platform), title: displayName(info, fallback: url.deletingPathExtension().lastPathComponent))
        if info.isEmpty { rep.partial(L("Info.plist is missing or damaged.")) }
        let version = [(info["CFBundleShortVersionString"] as? String), (info["CFBundleVersion"] as? String).map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        rep.subtitle = [version, info["CFBundleIdentifier"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.map { Fmt.clean($0) }.joined(separator: " · ")
        var summary = Report.Section(L("Summary"), rows: infoRows(info))
        if let b = binary {
            summary.rows.append(.init(L("Architectures"), b.slices.map(\.cpu).joined(separator: ", ")))
            if let p = b.primary.platform, let m = b.primary.minOS { summary.rows.append(.init(L("Platform"), "\(p) \(m)+")) }
            if b.primary.archive != nil { summary.rows.append(.init(L("File type"), b.primary.fileType)) }
            for s in b.slices { if let p = s.problem { rep.partial(L("An architecture could not be read."), detail: "\(s.cpu): \(p)") } }
        } else if exeURL != nil {
            rep.partial(L("The executable could not be read."))
        }
        summary.rows.append(.init(L("Size"), Fmt.folder(directorySize(url))))
        rep.add(summary)
        rep.add(signatureSection(url: url, fallback: binary?.primary.codeSignature, isMac: platform == .macOS))
        if let ents = staticCodeEntitlements(url) ?? binary?.primary.codeSignature?.entitlements, !ents.isEmpty {
            rep.add(Report.Section(L("Entitlements"), items: ents))
        }
        let fm = FileManager.default
        func list(_ sub: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: lay.contents.appendingPathComponent(sub).path)) ?? [])
                .filter { !$0.hasPrefix(".") }.sorted().prefix(200).map { Fmt.clean($0) }
        }
        let plugins = list("PlugIns").map { name -> String in
            let pinfo = Plist.dict(at: lay.contents.appendingPathComponent("PlugIns/\(name)/Contents/Info.plist")) ?? [:]
            let point = (pinfo["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String
            return point.map { "\(name)  (\(Fmt.clean($0)))" } ?? name
        }
        rep.add(Report.Section(L("Embedded extensions"), items: plugins + list("Extensions") + list("Library/SystemExtensions")))
        rep.add(Report.Section(L("Embedded frameworks"), items: list("Frameworks")))
        rep.add(Report.Section(L("XPC services"), items: list("XPCServices")))
        rep.add(Report.Section(L("Login items"), items: list("Library/LoginItems")))
        rep.add(urlSchemeSection(info))
        rep.add(privacySection(info))
        if let b = binary {
            let libs = cappedList(b.primary.libraries)
            rep.add(Report.Section(L("Linked libraries"), items: libs.items, moreItems: libs.more))
        }
        return Inspection(report: rep, icon: bundleIcon(url: url, layout: lay, info: info, platform: platform))
    }

    /// nil when there is no icon of its own: for an app of another platform the system would give
    /// a generic icon under a "cannot run on this Mac" sign.
    static func bundleIcon(url: URL, layout lay: BundleLayout, info: [String: Any], platform: Platform) -> CGImage? {
        if lay.isFlat {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            if let img = iosIcon(info: info, names: names, appDir: "", read: { name in
                try? FileWindow(url.appendingPathComponent(name)).head(4 * 1024 * 1024)
            }) { return img }
        }
        if var name = info["CFBundleIconFile"] as? String, !name.contains("/") {
            if !name.lowercased().hasSuffix(".icns") { name += ".icns" }
            if let img = Images.decode(url: lay.resources.appendingPathComponent(name), maxPixel: 512) { return img }
        }
        guard platform == .macOS else { return nil }
        // Asset-catalog-only icons: ask the system (works for any bundle the process can read).
        let image = NSWorkspace.shared.icon(forFile: url.path)
        var rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// Sum of the regular files below `url` (links are not followed). `fts` manages several hundred
    /// thousand files per second; `complete` is false when a limit stopped the walk.
    static func directorySize(_ url: URL, maxFiles: Int = Caps.bundleFiles, seconds: TimeInterval = Caps.bundleSeconds) -> (size: UInt64, files: Int, complete: Bool) {
        guard let path = strdup(url.path) else { return (0, 0, false) }
        defer { free(path) }
        var argv: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let walk = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return (0, 0, false) }
        defer { fts_close(walk) }
        var total: UInt64 = 0
        var files = 0, seen = 0
        var complete = true
        let deadline = Deadline(seconds: seconds)
        while let entry = fts_read(walk) {
            seen += 1
            if files >= maxFiles || (seen % 256 == 0 && deadline.expired) { complete = false; break }
            switch Int32(entry.pointee.fts_info) {
            case FTS_F:
                total = satAdd(total, UInt64(max(0, entry.pointee.fts_statp.pointee.st_size)))
                files += 1
            case FTS_DNR, FTS_ERR, FTS_NS: complete = false            // unreadable folder or file
            default: break
            }
        }
        return (total, files, complete)
    }

    /// Signature via the Security framework's static code API (no execution, no network).
    /// "Not signed" is said only when the system says so; any other failure is shown as one.
    static func signatureSection(url: URL, fallback: CodeSignatureInfo?, isMac: Bool) -> Report.Section {
        var s = Report.Section(L("Signature"))
        var code: SecStaticCode?
        var status = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        var infoRef: CFDictionary?
        if status == errSecSuccess, let code {
            status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation), &infoRef)
        }
        guard status == errSecSuccess, let code, let info = infoRef as? [String: Any], info[kSecCodeInfoIdentifier as String] != nil else {
            if status == errSecSuccess || status == errSecCSUnsigned {
                s.rows = [.init(L("Signed by"), L("Not signed"))]
            } else {
                s.rows = (fallback?.rows(isMac: isMac) ?? []) + [.init(L("Signature check"), "\(L("could not be read")) (\(status))")]
            }
            return s
        }
        if let id = info[kSecCodeInfoIdentifier as String] as? String { s.rows.append(.init(L("Identifier"), Fmt.clean(id))) }
        let certs = (info[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []).map { Certs.summary($0) }
        let csFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if let leaf = certs.first {
            s.rows.append(.init(L("Signed by"), leaf.line))
        } else {
            s.rows.append(.init(L("Signed by"), L("Ad-hoc signature")))
        }
        if let team = info[kSecCodeInfoTeamIdentifier as String] as? String { s.rows.append(.init(L("Team"), team)) }
        if isMac { s.rows.append(.init(L("Hardened runtime"), Loc.yesNo(csFlags & 0x10000 != 0))) }
        if let t = (info[kSecCodeInfoTimestamp as String] as? Date) ?? (info[kSecCodeInfoTime as String] as? Date) {
            s.rows.append(.init(L("Signing time"), Fmt.date(t)))
        }
        if let format = info[kSecCodeInfoFormat as String] as? String { s.rows.append(.init(L("Format"), format)) }
        if isMac {
            let stapled = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/CodeResources").path)
            s.rows.append(.init(L("Notarization ticket"), stapled ? L("stapled") : L("not stapled")))
        }
        s.rows.append(.init(L("Signature check"), quickValidity(code)))
        if certs.count > 1 { s.items = certs.map(\.line) }
        return s
    }

    /// Basic validity (code directory and certificate chain shape, resources NOT re-hashed),
    /// bounded to half a second so a huge bundle cannot stall the preview.
    static func quickValidity(_ code: SecStaticCode) -> String {
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSDoNotValidateExecutable | (1 << 29))   // kSecCSNoNetworkAccess
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var status: OSStatus = errSecSuccess }
        let box = Box()
        let unsafeCode = UncheckedCode(code: code)
        DispatchQueue.global(qos: .userInitiated).async {
            box.status = SecStaticCodeCheckValidity(unsafeCode.code, flags, nil)
            done.signal()
        }
        guard done.wait(timeout: .now() + 0.5) == .success else { return L("not checked") }
        return box.status == errSecSuccess ? L("seal valid (contents not re-hashed)") : "\(L("invalid")) (\(box.status))"
    }

    struct UncheckedCode: @unchecked Sendable { let code: SecStaticCode }

    static func staticCodeEntitlements(_ url: URL) -> [String]? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var infoRef: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any], let ents = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return nil }
        return Entitlements.lines(ents)
    }

    // MARK: - Xcode archive

    static func inspectXcarchive(url: URL) throws -> Inspection {
        guard let info = Plist.dict(at: url.appendingPathComponent("Info.plist")) else { throw ParseError.invalid("xcarchive without Info.plist") }
        let props = info["ApplicationProperties"] as? [String: Any] ?? [:]
        let name = Fmt.clean((info["Name"] as? String) ?? url.deletingPathExtension().lastPathComponent)
        var rep = Report(kind: L("Xcode archive"), title: name)
        var s = Report.Section(L("Summary"))
        if let scheme = info["SchemeName"] as? String { s.rows.append(.init(L("Scheme"), Fmt.clean(scheme))) }
        if let date = info["CreationDate"] as? Date { s.rows.append(.init(L("Created"), Fmt.date(date))) }
        if let id = props["CFBundleIdentifier"] as? String { s.rows.append(.init(L("Bundle ID"), Fmt.clean(id))) }
        let version = [(props["CFBundleShortVersionString"] as? String), (props["CFBundleVersion"] as? String).map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        if !version.isEmpty { s.rows.append(.init(L("Version"), Fmt.clean(version))) }
        if let archs = props["Architectures"] as? [String] { s.rows.append(.init(L("Architectures"), archs.prefix(maxShortList).map { Fmt.clean($0) }.joined(separator: ", "))) }
        if let ident = props["SigningIdentity"] as? String { s.rows.append(.init(L("Signing identity"), Fmt.clean(ident))) }
        if let team = props["Team"] as? String { s.rows.append(.init(L("Team"), Fmt.clean(team))) }
        if let v = info["ArchiveVersion"] { s.rows.append(.init(L("Format"), "ArchiveVersion \(Plist.summary(v))")) }
        if let c = info["Comment"] as? String, !c.isEmpty { s.rows.append(.init(L("Comment"), Fmt.clean(c))) }
        rep.subtitle = [version.isEmpty ? nil : version, props["CFBundleIdentifier"] as? String].compactMap { $0 }.map { Fmt.clean($0) }.joined(separator: " · ")
        rep.add(s)
        var icon: CGImage?
        if let path = props["ApplicationPath"] as? String, !path.contains("..") {
            let app = url.appendingPathComponent("Products").appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: app.path), isInside(app, url), let inner = try? inspectBundle(url: app) {
                icon = inner.icon
                for w in inner.report.warnings where !rep.warnings.contains(w) { rep.warnings.append(w) }
                for sec in inner.report.sections where sec.title != L("Summary") {
                    var copy = sec
                    copy.title = "\(L("Application")): \(sec.title)"
                    rep.add(copy)
                }
            }
        }
        rep.add(Report.Section(L("Debug symbols"), items: dsymLines(url.appendingPathComponent("dSYMs"))))
        return Inspection(report: rep, icon: icon)
    }

    /// True when `inner` is below `outer` after following every link (an archive must not make us
    /// read somewhere else).
    static func isInside(_ inner: URL, _ outer: URL) -> Bool {
        inner.resolvingSymlinksInPath().path.hasPrefix(outer.resolvingSymlinksInPath().path + "/")
    }

    static func dsymLines(_ dir: URL) -> [String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".dSYM") }.sorted().prefix(100)
        return names.flatMap { name -> [String] in
            let dwarf = dir.appendingPathComponent("\(name)/Contents/Resources/DWARF")
            let bins = ((try? FileManager.default.contentsOfDirectory(atPath: dwarf.path)) ?? []).sorted().prefix(8)
            let uuids = bins.compactMap { b -> String? in
                guard let m = try? MachOFile.read(dwarf.appendingPathComponent(b)) else { return nil }
                return m.slices.map { "\($0.cpu) \($0.uuid ?? "-")" }.joined(separator: ", ")
            }
            return ["\(Fmt.clean(name))  \(uuids.joined(separator: "; "))"]
        }
    }

    static func inspectDSYM(url: URL) throws -> Inspection {
        let info = Plist.dict(at: url.appendingPathComponent("Contents/Info.plist")) ?? [:]
        var rep = Report(kind: L("Debug symbols bundle"), title: url.lastPathComponent,
                         subtitle: (info["CFBundleIdentifier"] as? String).map { Fmt.clean($0) })
        let dwarf = url.appendingPathComponent("Contents/Resources/DWARF")
        let bins = ((try? FileManager.default.contentsOfDirectory(atPath: dwarf.path)) ?? []).sorted().prefix(16)
        for b in bins {
            guard let m = try? MachOFile.read(dwarf.appendingPathComponent(b)) else { continue }
            var s = Report.Section("DWARF: \(Fmt.clean(b))")
            s.rows = [.init(L("Architectures"), m.slices.map(\.cpu).joined(separator: ", ")),
                      .init(L("Size"), Fmt.bytes(m.slices.reduce(0) { $0 + $1.size }))]
            s.items = m.slices.map { "\($0.cpu)  \($0.uuid ?? "-")" }
            rep.add(s)
        }
        if bins.isEmpty { rep.warnings.append(L("Content could not be read completely.")) }
        return Inspection(report: rep)
    }
}
