import Foundation

/// xar archive (flat .pkg, .xip): header + zlib-compressed XML table of contents + heap.
/// Own reader: the SDK's libxar is deprecated and the system libarchive mangles nested paths.
struct XarArchive {
    struct Entry {
        var path: String
        var type: String
        var offset: UInt64?
        var length: UInt64?
        var size: UInt64?
        var encoding: String?
    }

    let window: FileWindow
    let heapStart: UInt64
    let toc: XMLNode
    var entries: [Entry] = []
    var certificates: [Data] = []
    var signatureStyle: String?
    var signatureTime: Date?
    var tocCreation: String?
    var hasCMSSignature = false

    static func sniff(_ head: Data) -> Bool { ByteReader(head).hasPrefix(Array("xar!".utf8)) }

    init(url: URL) throws {
        window = try FileWindow(url)
        let head = try window.head(64)
        let r = ByteReader(head)
        guard XarArchive.sniff(head) else { throw ParseError.invalid("xar magic") }
        let headerSize = UInt64(try r.u16be(4))
        let compressed = try r.u64be(8)
        let uncompressed = try r.u64be(16)
        guard headerSize >= 28, compressed > 0, compressed <= 64 * 1024 * 1024, uncompressed <= 256 * 1024 * 1024 else {
            throw ParseError.tooLarge("xar toc")
        }
        guard headerSize + compressed <= window.size else { throw ParseError.truncated }
        let tocData = try Decompress.zlib(try window.read(at: headerSize, count: Int(compressed)),
                                          maxOutput: Int(min(uncompressed, 64 * 1024 * 1024)) + 1)
        toc = try XMLNode.parse(tocData)
        heapStart = headerSize + compressed
        guard let tocNode = toc.first("toc") ?? (toc.localName == "toc" ? toc : nil) else { throw ParseError.invalid("xar toc xml") }
        tocCreation = tocNode.value("creation-time")
        if let t = tocNode.value("signature-creation-time"), let v = Double(t), v.isFinite, abs(v) < 1e11 {
            signatureTime = Date(timeIntervalSinceReferenceDate: v)
        }
        if let sig = tocNode.child("signature") {
            signatureStyle = sig.attr("style")
            certificates = sig.descendants("X509Certificate").compactMap { Data(base64Encoded: $0.trimmedText, options: .ignoreUnknownCharacters) }
        }
        hasCMSSignature = tocNode.child("x-signature") != nil
        var list: [Entry] = []
        func walk(_ node: XMLNode, prefix: String, depth: Int) {
            guard depth < 64 else { return }
            for f in node.all("file") where list.count < 200_000 {
                let name = Fmt.clean(f.value("name") ?? "?", max: 255)
                let path = prefix.isEmpty ? name : "\(prefix)/\(name)"
                var e = Entry(path: path, type: f.value("type") ?? "file")
                if let data = f.child("data") {
                    e.offset = data.value("offset").flatMap(UInt64.init)
                    e.length = data.value("length").flatMap(UInt64.init)
                    e.size = data.value("size").flatMap(UInt64.init)
                    e.encoding = data.child("encoding")?.attr("style")
                }
                list.append(e)
                walk(f, prefix: path, depth: depth + 1)
            }
        }
        walk(tocNode, prefix: "", depth: 0)
        entries = list
    }

    func entry(_ path: String) -> Entry? { entries.first { $0.path == path } }

    /// Decoded contents of a file entry, at most `maxBytes`.
    func data(_ e: Entry, maxBytes: Int) throws -> Data {
        guard let off = e.offset, let len = e.length else { throw ParseError.invalid("no data") }
        let (start, overflow) = heapStart.addingReportingOverflow(off)
        guard !overflow, start <= window.size, len <= window.size - start else { throw ParseError.truncated }
        let readLen = Int(min(len, UInt64(256 * 1024 * 1024)))
        let raw = try window.read(at: start, count: readLen)
        switch e.encoding ?? "application/octet-stream" {
        case "application/x-gzip", "application/zlib": return try Decompress.zlib(raw, maxOutput: maxBytes)
        case "application/x-bzip2": return try Decompress.bzip2(raw, maxOutput: maxBytes)
        case "application/x-lzma", "application/x-xz": return try Decompress.xz(raw, maxOutput: maxBytes)
        case "application/octet-stream": return raw.prefix(maxBytes)
        default: throw ParseError.unsupported(e.encoding ?? "?")
        }
    }
}

/// BOMStore: the bill of materials inside packages (every installed path with mode and size).
/// Own reader written from the file layout; the reference tool (bomutils) is GPL and not used.
struct BOMStore {
    struct Item: Equatable { var path: String; var type: UInt8; var mode: UInt16; var size: UInt32; var uid: UInt32; var gid: UInt32 }
    var items: [Item] = []
    /// The list stops early (item cap or time limit); reports must say so.
    var truncated = false

