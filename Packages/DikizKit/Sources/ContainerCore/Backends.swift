import AppleArchive
import Compression
import ContainerCoreC
import Foundation
import System

/// Bytes of one entry: a prefix when the entry is larger than the limit.
public struct EntryData {
    public var data: Data
    public var complete: Bool
}

/// One container format. `list` runs once; `read` re-reads an entry on demand (in memory).
protocol ContainerBackend: AnyObject {
    var formatName: String { get }
    /// Entries can only be reached by decoding the ones before them (tar, cpio, solid 7z and RAR).
    var isSequential: Bool { get }
    func list(budget: ScanBudget) throws -> ArchiveListing
    func read(_ item: ArchiveItem, limit: Int, budget: ScanBudget) throws -> EntryData
    /// Reads several entries in one pass where the format is sequential, in archive order; `body`
    /// returns false to stop. Entries that cannot be read, or are larger than `limit`, are left out.
    func read(_ items: [ArchiveItem], limit: Int, budget: ScanBudget, body: (ArchiveItem, EntryData) -> Bool) throws
}

extension ContainerBackend {
    var isSequential: Bool { false }

    func read(_ items: [ArchiveItem], limit: Int, budget: ScanBudget, body: (ArchiveItem, EntryData) -> Bool) throws {
        for item in items {
            try checkDeadline(budget.deadline)
            guard let d = try? read(item, limit: limit, budget: budget), d.complete else { continue }
            if !body(item, d) { return }
        }
    }
}

/// Where a container's bytes come from (needed to reopen streams and libarchive readers).
enum ContainerOrigin {
    case file(URL)
    case memory(Data)

    func source() throws -> RandomAccessSource {
        switch self {
        case .file(let u): return try FileSource(url: u)
        case .memory(let d): return DataSource(d)
        }
    }
}

// MARK: - ZIP

final class ZipBackend: ContainerBackend {
    let zip: ZipArchive
    let formatName: String
    init(_ zip: ZipArchive, formatName: String = "ZIP") { self.zip = zip; self.formatName = formatName }

    func list(budget: ScanBudget) throws -> ArchiveListing {
        var l = ArchiveListing()
        l.comment = zip.comment
        l.items.reserveCapacity(min(budget.maxEntries, zip.entries.count))
        if zip.isRecovered { l.partial = .damaged(L10n.t("the data ends early")) }
        else if zip.entries.count < zip.declaredEntryCount { l.partial = .entries(zip.entries.count) }
        var nameBytes = 0
        for (i, e) in zip.entries.enumerated() {
            nameBytes += e.name.utf8.count
            if i >= budget.maxEntries || nameBytes > ArchiveLimits.listingNameBytes { l.partial = .entries(i); break }
            var path = TarScanner.normalize(e.name.utf8.contains(UInt8(ascii: "\\")) ? e.name.replacingOccurrences(of: "\\", with: "/") : e.name)
            if path.isEmpty { path = e.name }
            let kind: ArchiveItem.Kind = e.isDirectory ? .directory : (e.isSymlink ? .symlink : .file)
            l.items.append(ArchiveItem(index: i, path: path, kind: kind,
                                       size: kind == .directory ? nil : e.uncompressedSize,
                                       packedSize: kind == .directory ? nil : e.compressedSize,
                                       modified: e.modified, mode: e.unixMode, isEncrypted: e.isEncrypted,
                                       linkTarget: kind == .symlink ? linkTarget(e, deadline: budget.deadline) : nil,
                                       method: e.methodName, crc32: e.crc32))
        }
        return l
    }

    func read(_ item: ArchiveItem, limit: Int, budget: ScanBudget) throws -> EntryData {
        guard item.index < zip.entries.count else { throw ContainerError.notFound }
        let e = zip.entries[item.index]
        if e.isEncrypted { throw ContainerError.encrypted }
        if e.uncompressedSize <= UInt64(limit) {
            do { return EntryData(data: try zip.data(for: e, maxBytes: limit, deadline: budget.deadline), complete: true) }
            catch ZipArchive.ZipError.suspiciousRatio { /* fall through to a bounded prefix */ }
            catch ZipArchive.ZipError.unsupportedMethod(let m) { throw ContainerError.unsupported("zip method \(m)") }
        }
        // Prefix only: stream-decode the first `limit` bytes.
        let stream = try zipStream(e, deadline: budget.deadline)
        let d = try StreamReader(stream).readAll(max: limit)
        return EntryData(data: d, complete: UInt64(d.count) >= e.uncompressedSize)
    }

