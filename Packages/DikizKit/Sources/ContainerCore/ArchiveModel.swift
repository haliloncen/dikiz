import Core
import Foundation

/// Budgets for archive listing and inner previews (docs/architecture.md).
/// `Core.Limits.archiveMaxNesting` (2) is the nesting depth.
public enum ArchiveLimits {
    /// Entries listed before the "partial" band appears.
    public static let maxListedEntries = 100_000
    /// Listing time budget inside the 5 s first-content budget of a preview.
    public static let listingTime: TimeInterval = 2.0
    /// Decoded bytes a streaming listing (tar.*, cpio, deb data) may scan.
    public static let listingBytes: UInt64 = 2 << 30
    /// All entry paths of a listing together (a crafted header can give every entry a huge path).
    static let listingNameBytes = 32 << 20
    /// The tree shows at most this many folder levels; the rest of a deeper path is one row.
    static let treeDepth = 128
    /// First content of a preview: listing, inner text and thumbnails share this, so that view
    /// building still fits into `Limits.previewFirstContentBudget`.
    static let firstContentTime: TimeInterval = 3.8
    /// Lines of entry text shown; colouring and folding cost time per line.
    static let entryTextLines = 100_000
    /// Inner preview: text shown (first N bytes), image and nested-archive caps.
    public static let entryTextBytes = 2 * 1024 * 1024
    public static let entryImageBytes = 48 * 1024 * 1024
    public static let nestedArchiveBytes = 64 * 1024 * 1024
    public static let entryPreviewTime: TimeInterval = 3.0
    /// Manifests (MANIFEST.MF, METADATA, control, BuildManifest.plist ...).
    public static let manifestBytes = 4 * 1024 * 1024
    /// Single-file compressed: decoded head shown as text.
    public static let singleFileHeadBytes = 2 * 1024 * 1024
    /// Thumbnails (comics first page): read at most this much, decode within the 2 s budget.
    public static let thumbnailTime: TimeInterval = 1.5
    /// Zip-bomb heuristics: overall ratio over this and at least `bombMinBytes` uncompressed.
    public static let bombRatio: Double = 100
    public static let bombMinBytes: UInt64 = 1 << 30
    /// One entry: ratio over this with at least `entryRatioMinBytes` uncompressed.
    public static let entryRatio: Double = 1000
    public static let entryRatioMinBytes: UInt64 = 64 << 20
}

/// Time / entry / byte budget of one scan. `check` throws `.budgetExceeded`.
public struct ScanBudget {
    public var deadline: Date
    public var maxEntries: Int
    public var maxBytes: UInt64

    public init(time: TimeInterval = ArchiveLimits.listingTime, maxEntries: Int = ArchiveLimits.maxListedEntries,
                maxBytes: UInt64 = ArchiveLimits.listingBytes) {
        deadline = Date().addingTimeInterval(time)
        self.maxEntries = maxEntries
        self.maxBytes = maxBytes
    }

    public static var unlimited: ScanBudget { ScanBudget(time: 3600, maxEntries: .max, maxBytes: .max) }

    public var expired: Bool { Date() >= deadline }
}

/// One entry of a listing.
public struct ArchiveItem: Sendable, Equatable {
    public enum Kind: String, Sendable { case file, directory, symlink, hardlink, device, fifo, other }

    /// Position in the backend's own order (used to read the entry again).
    public var index: Int
    /// Path as stored (separator "/", leading "./" removed).
    public var path: String
    public var kind: Kind
    public var size: UInt64?
    public var packedSize: UInt64?
    public var modified: Date?
    public var mode: UInt32?
    public var isEncrypted = false
    public var linkTarget: String?
    public var method: String?
    public var crc32: UInt32?

