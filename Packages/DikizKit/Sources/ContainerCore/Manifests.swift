import Foundation

/// Manifest cards for zip- and tar-based developer packages and Apple firmware/comics.
/// Every value is read as data (JSON/XML/plist parsers, no entity resolution, no execution).
enum Manifests {
    // MARK: zip-based

    static func zipSummary(_ zip: ZipArchive, ext: String, crxVersion: UInt32? = nil, deadline: Date? = nil) -> SummaryCard? {
        func data(_ name: String) -> Data? {
            guard let e = zip.entry(named: name), !e.isEncrypted else { return nil }
            return try? zip.data(for: e, maxBytes: ArchiveLimits.manifestBytes, deadline: deadline)
        }
        func text(_ name: String) -> String? {
            data(name).flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) }
        }
        func first(where pred: (String) -> Bool) -> String? { zip.entries.first { pred($0.name) }?.name }

        switch ext {
        case "whl":
            guard let meta = first(where: { $0.hasSuffix(".dist-info/METADATA") && $0.split(separator: "/").count == 2 }),
                  let t = text(meta) else { return nil }
            let h = headerFields(t)
            var rows = rowsFrom(h, [("Name", "Package"), ("Version", "Version"), ("Summary", "Summary"),
                                    ("Author", "Author"), ("License", "License"), ("Requires-Python", "Python"), ("Home-page", "Homepage")])
            if let w = first(where: { $0.hasSuffix(".dist-info/WHEEL") }), let wt = text(w) {
                let tags = headerFields(wt).filter { $0.0 == "Tag" }.map(\.1)
                if !tags.isEmpty { rows.append(.init(L10n.t("Tags"), tags.joined(separator: ", "))) }
            }
            let deps = h.filter { $0.0 == "Requires-Dist" }.map(\.1)
            if !deps.isEmpty { rows.append(.init(L10n.t("Requires"), deps.prefix(10).joined(separator: ", ") + (deps.count > 10 ? " …" : ""))) }
            return SummaryCard(title: L10n.t("Python wheel"), rows: rows)
        case "war", "jar", "ear":
            var rows: [SummaryCard.Row] = []
            if let mf = text("META-INF/MANIFEST.MF") {
                rows += rowsFrom(headerFields(mf), [("Implementation-Title", "Title"), ("Implementation-Version", "Version"),
                                                    ("Implementation-Vendor", "Vendor"), ("Main-Class", "Main class"),
                                                    ("Bundle-SymbolicName", "Identifier"), ("Created-By", "Created by")])
            }
            if let x = data("WEB-INF/web.xml"), let name = XMLValues.first(["display-name"], in: x) {
                rows.insert(.init(L10n.t("Display name"), name), at: 0)
            }
            let classes = zip.entries.filter { $0.name.hasSuffix(".class") }.count
            if classes > 0 { rows.append(.init("Classes", "\(classes)")) }
            return rows.isEmpty ? nil : SummaryCard(title: L10n.t(ext == "war" ? "Web application" : "Java archive"), rows: rows)
        case "nupkg":
            guard let n = first(where: { $0.hasSuffix(".nuspec") && !$0.contains("/") }), let x = data(n) else { return nil }
            let v = XMLValues.values(["id", "version", "title", "authors", "description", "license", "projectUrl"], in: x)
            var rows: [SummaryCard.Row] = []
            for (k, label) in [("id", "Package"), ("version", "Version"), ("title", "Title"), ("authors", "Authors"),
                               ("description", "Description"), ("license", "License"), ("projectUrl", "Homepage")] {
                if let s = v[k], !s.isEmpty { rows.append(.init(L10n.t(label), String(s.prefix(600)))) }
            }
            return SummaryCard(title: L10n.t("NuGet package"), rows: rows)
        case "vsix":
            var rows: [SummaryCard.Row] = []
            if let x = data("extension.vsixmanifest") {
                let attrs = XMLValues.attributes(of: "Identity", in: x)
                if let id = attrs["Id"] { rows.append(.init(L10n.t("Identifier"), id)) }
                if let ver = attrs["Version"] { rows.append(.init(L10n.t("Version"), ver)) }
                if let p = attrs["Publisher"] { rows.append(.init(L10n.t("Publisher"), p)) }
                let v = XMLValues.values(["DisplayName", "Description"], in: x)
                if let d = v["DisplayName"] { rows.insert(.init(L10n.t("Display name"), d), at: 0) }
                if let d = v["Description"] { rows.append(.init(L10n.t("Description"), String(d.prefix(600)))) }
            }
            if rows.isEmpty, let j = data("extension/package.json").flatMap(json) {
                rows = jsonRows(j, [("displayName", "Display name"), ("name", "Package"), ("version", "Version"),
                                    ("publisher", "Publisher"), ("description", "Description")])
                if let e = (j["engines"] as? [String: Any])?["vscode"] as? String { rows.append(.init(L10n.t("Engine"), "VS Code " + e)) }
            }
            return rows.isEmpty ? nil : SummaryCard(title: L10n.t("VS Code extension"), rows: rows)
        case "xpi", "crx":
            guard let j = data("manifest.json").flatMap(json) else { return nil }
            var rows = jsonRows(j, [("name", "Name"), ("version", "Version"), ("description", "Description"), ("author", "Author")])
            rows.insert(.init(L10n.t("Manifest"), "v\(j["manifest_version"] as? Int ?? 2)"), at: 0)
            if let gecko = ((j["browser_specific_settings"] ?? j["applications"]) as? [String: Any])?["gecko"] as? [String: Any],
               let id = gecko["id"] as? String { rows.append(.init(L10n.t("Identifier"), id)) }
            let perms = ((j["permissions"] as? [Any]) ?? []).compactMap { $0 as? String } + ((j["host_permissions"] as? [Any]) ?? []).compactMap { $0 as? String }
            if !perms.isEmpty { rows.append(.init(L10n.t("Permissions"), perms.prefix(12).joined(separator: ", ") + (perms.count > 12 ? " …" : ""))) }
            if let v = crxVersion { rows.append(.init(L10n.t("CRX version"), "\(v)")) }
            return SummaryCard(title: L10n.t(ext == "xpi" ? "Firefox add-on" : "Chrome extension"), rows: rows)
        case "ipsw":
            var rows: [SummaryCard.Row] = []
            let plist = data("Restore.plist") ?? data("BuildManifest.plist")
            if let p = plist, let obj = try? PropertyListSerialization.propertyList(from: p, format: nil) as? [String: Any] {
                if let v = obj["ProductVersion"] as? String { rows.append(.init(L10n.t("Version"), v)) }
                if let b = obj["ProductBuildVersion"] as? String { rows.append(.init(L10n.t("Build"), b)) }
                if let t = obj["ProductType"] as? String { rows.append(.init(L10n.t("Product"), t)) }
                if let d = (obj["SupportedProductTypes"] as? [String]) ?? (obj["DeviceMap"] as? [[String: Any]])?.compactMap({ $0["BoardConfig"] as? String }) {
                    rows.append(.init(L10n.t("Devices"), d.prefix(16).joined(separator: ", ") + (d.count > 16 ? " …" : "")))
                }
            }
            return rows.isEmpty ? nil : SummaryCard(title: L10n.t("iOS/macOS firmware"), rows: rows)
        case "aar":
            guard zip.entry(named: "AndroidManifest.xml") != nil else { return nil }
            var rows: [SummaryCard.Row] = []
            if let x = data("AndroidManifest.xml") {
                let a = XMLValues.attributes(of: "manifest", in: x)
                if let p = a["package"] { rows.append(.init(L10n.t("Package"), p)) }
                if let v = a["android:versionName"] { rows.append(.init(L10n.t("Version"), v)) }
            }
            let jars = zip.entries.filter { $0.name.hasSuffix(".jar") }.count
            let abis = Set(zip.entries.compactMap { e -> String? in
                let p = e.name.split(separator: "/")
                return p.count >= 3 && p[0] == "jni" ? String(p[1]) : nil
            }).sorted()
            if jars > 0 { rows.append(.init(L10n.t("JAR files"), "\(jars)")) }
            if !abis.isEmpty { rows.append(.init(L10n.t("Native libraries"), abis.joined(separator: ", "))) }
            return SummaryCard(title: L10n.t("Android library (AAR)"), rows: rows)
        default:
            return nil
        }
    }

    // MARK: tar-based (gem, crate)

    static func gemSummary(metadataGz: Data, deadline: Date) -> SummaryCard? {
        guard let stream = try? Codec.gzip.decoder(over: SourceStream(DataSource(metadataGz), deadline: deadline), deadline: deadline),
              let d = try? StreamReader(stream).readAll(max: ArchiveLimits.manifestBytes) else { return nil }
        let text = String(decoding: d, as: UTF8.self)
        var rows: [SummaryCard.Row] = []
        var version: String?
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        lines = Array(lines.prefix(4000))
        func top(_ key: String) -> String? {
            lines.first { $0.hasPrefix(key + ":") }.map { String($0.dropFirst(key.count + 1)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        }
        if let i = lines.firstIndex(where: { $0.hasPrefix("version:") }), i + 1 < lines.count,
           lines[i + 1].trimmingCharacters(in: .whitespaces).hasPrefix("version:") {
            version = String(lines[i + 1].split(separator: ":", maxSplits: 1).last ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        }
        func list(_ key: String) -> [String] {
            guard let i = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return [] }
            var out: [String] = []
            for l in lines[(i + 1)...] {
                guard l.hasPrefix("- ") else { break }
                out.append(String(l.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")))
            }
            return out
        }
        if let n = top("name") { rows.append(.init(L10n.t("Package"), n)) }
        if let v = version { rows.append(.init(L10n.t("Version"), v)) }
        if let s = top("summary") { rows.append(.init(L10n.t("Summary"), s)) }
        let authors = list("authors")
        if !authors.isEmpty { rows.append(.init(L10n.t("Authors"), authors.joined(separator: ", "))) }
        let licenses = list("licenses")
        if !licenses.isEmpty { rows.append(.init(L10n.t("License"), licenses.joined(separator: ", "))) }
        if let h = top("homepage") { rows.append(.init(L10n.t("Homepage"), h)) }
        return rows.isEmpty ? nil : SummaryCard(title: L10n.t("Ruby gem"), rows: rows)
    }

    static func crateSummary(cargoToml: String) -> SummaryCard? {
        var section = ""
        var v: [String: String] = [:]
        for raw in cargoToml.split(separator: "\n").prefix(2000) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { section = line; continue }
            guard section == "[package]", let eq = line.firstIndex(of: "=") else { continue }
            let k = line[..<eq].trimmingCharacters(in: .whitespaces)
            let val = line[line.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            if v[k] == nil { v[k] = val }
        }
        var rows: [SummaryCard.Row] = []
        for (k, label) in [("name", "Package"), ("version", "Version"), ("description", "Description"), ("license", "License"),
                           ("edition", "Edition"), ("repository", "Repository"), ("homepage", "Homepage")] {
            if let s = v[k], !s.isEmpty { rows.append(.init(L10n.t(label), s)) }
        }
        return rows.isEmpty ? nil : SummaryCard(title: L10n.t("Rust crate"), rows: rows)
    }

    // MARK: helpers

    /// "Key: value" lines (RFC 822 / MANIFEST.MF; continuation lines start with a space).
    static func headerFields(_ text: String) -> [(String, String)] {
        var out: [(String, String)] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            if line.isEmpty { if !out.isEmpty { break } else { continue } }      // body starts after a blank line
            if line.hasPrefix(" "), !out.isEmpty { out[out.count - 1].1 += line.dropFirst(); continue }
            if let c = line.firstIndex(of: ":") {
                out.append((String(line[..<c]).trimmingCharacters(in: .whitespaces),
                            line[line.index(after: c)...].trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            if out.count > 2000 { break }
        }
        return out
    }

    static func rowsFrom(_ fields: [(String, String)], _ map: [(String, String)]) -> [SummaryCard.Row] {
        map.compactMap { key, label in
            fields.first { $0.0.caseInsensitiveCompare(key) == .orderedSame }.map { SummaryCard.Row(L10n.t(label), String($0.1.prefix(600))) }
        }
    }

    static func json(_ d: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: d.prefix(ArchiveLimits.manifestBytes))) as? [String: Any]
    }

    static func jsonRows(_ j: [String: Any], _ map: [(String, String)]) -> [SummaryCard.Row] {
        map.compactMap { key, label in
            if let s = j[key] as? String, !s.isEmpty, !s.hasPrefix("__MSG_") { return .init(L10n.t(label), String(s.prefix(600))) }
            if let o = j[key] as? [String: Any], let n = o["name"] as? String { return .init(L10n.t(label), n) }
            return nil
        }
    }
}

/// Tiny XML helpers on Foundation's XMLParser (no external entities).
enum XMLValues {
    final class Collector: NSObject, XMLParserDelegate {
        let wanted: Set<String>
        var values: [String: String] = [:]
        var attributeTarget: String?
        var attributes: [String: String] = [:]
        private var current: String?
        private var text = ""
        private var elements = 0
        private static let maxElements = 100_000        // manifests have a few hundred
        init(wanted: Set<String>, attributeTarget: String? = nil) { self.wanted = wanted; self.attributeTarget = attributeTarget }
        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            elements += 1
            if elements > Self.maxElements { p.abortParsing(); return }
            let local = name.split(separator: ":").last.map(String.init) ?? name
            if local == attributeTarget, attributes.isEmpty { attributes = a }
            if wanted.contains(local), values[local] == nil { current = local; text = "" }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if current != nil, text.utf8.count < 100_000 { text += s } }
        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let local = name.split(separator: ":").last.map(String.init) ?? name
            if local == current { values[local] = text.trimmingCharacters(in: .whitespacesAndNewlines); current = nil }
        }
    }

    static func parse(_ d: Data, _ c: Collector) {
        let p = XMLParser(data: d.prefix(ArchiveLimits.manifestBytes))
        p.shouldResolveExternalEntities = false
        p.delegate = c
        p.parse()
    }

    static func values(_ names: [String], in d: Data) -> [String: String] {
        let c = Collector(wanted: Set(names))
        parse(d, c)
        return c.values
    }

    static func first(_ names: [String], in d: Data) -> String? { values(names, in: d)[names[0]] }

    static func attributes(of element: String, in d: Data) -> [String: String] {
        let c = Collector(wanted: [], attributeTarget: element)
        parse(d, c)
        return c.attributes
    }
}
