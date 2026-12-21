import Foundation

/// Rive (`.riv`) header and object scan. No Rive runtime is bundled (rive-ios ships a binary
/// Metal framework), so the preview is an information card: format version, artboards with
/// their sizes, animation and state machine counts. Objects are walked with the file's own table
/// of contents (property key → field type) and the few keys below. Files from the Rive editor list
/// only keys that older runtimes may not know, so their walk usually ends after the first artboard.
public struct RiveFile: Equatable {
    public struct Artboard: Equatable {
        public var name: String?
        public var width: Double?
        public var height: Double?
    }

    public var major: UInt64 = 0
    public var minor: UInt64 = 0
    public var fileID: UInt64 = 0
    public var artboards: [Artboard] = []
    public var animations = 0
    public var stateMachines = 0
    /// False when the object walk stopped early (unknown property, truncated data, limits).
    public var complete = false

    public enum RiveError: Error, Equatable, CustomStringConvertible {
        case notRive, truncated
        public var description: String { self == .notRive ? L10n.t("Not a Rive file.") : "truncated Rive file" }
    }

    // Core type keys and property keys of the published runtime format.
    static let artboardType: UInt64 = 1
    static let linearAnimationType: UInt64 = 31
    static let stateMachineType: UInt64 = 53
    static let nameKey: UInt64 = 4
    static let widthKey: UInt64 = 7
    static let heightKey: UInt64 = 8
    /// Field types of base properties that files do not list: names, the parent, artboard size,
    /// position and origin, node transform and opacity.
    static let knownFields: [UInt64: Int] = [4: 1, 55: 1, 5: 0, 7: 2, 8: 2, 9: 2, 10: 2, 11: 2, 12: 2, 13: 2, 14: 2, 15: 2, 16: 2, 17: 2, 18: 2]

    struct Reader {
        let bytes: [UInt8]
        var p = 0
        mutating func varuint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard p < bytes.count else { throw RiveError.truncated }
                let b = bytes[p]; p += 1
                if shift < 64 { result |= UInt64(b & 0x7f) << shift }
                if b & 0x80 == 0 { return result }
                shift += 7
                if shift > 70 { throw RiveError.truncated }
            }
        }
        mutating func uint32() throws -> UInt32 {
            guard p + 4 <= bytes.count else { throw RiveError.truncated }
            defer { p += 4 }
            return UInt32(bytes[p]) | UInt32(bytes[p + 1]) << 8 | UInt32(bytes[p + 2]) << 16 | UInt32(bytes[p + 3]) << 24
        }
        mutating func float32() throws -> Float { Float(bitPattern: try uint32()) }
        mutating func string() throws -> String {
            let n = try varuint()
            guard n <= UInt64(bytes.count - p) else { throw RiveError.truncated }
            defer { p += Int(n) }
            return String(decoding: bytes[p..<(p + Int(n))], as: UTF8.self)
        }
    }

    public static func parse(_ data: Data, deadline: Date? = nil) throws -> RiveFile {
        let bytes = [UInt8](data.prefix(64 * 1024 * 1024))
        guard bytes.count >= 4, bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x56, bytes[3] == 0x45 else { throw RiveError.notRive }
        var r = Reader(bytes: bytes, p: 4)
        var f = RiveFile()
        f.major = try r.varuint()
        f.minor = try r.varuint()
        f.fileID = try r.varuint()
        // Table of contents.
        var keys: [UInt64] = []
        while true {
            let k = try r.varuint()
            if k == 0 { break }
            keys.append(k)
            if keys.count > 100_000 { throw RiveError.truncated }
        }
        var fieldType = knownFields
        var current: UInt32 = 0
        var bit = 8
        for k in keys {
            if bit == 8 { current = try r.uint32(); bit = 0 }
            fieldType[k] = Int((current >> UInt32(bit)) & 3)
            bit += 2
        }
        // Objects.
        var objects = 0
        do {
            while r.p < bytes.count {
                if let deadline, objects % 1024 == 0, Date() > deadline { return f }
                objects += 1
                if objects > 2_000_000 { return f }
                let type = try r.varuint()
                var artboard: Artboard? = type == artboardType ? Artboard() : nil
                if type == linearAnimationType { f.animations += 1 }
                if type == stateMachineType { f.stateMachines += 1 }
                while true {
                    let key = try r.varuint()
                    if key == 0 { break }
                    guard let t = fieldType[key] else {
                        if let a = artboard { f.artboards.append(a) }
                        return f // unknown property: stop with what we have
                    }
                    switch t {
                    case 0: _ = try r.varuint()
                    case 1:
                        let s = try r.string()
                        if key == nameKey { artboard?.name = s }
                    case 2:
                        let v = Double(try r.float32())
                        if key == widthKey { artboard?.width = v }
                        if key == heightKey { artboard?.height = v }
                    default: _ = try r.uint32()
                    }
                }
                if let a = artboard { f.artboards.append(a) }
            }
            f.complete = true
        } catch {
            // Truncated object stream: keep the header and what was read.
        }
        return f
    }
}
