import Core
import Foundation
import TypeCatalog

/// A Quick Look extension installed on this Mac (or one of ours that is not registered yet).
public struct InstalledExtension: Identifiable, Hashable, Sendable {
    public enum Point: String, Sendable, CaseIterable { case preview, thumbnail }
    public enum Owner: String, Sendable { case apple, dikiz, thirdParty }
    /// pluginkit's state column: `+` use, `-` ignore, `=` superseded by another copy, blank = default (on).
    public enum Election: String, Sendable { case automatic, enabled, disabled, superseded }

    public var bundleID: String
    public var version: String
    public var path: String
    public var point: Point
    public var owner: Owner
    public var election: Election
    public var displayName: String
    public var supportedTypes: [String]
    /// From /System/Library/ExtensionKit (Apple's new thumbnail extensions); pluginkit does not list these.
    public var isExtensionKit: Bool
    /// Built from our catalog because no registered copy was found (diagnostics "assume installed").
    public var isVirtual: Bool

    public init(bundleID: String, version: String = "", path: String = "", point: Point, owner: Owner? = nil,
                election: Election = .automatic, displayName: String? = nil, supportedTypes: [String],
                isExtensionKit: Bool = false, isVirtual: Bool = false) {
        self.bundleID = bundleID; self.version = version; self.path = path; self.point = point
        self.owner = owner ?? InstalledExtension.owner(bundleID: bundleID, path: path)
        self.election = election
        self.displayName = displayName ?? bundleID
        self.supportedTypes = supportedTypes
        self.isExtensionKit = isExtensionKit; self.isVirtual = isVirtual
    }

    public var id: String { "\(point.rawValue)|\(bundleID)|\(path)" }
    /// Quick Look considers it (not switched off by the user, not replaced by a newer copy).
    public var isActive: Bool { election != .disabled && election != .superseded }

    /// Containing app (".../Foo.app") for a path inside an app bundle, else nil.
    public var parentApp: String? {
        guard let r = path.range(of: ".app/", options: .backwards) else { return nil }
        let appPath = String(path[..<r.lowerBound]) + ".app"
        return (appPath as NSString).lastPathComponent
    }

    public static func owner(bundleID: String, path: String) -> Owner {
        if bundleID == Brand.bundlePrefix || bundleID.hasPrefix(Brand.bundlePrefix + ".") { return .dikiz }
        if bundleID.hasPrefix("com.apple.") || path.hasPrefix("/System/") { return .apple }
        return .thirdParty
    }
}

/// One line of `pluginkit -mAv` output.
public struct PluginKitLine: Hashable, Sendable {
    public let bundleID: String
    public let version: String
    public let path: String
    public let election: InstalledExtension.Election
}

/// Parses pluginkit's listing and reads the extensions' Info.plists. Read-only: never calls
/// pluginkit with -a/-e/-r and never touches LaunchServices.
public enum PluginKitParser {
    /// `pluginkit -mAv` lines: `<flags>    <bundle id>(<version>)\t<uuid>\t<timestamp>\t<path>`.
    /// Malformed lines are skipped.
    public static func parse(_ output: String) -> [PluginKitLine] {
        var result: [PluginKitLine] = []
        for raw in output.split(whereSeparator: \.isNewline) {
            let fields = raw.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 2 else { continue }
            var head = Substring(fields[0])
            var election = InstalledExtension.Election.automatic
            // Flags sit in the first columns: "+" use, "-" ignore, "!" debug, "=" superseded, "?" unknown.
            while let c = head.first, "+-!=? ".contains(c) {
                if c == "=" { election = .superseded }
                else if c == "-", election != .superseded { election = .disabled }
                else if c == "+", election == .automatic { election = .enabled }
                head = head.dropFirst()
            }
            guard let open = head.lastIndex(of: "("), head.last == ")" else { continue }
            let bundleID = String(head[..<open]).trimmingCharacters(in: .whitespaces)
            let version = String(head[head.index(after: open)..<head.index(before: head.endIndex)])
            guard !bundleID.isEmpty, !bundleID.contains(" ") else { continue }
            let path = fields.last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            guard path.hasPrefix("/") else { continue }
            result.append(PluginKitLine(bundleID: bundleID, version: version, path: path, election: election))
        }
        return result
    }

    /// What a bundle's Info.plist says about Quick Look. Nil when it is not a Quick Look extension
    /// or the plist is unreadable/garbage.
    public struct PlistFacts: Hashable, Sendable {
        public let point: InstalledExtension.Point
        public let supportedTypes: [String]
        public let displayName: String?
        public let bundleID: String?
        public let version: String?
        public let isExtensionKit: Bool
    }

