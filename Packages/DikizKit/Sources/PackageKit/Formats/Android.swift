import Core
import Foundation

/// Android binary XML (AXML), compiled resource table (resources.arsc) and the protobuf XML used
/// inside .aab bundles. Own parsers written from the public AOSP format description
/// (ResourceTypes.h / Resources.proto, Apache-2.0); no Android code is copied.

/// Generic element tree shared by AXML and proto XML.
final class AndroidXMLElement {
    enum Value: Equatable {
        case string(String)
        case int(Int64)
        case bool(Bool)
        case reference(UInt32, name: String?)
        case other(String)

        var text: String {
            switch self {
            case .string(let s): return s
            case .int(let i): return String(i)
            case .bool(let b): return b ? "true" : "false"
            case .reference(let id, let name): return name.map { "@\($0)" } ?? String(format: "@0x%08x", id)
            case .other(let s): return s
            }
        }
    }

    let name: String
    var attributes: [(name: String, value: Value)] = []
    var children: [AndroidXMLElement] = []

    init(name: String) { self.name = name }

    func attr(_ n: String) -> Value? { attributes.first { $0.name == n }?.value }
    func all(_ n: String) -> [AndroidXMLElement] { children.filter { $0.name == n } }

    func descendants(_ n: String) -> [AndroidXMLElement] {
        var out: [AndroidXMLElement] = []
        var stack = [self]
        while let e = stack.popLast(), out.count < 100_000 {
            if e.name == n && e !== self { out.append(e) }
            stack.append(contentsOf: e.children.reversed())
        }
        return out
    }
}

/// Well-known framework attribute ids (used when obfuscators blank the attribute names).
private let frameworkAttributes: [UInt32: String] = [
    0x0101_0001: "label", 0x0101_0002: "icon", 0x0101_0003: "name", 0x0101_0010: "exported",
    0x0101_000F: "debuggable", 0x0101_021B: "versionCode", 0x0101_021C: "versionName",
    0x0101_020C: "minSdkVersion", 0x0101_0270: "targetSdkVersion", 0x0101_052C: "roundIcon",
    0x0101_0572: "compileSdkVersion", 0x0101_0573: "compileSdkVersionCodename", 0x0101_028E: "required",
]

/// String pool of a binary XML file or a resource table. A string is decoded when somebody asks for
/// it, once per place in the file: any number of ids may point at the same bytes, and most strings
/// of a table are never shown.
struct ResStringPool {
    private final class Store {
        let chunk: ByteReader
        let offsets: Int, count: Int, stringsStart: Int
        let utf8: Bool
        var decoded: [Int: String] = [:]
        var budget: ByteBudget

        init(chunk: ByteReader, offsets: Int, count: Int, stringsStart: Int, utf8: Bool, budget: ByteBudget) {
            self.chunk = chunk; self.offsets = offsets; self.count = count
            self.stringsStart = stringsStart; self.utf8 = utf8; self.budget = budget
        }

        func string(_ i: Int) throws -> String {
            let start = stringsStart + Int(try chunk.u32le(offsets + i * 4))
            guard start < chunk.count else { return "" }
            if let s = decoded[start] { return s }
            var p = start
            let bytes: Int
            if utf8 {
                if try chunk.u8(p) & 0x80 != 0 { p += 1 }          // utf-16 length (1 or 2 bytes)
                p += 1
                var n = Int(try chunk.u8(p)); p += 1
                if n & 0x80 != 0 { n = (n & 0x7F) << 8 | Int(try chunk.u8(p)); p += 1 }
                bytes = min(n, chunk.count - p)
            } else {
                var n = Int(try chunk.u16le(p)); p += 2
                if n & 0x8000 != 0 { n = (n & 0x7FFF) << 16 | Int(try chunk.u16le(p)); p += 2 }
                bytes = max(0, min(n, (chunk.count - p) / 2)) * 2
            }
            guard budget.take(bytes) else { throw ParseError.tooLarge("string pool") }
            let s: String
            if utf8 {
                s = String(decoding: try chunk.part(p, bytes).data, as: UTF8.self)
            } else {
                s = String(decoding: try stride(from: p, to: p + bytes, by: 2).map { try chunk.u16le($0) }, as: UTF16.self)
            }
            decoded[start] = s
            return s
        }
    }

    private var store: Store?

