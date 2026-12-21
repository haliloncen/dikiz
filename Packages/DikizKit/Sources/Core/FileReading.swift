import Foundation

public enum FileReadingError: Error, CustomStringConvertible {
    case notRegularFile(URL)
    case tooLarge(URL, Int64)
    case unreadable(URL, Error)

    public var description: String {
        switch self {
        case .notRegularFile: return "not a regular file"
        case .tooLarge(_, let size): return "file too large (\(size) bytes)"
        case .unreadable(_, let error): return "unreadable: \(error.localizedDescription)"
        }
    }
}

/// Small, sandbox-friendly file helpers. Never follow content into other files.
public enum FileReading {
    /// File size in bytes, or nil if unavailable.
    public static func size(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize else { return nil }
        return Int64(size)
    }

    public static func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    public static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// Reads at most `maxBytes` from the start of the file (no mmap).
    public static func prefix(of url: URL, maxBytes: Int) throws -> Data {
        guard isRegularFile(url) else { throw FileReadingError.notRegularFile(url) }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try handle.read(upToCount: maxBytes) ?? Data()
        } catch {
            throw FileReadingError.unreadable(url, error)
        }
    }

    /// Reads at most `maxBytes` from the end of the file (logs are shown from the end).
    public static func suffix(of url: URL, maxBytes: Int) throws -> Data {
        guard isRegularFile(url) else { throw FileReadingError.notRegularFile(url) }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            let start = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
            try handle.seek(toOffset: start)
            return try handle.readToEnd() ?? Data()
        } catch {
            throw FileReadingError.unreadable(url, error)
        }
    }

    /// Memory-maps the whole file if it is at most `maxBytes`, else throws `.tooLarge`.
    public static func mapped(_ url: URL, maxBytes: Int64) throws -> Data {
        guard let size = size(of: url) else { throw FileReadingError.notRegularFile(url) }
        guard size <= maxBytes else { throw FileReadingError.tooLarge(url, size) }
        do {
            return try Data(contentsOf: url, options: [.alwaysMapped])
        } catch {
            throw FileReadingError.unreadable(url, error)
        }
    }
}