    public static func facts(fromPlistData data: Data) -> PlistFacts? {
        // PropertyListSerialization never resolves external entities; garbage just fails.
        guard data.count < 4 * 1024 * 1024,
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = root as? [String: Any] else { return nil }
        var pointID: String?
        var types: [String] = []
        var extensionKit = false
        if let ns = dict["NSExtension"] as? [String: Any] {
            pointID = ns["NSExtensionPointIdentifier"] as? String
            if let attrs = ns["NSExtensionAttributes"] as? [String: Any] { types = stringArray(attrs["QLSupportedContentTypes"]) }
        }
        if pointID == nil, let ex = dict["EXAppExtensionAttributes"] as? [String: Any] {
            pointID = ex["EXExtensionPointIdentifier"] as? String
            types = stringArray(ex["QLSupportedContentTypes"])
            extensionKit = true
        }
        guard let pid = pointID, let point = point(forIdentifier: pid) else { return nil }
        let name = (dict["CFBundleDisplayName"] as? String) ?? (dict["CFBundleName"] as? String)
        return PlistFacts(point: point, supportedTypes: types, displayName: name,
                          bundleID: dict["CFBundleIdentifier"] as? String,
                          version: dict["CFBundleShortVersionString"] as? String, isExtensionKit: extensionKit)
    }

    public static func point(forIdentifier id: String) -> InstalledExtension.Point? {
        if id.hasPrefix("com.apple.quicklook.preview") { return .preview }
        if id.hasPrefix("com.apple.quicklook.thumbnail") { return .thumbnail }
        return nil
    }

    static func stringArray(_ any: Any?) -> [String] {
        if let a = any as? [String] { return a }
        if let a = any as? [Any] { return a.compactMap { $0 as? String } }
        if let s = any as? String { return [s] }
        return []
    }
}

/// Everything diagnostics knows about installed Quick Look extensions.
public struct ExtensionInventory: Sendable {
    public var extensions: [InstalledExtension]
    public var errors: [String]

    public init(extensions: [InstalledExtension], errors: [String] = []) {
        self.extensions = extensions; self.errors = errors
    }

    public static let extensionKitDirectories = ["/System/Library/ExtensionKit/Extensions"]

    /// Builds the inventory from pluginkit output plus the ExtensionKit folders.
    /// `readPlist` is injectable for tests.
    public static func build(pluginKitOutput: String,
                             extensionKitAppexes: [String],
                             readPlist: (String) -> Data?) -> ExtensionInventory {
        var list: [InstalledExtension] = []
        var seen = Set<String>()
        for line in PluginKitParser.parse(pluginKitOutput) {
            guard let data = readPlist(line.path), let f = PluginKitParser.facts(fromPlistData: data) else { continue }
            let e = InstalledExtension(bundleID: line.bundleID, version: line.version, path: line.path, point: f.point,
                                       election: line.election, displayName: f.displayName ?? line.bundleID,
                                       supportedTypes: f.supportedTypes, isExtensionKit: f.isExtensionKit)
            if seen.insert(e.id).inserted { list.append(e) }
        }
        for path in extensionKitAppexes {
            guard let data = readPlist(path), let f = PluginKitParser.facts(fromPlistData: data) else { continue }
            let id = f.bundleID ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let e = InstalledExtension(bundleID: id, version: f.version ?? "", path: path, point: f.point,
                                       displayName: f.displayName ?? id, supportedTypes: f.supportedTypes,
                                       isExtensionKit: true)
            if seen.insert(e.id).inserted { list.append(e) }
        }
        list.sort { ($0.point.rawValue, $0.owner.rawValue, $0.bundleID, $0.path) < ($1.point.rawValue, $1.owner.rawValue, $1.bundleID, $1.path) }
        return ExtensionInventory(extensions: list)
    }

    /// No extension installed, nothing of this Mac read (in-memory models, tests): Diagnostics predicts what Dikiz would
    /// answer once installed.
    public static let noneInstalled: @Sendable () -> ExtensionInventory = {
        build(pluginKitOutput: "", extensionKitAppexes: []) { _ in nil }
    }

    /// Scans this Mac (read-only): `pluginkit -mAv` and the ExtensionKit folders.
    public static func scanSystem(timeout: TimeInterval = 10) -> ExtensionInventory {
        var errors: [String] = []
        let output: String
        do {
            output = try ProcessRunner.run("/usr/bin/pluginkit", ["-mAv"], timeout: timeout)
        } catch {
            errors.append("pluginkit: \(error)")
            output = ""
        }
        var ekit: [String] = []
        for dir in extensionKitDirectories {
            let items = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            ekit += items.filter { $0.hasSuffix(".appex") }.sorted().map { "\(dir)/\($0)" }
        }
        var inv = build(pluginKitOutput: output, extensionKitAppexes: ekit) { path in
            try? Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist"))
        }
        inv.errors += errors
        return inv
    }

