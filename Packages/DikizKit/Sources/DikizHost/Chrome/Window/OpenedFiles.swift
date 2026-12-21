import Combine
import Foundation

/// Files the app was asked to open (Finder "Open With > Dikiz", a drop on the Dock icon). The app delegate
/// hands them over, also before the window is up; the window shows the first one in Try a File and says how
/// many were opened (Try a File shows one file at a time).
@MainActor
public final class OpenedFiles: ObservableObject {
    public struct Request: Equatable, Sendable {
        public var url: URL
        /// File URLs in the request, this one included.
        public var count: Int
    }

    @Published public private(set) var pending: Request?

    public init() {}

    /// Keeps the first file URL of the request; folders are fine too (Try a File shows folders).
    public func open(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if let first = files.first { pending = Request(url: first, count: files.count) }
    }

    /// The pending request, once.
    public func take() -> Request? {
        defer { pending = nil }
        return pending
    }
}
