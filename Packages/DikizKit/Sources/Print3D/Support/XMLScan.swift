import Foundation

/// Streaming byte-level XML tag scanner (no DOM, no entity resolution, no DTD processing).
/// Measured in research: ~27x faster and ~8x less memory than Foundation's XMLParser on a
/// 120 MB 3MF model. Namespace prefixes are ignored (`m:colorgroup` → `colorgroup`).
struct XMLTag {
    var start = 0                        // index of '<'
    var nameStart = 0, nameEnd = 0       // local name (prefix stripped)
    var attrStart = 0, attrEnd = 0       // raw attribute bytes
    var closing = false                  // </name>
    var selfClosing = false              // <name/>
    var contentStart = 0                 // index right after '>'
}

struct XMLScanner {
    let p: UnsafePointer<UInt8>
    let end: Int
    var i = 0
    /// Once `next` has returned false: the first byte that was not consumed (the '<' of an item
    /// that ends behind this buffer). A caller reading in windows continues there.
    private(set) var resume = 0

    init(_ reader: ByteReader) { p = reader.base; end = reader.count }

    /// Advances to the next element tag. Skips comments, PIs, CDATA and DOCTYPE.
    mutating func next(_ tag: inout XMLTag) -> Bool {
        while i < end {
            // memchr for '<'
            let remaining = end - i
            guard let found = memchr(p + i, 60, remaining) else { break }
            let start = UnsafePointer<UInt8>(found.assumingMemoryBound(to: UInt8.self)) - p
            resume = start
            i = start + 1
            guard i < end else { return false }
            let c = p[i]
            if c == 33 { // '!': comment, CDATA or DOCTYPE
                let closed: Bool
                if i + 2 < end && p[i + 1] == 45 && p[i + 2] == 45 { closed = skip(to: [45, 45, 62]) }
                else if i + 7 < end && p[i + 1] == 91 { closed = skip(to: [93, 93, 62]) }
                else { closed = skip(to: [62]) }
                if !closed { return false }
                continue
            }
            if c == 63 { if skip(to: [63, 62]) { continue } else { return false } } // <? ... ?>
            tag.start = start
            tag.closing = c == 47
            if tag.closing { i += 1 }
            let nameStart = i
            var colon = -1
            while i < end {
                let ch = p[i]
                if ch == 32 || ch == 62 || ch == 47 || ch == 9 || ch == 10 || ch == 13 { break }
                if ch == 58 { colon = i }
                i += 1
            }
            tag.nameStart = colon >= 0 ? colon + 1 : nameStart
            tag.nameEnd = i
            tag.attrStart = i
            // find the closing '>' (attribute values may contain '>' only inside quotes)
            var quote: UInt8 = 0
            while i < end {
                let ch = p[i]
                if quote != 0 { if ch == quote { quote = 0 } }
                else if ch == 34 || ch == 39 { quote = ch }
                else if ch == 62 { break }
                i += 1
            }
            guard i < end else { return false }
            tag.selfClosing = i > tag.attrStart && p[i - 1] == 47
            tag.attrEnd = tag.selfClosing ? i - 1 : i
            i += 1
            tag.contentStart = i
            return true
        }
        i = end
        resume = end
        return false
    }

    /// Moves behind the marker; false when it is not in the buffer.
    private mutating func skip(to marker: [UInt8]) -> Bool {
        while i + marker.count <= end {
            var ok = true
            for (k, m) in marker.enumerated() where p[i + k] != m { ok = false; break }
            if ok { i += marker.count; return true }
            i += 1
        }
        i = end
        return false
    }

    @inline(__always)
    func nameIs(_ tag: XMLTag, _ name: StaticString) -> Bool {
        let n = tag.nameEnd - tag.nameStart
        guard n == name.utf8CodeUnitCount else { return false }
        let s = name.utf8Start
        for k in 0..<n where p[tag.nameStart + k] != s[k] { return false }
        return true
    }

    func name(_ tag: XMLTag) -> String {
        String(decoding: UnsafeBufferPointer(start: p + tag.nameStart, count: tag.nameEnd - tag.nameStart), as: UTF8.self)
    }

