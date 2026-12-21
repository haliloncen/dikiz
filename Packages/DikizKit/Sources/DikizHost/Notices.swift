import Foundation

/// One third-party component shipped in the app (a SwiftPM dependency or a bundled asset).
public struct NoticeEntry: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let version: String
    /// Repository URL for packages; repo-relative folder for bundled assets.
    public let source: String
    /// SPDX-style id(s) detected from the licence text ("MIT", "BSD-2-Clause AND MIT", "unknown").
    public let licence: String
    /// Every detected licence is on the project allow list (MIT/BSD/Apache-2.0/ISC/zlib/0BSD/public domain).
    public let allowed: Bool
    public let text: String
    public var id: String { name + "|" + source }
    /// Name and version ("-" = unknown).
    public var title: String { version == "-" ? name : "\(name) \(version)" }
}

public struct NoticesFile: Codable, Equatable, Sendable {
    public var generator: String
    public var entries: [NoticeEntry]
}

/// What licence files alone cannot tell the generator. Checked in as
/// `Sources/dikiz-host-tool/ThirdParty/components.json`, texts next to it.
public struct ThirdPartyComponents: Codable, Equatable, Sendable {
    /// A package offered under several licences: which files apply to us, and why.
    public struct Choice: Codable, Equatable, Sendable {
        /// Identity in Package.resolved.
        public var package: String
        public var files: [String]
        /// Must match what `Notices.identify` finds in `files`.
        public var licence: String
        public var reason: String
    }

    /// Third-party source a package embeds without naming it in its own licence file.
    public struct Vendored: Codable, Equatable, Sendable {
        public var name: String
        public var version: String
        public var source: String
        /// Identity of the embedding package; listed only while that package is a dependency.
        public var package: String
        /// Where it sits in the checkout. Generation fails when it is gone, so the list cannot go stale.
        public var path: String
        /// Licence text file next to components.json.
        public var text: String
    }

    /// Source ported from another project into Dikiz's own files (Apache 2.0 §4: Zembil's settings window and the
    /// preview extensions' glass rim). Not a dependency: the notice stands for the files under `paths`.
    public struct Ported: Codable, Equatable, Sendable {
        public var name: String
        public var version: String
        public var source: String
        /// Where the ported files are (folders or files), from the package root. Generation fails when one is gone, and
        /// DikizHostTests (`testPortedCodeIsInTheNotices`) when a file with the port's header lies outside them, so the
        /// list cannot go stale.
        public var paths: [String]
        /// Licence text file next to components.json.
        public var text: String

        public init(name: String, version: String, source: String, paths: [String], text: String) {
            self.name = name; self.version = version; self.source = source; self.paths = paths; self.text = text
        }
    }

    /// A package the app target links through the Xcode project (project.yml), not through this package: Sparkle, the
    /// app's updater (docs/updates.md). Listed while project.yml pins it at `version`, so the list cannot go stale.
    public struct Linked: Codable, Equatable, Sendable {
        public var name: String
        public var version: String
        /// The repository URL, as project.yml's `url:` names it.
        public var source: String
        /// Licence text file next to components.json.
        public var text: String

        public init(name: String, version: String, source: String, text: String) {
            self.name = name; self.version = version; self.source = source; self.text = text
        }
    }

    public var choices: [Choice] = []
    public var vendored: [Vendored] = []
    /// Our own files in Resources folders ("Module/Resources/file.css") that need no notice.
    public var ownAssets: [String] = []
    public var ported: [Ported] = []
    public var linked: [Linked] = []

    public init(choices: [Choice] = [], vendored: [Vendored] = [], ownAssets: [String] = [], ported: [Ported] = [], linked: [Linked] = []) {
        self.choices = choices; self.vendored = vendored; self.ownAssets = ownAssets; self.ported = ported; self.linked = linked
    }

    private enum CodingKeys: String, CodingKey { case choices, vendored, ownAssets, ported, linked }

    /// `ported` and `linked` may be missing (a file from before them).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        choices = try c.decode([Choice].self, forKey: .choices)
        vendored = try c.decode([Vendored].self, forKey: .vendored)
        ownAssets = try c.decode([String].self, forKey: .ownAssets)
        ported = try c.decodeIfPresent([Ported].self, forKey: .ported) ?? []
        linked = try c.decodeIfPresent([Linked].self, forKey: .linked) ?? []
    }
}

