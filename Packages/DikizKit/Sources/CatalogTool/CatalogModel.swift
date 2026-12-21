import Foundation
import Yams

/// YAML model of Catalog/<family>.yaml. The types below are the schema.
public struct CatalogFile: Codable, Equatable {
    public var family: String
    public var owner: String?
    public var types: [CatalogType]
}

public struct CatalogType: Codable, Equatable {
    public var id: String
    public var name: String
    public var wave: String?
    public var extensions: [String]?
    public var filenames: [String]?
    public var filename_patterns: [String]?
    public var utis: [String]?
    public var dyn: [String]?
    public var preview: String?
    public var thumbnail: String?
    /// Identifiers claimed by the preview appex but NOT by the thumbnail appex (e.g. video .ts).
    public var thumbnail_exclude: [String]?
    /// Imported type declarations for the host app (extensions no app declares).
    public var imports: [ImportedType]?
    public var notes: String?

    public var extensionList: [String] { (extensions ?? []).map { $0.lowercased() } }
    public var utiList: [String] { utis ?? [] }
    public var dynList: [String] { dyn ?? [] }
    public var importList: [ImportedType] { imports ?? [] }

    /// Everything this entry claims (this-Mac ids, aliases, dyn ids, imported ids).
    public var claimed: [String] {
        var seen = Set<String>(), out: [String] = []
        for id in utiList + dynList + importList.map(\.id) where seen.insert(id).inserted { out.append(id) }
        return out
    }
}

public struct ImportedType: Codable, Equatable {
    public var id: String
    public var description: String
    public var conforms_to: [String]
    /// Filename extensions (no dot). Empty for an id that only needs to be declared (a name-based
    /// type such as Dockerfile, or a type without an extension tag).
    public var extensions: [String]
    /// MIME types (`public.mime-type` tags), optional.
    public var mime_types: [String]? = nil
}

public enum CatalogLoader {
    public static let families = ["code", "markdown", "plain", "print3d", "data", "archive",
                                  "package", "media", "design", "ebook", "diagram", "folder"]

    public static func load(catalogDir: URL) throws -> [CatalogFile] {
        try families.map { family in
            let url = catalogDir.appendingPathComponent("\(family).yaml")
            let text = try String(contentsOf: url, encoding: .utf8)
            var file = try YAMLDecoder().decode(CatalogFile.self, from: text)
            if file.types.isEmpty { file.types = [] }
            return file
        }
    }
}

extension CatalogLoader {
    public static func loadFile(_ url: URL) throws -> CatalogFile {
        try YAMLDecoder().decode(CatalogFile.self, from: String(contentsOf: url, encoding: .utf8))
    }
}
