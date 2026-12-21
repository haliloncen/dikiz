import Foundation

/// One row of Catalog/<family>.yaml, compiled into Swift by scripts/gen-catalog.
public struct CatalogEntry: Sendable, Equatable {
    public let id: String
    public let family: String
    public let name: String
    public let wave: String
    /// Lower-case filename extensions without dot.
    public let extensions: [String]
    /// Exact file names (Dockerfile, Makefile, .gitignore) routed by name inside extensions.
    public let filenames: [String]
    /// Glob patterns on the whole name (".env.*", "*.tar.gz") routed by name.
    public let filenamePatterns: [String]
    /// Identifiers seen on this Mac plus known aliases other apps declare.
    public let utis: [String]
    /// Clean-Mac dyn identifiers (one per extension).
    public let dyn: [String]
    /// Appex target names (Appex.rawValue) or nil when unclaimed.
    public let preview: String?
    public let thumbnail: String?
    /// Ids claimed for the preview only (YAML `thumbnail_exclude`).
    public let thumbnailExclude: [String]

    public init(id: String, family: String, name: String, wave: String, extensions: [String],
                filenames: [String], filenamePatterns: [String], utis: [String], dyn: [String],
                preview: String?, thumbnail: String?, thumbnailExclude: [String] = []) {
        self.id = id; self.family = family; self.name = name; self.wave = wave
        self.extensions = extensions; self.filenames = filenames
        self.filenamePatterns = filenamePatterns; self.utis = utis; self.dyn = dyn
        self.preview = preview; self.thumbnail = thumbnail; self.thumbnailExclude = thumbnailExclude
    }

    /// Every identifier this entry claims.
    public var allIdentifiers: [String] { utis + dyn }

    /// What the thumbnail appex lists for this entry (`ThumbnailAgentRules.thumbnailClaims`, as gen-catalog writes it).
    public var thumbnailIdentifiers: [String] { ThumbnailAgentRules.thumbnailClaims(allIdentifiers, excluding: thumbnailExclude) }
}
