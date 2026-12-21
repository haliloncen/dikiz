import Core
import Foundation
import TypeCatalog
import UniformTypeIdentifiers

/// A type the host app declares in its Info.plist (`UTImportedTypeDeclarations`, written by gen-catalog).
public struct ImportedType: Hashable, Sendable {
    public let identifier: String
    public let extensions: [String]
    public let conformsTo: [String]

    public init(identifier: String, extensions: [String], conformsTo: [String]) {
        self.identifier = identifier; self.extensions = extensions.map { $0.lowercased() }; self.conformsTo = conformsTo
    }

    public static func from(infoDictionary info: [String: Any]?) -> [ImportedType] {
        guard let list = info?["UTImportedTypeDeclarations"] as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let id = d["UTTypeIdentifier"] as? String else { return nil }
            let tags = d["UTTypeTagSpecification"] as? [String: Any]
            let exts = PluginKitParser.stringArray(tags?["public.filename-extension"])
            return ImportedType(identifier: id, extensions: exts, conformsTo: PluginKitParser.stringArray(d["UTTypeConformsTo"]))
        }
    }

    /// The running app's own declarations (empty in `swift test`).
    public static var ofMainBundle: [ImportedType] { from(infoDictionary: Bundle.main.infoDictionary) }
}

/// UTI questions answered by the system, with test injection points.
public struct TypeOracle {
    /// Type of a file (or bundle folder) with this lower-case extension.
    public var resolveExtension: (String) -> String
    /// Type of a file with this exact name ("README", ".env", "go.mod").
    public var resolveFileName: (String) -> String
    public var conforms: (String, String) -> Bool
    public var isDeclared: (String) -> Bool
    /// All types an identifier conforms to, if the oracle can list them: one lookup per query
    /// instead of one `conforms` call per claim (hundreds). Nil = ask `conforms`.
    public var supertypes: ((String) -> Set<String>)?
    /// Filename extensions a type declares (its tags), lower case; empty when unknown. The thumbnail agent
    /// checks these against its forbidden list.
    public var filenameExtensions: (String) -> [String]

    /// Without `resolveFileName` a name resolves through its extension, else to public.data.
    public init(resolveExtension: @escaping (String) -> String, resolveFileName: ((String) -> String)? = nil,
                conforms: @escaping (String, String) -> Bool, isDeclared: @escaping (String) -> Bool,
                supertypes: ((String) -> Set<String>)? = nil, filenameExtensions: ((String) -> [String])? = nil) {
        self.supertypes = supertypes
        self.filenameExtensions = filenameExtensions ?? { _ in [] }
        self.resolveExtension = resolveExtension
        self.resolveFileName = resolveFileName ?? { name in
            let e = (name as NSString).pathExtension.lowercased()
            return e.isEmpty ? "public.data" : resolveExtension(e)
        }
        self.conforms = conforms; self.isDeclared = isDeclared
    }

    public static let system = TypeOracle(
        resolveExtension: systemType(forExtension:),
        resolveFileName: systemType(forFileName:),
        conforms: { a, b in
            if a == b { return true }
            guard let ta = UTType(a), let tb = UTType(b) else { return false }
            return ta.conforms(to: tb)
        },
        isDeclared: { id in UTType(id)?.isDeclared ?? false },
        supertypes: { id in Set((UTType(id)?.supertypes ?? []).map(\.identifier)) },
        filenameExtensions: { id in (UTType(id)?.tags[.filenameExtension] ?? []).map { $0.lowercased() } })

    /// `conforms(id, claim)` for many claims about the same type.
    func conformanceTest(for id: String) -> (String) -> Bool {
        guard let all = supertypes?(id) else { return { conforms(id, $0) } }
        return { $0 == id || all.contains($0) }
    }

    /// Extensions that are bundle folders in practice although macOS also declares a flat-file
    /// type for them (the plain lookup returns com.apple.application-file for "app").
    static let bundleExtensions: Set<String> = ["app"]

    /// `UTType(filenameExtension:)` answers for flat files only: bundle folders (.xcodeproj,
    /// .framework, .kext) come back as dyn.* although Finder sees a declared directory type.
    static func systemType(forExtension ext: String) -> String {
        let file = UTType(filenameExtension: ext)
        let fileIsDynamic = file?.isDynamic ?? true
        if fileIsDynamic || bundleExtensions.contains(ext),
           let dir = UTType(filenameExtension: ext, conformingTo: .directory), dir.isDeclared {
            return dir.identifier
        }
        return file?.identifier ?? DynUTI.identifier(forFilenameExtension: ext)
    }

