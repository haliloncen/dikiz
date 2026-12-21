import Darwin
import Foundation

/// One directory entry. Only `lstat` data: no file is opened and no link is followed.
public struct FolderEntry: Equatable, Sendable {
    public enum Kind: String, Sendable { case file, folder, symlink, other }
    public var name: String
    public var kind: Kind
    /// Logical size of a regular file, 0 otherwise.
    public var size: Int64
    public var modified: Date?
    public var hidden: Bool
    /// Placeholder of a cloud file provider; never materialised by us.
    public var dataless: Bool

    /// Finder shows a POSIX ":" as "/".
    public var displayName: String { name.replacingOccurrences(of: ":", with: "/") }
    public var fileExtension: String { (name as NSString).pathExtension.lowercased() }
}

public struct FolderListing: Sendable {
    public var entries: [FolderEntry]
    /// Entries seen in the directory (more than `entries` when capped).
    public var totalCount: Int
    /// False when reading stopped at the deadline before the end of the directory.
    public var countComplete: Bool
    public var isTruncated: Bool { !countComplete || entries.count < totalCount }
}

public enum FolderError: Error, Equatable, CustomStringConvertible {
    case notAFolder, notDownloaded, unreadable(Int32)
    public var description: String {
        switch self {
        case .notAFolder: return L10n.t("Not a folder")
        case .notDownloaded: return L10n.t("Not downloaded from iCloud")
        case .unreadable: return L10n.t("This folder cannot be read")
        }
    }
}

/// Keeps cloud placeholders (dataless files and folders) from being downloaded by our reads
/// on this thread: previewing a folder must never cause network traffic.
struct NoMaterialise {
    private let previous: Int32
    init() {
        previous = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }
    func restore() { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, max(0, previous)) }
}

public enum FolderLister {
    /// Rows shown at most; a folder with more items gets a note.
    public static let maxListed = 10_000
    static let maxCounted = 2_000_000
    static let datalessFlag: UInt32 = 0x4000_0000   // SF_DATALESS
    static let hiddenFlag: UInt32 = 0x8000          // UF_HIDDEN

    /// Lists `path` until `deadline`. Names first (cheap), then metadata for the rows shown.
    public static func list(path: String, limit: Int = maxListed, deadline: Date) throws -> FolderListing {
        let policy = NoMaterialise()
        defer { policy.restore() }
        var st = stat()
        guard stat(path, &st) == 0 else { throw FolderError.unreadable(errno) }
        guard st.st_mode & S_IFMT == S_IFDIR else { throw FolderError.notAFolder }
        if st.st_flags & datalessFlag != 0 { throw FolderError.notDownloaded }
        guard let dir = opendir(path) else { throw FolderError.unreadable(errno) }
        defer { closedir(dir) }

        var names: [String] = []
        var complete = true
        while let ent = readdir(dir) {
            let length = Int(ent.pointee.d_namlen)
            let name = withUnsafePointer(to: &ent.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: length + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            names.append(name)
            if names.count >= maxCounted || (names.count % 4096 == 0 && Date() > deadline) { complete = false; break }
        }
        let total = names.count
        if names.count > limit {
            names.sort()
            names.removeLast(names.count - limit)
        }

        var entries: [FolderEntry] = []
        entries.reserveCapacity(names.count)
        let fd = dirfd(dir)
        for (i, name) in names.enumerated() {
            if i % 256 == 255 && Date() > deadline { break }
            entries.append(entry(name: name, directory: fd))
        }
        return FolderListing(entries: entries, totalCount: total, countComplete: complete)
    }

    static func entry(name: String, directory fd: Int32) -> FolderEntry {
        var st = stat()
        guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            return FolderEntry(name: name, kind: .other, size: 0, modified: nil, hidden: name.hasPrefix("."), dataless: false)
        }
        let kind: FolderEntry.Kind
        switch st.st_mode & S_IFMT {
        case S_IFREG: kind = .file
        case S_IFDIR: kind = .folder
        case S_IFLNK: kind = .symlink
        default: kind = .other
        }
        let modified = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
        return FolderEntry(name: name, kind: kind, size: kind == .file ? Int64(st.st_size) : 0, modified: modified,
                           hidden: name.hasPrefix(".") || st.st_flags & hiddenFlag != 0, dataless: st.st_flags & datalessFlag != 0)
    }
}

/// Recursive size of a folder or package.
public struct FolderSize: Equatable, Sendable {
    public var bytes: Int64
    public var files: Int
    /// False: time limit, unreadable subfolder or cloud placeholder, so `bytes` is a lower bound.
    public var complete: Bool
}

public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public func cancel() { lock.lock(); value = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

public enum FolderSizer {
    /// Background sizing of all subfolders together stops after this long.
    public static let totalBudget: TimeInterval = 15
    /// Sizing done before the first paint, so small folders open complete.
    public static let firstPaintBudget: TimeInterval = 0.25

    /// Sums file sizes below `path` (links not followed, other volumes not entered).
    public static func measure(path: String, deadline: Date, cancel: CancelFlag? = nil) -> FolderSize {
        let policy = NoMaterialise()
        defer { policy.restore() }
        var result = FolderSize(bytes: 0, files: 0, complete: true)
        guard let copy = strdup(path) else { return FolderSize(bytes: 0, files: 0, complete: false) }
        defer { free(copy) }
        var argv: [UnsafeMutablePointer<CChar>?] = [copy, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return FolderSize(bytes: 0, files: 0, complete: false)
        }
        defer { fts_close(fts) }
        var seen = 0
        while let ent = fts_read(fts) {
            seen += 1
            if seen % 512 == 0 && (Date() > deadline || cancel?.isCancelled == true) { result.complete = false; break }
            switch Int32(ent.pointee.fts_info) {
            case FTS_F:
                result.files += 1
                if let st = ent.pointee.fts_statp { result.bytes += Int64(st.pointee.st_size) }
            case FTS_D:
                if let st = ent.pointee.fts_statp, st.pointee.st_flags & FolderLister.datalessFlag != 0 {
                    fts_set(fts, ent, FTS_SKIP)
                    result.complete = false
                }
            case FTS_DNR, FTS_ERR, FTS_NS:
                result.complete = false
            default: break
            }
        }
        return result
    }

    /// False for folders whose recursion would cross privacy-protected places (and could make
    /// macOS ask the user for access): the home folder, its parents, ~/Library and app containers.
    public static func mayRecurse(into path: String, home: String = realHome) -> Bool {
        let p = normalised(path), h = normalised(home)
        if p == "/" || h == p || h.hasPrefix(p + "/") { return false }
        for protected in ["Library", "Library/Containers", "Library/Group Containers", "Library/Mobile Documents"] {
            let full = h + "/" + protected
            if p == full { return false }
            if protected != "Library" && p.hasPrefix(full + "/") { return false }
        }
        return true
    }

    static func normalised(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// The user's real home (NSHomeDirectory is the container inside the sandbox).
    public static var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }
}