    public init(index: Int, path: String, kind: Kind, size: UInt64? = nil, packedSize: UInt64? = nil,
                modified: Date? = nil, mode: UInt32? = nil, isEncrypted: Bool = false, linkTarget: String? = nil,
                method: String? = nil, crc32: UInt32? = nil) {
        self.index = index; self.path = path; self.kind = kind; self.size = size; self.packedSize = packedSize
        self.modified = modified; self.mode = mode; self.isEncrypted = isEncrypted; self.linkTarget = linkTarget
        self.method = method; self.crc32 = crc32
    }

    public var name: String {
        let slash = UInt8(ascii: "/")
        var p = path.utf8[...]
        while p.last == slash { p = p.dropLast() }
        if p.isEmpty { return path }
        if let i = p.lastIndex(of: slash) { p = p[p.index(after: i)...] }
        return String(Substring(p))
    }

    /// Compression ratio (uncompressed / packed) when both are known.
    public var ratio: Double? {
        guard let s = size, let p = packedSize, p > 0, kind == .file else { return nil }
        return Double(s) / Double(p)
    }

    /// macOS metadata entries hidden by default (`__MACOSX/`, AppleDouble `._x`, `.DS_Store`).
    public var isMacMetadata: Bool {
        path.hasPrefix("__MACOSX/") || path == "__MACOSX" || name.hasPrefix("._") || name == ".DS_Store"
    }
}

/// Why a listing stopped early.
public enum PartialReason: Sendable, Equatable {
    case entries(Int)
    case time(scanned: UInt64, total: UInt64)
    case bytes(scanned: UInt64, total: UInt64)
    case damaged(String)
}

/// Multi-part archives (only the opened part is readable in the sandbox).
public struct VolumeInfo: Sendable, Equatable {
    public var number: Int?        // 1-based when known
    public var isFirst: Bool
}

public struct ArchiveListing: Sendable {
    public var items: [ArchiveItem] = []
    public var partial: PartialReason?
    public var comment: String?
    public var encryptedHeaders = false
    public var volume: VolumeInfo?
    public var isSolid = false
    public init() {}

    public var files: [ArchiveItem] { items.filter { $0.kind != .directory } }
    public var totalSize: UInt64 { items.reduce(0) { $0.clampedAdding($1.kind == .directory ? 0 : ($1.size ?? 0)) } }
    public var totalPacked: UInt64? {
        var t: UInt64 = 0
        for i in items where i.kind == .file { guard let p = i.packedSize else { return nil }; t = t.clampedAdding(p) }
        return t
    }
    public var encryptedCount: Int { items.filter(\.isEncrypted).count }
}

/// Warnings shown as bands above the tree.
public enum ArchiveWarning: Sendable, Equatable, Hashable {
    case pathTraversal(Int)
    case absolutePath(Int)
    case bidiName(Int)
    case controlCharacters(Int)
    case duplicateNames(Int)
    case linkOutside(Int)
    case zipBomb(ratio: Int)
    case highRatioEntries(Int)
    case overlappingEntries
    case encryptedEntries(Int)
    case encryptedHeaders
    case multiVolume(VolumeInfoKey)
    case setuid(Int)
    case deepPaths(Int)

    public struct VolumeInfoKey: Sendable, Equatable, Hashable { public let number: Int?; public let first: Bool }
}

/// Name and size checks (zip bombs, ../, absolute paths, bidi characters).
public enum ArchiveSafety {
    static let bidiScalars: Set<UInt32> = [0x200E, 0x200F, 0x061C, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                                           0x2066, 0x2067, 0x2068, 0x2069]

    private static func isSeparator(_ b: UInt8) -> Bool { b == UInt8(ascii: "/") || b == UInt8(ascii: "\\") }

    // One listing may hold 32 MB of names, so these checks use the C string functions and no arrays.