    /// macOS declares types for some bare names (README, COPYING, Makefile) and offers no lookup
    /// for them, so this asks for the type of an empty temporary file with that name.
    static func systemType(forFileName name: String) -> String {
        let fm = FileManager.default
        let ext = (name as NSString).pathExtension.lowercased()
        let fallback = ext.isEmpty ? "public.data" : systemType(forExtension: ext)
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 255,
              !name.contains("/"), !name.unicodeScalars.contains("\0") else { return fallback }
        let dir = fm.temporaryDirectory.appendingPathComponent("dikiz-type-\(UUID().uuidString)", isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return fallback }
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent(name, isDirectory: false)
        guard fm.createFile(atPath: file.path, contents: nil) else { return fallback }
        return DikizLog.contentTypeIdentifier(of: file) ?? fallback
    }

    /// Same answers, cached (diagnostics asks the same pairs many times).
    public func memoized() -> TypeOracle {
        let cache = OracleCache()
        let base = self
        return TypeOracle(
            resolveExtension: { e in cache.string("r\u{1}" + e) { base.resolveExtension(e) } },
            resolveFileName: { n in cache.string("n\u{1}" + n) { base.resolveFileName(n) } },
            conforms: { a, b in cache.bool("c\u{1}" + a + "\u{1}" + b) { base.conforms(a, b) } },
            isDeclared: { id in cache.bool("d\u{1}" + id) { base.isDeclared(id) } },
            supertypes: base.supertypes.map { make in { id in cache.set(id) { make(id) } } },
            filenameExtensions: { id in cache.list("x\u{1}" + id) { base.filenameExtensions(id) } })
    }

    /// Adds our imported declarations (for "after install" answers before Dikiz is registered).
    public func including(_ imports: [ImportedType]) -> TypeOracle {
        let byID = Dictionary(imports.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
        let base = self
        return TypeOracle(
            resolveExtension: base.resolveExtension,
            resolveFileName: base.resolveFileName,
            conforms: { a, b in
                if a == b { return true }
                if let imp = byID[a], !base.isDeclared(a) {
                    return imp.conformsTo.contains { $0 == b || base.conforms($0, b) }
                }
                return base.conforms(a, b)
            },
            isDeclared: { id in byID[id] != nil || base.isDeclared(id) },
            supertypes: base.supertypes.map { make in
                { id in
                    guard let imp = byID[id], !base.isDeclared(id) else { return make(id) }
                    return imp.conformsTo.reduce(into: Set(imp.conformsTo)) { $0.formUnion(make($1)) }
                }
            },
            filenameExtensions: { id in
                if let imp = byID[id], !base.isDeclared(id) { return imp.extensions }
                return base.filenameExtensions(id)
            })
    }
}

/// What diagnostics knows about one queried extension, file name or UTI.
public struct TypeFacts: Hashable, Sendable {
    public enum QueryKind: String, Sendable { case fileExtension, fileName, identifier }

    public let query: String
    public let kind: QueryKind
    /// Lower-case extension (nil for UTIs and extensionless names).
    public let ext: String?
    /// What this Mac resolves right now.
    public let systemIdentifier: String
    /// Used for prediction: our imported id when the system still says dyn.* and Dikiz imports it.
    public let identifier: String
    public let isDynamic: Bool
    /// `identifier` is one of our imports that LaunchServices does not know yet (Dikiz not registered).
    public let assumedImport: Bool
    /// `identifier` is declared by our Info.plist (we import it), so thumbnails can reach us.
    public let declaredByDikiz: Bool
    public let entryID: String?
    public let family: String?
    public let previewAppex: String?
    public let thumbnailAppex: String?

