import ContainerCore
import Core
import Foundation
import SecretSniff

/// Xcode projects and workspaces, Java class files and JARs, WebAssembly text.
enum DevInspector {
    // MARK: - Xcode project

    static func inspectXcodeProject(url: URL) throws -> Inspection {
        let isFile = !FileReading.isDirectory(url)
        let pbx = isFile ? url : url.appendingPathComponent("project.pbxproj")
        let data = try FileWindow(pbx).head(32 * 1024 * 1024)
        guard let root = Plist.dict(data), let objects = root["objects"] as? [String: Any],
              let rootID = root["rootObject"] as? String, let project = objects[rootID] as? [String: Any] else {
            throw ParseError.invalid("pbxproj")
        }
        func obj(_ id: Any?) -> [String: Any]? { (id as? String).flatMap { objects[$0] as? [String: Any] } }
        let title = isFile ? url.deletingLastPathComponent().lastPathComponent : url.lastPathComponent
        var rep = Report(kind: L("Xcode project"), title: Fmt.clean(title))
        var s = Report.Section(L("Summary"))
        if let ov = root["objectVersion"] { s.rows.append(.init(L("Object version"), Plist.summary(ov))) }
        if let cv = project["compatibilityVersion"] as? String { s.rows.append(.init(L("Compatibility"), Fmt.clean(cv))) }
        let isaCounts = objects.values.compactMap { ($0 as? [String: Any])?["isa"] as? String }
        s.rows.append(.init(L("Files"), "\(isaCounts.filter { $0 == "PBXFileReference" }.count)"))
        if let regions = project["knownRegions"] as? [String] { s.rows.append(.init(L("Regions"), regions.joined(separator: ", "))) }
        // Project-level deployment targets.
        var deployment = Set<String>()
        func collectDeployment(_ listID: Any?) -> [String] {
            guard let list = obj(listID), let configs = list["buildConfigurations"] as? [String] else { return [] }
            var names: [String] = []
            for c in configs.prefix(32) {
                guard let conf = obj(c) else { continue }
                names.append(Fmt.clean(conf["name"] as? String ?? "?"))
                let settings = conf["buildSettings"] as? [String: Any] ?? [:]
                for (k, label) in [("MACOSX_DEPLOYMENT_TARGET", "macOS"), ("IPHONEOS_DEPLOYMENT_TARGET", "iOS"), ("TVOS_DEPLOYMENT_TARGET", "tvOS"),
                                   ("WATCHOS_DEPLOYMENT_TARGET", "watchOS"), ("XROS_DEPLOYMENT_TARGET", "visionOS")] {
                    if let v = settings[k] { deployment.insert("\(label) \(Plist.summary(v))") }
                }
            }
            return names
        }
        let projectConfigs = collectDeployment(project["buildConfigurationList"])
        s.rows.append(.init(L("Configurations"), projectConfigs.joined(separator: ", ")))
        var targets: [String] = []
        for t in (project["targets"] as? [String] ?? []).prefix(500) {
            guard let target = obj(t) else { continue }
            let name = Fmt.clean(target["name"] as? String ?? "?")
            let type = (target["productType"] as? String)?.replacingOccurrences(of: "com.apple.product-type.", with: "")
            var bundleIDs = Set<String>()
            if let list = obj(target["buildConfigurationList"]), let configs = list["buildConfigurations"] as? [String] {
                for c in configs.prefix(16) {
                    if let id = (obj(c)?["buildSettings"] as? [String: Any])?["PRODUCT_BUNDLE_IDENTIFIER"] as? String { bundleIDs.insert(Fmt.clean(id)) }
                }
            }
            _ = collectDeployment(target["buildConfigurationList"])
            let isa = (target["isa"] as? String) == "PBXAggregateTarget" ? "aggregate" : (type ?? "?")
            targets.append("\(name)  [\(isa)]" + (bundleIDs.isEmpty ? "" : "  \(bundleIDs.sorted().joined(separator: ", "))"))
        }
        if !deployment.isEmpty { s.rows.append(.init(L("Deployment targets"), deployment.sorted().joined(separator: ", "))) }
        rep.add(s)
        rep.add(Report.Section(L("Targets"), items: targets))
        var packages: [String] = []
        for ref in (project["packageReferences"] as? [String] ?? []).prefix(500) {
            guard let p = obj(ref) else { continue }
            if let repoURL = p["repositoryURL"] as? String {
                var req = ""
                if let r = p["requirement"] as? [String: Any] {
                    let kind = r["kind"] as? String ?? ""
                    let v = (r["version"] ?? r["minimumVersion"] ?? r["branch"] ?? r["revision"]).map { Plist.summary($0) } ?? ""
                    req = "  \(kind) \(v)".trimmingCharacters(in: .whitespaces)
                }
                packages.append("\(Fmt.clean(repoURL))  \(req)")
            } else if let path = p["relativePath"] as? String {
                packages.append("\(Fmt.clean(path))  (\(L("local")))")
            }
        }
        rep.add(Report.Section(L("Swift packages"), items: packages))
        if !isFile { rep.add(Report.Section(L("Schemes"), items: schemes(in: url))) }
        rep.subtitle = "\(Loc.n(targets.count, "%d targets"))" + (packages.isEmpty ? "" : " · \(Loc.n(packages.count, "%d Swift packages"))")
        return Inspection(report: rep)
    }