    static func sniff(_ d: Data) -> Bool { ByteReader(d).hasPrefix(Array("BOMStore".utf8)) }

    static func parse(_ d: Data, maxItems: Int = Caps.bomItems) throws -> BOMStore {
        let r = ByteReader(d)
        guard sniff(d) else { throw ParseError.invalid("bom magic") }
        let indexOffset = Int(try r.u32be(16))
        let varsOffset = Int(try r.u32be(24))
        let blockCount = Int(try r.u32be(indexOffset))
        guard blockCount < 10_000_000 else { throw ParseError.invalid("bom block count") }
        func block(_ i: Int) throws -> (Int, Int) {
            guard i >= 0, i < blockCount else { throw ParseError.invalid("bom block index") }
            let o = indexOffset + 4 + i * 8
            let addr = Int(try r.u32be(o)), len = Int(try r.u32be(o + 4))
            try r.check(addr, len)
            return (addr, len)
        }
        // Named variables -> block of the "Paths" tree.
        let varCount = Int(try r.u32be(varsOffset))
        var p = varsOffset + 4
        var pathsBlock: Int?
        for _ in 0..<min(varCount, 64) {
            let idx = Int(try r.u32be(p))
            let nameLen = Int(try r.u8(p + 4))
            let name = String(decoding: try r.bytes(p + 5, nameLen), as: UTF8.self)
            if name == "Paths" { pathsBlock = idx }
            p += 5 + nameLen
        }
        guard let pathsBlock else { throw ParseError.invalid("bom without Paths") }
        let (treeAddr, _) = try block(pathsBlock)
        guard String(decoding: try r.bytes(treeAddr, 4), as: UTF8.self) == "tree" else { throw ParseError.invalid("bom tree") }
        var node = Int(try r.u32be(treeAddr + 8))
        // Descend to the leftmost leaf.
        var guardSteps = 0
        while true {
            let (addr, _) = try block(node)
            if try r.u16be(addr) != 0 { break }
            node = Int(try r.u32be(addr + 12))       // first entry's index0 = child node
            guardSteps += 1
            if guardSteps > 64 { throw ParseError.invalid("bom tree depth") }
        }
        var bom = BOMStore()
        var names: [UInt32: (parent: UInt32, name: String)] = [:]
        var order: [(id: UInt32, info: Int)] = []
        var visited = Set<Int>()
        let deadline = Deadline(seconds: Caps.parseSeconds)
        while node != 0, visited.insert(node).inserted, !deadline.expired {
            let (addr, _) = try block(node)
            let count = Int(try r.u16be(addr + 2))
            let forward = Int(try r.u32be(addr + 4))
            for k in 0..<count {
                let valueIdx = Int(try r.u32be(addr + 12 + k * 8))
                let keyIdx = Int(try r.u32be(addr + 16 + k * 8))
                let (kAddr, kLen) = try block(keyIdx)
                let parent = try r.u32be(kAddr)
                let name = try r.cString(kAddr + 4, max: max(0, kLen - 4))
                let (vAddr, _) = try block(valueIdx)
                let id = try r.u32be(vAddr)
                let infoIdx = Int(try r.u32be(vAddr + 4))
                names[id] = (parent, name)
                order.append((id, infoIdx))
                if order.count >= maxItems { bom.truncated = true; break }
            }
            if bom.truncated { break }
            node = forward
        }
        if deadline.expired { bom.truncated = true }
        func fullPath(_ id: UInt32) -> String {
            var parts: [String] = []
            var cur = id
            var steps = 0
            while let entry = names[cur], steps < 256 {
                parts.append(entry.name)
                if entry.parent == 0 || entry.parent == cur { break }
                cur = entry.parent
                steps += 1
            }
            return parts.reversed().joined(separator: "/")
        }
        for (k, (id, infoIdx)) in order.enumerated() {
            if k % 256 == 0, deadline.expired { bom.truncated = true; break }
            var item = Item(path: Fmt.clean(fullPath(id), max: 1024), type: 0, mode: 0, size: 0, uid: 0, gid: 0)
            if let (iAddr, iLen) = try? block(infoIdx), iLen >= 22 {
                item.type = try r.u8(iAddr)
                item.mode = try r.u16be(iAddr + 4)
                item.uid = try r.u32be(iAddr + 6)
                item.gid = try r.u32be(iAddr + 10)
                item.size = try r.u32be(iAddr + 18)
            }
            bom.items.append(item)
        }
        bom.items.sort { $0.path < $1.path }
        return bom
    }

    /// "drwxr-xr-x  path" style lines without the leading "./".
    var lines: [String] { listed(items[...]).lines }

    /// The first `max` display lines; the rest is only counted (a large SDK package lists 100k+ files).
    func cappedLines(_ max: Int = Caps.listItems) -> (items: [String], more: Int) {
        let first = listed(items.prefix(max + 2))
        let shown = Array(first.lines.prefix(max))
        return (shown, items.count - first.skipped - shown.count)
    }

