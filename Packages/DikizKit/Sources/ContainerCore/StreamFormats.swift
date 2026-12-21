import Foundation

/// A sequential container format read entry by entry (tar, cpio). After `next()` the caller
/// either reads the entry's data or skips it.
protocol EntryScanner: AnyObject {
    var reader: StreamReader { get }
    func next() throws -> ArchiveItem?
    func readData(max: Int) throws -> Data
    func skipData(check: (() throws -> Void)?) throws
    /// First `limit` bytes of the current entry, when it is larger than that.
    func readPrefix(_ limit: Int) throws -> Data
}

extension EntryScanner {
    func readPrefix(_ limit: Int) throws -> Data { try reader.readUpTo(limit) }

    /// The current entry: whole when it fits in `limit`, else its first bytes.
    func readEntry(_ item: ArchiveItem, limit: Int) throws -> EntryData {
        if (item.size ?? 0) <= UInt64(limit) { return EntryData(data: try readData(max: limit), complete: true) }
        return EntryData(data: try readPrefix(limit), complete: false)
    }
}

// MARK: - tar (v7, ustar, GNU, pax)

final class TarScanner: EntryScanner {
    let reader: StreamReader
    private var index = 0
    private var remaining: UInt64 = 0      // data bytes of the current entry
    private var padding: UInt64 = 0
    private var headersSeen = 0
    private var sparse: SparseFile?

    init(_ reader: StreamReader) { self.reader = reader }

    /// True if a 512-byte block is a valid tar header (checksum).
    static func isHeader(_ block: Data) -> Bool {
        guard block.count >= 512 else { return false }
        guard !block.prefix(512).allSatisfy({ $0 == 0 }) else { return false }
        guard let stored = number(block.slice(148, 8)) else { return false }
        var unsigned: UInt64 = 0, signed: Int64 = 0
        for i in 0..<512 {
            let b = (148..<156).contains(i) ? UInt8(0x20) : block.u8(i)
            unsigned += UInt64(b)
            signed += Int64(Int8(bitPattern: b))
        }
        return stored == unsigned || Int64(exactly: stored) == signed
    }

    /// Entry size field. No file has more than Int64.max bytes: such a header is damaged or crafted.
    private static func size(_ field: Data) throws -> UInt64 {
        guard let n = number(field) else {
            if field.u8(0) & 0x80 != 0 { throw ContainerError.corrupt("tar size") }     // base-256, over 64 bits
            return 0
        }
        return try checked(n)
    }

    private static func checked(_ size: UInt64) throws -> UInt64 {
        guard size <= UInt64(Int64.max) else { throw ContainerError.corrupt("tar size") }
        return size
    }

    /// Octal (space/NUL terminated) or GNU base-256 number.
    static func number(_ f: Data) -> UInt64? {
        guard !f.isEmpty else { return nil }
        if f.u8(0) & 0x80 != 0 {
            var v: UInt64 = UInt64(f.u8(0) & 0x7F)
            for i in 1..<f.count {
                guard v <= (UInt64.max >> 8) else { return nil }
                v = v << 8 | UInt64(f.u8(i))
            }
            return v
        }
        var v: UInt64 = 0
        var digits = 0
        for b in f {
            if b == 0x20 && digits == 0 { continue }
            if b == 0 || b == 0x20 { break }
            guard (0x30...0x37).contains(b), v <= (UInt64.max >> 3) else { return nil }
            v = v << 3 | UInt64(b - 0x30)
            digits += 1
        }
        return v
    }

    static func string(_ f: Data) -> String {
        let bytes = f.prefix { $0 != 0 }
        return String(data: Data(bytes), encoding: .utf8) ?? String(decoding: bytes, as: UTF8.self)
    }