/// Generates and reads the third-party notices file (App/Sources/Resources/ThirdPartyNotices.json).
/// Inputs: Package.resolved, the licence files of `.build/checkouts/*`, licence files put
/// next to bundled assets and vendored sources in `Sources/<Module>/`, and components.json.
public enum Notices {
    public static let fileName = "ThirdPartyNotices.json"
    public static let componentsPath = "Sources/dikiz-host-tool/ThirdParty"
    public static let allowList: Set<String> = ["MIT", "BSD-2-Clause", "BSD-3-Clause", "Apache-2.0", "ISC",
                                                "Zlib", "0BSD", "Unlicense", "CC0-1.0"]

    public enum Failure: Error, CustomStringConvertible {
        case noResolvedFile(String)
        case missingCheckout(String)
        case badComponents(String)
        public var description: String {
            switch self {
            case .noResolvedFile(let p): return "cannot read \(p)"
            case .missingCheckout(let n): return "no checkout for \(n): run `swift package resolve` first"
            case .badComponents(let why): return "\(Notices.componentsPath)/components.json: \(why)"
            }
        }
    }

    /// SPDX ids found in a licence text (order of first appearance class, deduplicated).
    public static func identify(_ text: String) -> [String] {
        let t = text.replacingOccurrences(of: "\r", with: "")
        let flat = t.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ").lowercased()
        var ids: [String] = []
        func add(_ s: String) { if !ids.contains(s) { ids.append(s) } }
        gnuLicences(t).forEach(add)
        if flat.contains("mozilla public license") { add("MPL-2.0") }
        if flat.contains("eclipse public license") { add("EPL-2.0") }
        if flat.contains("apache license") && flat.contains("version 2.0") { add("Apache-2.0") }
        if flat.contains("redistribution and use in source and binary forms") {
            add(flat.contains("neither the name") || flat.contains("endorse or promote") ? "BSD-3-Clause" : "BSD-2-Clause")
        }
        if flat.contains("permission is hereby granted, free of charge") { add("MIT") }
        if flat.contains("distribute this software for any purpose with or without fee") {
            add(flat.contains("provided that the above copyright notice") ? "ISC" : "0BSD")
        }
        if flat.contains("provided 'as-is', without any express or implied") { add("Zlib") }
        if flat.contains("free and unencumbered software released into the public domain") { add("Unlicense") }
        if flat.contains("cc0 1.0 universal") { add("CC0-1.0") }
        return ids
    }