    /// A zip stores a symbolic link's target as the entry's content.
    private func linkTarget(_ e: ZipArchive.Entry, deadline: Date) -> String? {
        guard e.uncompressedSize > 0, e.uncompressedSize <= 4096, !e.isEncrypted, Date() < deadline,
              let d = try? zip.data(for: e, maxBytes: 4096, deadline: deadline) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    private func zipStream(_ e: ZipArchive.Entry, deadline: Date) throws -> ByteStream {
        let header = try zip.source.read(at: e.localHeaderOffset, count: 30)
        guard header.u32(0) == 0x04034b50 else { throw ContainerError.corrupt("local header") }
        let start = e.localHeaderOffset + 30 + UInt64(header.u16(26)) + UInt64(header.u16(28))
        let raw = SourceStream(SubrangeSource(zip.source, offset: start, length: e.compressedSize), deadline: deadline)
        switch e.method {
        case 0: return raw
        case 8: return CompressionDecoder(raw, algorithm: COMPRESSION_ZLIB, restartMagic: nil, deadline: deadline)
        case 12: return try Codec.bzip2.decoder(over: raw, deadline: deadline)
        case 14: return try ZipArchive.lzmaStream(raw, entry: e, deadline: deadline)
        case 93: return try Codec.zstd.decoder(over: raw, deadline: deadline)
        case 95: return try Codec.xz.decoder(over: raw, deadline: deadline)
        default: throw ContainerError.unsupported("zip method \(e.method)")
        }
    }
}

// MARK: - Streamed tar / cpio (optionally compressed)

final class StreamBackend: ContainerBackend {
    enum Kind { case tar, cpio }
    let kind: Kind
    let codec: Codec?
    let formatName: String
    var isSequential: Bool { true }
    /// Compressed (or raw) bytes of the stream.
    let makeSource: () throws -> RandomAccessSource

    init(kind: Kind, codec: Codec?, formatName: String, makeSource: @escaping () throws -> RandomAccessSource) {
        self.kind = kind; self.codec = codec; self.formatName = formatName; self.makeSource = makeSource
    }

    /// Every read of the source and the decoder checks `deadline`.
    private func scanner(deadline: Date) throws -> (EntryScanner, UInt64) {
        let src = try makeSource()
        let raw = SourceStream(src, deadline: deadline)
        let stream: ByteStream = try codec?.decoder(over: raw, deadline: deadline) ?? raw
        let reader = StreamReader(stream)
        let s: EntryScanner = kind == .tar ? TarScanner(reader) : CpioScanner(reader)
        return (s, src.size)
    }

    func list(budget: ScanBudget) throws -> ArchiveListing {
        var l = ArchiveListing()
        let (s, total) = try scanner(deadline: budget.deadline)
        var nameBytes = 0
        let check: () throws -> Void = {
            try checkDeadline(budget.deadline)
            if s.reader.position > budget.maxBytes || nameBytes > ArchiveLimits.listingNameBytes { throw ContainerError.budgetExceeded }
        }
        do {
            while let item = try s.next() {
                l.items.append(item)
                nameBytes += item.path.utf8.count + (item.linkTarget?.utf8.count ?? 0)
                if l.items.count >= budget.maxEntries { l.partial = .entries(l.items.count); break }
                try check()
                try s.skipData(check: check)
            }
        } catch ContainerError.budgetExceeded {
            let scanned = s.reader.sourceConsumed
            l.partial = budget.expired ? .time(scanned: scanned, total: total) : .bytes(scanned: scanned, total: total)
        } catch let e as ContainerError {
            if l.items.isEmpty, case .unsupported = e { throw e }
            if l.items.isEmpty && e == .truncated { throw e }
            l.partial = .damaged(L10n.error(e))
        }
        return l
    }

    func read(_ item: ArchiveItem, limit: Int, budget: ScanBudget) throws -> EntryData {
        let (s, _) = try scanner(deadline: budget.deadline)
        while let it = try s.next() {
            if it.index == item.index { return try s.readEntry(it, limit: limit) }
            try checkDeadline(budget.deadline)
            try s.skipData(check: nil)
        }
        throw ContainerError.notFound
    }

    func read(_ items: [ArchiveItem], limit: Int, budget: ScanBudget, body: (ArchiveItem, EntryData) -> Bool) throws {
        var wanted = Dictionary(items.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        let (s, _) = try scanner(deadline: budget.deadline)
        while !wanted.isEmpty, let it = try s.next() {
            if let item = wanted.removeValue(forKey: it.index), (it.size ?? 0) <= UInt64(limit) {
                if !body(item, try s.readEntry(it, limit: limit)) { return }
            }
            try checkDeadline(budget.deadline)
            try s.skipData(check: nil)
        }
    }
}

// MARK: - libarchive (7-Zip, RAR 4, RAR 5)

final class LibarchiveBackend: ContainerBackend {
    enum Format { case sevenZip, rar }
    let format: Format
    let origin: ContainerOrigin
    var formatName: String { format == .sevenZip ? "7-Zip" : "RAR" }
    var isSequential: Bool { true }