    /// Calls `body` with every component of a path (separators "/" and "\") until it returns false.
    private static func forEachComponent(_ path: String, _ body: (UnsafeBufferPointer<CChar>) -> Bool) {
        let n = path.utf8.count
        path.withCString { p in
            var i = 0
            while i < n {
                var k = strcspn(p + i, "/\\")
                while i + k < n, p[i + k] == 0 { k += 1 + strcspn(p + i + k + 1, "/\\") }       // NUL inside a name
                if k > 0, !body(UnsafeBufferPointer(start: p + i, count: k)) { return }
                i += k + 1
            }
        }
    }

    private static func isParent(_ c: UnsafeBufferPointer<CChar>) -> Bool { c.count == 2 && c[0] == 0x2E && c[1] == 0x2E }

    public static func hasTraversal(_ path: String) -> Bool {
        let hit = path.withCString { strstr($0, "..") != nil || strlen($0) != path.utf8.count }
        guard hit else { return false }
        var found = false
        forEachComponent(path) { found = isParent($0); return !found }
        return found
    }

    /// True when the path has more than `n` components.
    static func isDeeper(_ path: String, than n: Int) -> Bool {
        guard path.utf8.count > 2 * n else { return false }
        var count = 0
        forEachComponent(path) { _ in count += 1; return count <= n }
        return count > n
    }

    /// Rooted at "/" or "\", a drive ("C:\"), or the home folder ("~" alone or "~/..."). Other names that
    /// start with "~" are ordinary ("~$report.docx" is an Office lock file).
    public static func isAbsolute(_ path: String) -> Bool {
        let u = Array(path.utf8.prefix(3))
        guard let first = u.first else { return false }
        if isSeparator(first) { return true }
        if first == UInt8(ascii: "~") { return u.count == 1 || isSeparator(u[1]) }
        return u.count >= 3 && u[1] == UInt8(ascii: ":") && isSeparator(u[2]) && (0x61...0x7A).contains(first | 0x20)
    }

    /// True when a link stored at `path` points out of the archive: an absolute target, or more ".."
    /// than the link has folders above it. `relativeToRoot`: hard links name a path in the archive.
    static func linkLeavesArchive(_ target: String, from path: String, relativeToRoot: Bool = false) -> Bool {
        if isAbsolute(target) { return true }
        guard hasTraversal(target) else { return false }
        var depth = 0, leaves = false
        func walk(_ c: UnsafeBufferPointer<CChar>) -> Bool {
            if c.count == 1, c[0] == 0x2E { return true }
            depth += isParent(c) ? -1 : 1
            leaves = leaves || depth < 0
            return !leaves
        }
        if !relativeToRoot {
            forEachComponent(path, walk)
            depth -= 1                          // the link itself is not a folder
            if depth < 0 { return true }
        }
        forEachComponent(target, walk)
        return leaves
    }

    /// Printable ASCII only: nothing below needs a look at every scalar.
    private static func isPlain(_ s: String) -> Bool { s.withCString { strspn($0, printable) } == s.utf8.count }
    private static let printable = String(decoding: UInt8(0x20)..<0x7F, as: UTF8.self)

    public static func hasBidi(_ s: String) -> Bool {
        !isPlain(s) && s.unicodeScalars.contains { bidiScalars.contains($0.value) }
    }

