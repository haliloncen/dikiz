import ContainerCore
import CoreGraphics
import Foundation

/// .apk (binary XML + resources.arsc), .aab (protobuf XML + resources.pb), .xapk (manifest.json).
enum AndroidInspector {
    struct App {
        var package = "?"
        var label: String?
        var versionName: String?
        var versionCode: String?
        var minSDK: String?
        var targetSDK: String?
        var compileSDK: String?
        var debuggable = false
        var permissions: [String] = []
        var morePermissions = 0
        var features: [String] = []
        var moreFeatures = 0
        var activities = 0, services = 0, receivers = 0, providers = 0
        var launcher: String?
        var iconPaths: [String] = []
        var labelRef: AndroidXMLElement.Value?
        var iconRef: AndroidXMLElement.Value?
    }

    static func read(manifest root: AndroidXMLElement) -> App {
        var app = App()
        if case .string(let p)? = root.attr("package") { app.package = Fmt.clean(p) }
        app.versionName = root.attr("versionName").map { Fmt.clean($0.text) }
        app.versionCode = root.attr("versionCode").map(\.text)
        app.compileSDK = root.attr("compileSdkVersion").map(\.text)
        if let sdk = root.all("uses-sdk").first {
            app.minSDK = sdk.attr("minSdkVersion")?.text
            app.targetSDK = sdk.attr("targetSdkVersion")?.text
        }
        let permissions = ["uses-permission", "uses-permission-sdk-23"].flatMap { root.all($0) }.compactMap { $0.attr("name") }
        (app.permissions, app.morePermissions) = cappedList(permissions) { Fmt.clean($0.text) }
        let features = root.all("uses-feature").filter { $0.attr("name") != nil || $0.attr("glEsVersion") != nil }
        (app.features, app.moreFeatures) = cappedList(features) { f in
            guard let n = f.attr("name")?.text else { return "OpenGL ES \(glVersion(f.attr("glEsVersion")?.text ?? ""))" }
            return Fmt.clean(n) + (f.attr("required")?.text == "false" ? " (\(L("optional")))" : "")
        }
        if let application = root.all("application").first {
            app.labelRef = application.attr("label")
            app.iconRef = application.attr("icon") ?? application.attr("roundIcon")
            app.debuggable = application.attr("debuggable") == .bool(true)
            app.activities = application.all("activity").count + application.all("activity-alias").count
            app.services = application.all("service").count
            app.receivers = application.all("receiver").count
            app.providers = application.all("provider").count
            var launcher: AndroidXMLElement.Value?
            for a in application.all("activity") + application.all("activity-alias") {
                for f in a.all("intent-filter") {
                    let actions = f.all("action").compactMap { $0.attr("name")?.text }
                    let cats = f.all("category").compactMap { $0.attr("name")?.text }
                    if actions.contains("android.intent.action.MAIN") && cats.contains("android.intent.category.LAUNCHER") {
                        launcher = a.attr("name")
                    }
                }
            }
            app.launcher = launcher.map { Fmt.clean($0.text) }
        }
        return app
    }

    /// "0x00030001" (binary XML) or "196609" (protobuf) -> "3.1": high and low 16 bits.
    static func glVersion(_ s: String) -> String {
        let v = s.lowercased().hasPrefix("0x") ? UInt32(s.dropFirst(2), radix: 16) : UInt32(s)
        return v.map { "\($0 >> 16).\($0 & 0xFFFF)" } ?? Fmt.clean(s, max: 20)
    }

    static func sdkName(_ s: String?) -> String? {
        guard let s, let v = Int(s) else { return s }
        let names = [16: "4.1", 17: "4.2", 18: "4.3", 19: "4.4", 21: "5.0", 22: "5.1", 23: "6.0", 24: "7.0", 25: "7.1", 26: "8.0",
                     27: "8.1", 28: "9", 29: "10", 30: "11", 31: "12", 32: "12L", 33: "13", 34: "14", 35: "15", 36: "16"]
        return names[v].map { "\(v) (Android \($0))" } ?? "\(v)"
    }

    // MARK: APK