    init(format: Format, origin: ContainerOrigin) { self.format = format; self.origin = origin }

    /// Owns an `archive*` and, for memory input, a stable copy of the bytes.
    final class Handle {
        let a: OpaquePointer
        private var memory: UnsafeMutableRawPointer?
        init(format: Format, origin: ContainerOrigin) throws {
            guard let a = archive_read_new() else { throw ContainerError.corrupt("libarchive") }
            self.a = a
            switch format {
            case .sevenZip: archive_read_support_format_7zip(a)
            case .rar: archive_read_support_format_rar(a); archive_read_support_format_rar5(a)
            }
            let rc: Int32
            switch origin {
            case .file(let url): rc = archive_read_open_filename(a, url.path, 128 * 1024)
            case .memory(let d):
                let p = UnsafeMutableRawPointer.allocate(byteCount: max(1, d.count), alignment: 16)
                d.withUnsafeBytes { if let b = $0.baseAddress { p.copyMemory(from: b, byteCount: d.count) } }
                memory = p
                rc = archive_read_open_memory(a, p, d.count)
            }
            guard rc == ARCHIVE_OK else {
                let msg = archive_error_string(a).map { String(cString: $0) } ?? "open failed"
                throw ContainerError.corrupt(msg)      // deinit frees `a` and `memory`
            }
        }
        deinit { archive_read_free(a); memory?.deallocate() }

        var errorString: String { archive_error_string(a).map { String(cString: $0) } ?? "error" }
    }

    static func item(_ e: OpaquePointer, index: Int) -> ArchiveItem {
        let path = archive_entry_pathname_utf8(e).map { String(cString: $0) }
            ?? archive_entry_pathname(e).map { String(cString: $0) } ?? "?"
        let type = UInt32(archive_entry_filetype(e))
        var kind: ArchiveItem.Kind
        switch type {
        case 0o040000: kind = .directory
        case 0o120000: kind = .symlink
        case 0o020000, 0o060000: kind = .device
        case 0o010000: kind = .fifo
        default: kind = .file
        }
        if archive_entry_hardlink(e) != nil { kind = .hardlink }
        if path.hasSuffix("/") { kind = .directory }
        let size: UInt64? = archive_entry_size_is_set(e) != 0 && kind == .file ? UInt64(max(0, archive_entry_size(e))) : nil
        let mtime: Date? = archive_entry_mtime_is_set(e) != 0 ? Date.fromUnix(Double(archive_entry_mtime(e))) : nil
        let link = (archive_entry_symlink_utf8(e) ?? archive_entry_hardlink(e)).map { String(cString: $0) }
        return ArchiveItem(index: index, path: TarScanner.normalize(path), kind: kind, size: size, modified: mtime,
                           mode: UInt32(archive_entry_mode(e)), isEncrypted: archive_entry_is_encrypted(e) != 0, linkTarget: link)
    }

    func list(budget: ScanBudget) throws -> ArchiveListing {
        var l = ArchiveListing()
        let h = try Handle(format: format, origin: origin)
        var entry: OpaquePointer?
        var index = 0
        while true {
            let rc = archive_read_next_header(h.a, &entry)
            if rc == ARCHIVE_EOF { break }
            if rc < ARCHIVE_WARN || entry == nil {
                let msg = h.errorString
                if msg.lowercased().contains("encrypt") || msg.lowercased().contains("password") {
                    l.encryptedHeaders = true
                    if !l.items.isEmpty { l.partial = .damaged(msg) }
                } else if l.items.isEmpty {
                    throw ContainerError.corrupt(msg)
                } else {
                    l.partial = .damaged(msg)
                }
                break
            }
            l.items.append(Self.item(entry!, index: index))
            index += 1
            if l.items.count >= budget.maxEntries { l.partial = .entries(index); break }
            if budget.expired { l.partial = .time(scanned: 0, total: 0); break }
        }
        return l
    }

    func read(_ item: ArchiveItem, limit: Int, budget: ScanBudget) throws -> EntryData {
        let h = try Handle(format: format, origin: origin)
        var entry: OpaquePointer?
        var index = 0
        while archive_read_next_header(h.a, &entry) >= ARCHIVE_WARN {
            if index == item.index { return try Self.currentEntry(h, entry, size: item.size, limit: limit, deadline: budget.deadline) }
            index += 1
            try checkDeadline(budget.deadline)
        }
        throw ContainerError.notFound
    }

