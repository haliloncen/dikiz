import Foundation
import TypeCatalog
import UniformTypeIdentifiers

public struct CatalogProblem: CustomStringConvertible, Equatable {
    public let file: String
    public let entry: String
    public let message: String
    public var description: String { "\(file).yaml [\(entry)]: \(message)" }
}

public enum CatalogValidator {
    static let previewAppexes = ["CodePreview", "PlainPreview", "MarkdownPreview", "Print3DPreview",
                                 "DataPreview", "ArchivePreview", "PackagePreview", "MediaPreview",
                                 "DesignPreview", "EbookPreview", "DiagramPreview", "FolderPreview"]
    static let thumbnailAppexes = ["TextThumbnail", "PlainThumbnail", "Print3DThumbnail", "MediaThumbnail"]

    /// File extensions macOS 27.3's thumbnail agent never registers a third-party thumbnail
    /// extension for (read from com.apple.quicklook.ThumbnailsAgent). A claimed type with one of
    /// these extensions is dropped, and on this Mac every later entry of the appex's list was
    /// ignored too (docs/architecture.md, "Who draws a type"). The list itself lives in
    /// `TypeCatalog.ThumbnailAgentRules`, shared with the app's Quick Look prediction.
    public static var forbiddenThumbnailExtensions: Set<String> { ThumbnailAgentRules.forbiddenExtensions }

    /// System types whose filename tags include a forbidden extension (UTType on macOS 27.3). The
    /// validator also asks this Mac's type database (`forbiddenTags(ofSystemType:)`); this list is
    /// the fallback for a Mac that does not know the type.
    public static let forbiddenThumbnailTypes: Set<String> = [
        "public.x509-certificate", "public.x509-printable-encoded-archive", "com.rsa.pkcs-12",
        "com.apple.iwork.keynote.key", "com.apple.iwork.keynote.sffkey", "com.apple.keychain",
    ]

    /// Forbidden extensions among the filename tags this Mac's type database gives `id` (empty for
    /// unknown and dyn ids).
    public static func forbiddenTags(ofSystemType id: String) -> [String] {
        guard !id.hasPrefix("dyn."), let type = UTType(id), !type.isDynamic else { return [] }
        let tags = (type.tags[.filenameExtension] ?? []).map { $0.lowercased() }
        return Set(tags).intersection(forbiddenThumbnailExtensions).sorted()
    }

