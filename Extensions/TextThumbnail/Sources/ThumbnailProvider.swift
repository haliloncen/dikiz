import AppKit
import AppexSupport
import Core
import RenderKit
import TypeCatalog
import DataKit
import Highlight
import MarkdownCore

/// Principal class of TextThumbnail.appex. Keep it thin: logic lives in DikizKit.
final class ThumbnailProvider: DikizThumbnailProvider {
    override var appex: Appex { .textThumbnail }

    /// Dispatch by catalog family; `DikizHost.RenderRouter` mirrors this table. Tables and
    /// translations never fall back to plain text: that would show a masked password column.
    override func drawing(for input: ThumbnailInput, entry: CatalogEntry?) throws -> ThumbnailDrawing? {
        switch entry?.family {
        case "markdown": return try MarkdownThumbnails.drawing(for: input) ?? CodeThumbnails.drawing(for: input)
        case "data":
            // Property lists: DataKit's masked XML text on Highlight's code page.
            if let text = DataThumbnails.propertyListText(for: input) { return CodeThumbnails.drawing(maskedText: text, languageID: "xml", for: input) }
            return try DataThumbnails.drawing(for: input)
        default: return try CodeThumbnails.drawing(for: input)
        }
    }
}