    func read(_ items: [ArchiveItem], limit: Int, budget: ScanBudget, body: (ArchiveItem, EntryData) -> Bool) throws {
        var wanted = Dictionary(items.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        let h = try Handle(format: format, origin: origin)
        var entry: OpaquePointer?
        var index = 0
        while !wanted.isEmpty, archive_read_next_header(h.a, &entry) >= ARCHIVE_WARN {
            if let item = wanted.removeValue(forKey: index), (item.size ?? 0) <= UInt64(limit) {
                let d = try Self.currentEntry(h, entry, size: item.size, limit: limit, deadline: budget.deadline)
                if d.complete, !body(item, d) { return }
            }
            index += 1
            try checkDeadline(budget.deadline)
        }
    }

    /// Data of the entry whose header was read last.
    private static func currentEntry(_ h: Handle, _ entry: OpaquePointer?, size: UInt64?, limit: Int, deadline: Date) throws -> EntryData {
        if let e = entry, archive_entry_is_encrypted(e) != 0 { throw ContainerError.encrypted }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 256 * 1024)
        while out.count < limit {
            let n = buf.withUnsafeMutableBytes { archive_read_data(h.a, $0.baseAddress, min($0.count, limit - out.count)) }
            if n < 0 {
                let msg = h.errorString
                throw msg.lowercased().contains("encrypt") || msg.lowercased().contains("passphrase") ? ContainerError.encrypted : ContainerError.corrupt(msg)
            }
            if n == 0 { return EntryData(data: out, complete: true) }
            out.append(contentsOf: buf[0..<n])
            try checkDeadline(deadline)
        }
        return EntryData(data: out, complete: (size ?? UInt64.max) <= UInt64(out.count))
    }

    /// RAR volume flags from the main header (own parse; libarchive does not expose them).
    static func rarVolume(_ head: Data) -> (volume: VolumeInfo?, encryptedHeaders: Bool, solid: Bool) {
        if head.hasPrefixBytes([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]) {
            var p = 8
            func vint() -> UInt64? {
                var v: UInt64 = 0, shift: UInt64 = 0
                while p < head.count, shift < 63 {
                    let b = head.u8(p); p += 1
                    v |= UInt64(b & 0x7F) << shift
                    if b & 0x80 == 0 { return v }
                    shift += 7
                }
                return nil
            }
            p += 4                                                    // header CRC32
            guard vint() != nil, let type = vint() else { return (nil, false, false) }
            if type == 4 { return (nil, true, false) }                // archive encryption header
            guard type == 1, let flags = vint() else { return (nil, false, false) }
            if flags & 1 != 0 { _ = vint() }                          // extra area size
            if flags & 2 != 0 { _ = vint() }                          // data size
            guard let archiveFlags = vint() else { return (nil, false, false) }
            let solid = archiveFlags & 4 != 0
            guard archiveFlags & 1 != 0 else { return (nil, false, solid) }
            var number: Int? = 1
            if archiveFlags & 2 != 0 { number = vint().flatMap { $0 < 1 << 31 ? Int($0) + 1 : nil } }
            return (VolumeInfo(number: number, isFirst: number == 1), false, solid)
        }
        if head.hasPrefixBytes([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]), head.count >= 7 + 7 {
            let type = head.u8(9)
            guard type == 0x73 else { return (nil, false, false) }
            let flags = head.u16(10)
            let solid = flags & 0x0008 != 0
            let encrypted = flags & 0x0080 != 0
            guard flags & 0x0001 != 0 else { return (nil, encrypted, solid) }
            let first = flags & 0x0100 != 0
            return (VolumeInfo(number: first ? 1 : nil, isFirst: first), encrypted, solid)
        }
        return (nil, false, false)
    }
}

// MARK: - Apple Archive (.aar / .yaa)

final class AppleArchiveBackend: ContainerBackend {
    let url: URL
    let compressed: Bool
    var formatName: String { "Apple Archive" }
    init(url: URL, compressed: Bool) { self.url = url; self.compressed = compressed }

    private func open() throws -> (ArchiveStream, [ArchiveByteStream]) {
        guard let file = ArchiveByteStream.fileStream(path: FilePath(url.path), mode: .readOnly, options: [],
                                                      permissions: FilePermissions(rawValue: 0o644)) else {
            throw ContainerError.unsupported("cannot open Apple Archive")
        }
        var streams = [file]
        var input = file
        if compressed {
            guard let d = ArchiveByteStream.decompressionStream(readingFrom: file) else {
                try? file.close()
                throw ContainerError.corrupt("Apple Archive compression")
            }
            streams.append(d)
            input = d
        }
        guard let decode = ArchiveStream.decodeStream(readingFrom: input) else {
            for s in streams.reversed() { try? s.close() }
            throw ContainerError.corrupt("Apple Archive header")
        }
        return (decode, streams)
    }

