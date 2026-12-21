import ContainerCore
import Core
import Foundation

/// Read-only view of a ZIP container (via `ContainerCore.ZipArchive`) or of a directory package
/// (an OmniGraffle bundle, an unzipped EPUB). Never extracts to disk, never follows paths outside
/// the container. Names use "/" separators; lookups are case-insensitive.
public final class PackageReader {
    public enum Failure: Error, CustomStringConvertible {
        case notAContainer, missing(String), tooLarge(String, UInt64), unreadable(String)
        public var description: String {
            switch self {
            case .notAContainer: return "not a ZIP container"
            case .missing(let n): return "missing entry \(n)"
            case .tooLarge(let n, let s): return "entry \(n) too large (\(s) bytes)"
            case .unreadable(let n): return "cannot read \(n)"
            }
        }
    }

    private enum Backing { case zip(ZipArchive, [String: ZipArchive.Entry]), directory(URL) }

    public let url: URL
    /// Entry names (files only), in container order.
    public let names: [String]
    private let backing: Backing
    private let byLower: [String: String]

    public static let maxDirectoryFiles = 5_000

    public init(url: URL) throws {
        self.url = url
        if FileReading.isDirectory(url) {
            var list: [String] = []
            let base = url.standardizedFileURL.path
            if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: []) {
                for case let f as URL in e {
                    if list.count >= Self.maxDirectoryFiles { break }
                    let v = try? f.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard v?.isRegularFile == true, v?.isSymbolicLink != true else { continue }
                    let p = f.standardizedFileURL.path
                    guard p.hasPrefix(base + "/") else { continue }
                    list.append(String(p.dropFirst(base.count + 1)))
                }
            }
            names = list
            backing = .directory(url)
        } else {
            let zip: ZipArchive
            do { zip = try ZipArchive(url: url) } catch { throw Failure.notAContainer }
            var map: [String: ZipArchive.Entry] = [:]
            var list: [String] = []
            for e in zip.entries where !e.isDirectory {
                var n = e.name.replacingOccurrences(of: "\\", with: "/")
                while n.hasPrefix("/") { n.removeFirst() }
                if map[n] == nil { map[n] = e; list.append(n) }
            }
            names = list
            backing = .zip(zip, map)
        }
        var lower: [String: String] = [:]
        for n in names where lower[n.lowercased()] == nil { lower[n.lowercased()] = n }
        byLower = lower
    }

    /// The stored name matching `name` case-insensitively, if any.
    public func find(_ name: String) -> String? {
        var n = name
        while n.hasPrefix("/") { n.removeFirst() }
        return byLower[n.lowercased()]
    }

    /// First existing name among `candidates`.
    public func first(of candidates: [String]) -> String? {
        for c in candidates { if let f = find(c) { return f } }
        return nil
    }

    public func contains(_ name: String) -> Bool { find(name) != nil }

    /// Uncompressed size, when known.
    public func size(of name: String) -> UInt64? {
        guard let n = find(name) else { return nil }
        switch backing {
        case .zip(_, let map): return map[n]?.uncompressedSize
        case .directory(let dir):
            return (try? dir.appendingPathComponent(n).resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) }
        }
    }

    /// Bytes of an entry, refusing anything larger than `maxBytes`.
    public func data(_ name: String, maxBytes: Int) throws -> Data {
        guard let n = find(name) else { throw Failure.missing(name) }
        switch backing {
        case .zip(let zip, let map):
            guard let e = map[n] else { throw Failure.missing(name) }
            if e.uncompressedSize > UInt64(maxBytes) { throw Failure.tooLarge(n, e.uncompressedSize) }
            do { return try zip.data(for: e, maxBytes: maxBytes) } catch { throw Failure.unreadable(n) }
        case .directory(let dir):
            let f = dir.appendingPathComponent(n)
            if let s = FileReading.size(of: f), s > Int64(maxBytes) { throw Failure.tooLarge(n, UInt64(s)) }
            do { return try FileReading.prefix(of: f, maxBytes: maxBytes) } catch { throw Failure.unreadable(n) }
        }
    }

    /// UTF-8 text of an entry (`Markup.utf8Bytes` rules), or nil.
    public func bytes(_ name: String, maxBytes: Int) -> [UInt8]? {
        guard let d = try? data(name, maxBytes: maxBytes) else { return nil }
        return Markup.utf8Bytes(d)
    }

    /// Resolves `href` (relative, percent-encoded, maybe with #fragment) against the directory of
    /// `base` (an entry name). Returns nil when it escapes the container root or is a URL.
    public static func resolve(_ href: String, relativeTo base: String) -> String? {
        var h = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = h.firstIndex(of: "#") { h = String(h[..<hash]) }
        if let q = h.firstIndex(of: "?") { h = String(h[..<q]) }
        guard !h.isEmpty else { return nil }
        let lower = h.lowercased()
        if lower.contains("://") || lower.hasPrefix("data:") || lower.hasPrefix("mailto:") || lower.hasPrefix("javascript:") { return nil }
        h = h.removingPercentEncoding ?? h
        var parts: [Substring] = []
        if !h.hasPrefix("/") {
            parts = base.split(separator: "/", omittingEmptySubsequences: true)
            if !parts.isEmpty && !base.hasSuffix("/") { parts.removeLast() }
        }
        for comp in h.split(separator: "/", omittingEmptySubsequences: true) {
            if comp == "." { continue }
            if comp == ".." { if parts.isEmpty { return nil }; parts.removeLast(); continue }
            parts.append(comp)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }
}