    func next() throws -> ArchiveItem? {
        if remaining > 0 || padding > 0 { try skipData(check: nil) }
        sparse = nil
        var longName: String?, longLink: String?
        var pax: [String: String] = [:]
        while true {
            guard let h = try reader.readExactly(512) else { return nil }
            if h.allSatisfy({ $0 == 0 }) { return nil }
            guard Self.isHeader(h) else {
                throw headersSeen == 0 ? ContainerError.unsupported("not a tar archive") : ContainerError.corrupt("tar header")
            }
            headersSeen += 1
            let type = h.u8(156)
            var size = try Self.size(h.slice(124, 12))
            let pad = (512 - size % 512) % 512
            switch type {
            case 0x4C, 0x4B:                                     // GNU long name / long link
                guard size <= 1 << 20, let d = try reader.readExactly(Int(size)) else { throw ContainerError.corrupt("tar long name") }
                try reader.skip(pad)
                let s = Self.string(d)
                if type == 0x4C { longName = s } else { longLink = s }
                continue
            case 0x78, 0x67:                                     // pax extended / global
                guard size <= 1 << 20, let d = try reader.readExactly(Int(size)) else { throw ContainerError.corrupt("tar pax header") }
                try reader.skip(pad)
                if type == 0x78 { pax.merge(Self.paxRecords(d)) { $1 } }
                continue
            default: break
            }
            let ustar = h.hasPrefixBytes(Array("ustar\0".utf8), at: 257)
            var name = Self.string(h.slice(0, 100))
            if ustar {
                let prefix = Self.string(h.slice(345, 155))
                if !prefix.isEmpty { name = prefix + "/" + name }
            }
            if let l = longName { name = l }
            if let p = pax["path"] { name = p }
            var link = Self.string(h.slice(157, 100))
            if let l = longLink { link = l }
            if let p = pax["linkpath"] { link = p }
            if let s = pax["size"], let v = UInt64(s) { size = try Self.checked(v) }
            var mtime = Self.number(h.slice(136, 12)).flatMap { Date.fromUnix(Double($0)) }
            if let m = pax["mtime"], let v = Double(m) { mtime = Date.fromUnix(v) }
            let mode = Self.number(h.slice(100, 8)).map { UInt32(truncatingIfNeeded: $0) }
            var kind: ArchiveItem.Kind
            var shownSize: UInt64? = size
            switch type {
            case 0x30, 0, 0x37: kind = .file
            case 0x31: kind = .hardlink; shownSize = nil
            case 0x32: kind = .symlink; shownSize = nil
            case 0x33, 0x34: kind = .device; shownSize = nil
            case 0x35: kind = .directory; shownSize = nil
            case 0x36: kind = .fifo; shownSize = nil
            case 0x53:                                           // GNU sparse
                kind = .file
                let s = try oldGNUSparse(h)
                sparse = s
                shownSize = s.realSize
            case 0x44: kind = .directory; shownSize = nil        // GNU dumpdir
            case 0x56, 0x4D: kind = .other; shownSize = nil      // volume label, multi-volume continuation
            default: kind = .file
            }
            if name.hasSuffix("/") && kind == .file && size == 0 { kind = .directory; shownSize = nil }
            switch type {
            case 0x32...0x36: size = 0                           // no data follows, whatever the size field says
            case 0x31 where size > 0:                            // hard link: with data (pax) or without (ustar)
                if Self.isHeader(try reader.peek(512)) { size = 0 }
            default: break
            }
            if kind == .file, let s = try Self.paxSparse(pax) {
                sparse = s
                shownSize = s.realSize
                if let real = pax["GNU.sparse.name"] { name = real }
            }
            remaining = size
            padding = (512 - size % 512) % 512
            var item = ArchiveItem(index: index, path: Self.normalize(name), kind: kind, size: shownSize, packedSize: nil,
                                   modified: mtime, mode: mode, linkTarget: link.isEmpty ? nil : link)
            if kind == .directory { item.size = nil }
            index += 1
            return item
        }
    }

    func readData(max: Int) throws -> Data {
        guard remaining <= UInt64(max) else { throw ContainerError.tooLarge(remaining) }
        guard let d = try reader.readExactly(Int(remaining)) else { throw ContainerError.truncated }
        remaining = 0
        try reader.skip(padding)
        padding = 0
        return try sparse?.expand(d, max: max) ?? d
    }

    func readPrefix(_ limit: Int) throws -> Data {
        if let s = sparse { throw ContainerError.tooLarge(s.realSize) }      // the stored bytes are not the file's start
        return try reader.readUpTo(limit)
    }

    // MARK: sparse files

    /// A file stored without its holes: which ranges the stored bytes belong to.
    struct SparseFile {
        var realSize: UInt64
        var segments: [(offset: UInt64, count: UInt64)]? = []       // nil: the map is in the data, unknown or too long
        var mapInData = false
        static let maxSegments = 100_000