    private static func item(_ h: ArchiveHeader, index: Int) -> ArchiveItem {
        var path = "?", kind = ArchiveItem.Kind.file
        var size: UInt64?, mode: UInt32?, mtime: Date?, link: String?
        if case .string(_, let v)? = h.field(forKey: ArchiveHeader.FieldKey("PAT")) { path = v }
        if case .uint(_, let v)? = h.field(forKey: ArchiveHeader.FieldKey("TYP")) {
            switch UInt8(truncatingIfNeeded: v) {
            case UInt8(ascii: "D"): kind = .directory
            case UInt8(ascii: "L"): kind = .symlink
            case UInt8(ascii: "F"): kind = .file
            case UInt8(ascii: "P"): kind = .fifo
            case UInt8(ascii: "C"), UInt8(ascii: "B"): kind = .device
            default: kind = .other
            }
        }
        if case .blob(_, let s, _)? = h.field(forKey: ArchiveHeader.FieldKey("DAT")) { size = s }
        if case .uint(_, let v)? = h.field(forKey: ArchiveHeader.FieldKey("MOD")) { mode = UInt32(truncatingIfNeeded: v) }
        if case .timespec(_, let t)? = h.field(forKey: ArchiveHeader.FieldKey("MTM")) {
            mtime = Date.fromUnix(Double(t.tv_sec) + Double(t.tv_nsec) / 1e9)
        }
        if case .string(_, let v)? = h.field(forKey: ArchiveHeader.FieldKey("LNK")) { link = v }
        if kind == .file && size == nil { size = 0 }
        return ArchiveItem(index: index, path: path.isEmpty ? "." : TarScanner.normalize(path), kind: kind,
                           size: kind == .file ? size : nil, modified: mtime, mode: mode, linkTarget: link)
    }

    func list(budget: ScanBudget) throws -> ArchiveListing {
        var l = ArchiveListing()
        let (decode, streams) = try open()
        defer { try? decode.close(); for s in streams.reversed() { try? s.close() } }
        var index = 0
        do {
            while let h = try decode.readHeader() {
                let item = Self.item(h, index: index)
                if !(item.path == "." && item.kind == .directory) { l.items.append(item) }
                index += 1
                if l.items.count >= budget.maxEntries { l.partial = .entries(index); break }
                if budget.expired { l.partial = .time(scanned: 0, total: 0); break }
            }
        } catch {
            if l.items.isEmpty { throw ContainerError.corrupt("Apple Archive") }
            l.partial = .damaged("Apple Archive")
        }
        return l
    }

    func read(_ item: ArchiveItem, limit: Int, budget: ScanBudget) throws -> EntryData {
        let (decode, streams) = try open()
        defer { try? decode.close(); for s in streams.reversed() { try? s.close() } }
        var index = 0
        while let h = try decode.readHeader() {
            if index == item.index {
                guard case .blob(_, let size, _)? = h.field(forKey: ArchiveHeader.FieldKey("DAT")) else { return EntryData(data: Data(), complete: true) }
                guard size <= UInt64(limit) else { throw ContainerError.tooLarge(size) }
                var out = Data(count: Int(size))
                try out.withUnsafeMutableBytes { try decode.readBlob(key: ArchiveHeader.FieldKey("DAT"), into: $0) }
                return EntryData(data: out, complete: true)
            }
            index += 1
            if budget.expired { throw ContainerError.budgetExceeded }
        }
        throw ContainerError.notFound
    }
}

// MARK: - Fixed item list (RPM header, xar TOC, ar members)

/// Items known up front; `reader` returns an entry's bytes.
final class ListBackend: ContainerBackend {
    let formatName: String
    let listing: ArchiveListing
    let reader: (ArchiveItem, Int, ScanBudget) throws -> EntryData
    init(formatName: String, listing: ArchiveListing, reader: @escaping (ArchiveItem, Int, ScanBudget) throws -> EntryData) {
        self.formatName = formatName; self.listing = listing; self.reader = reader
    }
    func list(budget: ScanBudget) throws -> ArchiveListing { listing }
    func read(_ item: ArchiveItem, limit: Int, budget: ScanBudget) throws -> EntryData { try reader(item, limit, budget) }
}