    /// Shared schemes, then the ones each user keeps to himself (marked; user names are not shown).
    static func schemes(in container: URL) -> [String] {
        func names(_ dir: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("xcschemes").path)) ?? [])
                .filter { $0.hasSuffix(".xcscheme") }.map { Fmt.clean(String($0.dropLast(".xcscheme".count))) }.sorted()
        }
        let shared = names(container.appendingPathComponent("xcshareddata"))
        let userData = container.appendingPathComponent("xcuserdata")
        let users = ((try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []).filter { $0.hasSuffix(".xcuserdatad") }.sorted().prefix(50)
        let personal = Set(users.flatMap { names(userData.appendingPathComponent($0)) }).subtracting(shared)
        return shared + personal.sorted().map { "\($0)  (\(L("personal")))" }
    }

    static func inspectWorkspace(url: URL) throws -> Inspection {
        let data = try FileWindow(url.appendingPathComponent("contents.xcworkspacedata")).head(4 * 1024 * 1024)
        let root = try XMLNode.parse(data)
        var rep = Report(kind: L("Xcode workspace"), title: url.lastPathComponent)
        var refs: [String] = []
        func walk(_ n: XMLNode, prefix: String, depth: Int) {
            guard depth < 32 else { return }
            for c in n.children {
                if c.localName == "FileRef", let loc = c.attr("location") {
                    refs.append(prefix + Fmt.clean(loc.replacingOccurrences(of: "group:", with: "").replacingOccurrences(of: "container:", with: "")))
                } else if c.localName == "Group" {
                    walk(c, prefix: prefix + Fmt.clean(c.attr("name") ?? "?") + " / ", depth: depth + 1)
                }
            }
        }
        walk(root, prefix: "", depth: 0)
        rep.add(Report.Section(L("Projects"), items: refs))
        rep.add(Report.Section(L("Schemes"), items: schemes(in: url)))
        rep.subtitle = "\(Loc.n(refs.count, "%d projects"))"
        return Inspection(report: rep)
    }

    // MARK: - Java

    static func inspectClass(url: URL) throws -> Inspection {
        let d = try FileWindow(url).head(8 * 1024 * 1024)
        let c = try JavaClass.parse(d)
        var rep = Report(kind: L("Java class"), title: c.name, subtitle: c.javaVersion)
        rep.add(Report.Section(L("Summary"), rows: c.rows() + [.init(L("File size"), Fmt.bytesExact(UInt64(d.count)))]))
        return Inspection(report: rep)
    }

    static func inspectJar(url: URL) throws -> Inspection {
        let zip = try ZipArchive(url: url)
        var rep = Report(kind: L("Java archive"), title: url.lastPathComponent)
        var s = Report.Section(L("Summary"))
        var manifestRows: [Report.Row] = []
        if let m = zip.entry(named: "META-INF/MANIFEST.MF"), let d = try? zip.data(for: m, maxBytes: 1024 * 1024) {
            let text = String(decoding: d, as: UTF8.self)
            if Secrets.containsKey(d, name: "MANIFEST.MF") {
                rep.warnings.append(L("Content hidden: looks like a secret key."))
            } else {
                // Continuation lines start with one space.
                var lines: [String] = []
                for raw in text.components(separatedBy: .newlines) {
                    if raw.hasPrefix(" "), !lines.isEmpty { lines[lines.count - 1] += raw.dropFirst() } else if !raw.isEmpty { lines.append(raw) }
                }
                for line in lines.prefix(64) {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    let k = String(line[..<colon]), v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if k == "Name" { break }        // per-entry sections follow
                    manifestRows.append(Secrets.row(k, v))
                }
            }
        }
        let classes = zip.entries.filter { $0.name.hasSuffix(".class") }
        s.rows = [.init(L("Classes"), "\(classes.count)"), .init(L("Files"), "\(zip.entries.count)"),
                  .init(L("File size"), Fmt.bytesExact((try? FileWindow(url).size) ?? 0))]
        if let main = manifestRows.first(where: { $0.key == "Main-Class" }) { s.rows.insert(.init(L("Main class"), main.value), at: 0) }
        if let first = classes.first, let d = try? zip.data(for: first, maxBytes: 1024 * 1024), let c = try? JavaClass.parse(d) {
            s.rows.append(.init(L("Java version"), c.javaVersion))
        }
        let signed = zip.entries.contains { $0.name.hasPrefix("META-INF/") && ($0.name.hasSuffix(".RSA") || $0.name.hasSuffix(".DSA") || $0.name.hasSuffix(".EC")) }
        s.rows.append(.init(L("Signature"), signed ? "JAR (v1)" : L("Not signed")))
        rep.add(s)
        rep.add(Report.Section(L("Manifest"), rows: manifestRows))
        var packages: [String: Int] = [:]
        for c in classes { packages[c.name.split(separator: "/").dropLast().joined(separator: "."), default: 0] += 1 }
        let list = cappedList(packages.keys.sorted().map { "\($0.isEmpty ? "(default)" : $0)  \(packages[$0]!)" })
        rep.add(Report.Section(L("Packages"), items: list.items, moreItems: list.more))
        rep.subtitle = manifestRows.first { $0.key == "Implementation-Version" }.map { "\(L("Version")) \($0.value)" }
        return Inspection(report: rep)
    }

    // MARK: - WebAssembly

    static func inspectWasm(url: URL) throws -> Inspection {
        let w = try FileWindow(url)
        let d = try w.head(Int(min(w.size, 256 * 1024 * 1024)))
        let m = try WasmModule.parse(d)
        return Inspection(report: m.report(fileName: url.lastPathComponent, size: w.size, loaded: UInt64(d.count)))
    }

    /// Counts in a WebAssembly text module (first 64 KB), shared by the preview and the thumbnail card.
    struct WatSummary {
        var module: String?
        /// Functions defined in the module; `importedFunctions` come from `(import … (func …))`.
        var functions = 0, importedFunctions = 0, imports = 0, memories = 0
        var exports: [String] = []

        init(_ text: String) {
            func count(_ needle: String) -> Int { text.components(separatedBy: needle).count - 1 }
            /// `(import "m" "n" (func …))`, `(export "n" (func $f))` and `(type $t (func (param i32)))` name a
            /// function or its signature without defining one: their clause opens "(func" before it closes.
            /// Inline forms (`(func $f (export "f") …`, `(func $f (type $t) …`) close first.
            func refersToFunction(_ clause: Substring) -> Bool {
                guard let open = clause.firstIndex(of: "(") else { return false }
                if let close = clause.firstIndex(of: ")"), close < open { return false }
                return clause[open...].hasPrefix("(func")
            }
            imports = count("(import"); memories = count("(memory")
            importedFunctions = text.components(separatedBy: "(import").dropFirst().filter { refersToFunction($0.prefix(400)) }.count
            var exportedReferences = 0
            // (export "name" ...): the quoted name, a handful for the card.
            for piece in text.components(separatedBy: "(export").dropFirst() {
                if refersToFunction(piece.prefix(400)) { exportedReferences += 1 }
                let rest = piece.drop(while: { $0 == " " || $0 == "\t" || $0 == "\n" })
                guard rest.first == "\"" else { exports.append("?"); continue }
                exports.append(String(rest.dropFirst().prefix(while: { $0 != "\"" && $0 != "\n" }).prefix(60)))
            }
            let signatures = text.components(separatedBy: "(type").dropFirst().filter { refersToFunction($0.prefix(400)) }.count
            functions = max(0, count("(func") - importedFunctions - exportedReferences - signatures)
            // (module $name
            if let r = text.range(of: "(module") {
                let rest = text[r.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
                if rest.first == "$" { module = String(rest.dropFirst().prefix(while: { !$0.isWhitespace && $0 != ")" }).prefix(60)) }
            }
        }

        var facts: [String] {
            // Export names are file text drawn on the thumbnail: masked like every text viewer.
            ["\(functions) func", "\(imports) import", "\(exports.count) export"] + exports.prefix(6).map(TextMasking.label)
        }
    }

    /// Thumbnail facts for a .wat head; nil when the file looks like a secret or has no module.
    static func watSummary(_ d: Data, name: String) -> WatSummary? {
        guard !Secrets.containsKey(d, name: name) else { return nil }
        let text = String(decoding: d, as: UTF8.self)
        guard text.contains("(module") || text.contains("(func") else { return nil }
        return WatSummary(text)
    }

    static func inspectWat(url: URL) throws -> Inspection {
        let w = try FileWindow(url)
        let d = try w.head(64 * 1024)
        var rep = Report(kind: L("WebAssembly text"), title: url.lastPathComponent, subtitle: Fmt.bytes(w.size))
        if Secrets.containsKey(d, name: url.lastPathComponent) {
            rep.warnings.append(L("Content hidden: looks like a secret key."))
            return Inspection(report: rep)
        }
        let text = String(decoding: d, as: UTF8.self)
        let s = WatSummary(text)
        rep.add(Report.Section(L("Summary"), rows: [.init(L("Functions"), "\(s.functions) + \(s.importedFunctions) \(L("imported"))"), .init(L("Imports"), "\(s.imports)"),
                                                    .init(L("Exports"), "\(s.exports.count)"), .init(L("Memory"), "\(s.memories)")]))
        rep.add(Report.Section(L("Contents"), text: PkgInspector.secretChecked(text, name: url.lastPathComponent, language: "plaintext", max: d.count) + (w.size > UInt64(d.count) ? "\n…" : "")))
        return Inspection(report: rep)
    }
}