    /// Iterates attributes: `body(localNameRange, valueRange)`; return false to stop.
    @inline(__always)
    func forEachAttribute(_ tag: XMLTag, _ body: (Range<Int>, Range<Int>) -> Bool) {
        var j = tag.attrStart
        let e = tag.attrEnd
        while j < e {
            while j < e && (p[j] == 32 || p[j] == 9 || p[j] == 10 || p[j] == 13) { j += 1 }
            let ns = j
            var colon = -1
            while j < e && p[j] != 61 && p[j] != 32 && p[j] != 9 && p[j] != 10 && p[j] != 13 {
                if p[j] == 58 { colon = j }
                j += 1
            }
            let nameRange = (colon >= 0 ? colon + 1 : ns)..<j
            while j < e && p[j] != 34 && p[j] != 39 { j += 1 }
            guard j < e else { return }
            let q = p[j]
            j += 1
            let vs = j
            while j < e && p[j] != q { j += 1 }
            let valueRange = vs..<min(j, e)
            j += 1
            if nameRange.isEmpty { continue }
            if !body(nameRange, valueRange) { return }
        }
    }

    @inline(__always)
    func equals(_ r: Range<Int>, _ s: StaticString) -> Bool {
        guard r.count == s.utf8CodeUnitCount else { return false }
        let b = s.utf8Start
        for k in 0..<r.count where p[r.lowerBound + k] != b[k] { return false }
        return true
    }

    /// Full attribute name (with prefix) check, e.g. "p:path" is matched by local name "path".
    func attribute(_ tag: XMLTag, _ name: StaticString) -> String? {
        var out: String?
        forEachAttribute(tag) { n, v in
            if equals(n, name) { out = string(v); return false }
            return true
        }
        return out
    }

    @inline(__always)
    func double(_ r: Range<Int>) -> Double? {
        var k = r.lowerBound
        while k < r.upperBound && (p[k] == 32 || p[k] == 9) { k += 1 }
        return FastNumber.parseDouble(p, k, r.upperBound)?.0
    }

    @inline(__always)
    func int(_ r: Range<Int>) -> Int? {
        var k = r.lowerBound
        while k < r.upperBound && (p[k] == 32 || p[k] == 9) { k += 1 }
        return FastNumber.parseInt(p, k, r.upperBound)?.0
    }

    /// Values are names, short texts and transforms for the info panel: longer ones are cut here,
    /// before any work is spent on them.
    static let maxValueBytes = 4096

    func string(_ r: Range<Int>) -> String {
        var n = max(0, r.count)
        if n > Self.maxValueBytes {
            n = Self.maxValueBytes
            while n > 0 && p[r.lowerBound + n] & 0xC0 == 0x80 { n -= 1 } // not inside a UTF-8 character
        }
        return XMLScanner.unescape(String(decoding: UnsafeBufferPointer(start: p + r.lowerBound, count: n), as: UTF8.self))
    }

    /// False when the element's text runs past this buffer (windowed reading: ask again with more data).
    func textIsComplete(after tag: XMLTag) -> Bool {
        tag.contentStart < end && memchr(p + tag.contentStart, 60, end - tag.contentStart) != nil
    }

    /// Text up to the next '<' (element content).
    func text(after tag: XMLTag) -> String {
        var j = tag.contentStart
        while j < end && p[j] != 60 { j += 1 }
        return string(tag.contentStart..<j).trimmed
    }

    /// Predefined and numeric entities only (no DTD entities are ever expanded). One pass: an entity
    /// is at most 10 letters or digits long, so a lone '&' never causes a search through the rest.
    static func unescape(_ s: String) -> String {
        let b = Array(s.utf8)
        guard b.contains(38) else { return s }
        var out = [UInt8]()
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            let c = b[i]
            guard c == 38 else { out.append(c); i += 1; continue }
            var j = i + 1
            let stop = min(b.count, i + 11)
            while j < stop && (ASCII.isLetter(b[j]) || ASCII.isDigit(b[j]) || b[j] == 35) { j += 1 }
            guard j < b.count, b[j] == 59, let text = entity(String(decoding: b[(i + 1)..<j], as: UTF8.self)) else {
                out.append(c); i += 1; continue // not an entity we know: stays as written
            }
            out.append(contentsOf: text.utf8)
            i = j + 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func entity(_ name: String) -> String? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default:
            guard name.hasPrefix("#") else { return nil }
            let hex = name.hasPrefix("#x") || name.hasPrefix("#X")
            guard let v = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), v != 0, let u = Unicode.Scalar(v) else { return nil }
            return String(Character(u))
        }
    }
}