    static func inspectAPK(url: URL) throws -> Inspection {
        let zip = try ZipArchive(url: url)
        guard let m = zip.entry(named: "AndroidManifest.xml") else { throw ParseError.invalid("apk without manifest") }
        let root = try AXML.parse(try zip.data(for: m, maxBytes: 8 * 1024 * 1024))
        var app = read(manifest: root)
        var table: ResourceTable?
        if let arsc = zip.entry(named: "resources.arsc"), let d = try? zip.data(for: arsc, maxBytes: 64 * 1024 * 1024) {
            table = try? ResourceTable.parse(d)
        }
        switch app.labelRef {
        case .string(let s)?: app.label = s
        case .reference(let id, _)?: app.label = table?.string(id)
        default: break
        }
        if case .reference(let id, _)? = app.iconRef, let table { app.iconPaths = table.files(id) }
        let icon = bestIcon(paths: app.iconPaths, zip: zip, table: table)
        var rep = report(app, kind: L("Android app"), fileName: url.lastPathComponent)
        rep.add(contents(zip: zip, libPrefix: "lib/", dexPrefix: "", size: (try? FileWindow(url).size) ?? 0))
        rep.add(signing(url: url, zip: zip))
        return Inspection(report: rep, icon: icon)
    }

    /// First decodable bitmap among the candidate paths; adaptive-icon XML is skipped (its
    /// foreground is usually a vector drawable, which needs a renderer we do not ship).
    static func bestIcon(paths: [String], zip: ZipArchive, table: ResourceTable?) -> CGImage? {
        var tries = Caps.iconCandidates
        func bitmap(_ path: String) -> CGImage? {
            guard tries > 0, !path.hasSuffix(".xml"), let e = zip.entry(named: path) else { return nil }
            tries -= 1
            return (try? zip.data(for: e, maxBytes: 4 * 1024 * 1024)).flatMap { Images.decode($0, maxPixel: 512) }
        }
        for p in paths { if let img = bitmap(p) { return img } }
        // Adaptive icon: try the foreground drawable if it is a bitmap.
        for p in paths where p.hasSuffix(".xml") {
            guard let e = zip.entry(named: p), let d = try? zip.data(for: e, maxBytes: 1024 * 1024),
                  let x = try? AXML.parse(d), let table else { continue }
            for layer in (x.all("foreground") + x.all("background")).prefix(tries) {
                if case .reference(let id, _)? = layer.attr("drawable") {
                    for fp in table.files(id) { if let img = bitmap(fp) { return img } }
                }
            }
        }
        return nil
    }