        func expand(_ stored: Data, max: Int) throws -> Data {
            guard realSize <= UInt64(max) else { throw ContainerError.tooLarge(realSize) }
            var map = segments
            var from = 0
            if mapInData { (map, from) = try Self.readMap(stored) }
            guard let map else { throw ContainerError.unsupported("sparse file") }
            var out = Data(count: Int(realSize))
            for s in map where s.count > 0 {
                guard s.offset <= realSize, s.count <= realSize - s.offset, s.count <= UInt64(stored.count - from) else {
                    throw ContainerError.corrupt("sparse map")
                }
                let a = out.startIndex + Int(s.offset), n = Int(s.count)
                out.replaceSubrange(a..<(a + n), with: stored.slice(from, n))
                from += n
            }
            return out
        }

        /// pax sparse format 1.0: decimal lines (count, then offset and size pairs), padded to 512 bytes.
        private static func readMap(_ d: Data) throws -> ([(offset: UInt64, count: UInt64)], Int) {
            var p = 0
            func line() throws -> UInt64 {
                var v: UInt64 = 0, digits = 0
                while p < d.count, (0x30...0x39).contains(d.u8(p)), digits < 19 { v = v * 10 + UInt64(d.u8(p) - 0x30); p += 1; digits += 1 }
                guard digits > 0, p < d.count, d.u8(p) == 0x0A else { throw ContainerError.corrupt("sparse map") }
                p += 1
                return v
            }
            let count = try line()
            guard count <= UInt64(maxSegments) else { throw ContainerError.corrupt("sparse map") }
            var map: [(offset: UInt64, count: UInt64)] = []
            for _ in 0..<count { map.append((try line(), try line())) }
            return (map, min((p + 511) / 512 * 512, d.count))
        }
    }

    /// Old GNU format (type "S"): four ranges and the real size in the header; while a flag byte is
    /// set, 512-byte blocks with 21 more ranges follow the header and are not part of the size.
    private func oldGNUSparse(_ h: Data) throws -> SparseFile {
        var file = SparseFile(realSize: try Self.size(h.slice(483, 12)))
        func add(_ block: Data, from: Int, count: Int) throws {
            for i in 0..<count where block.u8(from + 24 * i) != 0 {
                let part = (try Self.size(block.slice(from + 24 * i, 12)), try Self.size(block.slice(from + 24 * i + 12, 12)))
                if let n = file.segments?.count, n < SparseFile.maxSegments { file.segments!.append(part) } else { file.segments = nil }
            }
        }
        try add(h, from: 386, count: 4)
        var more = h.u8(482) != 0
        while more {
            guard let block = try reader.readExactly(512) else { throw ContainerError.truncated }
            try add(block, from: 0, count: 21)
            more = block.u8(504) != 0
        }
        return file
    }

    /// pax sparse formats (GNU tar, and bsdtar on macOS for files with holes).
    private static func paxSparse(_ pax: [String: String]) throws -> SparseFile? {
        guard let real = (pax["GNU.sparse.realsize"] ?? pax["GNU.sparse.size"]).flatMap(UInt64.init) else { return nil }
        var file = SparseFile(realSize: try checked(real), segments: nil)
        if pax["GNU.sparse.major"] == "1" {
            file.mapInData = true
        } else if let map = pax["GNU.sparse.map"] {
            let n = map.split(separator: ",").map { UInt64($0) ?? UInt64.max }
            if n.count % 2 == 0, n.count <= 2 * SparseFile.maxSegments {
                file.segments = stride(from: 0, to: n.count, by: 2).map { (offset: n[$0], count: n[$0 + 1]) }
            }
        }
        return file
    }

    func skipData(check: (() throws -> Void)?) throws {
        let n = remaining + padding
        remaining = 0
        padding = 0
        guard try reader.skip(n, check: check) else { throw ContainerError.truncated }
    }

    static func paxRecords(_ d: Data) -> [String: String] {
        var out: [String: String] = [:]
        var p = 0
        while p < d.count {
            var q = p
            var len = 0
            while q < d.count, (0x30...0x39).contains(d.u8(q)), len < 10_000_000 { len = len * 10 + Int(d.u8(q) - 0x30); q += 1 }
            guard len > 0, q < d.count, d.u8(q) == 0x20, p + len <= d.count, len > q - p + 1 else { break }
            let rec = d.slice(q + 1, p + len - q - 2)            // without the trailing newline
            if let eq = rec.firstIndex(of: 0x3D) {
                let k = String(decoding: rec[rec.startIndex..<eq], as: UTF8.self)
                let v = String(decoding: rec[(eq + 1)...], as: UTF8.self)
                out[k] = v
            }
            p += len
        }
        return out
    }

