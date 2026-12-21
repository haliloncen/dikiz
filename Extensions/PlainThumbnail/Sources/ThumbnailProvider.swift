import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import PlainKit

/// Principal class of PlainThumbnail.appex. Keep it thin: logic lives in DikizKit.
final class ThumbnailProvider: DikizThumbnailProvider {
    override var appex: Appex { .plainThumbnail }

    override func drawing(for input: ThumbnailInput, entry: CatalogEntry?) throws -> ThumbnailDrawing? {
        try PlainThumbnails.drawing(for: input)
    }
}