    static func report(_ app: App, kind: String, fileName: String) -> Report {
        let version = [app.versionName, app.versionCode.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        var rep = Report(kind: kind, title: app.label.map { Fmt.clean($0) } ?? app.package,
                         subtitle: [version.isEmpty ? nil : version, app.package].compactMap { $0 }.joined(separator: " · "))
        var s = Report.Section(L("Summary"))
        s.rows.append(.init(L("Package"), app.package))
        if let v = app.versionName { s.rows.append(.init(L("Version"), v)) }
        if let c = app.versionCode { s.rows.append(.init(L("Version code"), c)) }
        if let v = sdkName(app.minSDK) { s.rows.append(.init(L("Min SDK"), v)) }
        if let v = sdkName(app.targetSDK) { s.rows.append(.init(L("Target SDK"), v)) }
        if let v = sdkName(app.compileSDK) { s.rows.append(.init(L("Compile SDK"), v)) }
        if app.debuggable { s.rows.append(.init(L("Debuggable"), L("yes"))) }
        s.rows.append(.init(L("File"), fileName))
        rep.add(s)
        var comp = Report.Section(L("Components"))
        if let l = app.launcher { comp.rows.append(.init(L("Launcher activity"), l)) }
        if app.activities + app.services + app.receivers + app.providers > 0 {
            comp.rows += [.init(L("Activities"), "\(app.activities)"), .init(L("Services"), "\(app.services)"),
                          .init(L("Receivers"), "\(app.receivers)"), .init(L("Providers"), "\(app.providers)")]
        }
        rep.add(comp)
        rep.add(Report.Section(L("Permissions"), items: app.permissions, moreItems: app.morePermissions))
        rep.add(Report.Section(L("Features"), items: app.features, moreItems: app.moreFeatures))
        return rep
    }

    static func contents(zip: ZipArchive, libPrefix: String, dexPrefix: String, size: UInt64) -> Report.Section {
        var abis: [String: Int] = [:]
        var dex = 0
        for e in zip.entries {
            if e.name.hasPrefix(libPrefix), e.name.hasSuffix(".so") {
                let parts = e.name.dropFirst(libPrefix.count).split(separator: "/")
                if parts.count >= 2 { abis[String(parts[0]), default: 0] += 1 }
            }
            if e.name.hasPrefix(dexPrefix), e.name.hasSuffix(".dex") { dex += 1 }
        }
        var s = Report.Section(L("Contents"))
        s.rows = [.init(L("Files"), "\(zip.entries.count)"), .init(L("DEX files"), "\(dex)"), .init(L("File size"), Fmt.bytesExact(size))]
        if !abis.isEmpty {
            s.rows.append(.init(L("Native libraries"), abis.keys.sorted().map { "\($0) (\(abis[$0]!))" }.joined(separator: ", ")))
        }
        return s
    }

    static func signing(url: URL, zip: ZipArchive) -> Report.Section {
        var s = Report.Section(L("Signing"))
        var schemes: [String] = []
        var signer: Certs.Summary?
        let v1 = zip.entries.first { e in
            let n = e.name.uppercased()
            return n.hasPrefix("META-INF/") && (n.hasSuffix(".RSA") || n.hasSuffix(".DSA") || n.hasSuffix(".EC"))
        }
        if let block = try? apkSigningBlock(url: url) {
            schemes += block.schemes
            if let der = block.certificate { signer = Certs.summary(der: der) }
        }
        if let v1 {
            schemes.insert("v1 (JAR)", at: 0)
            if signer == nil, let d = try? zip.data(for: v1, maxBytes: 1024 * 1024) {
                let sfName = String(v1.name.dropLast(v1.name.hasSuffix(".EC") ? 3 : 4)) + ".SF"
                let sf = zip.entry(named: sfName).flatMap { try? zip.data(for: $0, maxBytes: 8 * 1024 * 1024) }
                signer = CMSInfo.decode(d, detached: sf)?.signer
            }
        }
        s.rows.append(.init(L("Schemes"), schemes.isEmpty ? L("Not signed") : schemes.joined(separator: ", ")))
        if let signer {
            s.rows.append(.init(L("Signed by"), signer.line))
            if let o = signer.organisation { s.rows.append(.init(L("Organisation"), o)) }
            if let na = signer.notAfter { s.rows.append(.init(L("Valid until"), Fmt.date(na))) }
            s.rows.append(.init(L("Signature check"), L("signer as stated in the file, not verified")))
        }
        return s
    }

    /// APK Signature Scheme v2/v3 block (sits right before the zip central directory).
    static func apkSigningBlock(url: URL) throws -> (schemes: [String], certificate: Data?) {
        let w = try FileWindow(url)
        let tail = try w.tail(66 * 1024)
        let r = ByteReader(tail)
        var eocd = -1
        var i = tail.count - 22
        while i >= 0 { if (try? r.u32le(i)) == 0x0605_4B50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { return ([], nil) }
        let cdOffset = UInt64(try r.u32le(eocd + 16))
        guard cdOffset >= 32 else { return ([], nil) }
        let footer = try w.read(at: cdOffset - 24, count: 24)
        guard footer.suffix(16) == Data("APK Sig Block 42".utf8) else { return ([], nil) }
        let blockSize = try ByteReader(footer).u64le(0)
        guard blockSize >= 24, blockSize < 16 * 1024 * 1024, cdOffset >= blockSize + 8 else { return ([], nil) }
        let block = try w.read(at: cdOffset - blockSize - 8, count: Int(blockSize + 8))
        let b = ByteReader(block)
        var p = 8
        var schemes: [String] = []
        var cert: Data?
        while p + 12 <= block.count - 24 {
            let len = Int(clamping: try b.u64le(p))
            guard len >= 4, len <= block.count - p - 8 else { break }
            let id = try b.u32le(p + 8)
            let value = p + 12
            switch id {
            case 0x7109_871A: schemes.append("v2")
            case 0xF053_68C0: schemes.append("v3")
            case 0x1B93_AD61: schemes.append("v3.1")
            default: break
            }
            if cert == nil, [0x7109_871A, 0xF053_68C0].contains(id) {
                // signers -> signer -> signed data -> (digests, certificates -> certificate)
                let signedData = value + 4 + 4 + 4
                if let digestsLen = try? Int(b.u32le(signedData)) {
                    let certsStart = signedData + 4 + digestsLen
                    if let certLen = try? Int(b.u32le(certsStart + 4)), certLen > 0, certLen < 64 * 1024 {
                        cert = try? b.bytes(certsStart + 8, certLen)
                    }
                }
            }
            p += 8 + len
        }
        return (schemes, cert)
    }

    // MARK: AAB

    static func inspectAAB(url: URL) throws -> Inspection {
        let zip = try ZipArchive(url: url)
        guard let m = zip.entry(named: "base/manifest/AndroidManifest.xml") else { throw ParseError.invalid("aab without base manifest") }
        let root = try ProtoXML.parse(try zip.data(for: m, maxBytes: 8 * 1024 * 1024))
        var app = read(manifest: root)
        /// "type/name" of a resource the manifest refers to.
        func resource(_ v: AndroidXMLElement.Value?) -> String? {
            switch v {
            case .reference(_, let name?)?: return name.replacingOccurrences(of: "@", with: "")
            case .string(let s)? where s.hasPrefix("@"): return String(s.dropFirst())
            default: return nil
            }
        }
        let labelName = resource(app.labelRef), iconName = resource(app.iconRef)
        var resources: [String: (strings: [String], files: [String])] = [:]
        if let pb = zip.entry(named: "base/resources.pb"), let d = try? zip.data(for: pb, maxBytes: 64 * 1024 * 1024) {
            resources = (try? ProtoXML.resourceTable(d, wanted: Set([labelName, iconName].compactMap { $0 }))) ?? [:]
        }
        if let labelName { app.label = resources[labelName]?.strings.first } else if case .string(let s)? = app.labelRef { app.label = s }
        var icon: CGImage?
        if let iconName, let files = resources[iconName]?.files {
            var seen = Set<String>()
            for f in files.filter({ !$0.hasSuffix(".xml") && seen.insert($0).inserted }).sorted(by: { densityRank($0) > densityRank($1) }).prefix(Caps.iconCandidates) {
                if let e = zip.entry(named: "base/" + f), let d = try? zip.data(for: e, maxBytes: 4 * 1024 * 1024),
                   let img = Images.decode(d, maxPixel: 512) { icon = img; break }
            }
        }
        var rep = report(app, kind: L("Android App Bundle"), fileName: url.lastPathComponent)
        let modules = Set(zip.entries.compactMap { e -> String? in
            let parts = e.name.split(separator: "/")
            return parts.count >= 3 && parts[1] == "manifest" ? String(parts[0]) : nil
        }).sorted()
        var c = contents(zip: zip, libPrefix: "base/lib/", dexPrefix: "base/dex/", size: (try? FileWindow(url).size) ?? 0)
        c.rows.insert(.init(L("Modules"), modules.joined(separator: ", ")), at: 0)
        rep.add(c)
        return Inspection(report: rep, icon: icon)
    }

    static func densityRank(_ path: String) -> Int {
        let order = ["xxxhdpi": 7, "xxhdpi": 6, "xhdpi": 5, "hdpi": 4, "mdpi": 3, "ldpi": 2, "nodpi": 1, "anydpi": 0]
        for (k, v) in order where path.contains("-\(k)") { return v }
        return 1
    }

    // MARK: XAPK

    static func inspectXAPK(url: URL) throws -> Inspection {
        let zip = try ZipArchive(url: url)
        guard let m = zip.entry(named: "manifest.json"),
              let json = try JSONSerialization.jsonObject(with: try zip.data(for: m, maxBytes: 4 * 1024 * 1024)) as? [String: Any] else {
            throw ParseError.invalid("xapk without manifest.json")
        }
        func str(_ k: String) -> String? { (json[k] as? String) ?? (json[k] as? NSNumber)?.stringValue }
        var app = App()
        app.package = Fmt.clean(str("package_name") ?? "?")
        app.label = str("name")
        app.versionName = str("version_name")
        app.versionCode = str("version_code")
        app.minSDK = str("min_sdk_version")
        app.targetSDK = str("target_sdk_version")
        (app.permissions, app.morePermissions) = cappedList(json["permissions"] as? [String] ?? []) { Fmt.clean($0) }
        var rep = report(app, kind: L("Android app (XAPK)"), fileName: url.lastPathComponent)
        let splits = (json["split_apks"] as? [[String: Any]] ?? []).compactMap { s -> String? in
            guard let f = s["file"] as? String else { return nil }
            return "\(Fmt.clean(f))  (\(Fmt.clean((s["id"] as? String) ?? "?")))"
        }
        let shownSplits = cappedList(splits)
        rep.add(Report.Section(L("Split APKs"), items: shownSplits.items, moreItems: shownSplits.more))
        let obb = cappedList(zip.entries.filter { $0.name.hasSuffix(".obb") }) { "\($0.name)  \(Fmt.bytes($0.uncompressedSize))" }
        rep.add(Report.Section("OBB", items: obb.items, moreItems: obb.more))
        var icon: CGImage?
        if let e = zip.entry(named: "icon.png"), let d = try? zip.data(for: e, maxBytes: 4 * 1024 * 1024) { icon = Images.decode(d, maxPixel: 512) }
        return Inspection(report: rep, icon: icon)
    }
}
