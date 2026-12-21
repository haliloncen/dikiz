import Foundation
import UniformTypeIdentifiers

/// Runtime lookup over the generated catalog (Sources/TypeCatalog/Generated/*.swift).
public enum Catalog {
    /// All families, in a fixed order; each family file is generated from Catalog/<family>.yaml.
    public static let families: [String: [CatalogEntry]] = [
        "code": GeneratedCatalog.code,
        "markdown": GeneratedCatalog.markdown,
        "plain": GeneratedCatalog.plain,
        "print3d": GeneratedCatalog.print3d,
        "data": GeneratedCatalog.data,
        "archive": GeneratedCatalog.archive,
        "package": GeneratedCatalog.package,
        "media": GeneratedCatalog.media,
        "design": GeneratedCatalog.design,
        "ebook": GeneratedCatalog.ebook,
        "diagram": GeneratedCatalog.diagram,
        "folder": GeneratedCatalog.folder,
    ]

    public static let familyOrder = ["code", "markdown", "plain", "print3d", "data", "archive",
                                     "package", "media", "design", "ebook", "diagram", "folder"]

    public static let all: [CatalogEntry] = familyOrder.flatMap { families[$0] ?? [] }

    private static let byExtension: [String: CatalogEntry] = {
        var map: [String: CatalogEntry] = [:]
        for e in all { for x in e.extensions where map[x] == nil { map[x] = e } }
        return map
    }()

    private static let byFilename: [String: CatalogEntry] = {
        var map: [String: CatalogEntry] = [:]
        for e in all { for n in e.filenames where map[n.lowercased()] == nil { map[n.lowercased()] = e } }
        return map
    }()

    /// Best entry for a file: exact name, then name pattern, then extension, then UTI.
    public static func entry(for url: URL, contentType: String? = nil) -> CatalogEntry? {
        let name = url.lastPathComponent
        if let e = byFilename[name.lowercased()] { return e }
        for e in all {
            for p in e.filenamePatterns where Glob.matches(p, name) { return e }
        }
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty, let e = byExtension[ext] { return e }
        if let uti = contentType ?? (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier {
            return entry(forUTI: uti)
        }
        return nil
    }

    public static func entry(forExtension ext: String) -> CatalogEntry? {
        byExtension[ext.lowercased()]
    }

    public static func entry(forUTI uti: String) -> CatalogEntry? {
        all.first { $0.allIdentifiers.contains(uti) }
    }
}

/// Minimal glob: `*` and `?` only, case-insensitive.
public enum Glob {
    public static func matches(_ pattern: String, _ name: String) -> Bool {
        let p = Array(pattern.lowercased()), s = Array(name.lowercased())
        var pi = 0, si = 0, star = -1, mark = 0
        while si < s.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == s[si]) { pi += 1; si += 1 }
            else if pi < p.count && p[pi] == "*" { star = pi; mark = si; pi += 1 }
            else if star >= 0 { pi = star + 1; mark += 1; si = mark }
            else { return false }
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}
