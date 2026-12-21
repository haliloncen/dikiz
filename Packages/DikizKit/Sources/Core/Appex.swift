import Foundation

/// Kind of Quick Look extension.
public enum AppexKind: String, Sendable, CaseIterable {
    case preview
    case thumbnail
}

/// Every embedded extension. Target name == appex bundle name == `rawValue`.
/// A new appex needs its target (project.yml), its catalog family and a case here.
public enum Appex: String, Sendable, CaseIterable {
    // previews (view-based)
    case codePreview = "CodePreview"
    case plainPreview = "PlainPreview"
    case markdownPreview = "MarkdownPreview"
    case print3DPreview = "Print3DPreview"
    case dataPreview = "DataPreview"
    case archivePreview = "ArchivePreview"
    case packagePreview = "PackagePreview"
    case mediaPreview = "MediaPreview"
    case designPreview = "DesignPreview"
    case ebookPreview = "EbookPreview"
    case diagramPreview = "DiagramPreview"
    case folderPreview = "FolderPreview"
    // thumbnails
    case textThumbnail = "TextThumbnail"
    case plainThumbnail = "PlainThumbnail"
    case print3DThumbnail = "Print3DThumbnail"
    case mediaThumbnail = "MediaThumbnail"

    public var kind: AppexKind {
        rawValue.hasSuffix("Thumbnail") ? .thumbnail : .preview
    }

    /// Short family name, also the os.Logger category ("code", "text", "print3d", ...).
    public var family: String {
        let base = rawValue
            .replacingOccurrences(of: "Preview", with: "")
            .replacingOccurrences(of: "Thumbnail", with: "")
        return base.lowercased()
    }

    /// `works.halil.dikiz.<family>.<kind>`
    public var bundleIdentifier: String {
        "\(Brand.bundlePrefix).\(family).\(kind.rawValue)"
    }

    /// Name shown in System Settings > Login Items & Extensions > Quick Look.
    public var displayName: String {
        let family = rawValue
            .replacingOccurrences(of: "Preview", with: "")
            .replacingOccurrences(of: "Thumbnail", with: "")
        return "\(Brand.displayName) \(family) \(kind == .preview ? "Preview" : "Thumbnails")"
    }
}
