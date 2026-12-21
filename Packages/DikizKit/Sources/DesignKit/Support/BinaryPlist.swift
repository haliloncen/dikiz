import Foundation

/// A value from a binary property list. UIDs (NSKeyedArchiver references) are kept as numbers:
/// we only *read* archives as data and never instantiate archived classes.
public indirect enum PlistValue: Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case real(Double)
    case date(Double)
    case data([UInt8])
    case string(String)
    case uid(Int)
    case array([PlistValue])
    case dict([String: PlistValue])

    public subscript(key: String) -> PlistValue? {
        if case .dict(let d) = self { return d[key] }
        return nil
    }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var uid: Int? { if case .uid(let u) = self { return u }; return nil }
    public var array: [PlistValue]? { if case .array(let a) = self { return a }; return nil }
    public var number: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .real(let r): return r
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }
    public var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        default: return nil
        }
    }
}

/// Minimal "bplist00" reader (format documented by Apple's CoreFoundation sources; written from
/// the format description, no code copied). Bounded: depth, object count and sizes are capped, and
/// an object referenced many times is decoded once.
public enum BinaryPlist {
    public enum Failure: Error { case notBinaryPlist, corrupt, tooDeep, tooLarge }

    public static let maxObjects = 2_000_000
    public static let maxDepth = 48
    public static let maxNodes = 500_000
    /// Decoded string and data bytes in total. Objects may overlap in the file, so the file size
    /// alone does not bound them.
    public static let maxDecodedBytes = 64 * 1024 * 1024

    public static func parse(_ data: Data) throws -> PlistValue {
        let b = [UInt8](data)
        guard b.count >= 40, b.hasPrefixBytes(Array("bplist0".utf8)) else { throw Failure.notBinaryPlist }
        var t = ByteReader(b, pos: b.count - 32)
        try t.skip(6)
        let offsetSize = Int(try t.u8()), refSize = Int(try t.u8())
        let numObjects = try t.uintBE(8), top = try t.uintBE(8), tableOffset = try t.uintBE(8)
        guard (1...8).contains(offsetSize), (1...8).contains(refSize), numObjects > 0, numObjects <= UInt64(maxObjects),
              top < numObjects, tableOffset < UInt64(b.count),
              UInt64(offsetSize) * numObjects <= UInt64(b.count) - tableOffset else { throw Failure.corrupt }
        var offsets = [Int](repeating: 0, count: Int(numObjects))
        var r = ByteReader(b, pos: Int(tableOffset))
        for i in 0..<Int(numObjects) {
            let o = try r.uintBE(offsetSize)
            guard o < UInt64(b.count) else { throw Failure.corrupt }
            offsets[i] = Int(o)
        }
        var parser = Parser(bytes: b, offsets: offsets, refSize: refSize)
        return try parser.object(Int(top), depth: 0)
    }

    private struct Parser {
        let bytes: [UInt8]
        let offsets: [Int]
        let refSize: Int
        var nodes = 0
        var decodedBytes = 0
        /// Strings and data by object index: repeated references share one buffer.
        var leaves: [Int: PlistValue] = [:]

        mutating func spend(_ bytes: Int) throws {
            decodedBytes += bytes
            guard decodedBytes <= BinaryPlist.maxDecodedBytes else { throw Failure.tooLarge }
        }

