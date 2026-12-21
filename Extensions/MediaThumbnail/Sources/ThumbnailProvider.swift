import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import ContainerCore
import DataKit
import DesignKit
import DiagramKit
import EbookKit
import MediaKit
import PackageKit

/// Principal class of MediaThumbnail.appex. Keep it thin: logic lives in DikizKit.
final class ThumbnailProvider: DikizThumbnailProvider {
    override var appex: Appex { .mediaThumbnail }

    /// Dispatch by catalog family (each module has its own hook); `DikizHost.RenderRouter` mirrors
    /// this table.
    override func drawing(for input: ThumbnailInput, entry: CatalogEntry?) throws -> ThumbnailDrawing? {
        switch entry?.family {
        case "design": return try DesignThumbnails.drawing(for: input)
        case "ebook": return try EbookThumbnails.drawing(for: input)
        case "package": return try PackageThumbnails.drawing(for: input)
        case "archive": return try ArchiveThumbnails.drawing(for: input)
        case "data": return try DataThumbnails.drawing(for: input)
        case "diagram": return try DiagramThumbnails.drawing(for: input)
        default: return try MediaThumbnails.drawing(for: input)
        }
    }
}
