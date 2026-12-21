import AppKit
import ContainerCore
import Core
import DataKit
import DesignKit
import DiagramKit
import EbookKit
import FolderKit
import Highlight
import MarkdownCore
import MediaKit
import PackageKit
import PlainKit
import Print3D
import RenderKit
import TypeCatalog

/// In-process dispatch to the same factories and hooks the appexes call
/// (Extensions/*/Sources; keep the two in sync). `dikiz-render` uses it too.
public enum RenderRouter {
    public enum RouteError: Error, CustomStringConvertible {
        case unknownAppex(String)
        public var description: String {
            switch self { case .unknownAppex(let a): return "unknown appex \(a)" }
        }
    }

    @MainActor
    public static func previewView(appex: Appex, input: PreviewInput) async throws -> NSView {
        switch appex {
        case .codePreview:
            if let animation = LottieSupport.previewIfAnimation(input.url) { return animation }
            return try await CodePreview.makeView(for: input)
        case .plainPreview: return try await PlainPreview.makeView(for: input)
        case .markdownPreview: return try await MarkdownPreview.makeView(for: input)
        case .print3DPreview: return try await Print3DPreview.makeView(for: input)
        case .dataPreview: return try await DataPreview.makeView(for: input)
        case .archivePreview:
            ArchivePreview.textStyler = { CodeHighlighter.attributed($0, path: $1, fontSize: $2, dark: $3) }
            return try await ArchivePreview.makeView(for: input)
        case .packagePreview: return try await PackagePreview.makeView(for: input)
        case .mediaPreview: return try await MediaPreview.makeView(for: input)
        case .designPreview: return try await DesignPreview.makeView(for: input)
        case .ebookPreview: return try await EbookPreview.makeView(for: input)
        case .diagramPreview: return try await DiagramPreview.makeView(for: input)
        case .folderPreview: return try await FolderPreview.makeView(for: input)
        default: throw RouteError.unknownAppex(appex.rawValue)
        }
    }

    /// Same dispatch as TextThumbnail/MediaThumbnail's `drawing(for:entry:)`.
    public static func thumbnail(appex: Appex, input: ThumbnailInput, family: String?) throws -> ThumbnailDrawing? {
        switch appex {
        case .textThumbnail:
            switch family {
            case "markdown": return try MarkdownThumbnails.drawing(for: input) ?? CodeThumbnails.drawing(for: input)
            case "data":
                // Property lists: DataKit's masked XML text on Highlight's code page.
                if let text = DataThumbnails.propertyListText(for: input) { return CodeThumbnails.drawing(maskedText: text, languageID: "xml", for: input) }
                return try DataThumbnails.drawing(for: input)
            default: return try CodeThumbnails.drawing(for: input)
            }
        case .plainThumbnail: return try PlainThumbnails.drawing(for: input)
        case .print3DThumbnail: return try Print3DThumbnails.drawing(for: input)
        case .mediaThumbnail:
            switch family {
            case "design": return try DesignThumbnails.drawing(for: input)
            case "ebook": return try EbookThumbnails.drawing(for: input)
            case "package": return try PackageThumbnails.drawing(for: input)
            case "archive": return try ArchiveThumbnails.drawing(for: input)
            case "data": return try DataThumbnails.drawing(for: input)
            case "diagram": return try DiagramThumbnails.drawing(for: input)
            default: return try MediaThumbnails.drawing(for: input)
            }
        default: throw RouteError.unknownAppex(appex.rawValue)
        }
    }
}

/// Which appexes would handle a file, before rendering.
public struct RenderPlan: Sendable, Equatable {
    /// What Finder does with the preview of this file.
    public enum PreviewReach: Sendable, Equatable {
        /// Quick Look sends this type to `preview`.
        case dikiz
        /// Apple's own preview wins for this type (Quick Look's built-in viewer or an exact Apple claim).
        case appleKeeps
        /// None of our extensions claims the type.
        case notSent
    }

    public let url: URL
    public let contentType: String?
    public let entryID: String?
    public let family: String?
    public let entryName: String?
    /// Appex the catalog names for this file (by name, then extension).
    public let routedPreview: Appex?
    public let routedThumbnail: Appex?
    /// Appex used here: the one whose claims match the file's type, as Quick Look picks it
    /// (a Dockerfile is public.data and goes to PlainPreview whatever the catalog names);
    /// for a type nobody of ours claims, the catalog's choice or the catch-all.
    public let preview: Appex
    public let previewReach: PreviewReach
    /// Routed thumbnail appex; the catch-all PlainThumbnail for files the catalog does not know;
    /// nil when the catalog entry deliberately has no thumbnail (folders, key files).
    public let thumbnail: Appex?
    /// Finder asks one of our extensions for this type's thumbnail (Apple's may still win:
    /// Diagnostics shows that). False for public.data and undeclared extensions.
    public let thumbnailReachable: Bool
    public let previewEnabled: Bool
    public let thumbnailEnabled: Bool
    public let fileSize: Int64?
    public let isDirectory: Bool