    /// Parses the header of a string pool chunk that starts at `o`. Strings do not overlap in files
    /// from real tools, so what they decode to stays below `maxBytes` and a few times the chunk.
    static func parse(_ r: ByteReader, at o: Int, maxBytes: Int = Caps.stringPoolBytes) throws -> (ResStringPool, Int) {
        guard try r.u16le(o) == 0x0001 else { throw ParseError.invalid("string pool type") }
        let headerSize = Int(try r.u16le(o + 2))
        let size = Int(try r.u32le(o + 4))
        let count = Int(try r.u32le(o + 8))
        let flags = try r.u32le(o + 16)
        let stringsStart = Int(try r.u32le(o + 20))
        guard size >= headerSize, o + size <= r.count, count <= 1_000_000, count * 4 <= size else { throw ParseError.invalid("string pool size") }
        var pool = ResStringPool()
        pool.store = Store(chunk: try r.part(o, size), offsets: headerSize, count: count, stringsStart: stringsStart,
                           utf8: flags & 0x100 != 0, budget: ByteBudget(min(maxBytes, size * 4)))
        return (pool, size)
    }

    /// nil for an id outside the pool, a damaged string and everything after the budget is used up.
    subscript(_ i: UInt32) -> String? {
        guard let store, Int(i) < store.count else { return nil }
        return try? store.string(Int(i))
    }

    /// Bytes of text decoded so far (tests).
    var decodedBytes: Int { store?.decoded.values.reduce(0) { $0 + $1.utf8.count } ?? 0 }
}

enum AXML {
    static func sniff(_ d: Data) -> Bool { (try? ByteReader(d).u16le(0)) == 0x0003 }

    static func parse(_ d: Data) throws -> AndroidXMLElement {
        let r = ByteReader(d)
        guard try r.u16le(0) == 0x0003 else { throw ParseError.invalid("axml type") }
        let total = min(Int(try r.u32le(4)), d.count)
        var p = Int(try r.u16le(2))
        var pool = ResStringPool()
        var resMap: [UInt32] = []
        let root = AndroidXMLElement(name: "#document")
        var stack = [root]
        var chunks = 0
        while p + 8 <= total, chunks < 500_000 {
            chunks += 1
            let type = try r.u16le(p)
            let headerSize = Int(try r.u16le(p + 2))
            let size = Int(try r.u32le(p + 4))
            guard size >= 8, p + size <= total else { break }
            switch type {
            case 0x0001: pool = try ResStringPool.parse(r, at: p).0
            case 0x0180:
                let n = max(0, size - headerSize) / 4
                resMap = try (0..<min(n, 100_000)).map { try r.u32le(p + headerSize + $0 * 4) }
            case 0x0102:
                let ext = p + headerSize
                let nameIdx = try r.u32le(ext + 4)
                let attrStart = Int(try r.u16le(ext + 8))
                let attrSize = Int(try r.u16le(ext + 10))
                let attrCount = Int(try r.u16le(ext + 12))
                let element = AndroidXMLElement(name: pool[nameIdx] ?? "?")
                for i in 0..<min(attrCount, 1024) {
                    let a = ext + attrStart + i * max(attrSize, 20)
                    guard a + 20 <= p + size else { break }        // attributes lie inside their element
                    let n = try r.u32le(a + 4)
                    var name = pool[n] ?? ""
                    if name.isEmpty || name.prefix(64).allSatisfy({ !$0.isLetter }) {
                        if Int(n) < resMap.count, let known = frameworkAttributes[resMap[Int(n)]] { name = known }
                    }
                    let raw = try r.u32le(a + 8)
                    let dataType = try r.u8(a + 15)
                    let data = try r.u32le(a + 16)
                    element.attributes.append((name, value(type: dataType, data: data, raw: raw, pool: pool)))
                }
                stack.last?.children.append(element)
                if stack.count < 128 { stack.append(element) }
            case 0x0103:
                if stack.count > 1 { stack.removeLast() }
            default: break
            }
            p += size
        }
        guard let first = root.children.first else { throw ParseError.invalid("axml without elements") }
        return first
    }

    static func value(type: UInt8, data: UInt32, raw: UInt32, pool: ResStringPool) -> AndroidXMLElement.Value {
        switch type {
        case 0x03: return .string(pool[data] ?? "")
        case 0x01, 0x07: return .reference(data, name: nil)
        case 0x10: return .int(Int64(Int32(bitPattern: data)))
        case 0x11: return .other(String(format: "0x%08x", data))
        case 0x12: return .bool(data != 0)
        case 0x1C...0x1F: return .other(String(format: "#%08X", data))
        default:
            if raw != 0xFFFF_FFFF, let s = pool[raw] { return .string(s) }
            return .other(String(format: "type %d 0x%08x", type, data))
        }
    }
}

