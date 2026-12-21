import Foundation
import Yams

/// Type identifiers macOS itself declares: exported or imported by a bundle on the sealed system
/// volume (CoreTypes.bundle and its sub-bundles, the apps in /System, CoreServices, frameworks).
///
/// Why it matters: Quick Look sends a file to our extensions by its type, and the thumbnail agent
/// cannot use an id nobody declares (macOS 27.3: `org.jsoncanvas.canvas` and `org.matroska.mka`
/// were declared by another app at 14:00 and by nobody at 19:00; `.canvas` and `.mka` fell back to
/// `dyn.*` and got no thumbnail). So every id the catalog claims must be declared by macOS or by
/// Dikiz itself (`imports:`), never only by another app (`CatalogValidator.declarationProblems`).
/// Xcode is another app here: it is not on every Mac.
///
/// `Catalog/system-types.yaml` records which of the catalog's ids macOS declares, and which system types
/// carry the extensions Dikiz's imports name; `scripts/gen-catalog` rewrites it from `scanDeclarations()` on the
/// macOS it names, `scripts/gen-catalog --record` on any. The record is one Mac's view (the macOS it names):
/// `gen-catalog`, `--check` and `CatalogToolTests` compare it with the running Mac only when that runs the same
/// macOS, and only warn otherwise (an update, another Mac, GitHub's runner).
///
/// The app runs from macOS 26. A type macOS 27 added to CoreTypes is "system" in the record but undeclared
/// on 26, so importing an id macOS declares is allowed (`CatalogValidator.declarationProblems`):
/// where the system declares it, the system's declaration wins; where it does not, Dikiz's import declares it.
public enum SystemTypes {
    /// Where system bundles with type declarations live (macOS 27.3; matches LaunchServices' own list
    /// for every id the catalog uses, `lsregister -dump`, 2026-12-19).
    public static let roots = [
        "/System/Library/CoreServices", "/System/Applications", "/System/Library/Frameworks",
        "/System/Library/PrivateFrameworks", "/System/Library/Input Methods",
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
    ]

    public static let fileName = "Catalog/system-types.yaml"

    /// Folders that never hold a bundle's Info.plist.
    static let skipped: Set<String> = ["_CodeSignature", "Headers", "PrivateHeaders", "Modules", "_MASReceipt"]

    /// Lower-cased id -> Info.plist path (shortened, see `shortPath`) of every exported or imported
    /// declaration under `roots`. About 4,500 Info.plists, about a second.
    public static func scan(roots: [String] = roots) -> [String: String] { scanDeclarations(roots: roots).ids }

    /// What the system bundles declare.
    public struct Declarations {
        /// Lower-cased id -> shortened Info.plist path (`scan()`).
        public var ids: [String: String] = [:]
        /// Lower-cased filename extension -> ids (as declared) of the system types that carry it.
        public var extensions: [String: Set<String>] = [:]
    }

    public static func scanDeclarations(roots: [String] = roots) -> Declarations {
        var out: [String: String] = [:]
        var tags: [String: Set<String>] = [:]
        let fm = FileManager.default
        for root in roots {
            guard let walker = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in walker {
                let name = url.lastPathComponent
                if skipped.contains(name) || name.hasSuffix(".lproj") || name.hasSuffix(".nib") || name.hasSuffix(".storyboardc") {
                    walker.skipDescendants()
                    continue
                }
                guard name == "Info.plist", let data = try? Data(contentsOf: url),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
                for key in ["UTExportedTypeDeclarations", "UTImportedTypeDeclarations"] {
                    for decl in plist[key] as? [[String: Any]] ?? [] {
                        guard let id = decl["UTTypeIdentifier"] as? String else { continue }
                        let spec = decl["UTTypeTagSpecification"] as? [String: Any]
                        let exts = (spec?["public.filename-extension"] as? [String]) ?? (spec?["public.filename-extension"] as? String).map { [$0] } ?? []
                        for ext in exts { tags[ext.lowercased(), default: []].insert(id) }
                        let lower = id.lowercased(), bundle = shortPath(url.path)
                        // One bundle per id whatever the walk order: CoreTypes first, then by path.
                        if let current = out[lower], rank(current) <= rank(bundle) { continue }
                        out[lower] = bundle
                    }
                }
            }
        }
        return Declarations(ids: out, extensions: tags)
    }

    static func rank(_ bundle: String) -> (Int, String) { (bundle.hasPrefix("CoreServices/CoreTypes.bundle") ? 0 : 1, bundle) }

    /// "CoreServices/CoreTypes.bundle" from "/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist".
    static func shortPath(_ path: String) -> String {
        var p = path
        for suffix in ["/Contents/Info.plist", "/Resources/Info.plist", "/Info.plist"] where p.hasSuffix(suffix) {
            p.removeLast(suffix.count)
            break
        }
        for prefix in ["/System/Volumes/Preboot/Cryptexes/App/System/", "/System/Library/", "/System/"] where p.hasPrefix(prefix) {
            p.removeFirst(prefix.count)
            break
        }
        return p
    }