    /// GNU licences, told apart by their title lines: the GPL's own text recommends the Lesser
    /// GPL, and the Lesser GPL's refers to the GPL, so a mention says nothing about which one it
    /// is. Without any title every mention counts ("licensed under GPLv2"), to stay strict.
    static func gnuLicences(_ text: String) -> [String] {
        let names = [("affero ", "AGPL-3.0"), ("lesser ", "LGPL"), ("library ", "LGPL"), ("", "GPL")]
        var found: [String] = []
        func add(_ id: String) { if !found.contains(id) { found.append(id) } }
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.lowercased().split(whereSeparator: { $0.isWhitespace || "#*=_".contains($0) }).joined(separator: " ")
            for (kind, id) in names {
                for spelling in ["license", "licence"] {
                    let title = "gnu \(kind)general public \(spelling)"
                    if words == title || words.hasPrefix(title + " version ") || words.hasPrefix(title + ", version ") || words.hasPrefix(title + " v") { add(id) }
                }
            }
        }
        guard found.isEmpty else { return found }
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        for (kind, id) in names where flat.contains("gnu \(kind)general public licen") { add(id) }
        for (pattern, id) in [("agpl", "AGPL-3.0"), ("lgpl", "LGPL"), ("gpl", "GPL")]
            where flat.range(of: "\\b\(pattern)[- ]?v?[0-9]", options: .regularExpression) != nil { add(id) }
        return found
    }

    /// Which component a licence file belongs to, judged by its name.
    enum LicenceFile: Equatable {
        /// LICENSE, COPYING.txt, NOTICE.md, LICENSE-MIT: everything in its folder.
        case folder
        /// katex.LICENSE.txt, katex-LICENSE, LICENSE.katex, mermaid.THIRD_PARTY_NOTICES.txt: one asset.
        case asset(String)

        private static let words = "(?:licen[sc]es?|copying|copyright|notices?|unlicense|third[-_ ]?party[-_ ]?(?:notices?|licen[sc]es?))"
        private static let licenceIDs = "(?:mit|apache|0?bsd|isc|zlib|[al]?gpl|lesser|mpl|cc0|epl|bsl|boost|unlicense)(?:[^a-z].*|v[0-9].*)?"

        /// "Notices.swift" and "license-checker.js" are code, not licences.
        private static let notText: Set<String> = ["swift", "h", "hpp", "c", "cc", "cpp", "m", "mm", "js", "mjs", "cjs", "ts", "css",
                                                   "json", "yaml", "yml", "plist", "strings", "html", "py", "rb", "sh", "png", "svg", "pdf"]

        init?(fileName: String) {
            var stem = fileName
            let ext = (stem as NSString).pathExtension.lowercased()
            if Self.notText.contains(ext) { return nil }
            if ["txt", "md", "markdown", "rst"].contains(ext) { stem = (stem as NSString).deletingPathExtension }
            func match(_ pattern: String, _ s: String) -> [String]? {
                let re = try! NSRegularExpression(pattern: "^\(pattern)$", options: .caseInsensitive)
                let ns = s as NSString
                guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
                return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
            }
            if match(Self.words, stem) != nil { self = .folder; return }
            if let after = match("\(Self.words)[-._](.+)", stem)?.first {                 // LICENSE-MIT, LICENSE.katex
                self = match(Self.licenceIDs, after) != nil ? .folder : .asset(after)
                return
            }
            guard let before = match("(.+?)[-._]\(Self.words)", stem)?.first else { return nil }   // katex.LICENSE
            self = .asset(before)
        }
    }

    /// Licence texts of a folder by component (nil key: the folder as a whole).
    static func licenceTexts(in dir: URL, only: [String]? = nil) -> [String?: String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { only?.contains($0) ?? true }
        // LICENSE before COPYING before NOTICE; then by name.
        func rank(_ n: String) -> Int {
            let u = n.uppercased()
            return u.contains("NOTICE") ? 2 : u.contains("COPYING") ? 1 : 0
        }
        var out: [String?: String] = [:]
        for n in names.sorted(by: { (rank($0), $0) < (rank($1), $1) }) {
            guard let file = LicenceFile(fileName: n),
                  let text = try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8) else { continue }
            var key: String?
            if case .asset(let name) = file, only == nil { key = name }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            out[key] = out[key].map { $0 + "\n\n-----\n\n" + trimmed } ?? trimmed
        }
        return out
    }

    static func entry(name: String, version: String, source: String, text: String) -> NoticeEntry {
        let ids = identify(text)
        let licence = ids.isEmpty ? "unknown" : ids.joined(separator: " AND ")
        let allowed = !ids.isEmpty && ids.allSatisfy(allowList.contains)
        return NoticeEntry(name: name, version: version, source: source, licence: licence, allowed: allowed, text: text)
    }

    /// Builds the notices for the package at `packageRoot` (Packages/DikizKit).
    /// `components`: nil reads components.json from the package. `projectSpec`: the XcodeGen spec that pins the `linked`
    /// packages (nil: project.yml at the repository root, two folders above the package).
    public static func generate(packageRoot: URL, components: ThirdPartyComponents? = nil, textsDirectory: URL? = nil,
                                projectSpec: URL? = nil) throws -> NoticesFile {
        let texts = textsDirectory ?? packageRoot.appendingPathComponent(componentsPath)
        let parts = try components ?? loadComponents(in: texts)
        let resolvedURL = packageRoot.appendingPathComponent("Package.resolved")
        guard let data = try? Data(contentsOf: resolvedURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.noResolvedFile(resolvedURL.path)
        }
        let pins = (json["pins"] as? [[String: Any]]) ?? ((json["object"] as? [String: Any])?["pins"] as? [[String: Any]]) ?? []
        var entries: [NoticeEntry] = []
        for pin in pins {
            let identity = (pin["identity"] as? String) ?? (pin["package"] as? String) ?? "?"
            let location = (pin["location"] as? String) ?? (pin["repositoryURL"] as? String) ?? ""
            let state = pin["state"] as? [String: Any]
            let version = (state?["version"] as? String) ?? (state?["revision"] as? String).map { String($0.prefix(12)) } ?? "?"
            var repoName = (location as NSString).lastPathComponent
            if repoName.hasSuffix(".git") { repoName = String(repoName.dropLast(4)) }
            let checkouts = packageRoot.appendingPathComponent(".build/checkouts")
            let candidates = [repoName, identity].map { checkouts.appendingPathComponent($0) }
            guard let dir = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
                throw Failure.missingCheckout(identity)
            }
            let name = repoName.isEmpty ? identity : repoName
            let choice = parts.choices.first { $0.package == identity }
            let all = licenceTexts(in: dir, only: choice?.files)
            // In a checkout every licence file belongs to the package ("LICENSE-foo" included).
            let text = ([all[nil]] + all.filter { $0.key != nil }.sorted { $0.key! < $1.key! }.map(\.value))
                .compactMap { $0 }.joined(separator: "\n\n-----\n\n")
            let e = entry(name: name, version: version, source: location, text: text)
            if let choice, e.licence != choice.licence {
                throw Failure.badComponents("\(identity) is listed as \(choice.licence), but \(choice.files.joined(separator: ", ")) says \(e.licence)")
            }
            entries.append(e)
            for v in parts.vendored where v.package == identity {
                guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(v.path).path) else {
                    throw Failure.badComponents("\(v.name): no \(v.path) in \(name) \(version) any more")
                }
                guard let t = try? String(contentsOf: texts.appendingPathComponent(v.text), encoding: .utf8) else {
                    throw Failure.badComponents("\(v.name): cannot read \(v.text)")
                }
                entries.append(entry(name: "\(v.name) (in \(name))", version: v.version, source: v.source, text: t.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        for port in parts.ported {
            guard !port.paths.isEmpty else { throw Failure.badComponents("\(port.name): no paths") }
            for path in port.paths where !FileManager.default.fileExists(atPath: packageRoot.appendingPathComponent(path).path) {
                throw Failure.badComponents("\(port.name): no \(path) any more")
            }
            guard let t = try? String(contentsOf: texts.appendingPathComponent(port.text), encoding: .utf8) else {
                throw Failure.badComponents("\(port.name): cannot read \(port.text)")
            }
            entries.append(entry(name: port.name, version: port.version, source: port.source, text: t.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        if !parts.linked.isEmpty {
            let spec = projectSpec ?? packageRoot.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("project.yml")
            let yml = (try? String(contentsOf: spec, encoding: .utf8)) ?? ""
            for link in parts.linked {
                guard specPins(yml, url: link.source, version: link.version) else {
                    throw Failure.badComponents("\(link.name): \(spec.lastPathComponent) does not pin \(link.source) at exactVersion \(link.version)")
                }
                guard let t = try? String(contentsOf: texts.appendingPathComponent(link.text), encoding: .utf8) else {
                    throw Failure.badComponents("\(link.name): cannot read \(link.text)")
                }
                entries.append(entry(name: link.name, version: link.version, source: link.source, text: t.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        entries += bundledAssets(packageRoot: packageRoot)
        entries.sort { ($0.name.lowercased(), $0.source) < ($1.name.lowercased(), $1.source) }
        return NoticesFile(generator: "swift run dikiz-host-tool notices", entries: entries)
    }

    /// The XcodeGen spec names the package at `url` with `exactVersion: version` on the next line.
    static func specPins(_ yml: String, url: String, version: String) -> Bool {
        let pattern = "url:[ \\t]*\"?" + NSRegularExpression.escapedPattern(for: url) + "\"?[ \\t]*\\n[ \\t]+exactVersion:[ \\t]*\"?"
            + NSRegularExpression.escapedPattern(for: version) + "\"?[ \\t]*(?:\\n|$)"
        return yml.range(of: pattern, options: .regularExpression) != nil
    }

    /// A package without components.json has nothing to declare; a broken file is an error.
    public static func loadComponents(in dir: URL) throws -> ThirdPartyComponents {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("components.json")) else { return ThirdPartyComponents() }
        do { return try JSONDecoder().decode(ThirdPartyComponents.self, from: data) } catch { throw Failure.badComponents("\(error)") }
    }

    /// Modules shipped in the app or its extensions: everything but the host's own code and tool.
    static func shippedModules(_ packageRoot: URL) -> [(name: String, dir: URL)] {
        let sources = packageRoot.appendingPathComponent("Sources")
        return ((try? FileManager.default.contentsOfDirectory(atPath: sources.path)) ?? []).sorted()
            .filter { !["DikizHost", "dikiz-host-tool"].contains($0) }
            .map { ($0, sources.appendingPathComponent($0)) }
    }

    /// Licence files put next to third-party assets (Sources/<Module>/Resources/**) and
    /// vendored C sources (Sources/<Module>/LICENSE.md).
    static func bundledAssets(packageRoot: URL) -> [NoticeEntry] {
        var result: [NoticeEntry] = []
        for (module, root) in shippedModules(packageRoot) {
            guard let walker = FileManager.default.enumerator(atPath: root.path) else { continue }
            var dirs = Set<String>()
            while let rel = walker.nextObject() as? String {
                if LicenceFile(fileName: (rel as NSString).lastPathComponent) != nil { dirs.insert((rel as NSString).deletingLastPathComponent) }
            }
            for d in dirs.sorted() {
                let dir = d.isEmpty ? root : root.appendingPathComponent(d)
                for (asset, text) in licenceTexts(in: dir).sorted(by: { ($0.key ?? "") < ($1.key ?? "") }) {
                    let folder = (d as NSString).lastPathComponent
                    let name = asset ?? (d.isEmpty || d == "Resources" ? module : folder)
                    let versionFile = asset.map { "\($0).VERSION" } ?? "VERSION"
                    let version = (try? String(contentsOf: dir.appendingPathComponent(versionFile), encoding: .utf8))?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "-"
                    result.append(entry(name: name, version: version, source: "Packages/DikizKit/Sources/\(module)" + (d.isEmpty ? "" : "/\(d)"), text: text))
                }
            }
        }
        return result
    }

    static let assetExtensions: Set<String> = ["js", "mjs", "cjs", "css", "wasm", "woff", "woff2", "ttf", "otf", "ttc", "eot"]

    /// Third-party looking files in Resources folders without a licence file: either in the
    /// asset's own subfolder (katex/LICENSE) or named after it (katex.LICENSE.txt covers
    /// katex.min.js). A plain LICENSE in Resources itself does not say which asset it is for.
    public static func assetsWithoutLicence(packageRoot: URL, components: ThirdPartyComponents? = nil) throws -> [String] {
        let own = Set(try (components ?? loadComponents(in: packageRoot.appendingPathComponent(componentsPath))).ownAssets)
        var missing: [String] = []
        for (module, root) in shippedModules(packageRoot) {
            let res = root.appendingPathComponent("Resources")
            guard let walker = FileManager.default.enumerator(atPath: res.path) else { continue }
            let files = walker.compactMap { $0 as? String }.sorted()
            var folders = Set<String>(), names: [String: [String]] = [:]
            for rel in files {
                let dir = (rel as NSString).deletingLastPathComponent
                switch LicenceFile(fileName: (rel as NSString).lastPathComponent) {
                case .folder?: if !dir.isEmpty { folders.insert(dir) }
                case .asset(let n)?: names[dir, default: []].append(n.lowercased())
                case nil: break
                }
            }
            for rel in files where assetExtensions.contains((rel as NSString).pathExtension.lowercased()) {
                let id = "\(module)/Resources/\(rel)"
                let file = (rel as NSString).lastPathComponent.lowercased()
                var covered = own.contains(id)
                var dir = (rel as NSString).deletingLastPathComponent
                while !covered {
                    covered = folders.contains(dir) || (names[dir] ?? []).contains { n in
                        file.hasPrefix(n) && !(file.dropFirst(n.count).first.map { $0.isLetter || $0.isNumber } ?? false)
                    }
                    if dir.isEmpty { break }
                    dir = (dir as NSString).deletingLastPathComponent
                }
                if !covered { missing.append(id) }
            }
        }
        return missing
    }

    public static func encode(_ file: NoticesFile) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = (try? enc.encode(file)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    public static func decode(_ data: Data) -> NoticesFile? { try? JSONDecoder().decode(NoticesFile.self, from: data) }

    /// The notices bundled with the app (nil in `swift test` or when the file is missing).
    public static func bundled(in bundle: Bundle = .main) -> NoticesFile? {
        guard let url = bundle.url(forResource: "ThirdPartyNotices", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    /// Plain-text rendering for "Copy Notices".
    public static func plainText(_ file: NoticesFile) -> String {
        file.entries.map { e in
            "\(e.title)\n\(e.source)\nLicence: \(e.licence)\n\n\(e.text)"
        }.joined(separator: "\n\n==========\n\n") + "\n"
    }
}