/// resources.arsc: enough of the table to resolve an app's label and launcher icon. Parsing only
/// lists the type chunks; the values of a resource are read when it is looked up.
struct ResourceTable {
    struct Value { var dataType: UInt8; var data: UInt32; var density: UInt16; var language: String }
    /// The entries of one resource type in one configuration.
    private struct TypeChunk {
        var data: ByteReader
        var headerSize: Int, count: Int, entriesStart: Int
        var sparse: Bool, offset16: Bool
        var density: UInt16
        var language: String
    }
    private var globalStrings = ResStringPool()
    /// (package id, type id) -> its chunks, in file order.
    private var types: [UInt32: [TypeChunk]] = [:]
    private var chunks = 0

    static func parse(_ d: Data) throws -> ResourceTable {
        let r = ByteReader(d)
        guard try r.u16le(0) == 0x0002 else { throw ParseError.invalid("arsc type") }
        var table = ResourceTable()
        var p = Int(try r.u16le(2))
        let total = min(Int(try r.u32le(4)), d.count)
        let deadline = Deadline(seconds: Caps.parseSeconds)
        while p + 8 <= total, !deadline.expired {
            let type = try r.u16le(p)
            let size = Int(try r.u32le(p + 4))
            guard size >= 8, p + size <= total else { break }
            if type == 0x0001 {
                table.globalStrings = try ResStringPool.parse(r, at: p).0
            } else if type == 0x0200 {
                try table.parsePackage(r, at: p, size: size, deadline: deadline)
            }
            p += size
        }
        return table
    }

    private mutating func parsePackage(_ r: ByteReader, at o: Int, size: Int, deadline: Deadline) throws {
        let headerSize = Int(try r.u16le(o + 2))
        let pkgID = try r.u32le(o + 8)
        var p = o + headerSize
        while p + 8 <= o + size, !deadline.expired, chunks < Caps.resourceTypeChunks {
            let type = try r.u16le(p)
            let csize = Int(try r.u32le(p + 4))
            guard csize >= 8, p + csize <= o + size else { break }
            if type == 0x0201 {
                let config = p + 20
                let flags = try r.u8(p + 9)
                let chunk = TypeChunk(data: try r.part(p, csize), headerSize: Int(try r.u16le(p + 2)), count: min(Int(try r.u32le(p + 12)), 65_536),
                                      entriesStart: Int(try r.u32le(p + 16)), sparse: flags & 0x01 != 0, offset16: flags & 0x02 != 0,
                                      density: try r.u16le(config + 14),
                                      language: String(decoding: try r.bytes(config + 8, 2).filter { $0 != 0 }, as: UTF8.self))
                types[(pkgID & 0xFF) << 8 | UInt32(try r.u8(p + 8)), default: []].append(chunk)
                chunks += 1
            }
            p += csize
        }
    }

    /// Values of a resource, one per configuration that has it.
    private func values(_ id: UInt32) -> [Value] {
        (types[id >> 16] ?? []).compactMap { try? Self.value(Int(id & 0xFFFF), in: $0) }
    }

