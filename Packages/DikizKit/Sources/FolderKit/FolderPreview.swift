import AppKit
import Core
import RenderKit

/// View factory for the FolderPreview appex: what is in the folder, how big, what kind, since
/// when. Only names and `lstat` metadata are read; no file is opened, no link followed and no
/// cloud placeholder downloaded.
public enum FolderPreview {
    /// Reading the folder stops here and shows what it has (well inside the 5 s preview budget).
    static let listingBudget: TimeInterval = Limits.previewFirstContentBudget * 0.3

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let path = input.url.path
        let recursionAllowed = FolderSizer.mayRecurse(into: path)
        let read = UILanguage.detached { () throws -> (FolderListing, [String: FolderSize]) in
            let listing = try FolderLister.list(path: path, deadline: Date().addingTimeInterval(listingBudget))
            guard recursionAllowed else { return (listing, [:]) }
            return (listing, firstSizes(listing, in: path, budget: FolderSizer.firstPaintBudget))
        }
        do {
            let (listing, sizes) = try await read.value
            let view = FolderView(path: path, listing: listing, sizes: sizes, recursionAllowed: recursionAllowed)
            view.startSizing()
            return view
        } catch let error as FolderError {
            // Not downloaded is a state, not a fault.
            return CardView(title: input.url.lastPathComponent, subtitle: error.description, kind: error == .notDownloaded ? .info : .error)
        }
    }

    /// Sizes that can be finished before the first paint. Folders that do not finish are left
    /// out; the background pass measures them.
    static func firstSizes(_ listing: FolderListing, in path: String, budget: TimeInterval) -> [String: FolderSize] {
        let deadline = Date().addingTimeInterval(budget)
        var out: [String: FolderSize] = [:]
        for e in listing.entries where e.kind == .folder {
            if Date() > deadline { break }
            let size = FolderSizer.measure(path: (path as NSString).appendingPathComponent(e.name), deadline: deadline)
            if Date() > deadline && !size.complete { break }
            out[e.name] = size
        }
        return out
    }
}