    private func listed(_ part: ArraySlice<Item>) -> (lines: [String], skipped: Int) {
        let lines = part.compactMap { item -> String? in
            var path = item.path
            if path.hasPrefix("./") { path.removeFirst(2) }
            if path == "." || path.isEmpty { return nil }
            let isDir = item.type == 2
            let isLink = item.type == 3
            let suffix = isDir ? "/" : (isLink ? " →" : "  \(Fmt.bytes(UInt64(item.size)))")
            return "\(BOMStore.modeString(item.mode, dir: isDir, link: isLink))  \(path)\(suffix)"
        }
        return (lines, part.count - lines.count)
    }

    var totalSize: UInt64 { items.reduce(0) { $0 + ($1.type == 1 ? UInt64($1.size) : 0) } }
    var fileCount: Int { items.filter { $0.type == 1 }.count }

    static func modeString(_ m: UInt16, dir: Bool, link: Bool) -> String {
        let t = dir ? "d" : (link ? "l" : "-")
        let bits = ["r", "w", "x"]
        var s = t
        for i in (0..<9).reversed() {
            s += (m >> UInt16(i)) & 1 == 1 ? bits[(8 - i) % 3] : "-"
        }
        if m & 0o4000 != 0 { s = String(s.prefix(3)) + "s" + String(s.dropFirst(4)) }
        return s
    }
}

/// cpio archives (odc "070707" and newc "070701/070702"), as found in pkg Payload and Scripts.
struct CpioArchive {
    struct Entry { var name: String; var mode: UInt32; var size: Int; var dataOffset: Int
        var isFile: Bool { mode & 0o170000 == 0o100000 } }
    var entries: [Entry] = []
    /// No end marker was reached: damaged or cut-off archive, entry cap or time limit.
    var truncated = true
    let data: Data

    init(_ d: Data, maxEntries: Int = Caps.cpioEntries) throws {
        data = d
        let r = ByteReader(d)
        var p = 0
        let deadline = Deadline(seconds: Caps.parseSeconds)
        func octal(_ o: Int, _ n: Int) throws -> Int {
            guard let v = Int(try r.fixedString(o, n), radix: 8), v >= 0 else { throw ParseError.invalid("cpio number") }
            return v
        }
        func hex(_ o: Int, _ n: Int) throws -> Int {
            guard let v = Int(try r.fixedString(o, n), radix: 16), v >= 0 else { throw ParseError.invalid("cpio number") }
            return v
        }
        while p + 6 <= d.count, entries.count < maxEntries, !deadline.expired {
            let magic = try r.fixedString(p, 6)
            var name: String, mode: Int, size: Int, dataStart: Int
            if magic == "070707" {
                mode = try octal(p + 18, 6)
                let nameSize = try octal(p + 59, 6)
                size = try octal(p + 65, 11)
                name = try r.cString(p + 76, max: nameSize)
                dataStart = p + 76 + nameSize
                p = dataStart + size
            } else if magic == "070701" || magic == "070702" {
                mode = try hex(p + 14, 8)
                size = try hex(p + 54, 8)
                let nameSize = try hex(p + 94, 8)
                name = try r.cString(p + 110, max: nameSize)
                dataStart = (p + 110 + nameSize + 3) & ~3
                p = (dataStart + size + 3) & ~3
            } else {
                if entries.isEmpty { throw ParseError.invalid("cpio magic") }
                break
            }
            if name == "TRAILER!!!" { truncated = false; break }
            entries.append(Entry(name: Fmt.clean(name, max: 1024), mode: UInt32(truncatingIfNeeded: mode), size: size, dataOffset: dataStart))
        }
    }

    func contents(_ e: Entry, maxBytes: Int) -> Data? {
        guard e.dataOffset >= 0, e.dataOffset <= data.count else { return nil }
        let end = min(data.count, e.dataOffset + min(e.size, maxBytes))
        return data.subdata(in: (data.startIndex + e.dataOffset)..<(data.startIndex + end))
    }
}

/// pbzx stream (Apple's chunked xz payload format).
enum PBZX {
    static func sniff(_ d: Data) -> Bool { ByteReader(d).hasPrefix(Array("pbzx".utf8)) }

    static func decode(_ d: Data, maxOutput: Int) throws -> Data {
        let r = ByteReader(d)
        guard sniff(d) else { throw ParseError.invalid("pbzx magic") }
        var p = 12
        var out = Data()
        while p + 16 <= d.count, out.count < maxOutput {
            let len = Int(clamping: try r.u64be(p + 8))
            p += 16
            guard len >= 0, len <= d.count - p else { break }
            let chunk = try r.bytes(p, len)
            if ByteReader(chunk).hasPrefix([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) {
                out.append(try Decompress.xz(chunk, maxOutput: maxOutput - out.count))
            } else {
                out.append(chunk.prefix(maxOutput - out.count))
            }
            p += len
        }
        return out
    }
}
