import Foundation
import os
import UniformTypeIdentifiers

/// Logging and signposts. Subsystem = `Brand.logSubsystem`, category = family.
/// Paths and contents are never logged in public; only the file extension and the UTI.
public struct DikizLog: Sendable {
    /// Fixed marker the end-to-end tools grep for (scripts/e2e-*.sh, qlthumbs).
    public static let handledMarker = "DIKIZ-HANDLED"

    public let category: String
    public let logger: Logger
    public let signposter: OSSignposter

    public init(category: String) {
        self.category = category
        self.logger = Logger(subsystem: Brand.logSubsystem, category: category)
        self.signposter = OSSignposter(subsystem: Brand.logSubsystem, category: category)
    }

    public init(appex: Appex) {
        self.init(category: appex.family)
    }

    /// Logs the marker line: `DIKIZ-HANDLED kind=<k> appex=<A> family=<f> ext=<e> uti=<u>`.
    /// Use exactly once per request, as early as possible.
    public func handled(_ appex: Appex, url: URL, uti: String? = nil) {
        let ext = url.pathExtension.isEmpty ? "-" : url.pathExtension.lowercased()
        let type = uti ?? DikizLog.contentTypeIdentifier(of: url) ?? "-"
        logger.notice("\(DikizLog.handledMarker, privacy: .public) kind=\(appex.kind.rawValue, privacy: .public) appex=\(appex.rawValue, privacy: .public) family=\(appex.family, privacy: .public) ext=\(ext, privacy: .public) uti=\(type, privacy: .public) file=\(url.lastPathComponent, privacy: .private(mask: .hash))")
    }

    /// Measures a block with a signpost interval and returns its result.
    public func interval<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name)
        defer { signposter.endInterval(name, state) }
        return try body()
    }

    public static func contentTypeIdentifier(of url: URL) -> String? {
        (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier
    }
}