    public static func make(for url: URL, settings: SharedSettings, claims: DikizClaims = .current) -> RenderPlan {
        // Finder previews what a symbolic link points to.
        let target = url.resolvingSymlinksInPath()
        let uti = DikizLog.contentTypeIdentifier(of: target)
        let entry = Catalog.entry(for: url, contentType: uti)
        let rp = entry?.preview.flatMap(Appex.init(rawValue:))
        let rt = entry?.thumbnail.flatMap(Appex.init(rawValue:))
        let byType = uti.flatMap { claims.preview(forType: $0) }
        let p = byType ?? rp ?? .plainPreview
        let isDir = FileReading.isDirectory(target)
        let t: Appex? = rt ?? (entry == nil && !isDir ? .plainThumbnail : nil)
        let asked = uti.map { claims.thumbnailReachable(forType: $0, extension: url.pathExtension.lowercased()) } ?? false
        return RenderPlan(url: url, contentType: uti, entryID: entry?.id, family: entry?.family, entryName: entry?.name,
                          routedPreview: rp, routedThumbnail: rt, preview: p,
                          previewReach: uti.map { claims.previewReach(forType: $0) } ?? .notSent,
                          thumbnail: t, thumbnailReachable: asked,
                          previewEnabled: settings.isEnabled(p), thumbnailEnabled: t.map { settings.isEnabled($0, catalogFamily: entry?.family) } ?? false,
                          fileSize: FileReading.size(of: target), isDirectory: isDir)
    }

    public func previewInput(settings: SharedSettings) -> PreviewInput {
        PreviewInput(url: url, contentType: contentType, catalogEntryID: entryID, catalogFamily: family, settings: settings)
    }

    public func thumbnailInput(maximumSize: CGSize, scale: CGFloat) -> ThumbnailInput {
        ThumbnailInput(url: url, maximumSize: maximumSize, scale: scale, contentType: contentType)
    }
}

/// What this build's extensions claim (embedded Info.plists, else the catalog) against Apple's extensions
/// as `AppleQuickLookLists` describes them, answered with the same rules as Diagnostics.
public struct DikizClaims {
    let extensions: [InstalledExtension]
    let imports: [ImportedType]
    let oracle: TypeOracle
    let lists: AppleQuickLookLists
    /// Apple's preview of STL/OBJ/PLY (Hydra) is ignored with pluginkit ("3D takeover" in General).
    public let hydraPreviewIgnored: Bool

    public init(extensions: [InstalledExtension], imports: [ImportedType], oracle: TypeOracle,
                lists: AppleQuickLookLists = .current, hydraPreviewIgnored: Bool = false) {
        self.extensions = extensions; self.imports = imports; self.lists = lists
        self.hydraPreviewIgnored = hydraPreviewIgnored
        self.oracle = oracle.including(imports).memoized()
    }

    private init(copying c: DikizClaims, hydraPreviewIgnored: Bool) {
        extensions = c.extensions; imports = c.imports; oracle = c.oracle; lists = c.lists
        self.hydraPreviewIgnored = hydraPreviewIgnored
    }

    /// Read once: the running app's bundle does not change.
    public static let current = DikizClaims(extensions: ExtensionInventory.virtualDikiz(), imports: ImportedType.ofMainBundle, oracle: .system)

    public func with(hydraPreviewIgnored: Bool) -> DikizClaims {
        hydraPreviewIgnored == self.hydraPreviewIgnored ? self : DikizClaims(copying: self, hydraPreviewIgnored: hydraPreviewIgnored)
    }

    private var all: [InstalledExtension] { extensions + lists.appleExtensions(hydraPreviewIgnored: hydraPreviewIgnored) }

    /// Our appex Quick Look sends this type's preview to, if any.
    public func preview(forType uti: String) -> Appex? {
        appex(QuickLookPredictor.preview(for: facts(uti, ext: nil), extensions: all, oracle: oracle, lists: lists))
    }

    public func previewReach(forType uti: String) -> RenderPlan.PreviewReach {
        let p = QuickLookPredictor.preview(for: facts(uti, ext: nil), extensions: all, oracle: oracle, lists: lists)
        if appex(p) != nil { return .dikiz }
        // Apple keeps a type we claim exactly; a type we do not claim (or only through a supertype) is not sent.
        return p.appleWins && p.candidates.contains { $0.ext.owner == .dikiz } ? .appleKeeps : .notSent
    }

    public func thumbnailReachable(forType uti: String, extension ext: String) -> Bool {
        // Once Dikiz is registered, an extension it imports stops being dyn.*.
        let imported = uti.hasPrefix("dyn.") ? imports.first { $0.extensions.contains(ext) }?.identifier : nil
        let f = facts(imported ?? uti, ext: ext.isEmpty ? nil : ext)
        return appex(QuickLookPredictor.thumbnail(for: f, extensions: all, oracle: oracle, lists: lists)) != nil
    }

    private func appex(_ p: QuickLookPredictor.Prediction) -> Appex? {
        guard let id = p.winner?.ext.bundleID else { return nil }
        return Appex.allCases.first { $0.bundleIdentifier == id }
    }

    private func facts(_ uti: String, ext: String?) -> TypeFacts {
        TypeFacts(query: uti, kind: .identifier, ext: ext, systemIdentifier: uti, identifier: uti, isDynamic: uti.hasPrefix("dyn."),
                  assumedImport: false, declaredByDikiz: imports.contains { $0.identifier == uti }, entryID: nil, family: nil,
                  previewAppex: nil, thumbnailAppex: nil)
    }
}