    private static func value(_ entry: Int, in c: TypeChunk) throws -> Value? {
        let r = c.data
        let off: Int
        if c.sparse {
            // (entry, offset / 4) pairs, sorted by entry.
            var lo = 0, hi = c.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if Int(try r.u16le(c.headerSize + mid * 4)) < entry { lo = mid + 1 } else { hi = mid }
            }
            guard lo < c.count, Int(try r.u16le(c.headerSize + lo * 4)) == entry else { return nil }
            off = Int(try r.u16le(c.headerSize + lo * 4 + 2)) * 4
        } else {
            guard entry < c.count else { return nil }
            if c.offset16 {
                let v = try r.u16le(c.headerSize + entry * 2)
                if v == 0xFFFF { return nil }
                off = Int(v) * 4
            } else {
                let v = try r.u32le(c.headerSize + entry * 4)
                if v == 0xFFFF_FFFF { return nil }
                off = Int(v)
            }
        }
        let e = c.entriesStart + off
        let eflags = try r.u16le(e + 2)
        if eflags & 0x0008 != 0 {            // compact entry
            return Value(dataType: UInt8(eflags >> 8), data: try r.u32le(e + 4), density: c.density, language: c.language)
        }
        guard eflags & 0x0001 == 0 else { return nil }
        return Value(dataType: try r.u8(e + 8 + 3), data: try r.u32le(e + 8 + 4), density: c.density, language: c.language)
    }

    /// String value of a resource (default locale first), following references.
    func string(_ id: UInt32) -> String? {
        var visited = Set<UInt32>()
        return string(id, visited: &visited)
    }

    private func string(_ id: UInt32, visited: inout Set<UInt32>) -> String? {
        guard visited.count < 64, visited.insert(id).inserted else { return nil }
        let ordered = values(id).sorted { ($0.language.isEmpty ? 0 : 1) < ($1.language.isEmpty ? 0 : 1) }
        for v in ordered {
            if v.dataType == 0x03, let s = globalStrings[v.data] { return s }
            if v.dataType == 0x01, let s = string(v.data, visited: &visited) { return s }
        }
        return nil
    }

    /// File paths of a resource without repetitions, highest density first (anydpi/nodpi last).
    func files(_ id: UInt32) -> [String] {
        var visited = Set<UInt32>()
        return files(id, visited: &visited)
    }

    private func files(_ id: UInt32, visited: inout Set<UInt32>) -> [String] {
        guard visited.count < 64, visited.insert(id).inserted else { return [] }
        func rank(_ d: UInt16) -> Int { d >= 0xFFFE ? -1 : Int(d) }
        var out: [String] = []
        for v in values(id).sorted(by: { rank($0.density) > rank($1.density) }) {
            let found = v.dataType == 0x03 ? globalStrings[v.data].map { [$0] } ?? [] : v.dataType == 0x01 ? files(v.data, visited: &visited) : []
            for f in found where out.count < Caps.iconCandidates && !out.contains(f) { out.append(f) }
        }
        return out
    }
}

/// Minimal protobuf wire reader (for .aab manifests and resource tables).
struct ProtoReader {
    enum Field { case varint(UInt64), bytes(Data), fixed32(UInt32), fixed64(UInt64) }

    static func fields(_ d: Data) throws -> [(Int, Field)] {
        let r = ByteReader(d)
        var p = 0
        var out: [(Int, Field)] = []
        while p < d.count, out.count < 1_000_000 {
            let (key, n) = try LEB128.unsigned(r, p)
            p += n
            let field = Int(key >> 3)
            switch key & 7 {
            case 0:
                let (v, m) = try LEB128.unsigned(r, p); p += m
                out.append((field, .varint(v)))
            case 1: out.append((field, .fixed64(try r.u64le(p)))); p += 8
            case 2:
                let (len, m) = try LEB128.unsigned(r, p); p += m
                guard len <= UInt64(d.count - p) else { throw ParseError.truncated }
                out.append((field, .bytes(try r.part(p, Int(len)).data))); p += Int(len)   // a slice: messages nest
            case 5: out.append((field, .fixed32(try r.u32le(p)))); p += 4
            default: throw ParseError.invalid("protobuf wire type")
            }
        }
        return out
    }

    static func string(_ f: Field) -> String? { if case .bytes(let d) = f { return String(decoding: d, as: UTF8.self) }; return nil }
    static func data(_ f: Field) -> Data? { if case .bytes(let d) = f { return d }; return nil }
    static func int(_ f: Field) -> UInt64? {
        switch f { case .varint(let v): return v; case .fixed32(let v): return UInt64(v); case .fixed64(let v): return v; default: return nil }
    }
}

enum ProtoXML {
    /// aapt2 XmlNode -> element tree. Elements and attributes beyond `maxNodes` are left out.
    static func parse(_ d: Data, maxNodes: Int = Caps.xmlNodes) throws -> AndroidXMLElement {
        var budget = ByteBudget(maxNodes)
        guard let e = try node(d, depth: 0, &budget) else { throw ParseError.invalid("proto xml without element") }
        return e
    }

    private static func node(_ d: Data, depth: Int, _ budget: inout ByteBudget) throws -> AndroidXMLElement? {
        guard depth < 64, budget.take(1) else { return nil }
        for (f, v) in try ProtoReader.fields(d) where f == 1 {
            if let data = ProtoReader.data(v) { return try element(data, depth: depth, &budget) }
        }
        return nil
    }