        mutating func object(_ index: Int, depth: Int) throws -> PlistValue {
            guard depth <= BinaryPlist.maxDepth else { throw Failure.tooDeep }
            nodes += 1
            guard nodes <= BinaryPlist.maxNodes else { throw Failure.tooLarge }
            guard index >= 0, index < offsets.count else { throw Failure.corrupt }
            if let known = leaves[index] { return known }
            var r = ByteReader(bytes, pos: offsets[index])
            let marker = try r.u8()
            let high = marker >> 4, low = Int(marker & 0x0F)
            func count() throws -> Int {
                if low != 0x0F { return low }
                let m = try r.u8()
                guard m >> 4 == 1 else { throw Failure.corrupt }
                let width = 1 << Int(m & 0x0F)
                guard width <= 8 else { throw Failure.corrupt }
                let c = try r.uintBE(width)
                guard c <= UInt64(bytes.count) else { throw Failure.corrupt }
                return Int(c)
            }
            switch high {
            case 0x0:
                switch marker { case 0x08: return .bool(false); case 0x09: return .bool(true); default: return .null }
            case 0x1:
                let width = 1 << low
                guard width <= 16 else { throw Failure.corrupt }
                if width == 16 { try r.skip(8); return .int(Int64(bitPattern: try r.uintBE(8))) }
                let v = try r.uintBE(width)
                return .int(width == 8 ? Int64(bitPattern: v) : Int64(v))
            case 0x2:
                if low == 2 { return .real(Double(Float(bitPattern: UInt32(try r.uintBE(4))))) }
                if low == 3 { return .real(Double(bitPattern: try r.uintBE(8))) }
                throw Failure.corrupt
            case 0x3:
                return .date(Double(bitPattern: try r.uintBE(8)))
            case 0x4:
                let c = try count()
                try spend(c)
                let v = PlistValue.data(Array(try r.take(c)))
                leaves[index] = v
                return v
            case 0x5:
                let c = try count()
                try spend(c)
                let v = PlistValue.string(String(decoding: try r.take(c), as: UTF8.self))
                leaves[index] = v
                return v
            case 0x6:
                let c = try count()
                guard c <= Int.max / 2 else { throw Failure.corrupt }
                try spend(c * 2)
                let raw = try r.take(c * 2)
                var units = [UInt16]()
                units.reserveCapacity(c)
                var i = raw.startIndex
                while i + 1 < raw.endIndex { units.append(UInt16(raw[i]) << 8 | UInt16(raw[i + 1])); i += 2 }
                let v = PlistValue.string(String(decoding: units, as: UTF16.self))
                leaves[index] = v
                return v
            case 0x8:
                return .uid(Int(try r.uintBE(low + 1) & 0x7FFF_FFFF))
            case 0xA, 0xC:
                let c = try count()
                guard c <= offsets.count * 4 else { throw Failure.corrupt }
                var refs: [Int] = []
                refs.reserveCapacity(min(c, r.remaining / refSize))
                for _ in 0..<c { refs.append(Int(try r.uintBE(refSize))) }
                var items: [PlistValue] = []
                items.reserveCapacity(refs.count)
                for ref in refs { items.append(try object(ref, depth: depth + 1)) }
                return .array(items)
            case 0xD:
                let c = try count()
                guard c <= offsets.count * 4 else { throw Failure.corrupt }
                var keys: [Int] = [], vals: [Int] = []
                for _ in 0..<c { keys.append(Int(try r.uintBE(refSize))) }
                for _ in 0..<c { vals.append(Int(try r.uintBE(refSize))) }
                var d: [String: PlistValue] = [:]
                for (k, v) in zip(keys, vals) {
                    guard case .string(let key) = try object(k, depth: depth + 1) else { continue }
                    d[key] = try object(v, depth: depth + 1)
                }
                return .dict(d)
            default:
                throw Failure.corrupt
            }
        }
    }
}

/// Read-only walker over an NSKeyedArchiver plist (`$objects`, `$top`) that resolves UID
/// references to plain values. No classes are instantiated.
public struct KeyedArchive {
    public let objects: [PlistValue]
    public let top: [String: PlistValue]

    public init(_ root: PlistValue) throws {
        guard case .array(let objs)? = root["$objects"], case .dict(let t)? = root["$top"] else { throw BinaryPlist.Failure.corrupt }
        objects = objs; top = t
    }

    /// Follows a UID to its object (one hop), or returns the value itself.
    public func resolve(_ v: PlistValue?) -> PlistValue? {
        guard let v else { return nil }
        if case .uid(let u) = v { return u >= 0 && u < objects.count ? objects[u] : nil }
        return v
    }

    public var root: PlistValue? { resolve(top["root"]) }

    /// Class name of an archived object (`$class` → `$classname`).
    public func className(of obj: PlistValue?) -> String? {
        resolve(obj?["$class"])?["$classname"]?.string
    }

    /// A string field (plain string, or NSString/NSMutableString object).
    public func string(_ obj: PlistValue?, _ key: String) -> String? {
        guard let v = resolve(obj?[key]) else { return nil }
        if let s = v.string { return s == "$null" ? nil : s }
        return v["NS.string"]?.string
    }

    public func number(_ obj: PlistValue?, _ key: String) -> Double? { resolve(obj?[key])?.number }

    /// Items of an NSArray/NSMutableArray field, each resolved one hop.
    public func array(_ obj: PlistValue?, _ key: String) -> [PlistValue] {
        guard let v = resolve(obj?[key]) else { return [] }
        let list = v["NS.objects"]?.array ?? v.array ?? []
        return list.compactMap { resolve($0) }
    }
}