    static func normalize(_ path: String) -> String {
        // On UTF-8 bytes: counting characters on every pass is quadratic for a path of slashes.
        let slash = UInt8(ascii: "/"), dot = UInt8(ascii: ".")
        var p = path.utf8[...]
        while p.first == dot, p.dropFirst().first == slash { p = p.dropFirst(2) }
        while p.last == slash, p.dropFirst().first != nil { p = p.dropLast() }
        return String(Substring(p))
    }
}

// MARK: - cpio (newc / crc, odc, old binary)

final class CpioScanner: EntryScanner {
    let reader: StreamReader
    private var index = 0
    private var remaining: UInt64 = 0
    private var padding: UInt64 = 0

    init(_ reader: StreamReader) { self.reader = reader }

    static func isCpio(_ head: Data) -> Bool {
        head.hasPrefixBytes(Array("070701".utf8)) || head.hasPrefixBytes(Array("070702".utf8)) ||
            head.hasPrefixBytes(Array("070707".utf8)) || head.hasPrefixBytes([0xC7, 0x71]) || head.hasPrefixBytes([0x71, 0xC7])
    }

    private static func hex(_ d: Data) -> UInt64? {
        var v: UInt64 = 0
        for b in d {
            let x: UInt8
            switch b {
            case 0x30...0x39: x = b - 0x30
            case 0x41...0x46: x = b - 0x41 + 10
            case 0x61...0x66: x = b - 0x61 + 10
            default: return nil
            }
            v = v << 4 | UInt64(x)
        }
        return v
    }

    private static func octal(_ d: Data) -> UInt64? {
        var v: UInt64 = 0
        for b in d {
            guard (0x30...0x37).contains(b) else { return nil }
            v = v << 3 | UInt64(b - 0x30)
        }
        return v
    }

    func next() throws -> ArchiveItem? {
        if remaining > 0 || padding > 0 { try skipData(check: nil) }
        guard let magic = try reader.peek(6).nilIfEmpty else { return nil }
        var name: String
        var mode: UInt64, mtime: UInt64, size: UInt64
        if magic.hasPrefixBytes(Array("070701".utf8)) || magic.hasPrefixBytes(Array("070702".utf8)) {
            guard let h = try reader.readExactly(110) else { return nil }
            func f(_ i: Int) throws -> UInt64 {
                guard let v = Self.hex(h.slice(6 + 8 * i, 8)) else { throw ContainerError.corrupt("cpio header") }
                return v
            }
            mode = try f(1); mtime = try f(5); size = try f(6)
            let nameSize = try f(11)
            guard nameSize > 0, nameSize <= 65_536, let n = try reader.readExactly(Int(nameSize)) else { throw ContainerError.corrupt("cpio name") }
            name = TarScanner.string(n)
            try reader.skip((4 - (110 + nameSize) % 4) % 4)
            padding = (4 - size % 4) % 4
        } else if magic.hasPrefixBytes(Array("070707".utf8)) {
            guard let h = try reader.readExactly(76) else { return nil }
            guard let m = Self.octal(h.slice(18, 6)), let t = Self.octal(h.slice(48, 11)),
                  let ns = Self.octal(h.slice(59, 6)), let s = Self.octal(h.slice(65, 11)) else { throw ContainerError.corrupt("cpio header") }
            mode = m; mtime = t; size = s
            guard ns > 0, ns <= 65_536, let n = try reader.readExactly(Int(ns)) else { throw ContainerError.corrupt("cpio name") }
            name = TarScanner.string(n)
            padding = 0
        } else if magic.hasPrefixBytes([0xC7, 0x71]) || magic.hasPrefixBytes([0x71, 0xC7]) {
            guard let h = try reader.readExactly(26) else { return nil }
            let le = h.u8(0) == 0xC7
            func s16(_ i: Int) -> UInt64 { le ? UInt64(h.u16(i)) : UInt64(h.be16(i)) }
            mode = s16(6)
            mtime = s16(16) << 16 | s16(18)
            let ns = s16(20)
            size = s16(22) << 16 | s16(24)
            guard ns > 0, let n = try reader.readExactly(Int(ns)) else { throw ContainerError.corrupt("cpio name") }
            name = TarScanner.string(n)
            if ns % 2 == 1 { try reader.skip(1) }
            padding = size % 2
        } else {
            throw index == 0 ? ContainerError.unsupported("not a cpio archive") : ContainerError.corrupt("cpio header")
        }
        if name == "TRAILER!!!" { return nil }
        remaining = size
        let type = mode & 0o170000
        var kind: ArchiveItem.Kind = .file
        switch type {
        case 0o040000: kind = .directory
        case 0o120000: kind = .symlink
        case 0o020000, 0o060000: kind = .device
        case 0o010000: kind = .fifo
        default: kind = .file
        }
        var link: String?
        if kind == .symlink, size <= 4096 {
            link = String(decoding: try readData(max: Int(size)), as: UTF8.self)
        }
        let item = ArchiveItem(index: index, path: TarScanner.normalize(name), kind: kind,
                               size: kind == .file ? size : nil, modified: Date.fromUnix(Double(mtime)),
                               mode: UInt32(truncatingIfNeeded: mode), linkTarget: link)
        index += 1
        return item
    }