    /// Every id the catalog relies on: the non-dyn claims of entries that have an appex, and the
    /// `conforms_to` targets of the imports.
    public static func referenced(_ files: [CatalogFile]) -> Set<String> {
        var out = Set<String>()
        for t in files.flatMap(\.types) {
            if t.preview != nil || t.thumbnail != nil { out.formUnion(t.claimed.filter { !$0.hasPrefix("dyn.") }) }
            for imp in t.importList { out.formUnion(imp.conforms_to) }
        }
        return out
    }

    /// The list file's content for `files`: referenced ids that `system` (from `scan()`) declares.
    public static func list(for files: [CatalogFile], system: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for id in referenced(files) {
            if let bundle = system[id.lowercased()] { out[id] = bundle }
        }
        return out
    }

    /// The extensions Dikiz's imports carry that system types carry too: extension -> those system ids.
    public static func extensionOwners(for files: [CatalogFile], system: Declarations) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for imp in files.flatMap({ $0.types.flatMap(\.importList) }) {
            for ext in imp.extensions {
                if let owners = system.extensions[ext.lowercased()], !owners.isEmpty { out[ext.lowercased()] = owners.sorted() }
            }
        }
        return out
    }

    /// `Catalog/system-types.yaml`.
    public struct Record: Equatable {
        /// "27.3": the macOS the record was scanned on.
        public var macos: String?
        public var types: [String: String]
        public var extensions: [String: [String]]

        public init(macos: String? = currentMacOS, types: [String: String], extensions: [String: [String]] = [:]) {
            self.macos = macos
            self.types = types
            self.extensions = extensions
        }

        /// Extension -> system ids, for `CatalogValidator.declarationProblems`.
        public var extensionOwners: [String: Set<String>] { extensions.mapValues(Set.init) }
    }

    /// The record of this Mac for `files`.
    public static func record(for files: [CatalogFile], system: Declarations) -> Record {
        Record(types: list(for: files, system: system.ids), extensions: extensionOwners(for: files, system: system))
    }

    /// "27.3".
    public static var currentMacOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    struct File: Codable {
        var macos: String?
        var types: [String: String]
        var extensions: [String: [String]]?
    }

    public static func load(repo: URL) throws -> [String: String] { try loadRecord(repo: repo).types }

    public static func loadRecord(repo: URL) throws -> Record {
        let text = try String(contentsOf: repo.appendingPathComponent(fileName), encoding: .utf8)
        let file = try YAMLDecoder().decode(File.self, from: text)
        return Record(macos: file.macos, types: file.types, extensions: file.extensions ?? [:])
    }

    /// Lines that tell how `recorded` differs from `scanned` (empty: the same).
    public static func differences(recorded: Record, scanned: Record) -> [String] {
        var out: [String] = []
        let gone = Set(recorded.types.keys).subtracting(scanned.types.keys).sorted()
        let new = Set(scanned.types.keys).subtracting(recorded.types.keys).sorted()
        if !gone.isEmpty { out.append("macOS no longer declares: \(gone.joined(separator: ", "))") }
        if !new.isEmpty { out.append("not listed yet: \(new.joined(separator: ", "))") }
        if recorded.extensions != scanned.extensions {
            let keys = Set(recorded.extensions.keys).union(scanned.extensions.keys).filter { recorded.extensions[$0] != scanned.extensions[$0] }.sorted()
            out.append("extension owners differ: \(keys.joined(separator: ", "))")
        }
        return out
    }

    public static func yaml(_ types: [String: String]) -> String { yaml(Record(types: types)) }

    public static func yaml(_ record: Record) -> String {
        var out = """
        # GENERATED by scripts/gen-catalog (SystemTypes.scanDeclarations). Do not edit.
        # types: the type ids the catalog claims (or conforms an import to) that macOS itself declares, with
        # the system bundle that declares them. Every other claimed id needs an `imports:` entry in its catalog
        # (CatalogValidator.declarationProblems): an id only another app declares disappears with that app.
        # extensions: extensions Dikiz's imports carry that system types carry as well (an import must not:
        # the system type keeps the extension, and the import's tag only adds a conflict).
        # Scanned on macOS \(record.macos ?? "?"). The app runs from macOS 26: an id listed here may be missing
        # there, so importing a listed id is allowed. After a macOS update run scripts/gen-catalog and read the
        # diff: a removed line is a type macOS stopped declaring.
        macos: "\(record.macos ?? "?")"
        types:

        """
        for (id, bundle) in record.types.sorted(by: { $0.key < $1.key }) {
            out += "  \(id): \"\(bundle)\"\n"
        }
        if !record.extensions.isEmpty {
            out += "extensions:\n"
            for (ext, ids) in record.extensions.sorted(by: { $0.key < $1.key }) {
                out += "  \"\(ext)\": [\(ids.map { "\"\($0)\"" }.joined(separator: ", "))]\n"
            }
        }
        return out
    }
}