    private static func element(_ d: Data, depth: Int, _ budget: inout ByteBudget) throws -> AndroidXMLElement {
        let fields = try ProtoReader.fields(d)
        let name = fields.first { $0.0 == 3 }.flatMap { ProtoReader.string($0.1) } ?? "?"
        let e = AndroidXMLElement(name: name)
        for (f, v) in fields {
            if f == 4, let a = ProtoReader.data(v), budget.take(1) { e.attributes.append(try attribute(a)) }
            if f == 5, let c = ProtoReader.data(v), let child = try node(c, depth: depth + 1, &budget) { e.children.append(child) }
        }
        return e
    }

    private static func attribute(_ d: Data) throws -> (String, AndroidXMLElement.Value) {
        let fields = try ProtoReader.fields(d)
        var name = fields.first { $0.0 == 2 }.flatMap { ProtoReader.string($0.1) } ?? ""
        if name.isEmpty, let id = fields.first(where: { $0.0 == 5 }).flatMap({ ProtoReader.int($0.1) }) {
            name = frameworkAttributes[UInt32(truncatingIfNeeded: id)] ?? ""
        }
        let raw = fields.first { $0.0 == 3 }.flatMap { ProtoReader.string($0.1) }
        if let itemData = fields.first(where: { $0.0 == 6 }).flatMap({ ProtoReader.data($0.1) }) {
            for (f, v) in try ProtoReader.fields(itemData) {
                guard let inner = ProtoReader.data(v) else { continue }
                let sub = try ProtoReader.fields(inner)
                switch f {
                case 1:      // Reference { id = 2, name = 3 }
                    let id = sub.first { $0.0 == 2 }.flatMap { ProtoReader.int($0.1) } ?? 0
                    let refName = sub.first { $0.0 == 3 }.flatMap { ProtoReader.string($0.1) }
                    return (name, .reference(UInt32(truncatingIfNeeded: id), name: refName))
                case 7:      // Primitive
                    for (pf, pv) in sub {
                        if pf == 8, let b = ProtoReader.int(pv) { return (name, .bool(b != 0)) }
                        if (pf == 6 || pf == 7), let i = ProtoReader.int(pv) { return (name, .int(Int64(Int32(truncatingIfNeeded: i)))) }
                    }
                default: break
                }
            }
        }
        return (name, .string(raw ?? ""))
    }

    /// resources.pb: "type/name" -> (string values, file paths). With `wanted` only those resources.
    static func resourceTable(_ d: Data, wanted: Set<String>? = nil) throws -> [String: (strings: [String], files: [String])] {
        var out: [String: (strings: [String], files: [String])] = [:]
        for (f, v) in try ProtoReader.fields(d) where f == 2 {
            guard let pkg = ProtoReader.data(v) else { continue }
            for (pf, pv) in try ProtoReader.fields(pkg) where pf == 3 {
                guard let typeData = ProtoReader.data(pv) else { continue }
                let typeFields = try ProtoReader.fields(typeData)
                let typeName = typeFields.first { $0.0 == 2 }.flatMap { ProtoReader.string($0.1) } ?? "?"
                for (tf, tv) in typeFields where tf == 3 {
                    guard let entryData = ProtoReader.data(tv) else { continue }
                    let entryFields = try ProtoReader.fields(entryData)
                    let entryName = entryFields.first { $0.0 == 2 }.flatMap { ProtoReader.string($0.1) } ?? "?"
                    let key = "\(typeName)/\(entryName)"
                    if let wanted, !wanted.contains(key) { continue }
                    var strings: [String] = [], files: [String] = []
                    for (ef, ev) in entryFields where ef == 6 {
                        guard let cv = ProtoReader.data(ev) else { continue }
                        for (cf, cvv) in try ProtoReader.fields(cv) where cf == 2 {
                            guard let value = ProtoReader.data(cvv) else { continue }
                            for (vf, vv) in try ProtoReader.fields(value) where vf == 4 {
                                guard let item = ProtoReader.data(vv) else { continue }
                                for (itf, itv) in try ProtoReader.fields(item) {
                                    guard let inner = ProtoReader.data(itv) else { continue }
                                    let sub = try ProtoReader.fields(inner)
                                    if itf == 2, let s = sub.first(where: { $0.0 == 1 }).flatMap({ ProtoReader.string($0.1) }) { strings.append(s) }
                                    if itf == 5, let s = sub.first(where: { $0.0 == 1 }).flatMap({ ProtoReader.string($0.1) }) { files.append(s) }
                                }
                            }
                        }
                    }
                    out[key] = (strings, files)
                }
            }
        }
        return out
    }
}
