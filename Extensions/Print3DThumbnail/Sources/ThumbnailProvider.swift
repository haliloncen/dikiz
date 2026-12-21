import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import Print3D

/// Principal class of Print3DThumbnail.appex. Keep it thin: logic lives in DikizKit.
final class ThumbnailProvider: DikizThumbnailProvider {
    override var appex: Appex { .print3DThumbnail }

    override func drawing(for input: ThumbnailInput, entry: CatalogEntry?) throws -> ThumbnailDrawing? {
        try Print3DThumbnails.drawing(for: input)
    }
}