    /// Thumbnail problems of one entry: dyn ids (the agent ignores them and they ended a list) and
    /// types with a forbidden extension. `thumbnail_exclude` keeps an id for the preview only.
    static func thumbnailProblems(_ t: CatalogType) -> [String] {
        guard t.thumbnail != nil else { return [] }
        var out: [String] = []
        let excluded = Set(t.thumbnail_exclude ?? [])
        let forbiddenExts = Set(t.extensionList).intersection(forbiddenThumbnailExtensions)
        let imports = Dictionary(t.importList.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in t.claimed where !excluded.contains(id) && !id.hasPrefix("dyn.") {
            if forbiddenThumbnailTypes.contains(id) {
                out.append("thumbnail claim \(id) is a type with a forbidden extension; add it to thumbnail_exclude")
            } else if let imp = imports[id] {
                let bad = imp.extensions.map { $0.lowercased() }.filter(forbiddenThumbnailExtensions.contains)
                if !bad.isEmpty {
                    out.append("thumbnail claim \(id) tags forbidden extension(s) \(bad.sorted().joined(separator: ", ")); add it to thumbnail_exclude")
                }
            } else if case let tags = forbiddenTags(ofSystemType: id), !tags.isEmpty {
                // A system type the static list does not know (another macOS, a new type).
                out.append("thumbnail claim \(id) is a type with a forbidden extension (\(tags.joined(separator: ", "))); add it to thumbnail_exclude")
            } else if !forbiddenExts.isEmpty {
                // A listed system id may stand for any of the entry's extensions.
                out.append("thumbnail claim \(id) shares an entry with forbidden extension(s) \(forbiddenExts.sorted().joined(separator: ", ")); exclude it or move those extensions to a preview-only entry")
            }
        }
        // dyn ids are never thumbnail claims: `utis` and imports reject them (validate) and
        // CatalogGenerator.claims leaves the `dyn` list out of every thumbnail appex.
        return out
    }

    /// Ids that macOS does not declare and Dikiz does not import, although the catalog relies on them, and
    /// imports that carry an extension a system type carries. `systemTypes`: `Catalog/system-types.yaml`
    /// (ids macOS declares, `SystemTypes`); `systemExtensions`: its `extensions` (extension -> system ids).
    ///
    /// - An id only another app declares dies with that app: on macOS 27.3 `.canvas` and `.mka` became
    ///   `dyn.*` that way and lost their thumbnails (the thumbnail agent takes no dyn claims).
    /// - Importing an id macOS declares is allowed: the list is one Mac's macOS, the app runs from 15, and
    ///   a type 26 or 27 added is undeclared there. Where the system declares it, its declaration wins.
    /// - An import that carries `md` while macOS gives `md` to `net.daringfireball.markdown` adds nothing (the
    ///   system type keeps the extension) and only risks a conflict: it must be imported with `extensions: []`.
    public static func declarationProblems(_ files: [CatalogFile], systemTypes: Set<String>,
                                           systemExtensions: [String: Set<String>] = [:]) -> [CatalogProblem] {
        let system = Set(systemTypes.map { $0.lowercased() })
        let imported = Set(files.flatMap { $0.types.flatMap { $0.importList.map { $0.id.lowercased() } } })
        var problems: [CatalogProblem] = []
        for file in files {
            for t in file.types {
                func fail(_ m: String) { problems.append(CatalogProblem(file: file.family, entry: t.id, message: m)) }
                if t.preview != nil || t.thumbnail != nil {
                    for id in t.claimed where !id.hasPrefix("dyn.") {
                        let lower = id.lowercased()
                        if !system.contains(lower) && !imported.contains(lower) {
                            fail("claims \(id), which macOS does not declare and Dikiz does not import; add an imports: entry (it is dyn.* or unknown wherever the app that declares it is missing)")
                        }
                    }
                }
                for imp in t.importList {
                    for parent in imp.conforms_to where !system.contains(parent.lowercased()) && !imported.contains(parent.lowercased()) {
                        fail("import \(imp.id) conforms to \(parent), which neither macOS nor Dikiz declares")
                    }
                    for ext in imp.extensions {
                        let others = (systemExtensions[ext.lowercased()] ?? []).filter { $0.lowercased() != imp.id.lowercased() }.sorted()
                        if !others.isEmpty {
                            fail("import \(imp.id) carries .\(ext), which macOS gives to \(others.joined(separator: ", ")) (\(SystemTypes.fileName)); import it with extensions: []")
                        }
                    }
                }
            }
        }
        return problems
    }

    public static func validate(_ files: [CatalogFile]) -> [CatalogProblem] {
        var problems: [CatalogProblem] = []
        var extOwner: [String: String] = [:]
        var previewOwner: [String: String] = [:]
        var thumbOwner: [String: String] = [:]
        var ids = Set<String>()
        for file in files {
            for t in file.types {
                func fail(_ m: String) { problems.append(CatalogProblem(file: file.family, entry: t.id, message: m)) }
                if !ids.insert(t.id).inserted { fail("duplicate id") }
                if let p = t.preview, !previewAppexes.contains(p) { fail("unknown preview appex \(p)") }
                if let p = t.thumbnail, !thumbnailAppexes.contains(p) { fail("unknown thumbnail appex \(p)") }
                for ext in t.extensionList {
                    if ext.hasPrefix(".") || ext.contains("/") { fail("extension '\(ext)' must have no dot") }
                    if let other = extOwner[ext] { fail("extension .\(ext) already in \(other)") }
                    extOwner[ext] = "\(file.family)/\(t.id)"
                }
                // dyn ids must be exactly the encoder output for each extension.
                let expected = t.extensionList.map { DynUTI.identifier(forFilenameExtension: $0) }
                let missing = expected.filter { !t.dynList.contains($0) }
                let extra = t.dynList.filter { !expected.contains($0) }
                if !missing.isEmpty { fail("dyn missing: \(missing.joined(separator: ", "))") }
                if !extra.isEmpty { fail("dyn not matching any extension: \(extra.joined(separator: ", ")) (move to utis if it is an alias)") }
                for u in t.utiList where u.hasPrefix("dyn.") {
                    fail("dyn id \(u) belongs in 'dyn' (or delete it)")
                }
                for imp in t.importList {
                    for x in imp.extensions where !t.extensionList.contains(x.lowercased()) {
                        fail("import \(imp.id) tags .\(x) which is not in extensions")
                    }
                    if imp.id.hasPrefix("dyn.") { fail("import id \(imp.id) must not be a dyn id") }
                }
                for p in thumbnailProblems(t) { fail(p) }
                if let p = t.preview {
                    for id in t.claimed {
                        if let other = previewOwner[id], other != p { fail("\(id) already claimed by preview \(other)") }
                        previewOwner[id] = p
                    }
                }
                if let th = t.thumbnail {
                    let excluded = Set(t.thumbnail_exclude ?? [])
                    for id in t.claimed where !excluded.contains(id) {
                        if let other = thumbOwner[id], other != th { fail("\(id) already claimed by thumbnail \(other)") }
                        thumbOwner[id] = th
                    }
                }
            }
        }
        return problems
    }
}