    func readData(max: Int) throws -> Data {
        guard remaining <= UInt64(max) else { throw ContainerError.tooLarge(remaining) }
        guard let d = try reader.readExactly(Int(remaining)) else {
            if remaining == 0 { return Data() }
            throw ContainerError.truncated
        }
        remaining = 0
        try reader.skip(padding)
        padding = 0
        return d
    }

    func skipData(check: (() throws -> Void)?) throws {
        let n = remaining + padding
        remaining = 0
        padding = 0
        guard try reader.skip(n, check: check) else { throw ContainerError.truncated }
    }
}

// MARK: - ar (Debian packages, static libraries)

struct ArMember {
    let name: String
    let offset: UInt64
    let size: UInt64
    let modified: Date?
    let mode: UInt32?
}

enum ArReader {
    static let magic = Array("!<arch>\n".utf8)

    static func members(_ src: RandomAccessSource, limit: Int = 10_000) throws -> [ArMember] {
        guard try src.readUpTo(at: 0, count: 8).hasPrefixBytes(magic) else { throw ContainerError.unsupported("not an ar archive") }
        var out: [ArMember] = []
        var pos: UInt64 = 8
        var longNames = Data()
        while pos + 60 <= src.size, out.count < limit {
            let h = try src.read(at: pos, count: 60)
            guard h.u8(58) == 0x60, h.u8(59) == 0x0A else { throw ContainerError.corrupt("ar header") }
            func field(_ a: Int, _ n: Int) -> String {
                String(decoding: h.slice(a, n), as: UTF8.self).trimmingCharacters(in: .whitespaces)
            }
            guard let size = UInt64(field(48, 10)) else { throw ContainerError.corrupt("ar size") }
            var name = field(0, 16)
            var dataStart = pos + 60
            var dataSize = size
            if name.hasPrefix("#1/"), let n = UInt64(name.dropFirst(3)), n <= size, n <= 4096 {   // BSD long name
                name = String(decoding: try src.read(at: dataStart, count: Int(n)).prefix { $0 != 0 }, as: UTF8.self)
                dataStart += n
                dataSize -= n
            } else if name == "//" {                                           // GNU long-name table
                longNames = try src.read(at: dataStart, count: Int(min(size, 1 << 20)))
            } else if name.hasPrefix("/"), let off = Int(name.dropFirst()), off < longNames.count {
                let rest = longNames.slice(off, longNames.count - off)
                let end = rest.firstIndex(of: 0x0A) ?? rest.endIndex
                name = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
            }
            if name.hasSuffix("/") && name != "/" && name != "//" { name.removeLast() }
            let mtime = UInt64(field(16, 12)).flatMap { Date.fromUnix(Double($0)) }
            let mode = UInt32(field(40, 8), radix: 8)
            if name != "//" && name != "/" && name != "__.SYMDEF" && name != "__.SYMDEF SORTED" {
                out.append(ArMember(name: name, offset: dataStart, size: dataSize, modified: mtime, mode: mode))
            }
            let (next, ovf) = (pos + 60).addingReportingOverflow(size + size % 2)
            if ovf { break }
            pos = next
        }
        return out
    }
}

extension Data {
    var nilIfEmpty: Data? { isEmpty ? nil : self }
}
