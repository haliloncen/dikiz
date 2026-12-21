import Foundation

/// Many short needles found together: each needle is keyed on its rarest byte, every key byte is
/// found with memchr and the needles are compared only where the byte next to the key matches.
/// The masks run on every text a viewer shows (megabytes, also in debug builds, where a byte
/// loop in Swift costs ~100 ns a byte); this keeps a megabyte at a few milliseconds.
struct NeedleSet: Sendable {
    struct Entry: Sendable {
        let needle: [UInt8]
        /// Index of the key byte in the needle.
        let offset: Int
        /// Index in the list the set was made from.
        let index: Int
    }

    struct Group: Sendable {
        let key: UInt8
        /// Needles whose key is not their last byte, by the byte after the key.
        var after: [[Entry]] = Array(repeating: [], count: 256)
        /// Needles whose key is their last byte, by the byte before it (single-byte needles at 0).
        var before: [[Entry]] = Array(repeating: [], count: 256)
        var single: [Entry] = []
        /// 1 where `after` / `before` has needles: one load per hit decides (most hits have none).
        var afterFlags = [UInt8](repeating: 0, count: 256)
        var beforeFlags = [UInt8](repeating: 0, count: 256)
    }

    let groups: [Group]

    init(_ needles: [String]) {
        var byKey: [UInt8: Group] = [:]
        for (index, needle) in needles.enumerated() {
            let bytes = Array(needle.utf8)
            guard !bytes.isEmpty else { continue }
            let offset = bytes.indices.min { Self.frequency(bytes[$0]) < Self.frequency(bytes[$1]) } ?? 0
            let entry = Entry(needle: bytes, offset: offset, index: index)
            var group = byKey[bytes[offset]] ?? Group(key: bytes[offset])
            if bytes.count == 1 { group.single.append(entry) }
            else if offset + 1 < bytes.count { group.after[Int(bytes[offset + 1])].append(entry); group.afterFlags[Int(bytes[offset + 1])] = 1 }
            else { group.before[Int(bytes[offset - 1])].append(entry); group.beforeFlags[Int(bytes[offset - 1])] = 1 }
            byKey[bytes[offset]] = group
        }
        groups = byKey.keys.sorted().map { byKey[$0]! }
    }

    /// Calls `body(index, start)` for every occurrence (grouped by key byte, not in text order);
    /// `body` returns false to stop.
    func forEach(in b: UnsafePointer<UInt8>, count n: Int, _ body: (Int, Int) -> Bool) {
        for group in groups where !scan(group, b, n, body) { return }
    }

    /// One key byte; false when `body` asked to stop.
    private func scan(_ group: Group, _ b: UnsafePointer<UInt8>, _ n: Int, _ body: (Int, Int) -> Bool) -> Bool {
        let hasSingle = !group.single.isEmpty
        return group.afterFlags.withUnsafeBufferPointer { afterBuffer in
            group.beforeFlags.withUnsafeBufferPointer { beforeBuffer in
                let after = afterBuffer.baseAddress!, before = beforeBuffer.baseAddress!
                var from = 0
                while from < n, let hit = memchr(b + from, Int32(group.key), n - from) {
                    let h = UnsafeRawPointer(hit) - UnsafeRawPointer(b)
                    from = h + 1
                    if hasSingle {
                        for entry in group.single where !body(entry.index, h) { return false }
                    }
                    if h + 1 < n, after[Int(b[h + 1])] != 0 {
                        for entry in group.after[Int(b[h + 1])] where matches(entry, h, b, n) {
                            if !body(entry.index, h - entry.offset) { return false }
                        }
                    }
                    if h > 0, before[Int(b[h - 1])] != 0 {
                        for entry in group.before[Int(b[h - 1])] where matches(entry, h, b, n) {
                            if !body(entry.index, h - entry.offset) { return false }
                        }
                    }
                }
                return true
            }
        }
    }

    func contains(in b: UnsafePointer<UInt8>, count n: Int) -> Bool {
        var found = false
        forEach(in: b, count: n) { _, _ in found = true; return false }
        return found
    }

    func contains(_ text: String) -> Bool {
        var text = text
        return text.withUTF8 { buf in buf.baseAddress.map { contains(in: $0, count: buf.count) } ?? false }
    }

    private func matches(_ entry: Entry, _ h: Int, _ b: UnsafePointer<UInt8>, _ n: Int) -> Bool {
        let start = h - entry.offset
        guard start >= 0, start + entry.needle.count <= n else { return false }
        return memcmp(b + start, entry.needle, entry.needle.count) == 0
    }

    /// Rough share (%) of a byte in prose and source code: the key is the rarest byte of a needle.
    static func frequency(_ c: UInt8) -> Double {
        switch c {
        case 97...122: return lowerCase[Int(c - 97)]
        case 65...90: return lowerCase[Int(c - 65)] / 8 + 0.1
        case 48...50: return 2.0
        case 51...57: return 1.0
        case 95, 46: return 2.5
        case 45, 58: return 2.0
        case 64: return 0.05
        default: return 3.0
        }
    }

    private static let lowerCase: [Double] = [8.2, 1.5, 2.8, 4.3, 12.7, 2.2, 2.0, 6.1, 7.0, 0.15, 0.8, 4.0, 2.4, 6.7, 7.5, 1.9, 0.1, 6.0, 6.3, 9.1,
                                              2.8, 1.0, 2.4, 0.15, 2.0, 0.07]
}