    /// Our extensions as the catalog/embedded plists describe them, for a Mac where Dikiz is not
    /// registered yet. Uses the app's embedded appex plists when present (the real claims of this
    /// build), else the catalog.
    /// `infoPlistsDirectory`: a folder of `<Appex>.plist` files (gen-catalog's Generated/Info),
    /// used by the command-line tool outside the app bundle.
    public static func virtualDikiz(pluginsDirectory: URL? = Bundle.main.builtInPlugInsURL,
                                    infoPlistsDirectory: URL? = nil) -> [InstalledExtension] {
        var result: [InstalledExtension] = []
        for appex in Appex.allCases {
            let point: InstalledExtension.Point = appex.kind == .preview ? .preview : .thumbnail
            var types = ClaimTable.catalogClaims(for: appex)
            let candidates = [pluginsDirectory?.appendingPathComponent("\(appex.rawValue).appex/Contents/Info.plist"),
                              infoPlistsDirectory?.appendingPathComponent("\(appex.rawValue).plist")].compactMap { $0 }
            for plist in candidates {
                if let data = try? Data(contentsOf: plist), let f = PluginKitParser.facts(fromPlistData: data) {
                    types = f.supportedTypes
                    break
                }
            }
            result.append(InstalledExtension(bundleID: appex.bundleIdentifier, point: point, owner: .dikiz,
                                             displayName: appex.displayName, supportedTypes: types, isVirtual: true))
        }
        return result
    }

    public func with(virtualDikiz virtuals: [InstalledExtension]) -> ExtensionInventory {
        let registered = Set(extensions.filter { $0.owner == .dikiz }.map(\.bundleID))
        var copy = self
        copy.extensions += virtuals.filter { !registered.contains($0.bundleID) }
        return copy
    }

    /// Bundle ids of ours registered more than once (e.g. /Applications and a build folder).
    public var duplicateDikizRegistrations: [String: [String]] {
        var map: [String: [String]] = [:]
        for e in extensions where e.owner == .dikiz && !e.isVirtual { map[e.bundleID, default: []].append(e.path) }
        return map.filter { $0.value.count > 1 }
    }
}

/// What our appexes claim according to the catalog: the same ids gen-catalog writes into each appex's
/// Info.plist (thumbnail lists without `thumbnail_exclude` and dyn.* ids, `ThumbnailAgentRules`). The embedded
/// Info.plists are authoritative when the app is built; this is the fallback for `swift test` and tools.
public enum ClaimTable {
    public static func catalogClaims(for appex: Appex) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for e in Catalog.all {
            let routed = appex.kind == .preview ? e.preview : e.thumbnail
            guard routed == appex.rawValue else { continue }
            let ids = appex.kind == .preview ? e.allIdentifiers : e.thumbnailIdentifiers
            for id in ids where seen.insert(id).inserted { out.append(id) }
        }
        return out
    }
}

/// Small Process wrapper with a timeout. Both pipes are drained on background threads (a full pipe would
/// block the tool); a tool that overstays gets SIGTERM, then SIGKILL after `killGrace`. Blocking: call it off
/// the main thread, and from async code through `ToolQueue` so no cooperative thread waits on it.
public enum ProcessRunner {
    public enum Failure: Error, CustomStringConvertible {
        case launch(String), timeout, exit(Int32)
        public var description: String {
            switch self {
            case .launch(let s): return s
            case .timeout: return "timed out"
            case .exit(let c): return "exit code \(c)"
            }
        }
    }

    /// How long a tool gets between SIGTERM and SIGKILL, and how long the pipes may stay open after it ended
    /// (a child of the tool can hold them).
    static let killGrace: TimeInterval = 1

    /// Standard output of a tool that exited 0.
    public static func run(_ tool: String, _ args: [String], timeout: TimeInterval) throws -> String {
        let r = execute(tool, args, timeout: timeout)
        guard let status = r.status else { throw r.timedOut ? Failure.timeout : Failure.launch(r.error) }
        guard status == 0 else { throw Failure.exit(status) }
        return r.output
    }

    /// Runs the tool and waits for it; never throws. `status` is nil when it could not launch or timed out.
    public static func execute(_ tool: String, _ args: [String], timeout: TimeInterval) -> CommandResult {
        let name = (tool as NSString).lastPathComponent
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch {
            return CommandResult(status: nil, error: "cannot launch \(name): \(error.localizedDescription)")
        }
        let outData = DataBox(), errData = DataBox()
        let readers = DispatchGroup()
        for (pipe, box) in [(out, outData), (err, errData)] {
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                box.set(pipe.fileHandleForReading.readDataToEndOfFile())
                readers.leave()
            }
        }
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            if exited.wait(timeout: .now() + killGrace) == .timedOut {
                kill(p.processIdentifier, SIGKILL)
                exited.wait()
            }
            _ = readers.wait(timeout: .now() + killGrace)
            return CommandResult(status: nil, output: outData.string, error: "\(name) timed out", timedOut: true)
        }
        _ = readers.wait(timeout: .now() + killGrace)
        return CommandResult(status: p.terminationStatus, output: outData.string, error: errData.string)
    }

    private final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ d: Data) { lock.withLock { data = d } }
        var string: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }
}

/// Blocking tool calls from async code run here, not on Swift concurrency's cooperative threads (a tool may
/// take up to its timeout).
public enum ToolQueue {
    static let queue = DispatchQueue(label: "works.halil.dikiz.tools", qos: .userInitiated, attributes: .concurrent)

    public static func run<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: body()) } }
    }
}
