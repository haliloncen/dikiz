import AppKit
import Core

/// Input every preview factory receives (`<Module>Preview.makeView(for:)`).
public struct PreviewInput {
    public let url: URL
    /// UTI of the file as the system resolved it (may be dyn.*).
    public let contentType: String?
    /// Catalog entry id ("code-swift") if the catalog knows the file, else nil.
    public let catalogEntryID: String?
    /// Family of the catalog entry ("code", "markdown", ...), else nil.
    public let catalogFamily: String?
    /// Settings, re-read for this request.
    public let settings: SharedSettings

    public init(url: URL, contentType: String?, catalogEntryID: String?, catalogFamily: String?, settings: SharedSettings) {
        self.url = url; self.contentType = contentType; self.catalogEntryID = catalogEntryID
        self.catalogFamily = catalogFamily; self.settings = settings
    }

    /// Stub card for this input.
    @MainActor
    public func stubCard(family: String, extra: [CardView.Row] = []) -> NSView {
        CardView.stub(family: family, fileName: url.lastPathComponent, uti: contentType ?? "?", extra: extra)
    }
}