    /// Parses a query: "Dockerfile"/".gitignore" style names, "md"/".md"/"PDF" style extensions,
    /// "public.json"/"dyn.…" style UTIs.
    /// `substituteImports`: answer for "after install" when the system still says dyn.* for an
    /// extension we import (Dikiz not registered yet).
    public static func resolve(_ rawQuery: String, oracle: TypeOracle, imports: [ImportedType],
                               substituteImports: Bool = true) -> TypeFacts {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = q.lowercased()
        let kind = queryKind(q, oracle: oracle)
        var ext: String?
        let system: String
        switch kind {
        case .identifier:
            system = q
        case .fileExtension:
            let e = lower.hasPrefix(".") ? String(lower.dropFirst()) : lower
            ext = e
            system = oracle.resolveExtension(e)
        case .fileName:
            let e = (q as NSString).pathExtension.lowercased()
            ext = e.isEmpty ? nil : e
            // "Foo.app" means the bundle folder; everything else is asked by its full name
            // (most extensionless names are public.data, README is plain text).
            if let bundle = ext.map(oracle.resolveExtension), oracle.conforms(bundle, "public.directory") {
                system = bundle
            } else {
                system = oracle.resolveFileName(q)
            }
        }
        var identifier = system
        var assumed = false
        if substituteImports, system.hasPrefix("dyn."), let e = ext, let imp = imports.first(where: { $0.extensions.contains(e) }) {
            identifier = imp.identifier
            assumed = true
        }
        let declaredByUs = imports.contains { $0.identifier == identifier }
        let entry: CatalogEntry?
        switch kind {
        case .identifier: entry = Catalog.entry(forUTI: identifier)
        case .fileExtension: entry = Catalog.entry(forExtension: ext ?? "") ?? Catalog.entry(forUTI: identifier)
        case .fileName:
            entry = Catalog.entry(for: URL(fileURLWithPath: "/dikiz-query").appendingPathComponent(q), contentType: identifier)
        }
        return TypeFacts(query: q, kind: kind, ext: ext, systemIdentifier: system, identifier: identifier,
                         isDynamic: identifier.hasPrefix("dyn."), assumedImport: assumed, declaredByDikiz: declaredByUs,
                         entryID: entry?.id, family: entry?.family, previewAppex: entry?.preview,
                         thumbnailAppex: entry?.thumbnail)
    }

    /// Dotfiles that also look like an extension: ".env" is the file, "env" the extension.
    static let knownDotfiles: Set<String> = [".env", ".envrc"]

    static func queryKind(_ q: String, oracle: TypeOracle) -> QueryKind {
        let lower = q.lowercased()
        let isCatalogName = Catalog.all.contains { e in e.filenames.contains { $0.lowercased() == lower } }
        if isCatalogName || knownDotfiles.contains(lower) { return .fileName }
        if q.hasPrefix("dyn.") { return .identifier }
        func isKnownExtension(_ e: String) -> Bool {
            Catalog.entry(forExtension: e) != nil || oracle.isDeclared(oracle.resolveExtension(e))
        }
        if q.hasPrefix(".") {                                         // ".pdf" or ".gitignore", ".env.local"
            let rest = String(lower.dropFirst())
            return !rest.isEmpty && !rest.contains(".") && isKnownExtension(rest) ? .fileExtension : .fileName
        }
        if q.contains(".") {                                          // "public.json" or "a.md"
            return !q.contains("/") && oracle.isDeclared(q) ? .identifier : .fileName
        }
        let isSystemName = { oracle.resolveFileName(q) != "public.data" }   // "COPYING", "makefile"
        if q.first?.isUppercase == true {
            if isSystemName() { return .fileName }
            return isKnownExtension(lower) ? .fileExtension : .fileName     // "HEIC" or "CHANGELOG"
        }
        return !isKnownExtension(lower) && isSystemName() ? .fileName : .fileExtension
    }

    /// Default query list: every extension and file name in the catalog, catalog order.
    public static func catalogQueries(entries: [CatalogEntry] = Catalog.all) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for e in entries {
            for x in e.extensions where seen.insert(x).inserted { out.append(x) }
            for n in e.filenames where seen.insert(n.lowercased()).inserted { out.append(n) }
        }
        return out
    }
}

final class OracleCache: @unchecked Sendable {
    private var strings: [String: String] = [:]
    private var bools: [String: Bool] = [:]
    private var sets: [String: Set<String>] = [:]
    private var lists: [String: [String]] = [:]
    private let lock = NSLock()

    func string(_ key: String, _ make: () -> String) -> String {
        if let v = lock.withLock({ strings[key] }) { return v }
        let v = make()
        lock.withLock { strings[key] = v }
        return v
    }

    func set(_ key: String, _ make: () -> Set<String>) -> Set<String> {
        if let v = lock.withLock({ sets[key] }) { return v }
        let v = make()
        lock.withLock { sets[key] = v }
        return v
    }

    func list(_ key: String, _ make: () -> [String]) -> [String] {
        if let v = lock.withLock({ lists[key] }) { return v }
        let v = make()
        lock.withLock { lists[key] = v }
        return v
    }

    func bool(_ key: String, _ make: () -> Bool) -> Bool {
        if let v = lock.withLock({ bools[key] }) { return v }
        let v = make()
        lock.withLock { bools[key] = v }
        return v
    }
}