    public static func hasControl(_ s: String) -> Bool {
        !isPlain(s) && s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F || (0x80..<0xA0).contains($0.value) }
    }

    /// Longest name or path shown in full (Unicode scalars; one character can hold thousands of them).
    static let maxShownName = 2000

    /// Name safe to display: bidi and control characters become visible `⟨U+XXXX⟩` markers, and the
    /// middle of an extremely long name is left out.
    public static func displayName(_ s: String) -> String {
        if s.utf8.count > maxShownName {
            let u = s.unicodeScalars
            if u.count > maxShownName {
                let half = maxShownName / 2 - 1
                return displayName(String(u.prefix(half))) + "…" + displayName(String(u.suffix(half)))
            }
        }
        guard hasBidi(s) || hasControl(s) else { return s }
        var out = ""
        for u in s.unicodeScalars {
            if bidiScalars.contains(u.value) || u.value < 0x20 || u.value == 0x7F || (0x80..<0xA0).contains(u.value) {
                out += String(format: "⟨U+%04X⟩", u.value)
            } else {
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    public static func analyze(_ listing: ArchiveListing, fileSize: UInt64?, kind: ContainerKind = .unknown) -> [ArchiveWarning] {
        var traversal = 0, absolute = 0, bidi = 0, control = 0, linkOut = 0, highRatio = 0, setuid = 0, deep = 0
        // deb and rpm install at "/": absolute link targets are normal there.
        let installsAtRoot = kind == .deb || kind == .rpm
        var seen = Set<String>(), dups = 0
        for item in listing.items {
            if hasTraversal(item.path) { traversal += 1 }
            if isAbsolute(item.path) { absolute += 1 }
            if hasBidi(item.path) { bidi += 1 }
            if hasControl(item.path) { control += 1 }
            if let t = item.linkTarget, !(installsAtRoot && isAbsolute(t)),
               linkLeavesArchive(t, from: item.path, relativeToRoot: item.kind == .hardlink) { linkOut += 1 }
            if isDeeper(item.path, than: ArchiveLimits.treeDepth) { deep += 1 }
            if let m = item.mode, item.kind == .file, m & 0o6000 != 0 { setuid += 1 }
            if let r = item.ratio, r > ArchiveLimits.entryRatio, (item.size ?? 0) >= ArchiveLimits.entryRatioMinBytes { highRatio += 1 }
            let key = item.path.hasSuffix("/") ? String(item.path.dropLast()) : item.path
            if item.kind != .directory, !seen.insert(key).inserted { dups += 1 }
        }
        var w: [ArchiveWarning] = []
        if traversal > 0 { w.append(.pathTraversal(traversal)) }
        if absolute > 0 { w.append(.absolutePath(absolute)) }
        if linkOut > 0 { w.append(.linkOutside(linkOut)) }
        if bidi > 0 { w.append(.bidiName(bidi)) }
        if control > 0 { w.append(.controlCharacters(control)) }
        if dups > 0 { w.append(.duplicateNames(dups)) }
        if setuid > 0 { w.append(.setuid(setuid)) }
        if deep > 0 { w.append(.deepPaths(deep)) }
        let total = listing.totalSize
        if let size = fileSize, size > 0, total >= ArchiveLimits.bombMinBytes {
            let ratio = Double(total) / Double(size)
            if ratio >= ArchiveLimits.bombRatio { w.append(.zipBomb(ratio: Int(min(ratio, 1e15)))) }
        }
        if highRatio > 0 { w.append(.highRatioEntries(highRatio)) }
        if listing.encryptedHeaders { w.append(.encryptedHeaders) }
        let enc = listing.encryptedCount
        if enc > 0 { w.append(.encryptedEntries(enc)) }
        if let v = listing.volume { w.append(.multiVolume(.init(number: v.number, first: v.isFirst))) }
        return w
    }
}

extension UInt64 {
    /// Sizes come from headers: a sum that wraps around would hide a huge archive.
    func clampedAdding(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? .max : sum
    }
}

extension Date {
    /// MS-DOS date/time (zip, rar4).
    static func fromDOS(date: UInt16, time: UInt16) -> Date? {
        guard date != 0 else { return nil }
        var c = DateComponents()
        c.year = 1980 + Int(date >> 9)
        c.month = Int((date >> 5) & 0xF)
        c.day = Int(date & 0x1F)
        c.hour = Int(time >> 11)
        c.minute = Int((time >> 5) & 0x3F)
        c.second = Int(time & 0x1F) * 2
        guard (1...12).contains(c.month!), (1...31).contains(c.day!) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = L10n.timeZoneOverride ?? .current     // DOS times are local times without a zone
        return cal.date(from: c)
    }
}
