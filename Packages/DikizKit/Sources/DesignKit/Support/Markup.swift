import Foundation

/// One start tag seen by `Markup.scan`. Names are lower-cased; `name` is the local part
/// (after the namespace prefix). Attributes are parsed lazily from the raw tag bytes.
public struct MarkupTag {
    public let qname: String
    public let name: String
    public let selfClosing: Bool
    let raw: ArraySlice<UInt8>

    /// Value of the first attribute whose LOCAL name equals `local` (case-insensitive).
    public func attribute(_ local: String) -> String? {
        let want = local.lowercased()
        var found: String?
        Markup.forEachAttribute(raw) { q, value in
            let l = q.split(separator: ":").last.map(String.init) ?? q
            if l == want { found = value; return false }
            return true
        }
        return found
    }

    /// Value of the attribute with exactly this qualified name (case-insensitive).
    public func attribute(qualified: String) -> String? {
        let want = qualified.lowercased()
        var found: String?
        Markup.forEachAttribute(raw) { q, value in
            if q == want { found = value; return false }
            return true
        }
        return found
    }

    public var attributes: [(String, String)] {
        var out: [(String, String)] = []
        Markup.forEachAttribute(raw) { q, v in out.append((q, v)); return true }
        return out
    }
}

public enum MarkupEvent {
    case start(MarkupTag)
    case end(qname: String, name: String)
    case text(String)
}

/// Lets a scan handler jump ahead: set `target` to a literal such as `</table:table>` and the
/// scan continues there. Use one literal per object: after the first miss it is not searched
/// again, so input without the end tag stays linear.
public final class MarkupSkip {
    public var target: [UInt8]?
    fileprivate(set) var missing = false
    public init() {}
}

/// A small, tolerant XML/XHTML tokenizer. It never resolves DTDs or external entities, never
/// runs scripts (the contents of `<script>`/`<style>` are dropped unread) and keeps going on
/// malformed markup. Linear time; named entities come from the HTML table in `HTMLEntities`.
public enum Markup {
    /// Converts a document to UTF-8 bytes: strips a UTF-8 BOM, converts UTF-16 (with or without
    /// BOM) and legacy single-byte encodings named in the XML declaration.
    public static func utf8Bytes(_ data: Data) -> [UInt8] {
        let b = [UInt8](data.prefix(4))
        if b.count >= 2 {
            if b[0] == 0xFE && b[1] == 0xFF { return [UInt8]((String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? "").utf8) }
            if b[0] == 0xFF && b[1] == 0xFE { return [UInt8]((String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? "").utf8) }
            if b[0] == 0x3C && b[1] == 0x00 { return [UInt8]((String(data: data, encoding: .utf16LittleEndian) ?? "").utf8) }
            if b[0] == 0x00 && b[1] == 0x3C { return [UInt8]((String(data: data, encoding: .utf16BigEndian) ?? "").utf8) }
        }
        if b.count >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF { return [UInt8](data.dropFirst(3)) }
        let bytes = [UInt8](data)
        // Legacy encodings: only when the declaration names one and the bytes are not UTF-8.
        if bytes.count > 5, bytes[0] == 0x3C, bytes[1] == 0x3F {
            let head = String(decoding: bytes.prefix(200), as: UTF8.self).lowercased()
            if let r = head.range(of: "encoding="), String(data: data, encoding: .utf8) == nil {
                let rest = head[r.upperBound...].dropFirst()
                let name = rest.prefix { $0 != "\"" && $0 != "'" }
                let enc: String.Encoding? = name.contains("1252") ? .windowsCP1252
                    : (name.contains("8859-1") || name.contains("latin1")) ? .isoLatin1
                    : name.contains("1254") || name.contains("8859-9") ? String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsLatin5.rawValue)))
                    : nil
                if let enc, let s = String(data: data, encoding: enc) { return [UInt8](s.utf8) }
            }
        }
        return bytes
    }

    /// Scans `bytes`, calling `handler` for every event. Return false from the handler to stop.
    /// With `skip`, a handler can jump over content it does not need (see `MarkupSkip`).
    /// Returns false when stopped early. `maxEvents` and `deadline` bound pathological input.
    @discardableResult
    public static func scan(_ bytes: [UInt8], maxEvents: Int = 20_000_000, skip: MarkupSkip? = nil, deadline: Deadline = .never, _ handler: (MarkupEvent) -> Bool) -> Bool {
        let n = bytes.count
        var i = 0
        var events = 0
        @inline(__always) func at(_ k: Int) -> UInt8 { k < n ? bytes[k] : 0 }
        func starts(_ s: [UInt8], _ k: Int) -> Bool {
            if k + s.count > n { return false }
            for j in 0..<s.count where bytes[k + j] != s[j] { return false }
            return true
        }
        func find(_ s: [UInt8], from k: Int) -> Int? { bytes.byteIndex(of: s, from: k) }
        func findCaseInsensitive(_ s: [UInt8], from k: Int) -> Int? {
            var p = k
            while p + s.count <= n {
                var j = 0
                while j < s.count && lower(bytes[p + j]) == s[j] { j += 1 }
                if j == s.count { return p }
                p += 1
            }
            return nil
        }

        while i < n {
            events += 1
            if events > maxEvents || (events & 1023 == 0 && deadline.expired) { return false }
            if let skip, let target = skip.target {
                skip.target = nil
                if !skip.missing {
                    if let p = find(target, from: i) { i = p } else { skip.missing = true }
                }
            }
            if bytes[i] != 0x3C { // text up to the next '<'
                let j = find(openBracket, from: i) ?? n
                if !handler(.text(decodeText(bytes[i..<j]))) { return false }
                i = j
                continue
            }
            // '<'
            if starts(commentOpen, i) {
                i = (find(commentClose, from: i + 4).map { $0 + 3 }) ?? n
                continue
            }
            if starts(cdataOpen, i) {
                let end = find(cdataClose, from: i + 9) ?? n
                if !handler(.text(String(decoding: bytes[(i + 9)..<end], as: UTF8.self))) { return false }
                i = min(n, end + 3)
                continue
            }
            if at(i + 1) == 0x3F { // <? ... ?>
                i = (find([0x3F, 0x3E], from: i + 2).map { $0 + 2 }) ?? n
                continue
            }
            if at(i + 1) == 0x21 { // <!DOCTYPE ...> with an optional [internal subset]; never processed
                var j = i + 2, depth = 0
                while j < n {
                    let c = bytes[j]
                    if c == 0x5B { depth += 1 } else if c == 0x5D { depth = max(0, depth - 1) } else if c == 0x3E && depth == 0 { break }
                    j += 1
                }
                i = min(n, j + 1)
                continue
            }
            if at(i + 1) == 0x2F { // </name>
                var j = i + 2
                while j < n && !isNameEnd(bytes[j]) { j += 1 }
                let q = lowerString(bytes[(i + 2)..<j])
                while j < n && bytes[j] != 0x3E { j += 1 }
                if !q.isEmpty, !handler(.end(qname: q, name: localName(q))) { return false }
                i = min(n, j + 1)
                continue
            }
            // Start tag.
            var j = i + 1
            while j < n && !isNameEnd(bytes[j]) { j += 1 }
            if j == i + 1 || j - i > 256 { // not a tag: treat '<' as text
                if !handler(.text("<")) { return false }
                i += 1
                continue
            }
            let q = lowerString(bytes[(i + 1)..<j])
            let attrStart = j
            var quote: UInt8 = 0
            while j < n {
                let c = bytes[j]
                if quote != 0 { if c == quote { quote = 0 } }
                else if c == 0x22 || c == 0x27 { quote = c }
                else if c == 0x3E { break }
                j += 1
            }
            let tagEnd = min(j, n)
            var attrEnd = tagEnd
            var selfClosing = false
            if attrEnd > attrStart && bytes[attrEnd - 1] == 0x2F { selfClosing = true; attrEnd -= 1 }
            let tag = MarkupTag(qname: q, name: localName(q), selfClosing: selfClosing, raw: bytes[attrStart..<max(attrStart, attrEnd)])
            if !handler(.start(tag)) { return false }
            i = min(n, tagEnd + 1)
            if selfClosing {
                if !handler(.end(qname: q, name: tag.name)) { return false }
            } else if rawTextElements.contains(q) {
                // Raw text element: skip its contents unread (never executed, never shown).
                // Matched on the qualified name: ODF's <style:style> has real children.
                let close: [UInt8] = Array("</\(q)".utf8)
                let end = findCaseInsensitive(close, from: i) ?? n
                var k = end
                while k < n && bytes[k] != 0x3E { k += 1 }
                if !handler(.end(qname: q, name: tag.name)) { return false }
                i = min(n, k + 1)
            }
        }
        return true
    }

    // MARK: - Helpers

    static let rawTextElements: Set<String> = ["script", "style", "html:script", "html:style", "xhtml:script", "xhtml:style", "svg:script", "svg:style"]
    static let openBracket: [UInt8] = [0x3C]
    static let commentOpen: [UInt8] = Array("<!--".utf8)
    static let commentClose: [UInt8] = Array("-->".utf8)
    static let cdataOpen: [UInt8] = Array("<![CDATA[".utf8)
    static let cdataClose: [UInt8] = Array("]]>".utf8)

    @inline(__always) static func lower(_ c: UInt8) -> UInt8 { (c >= 0x41 && c <= 0x5A) ? c + 32 : c }
    @inline(__always) static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C }
    @inline(__always) static func isNameEnd(_ c: UInt8) -> Bool { isSpace(c) || c == 0x2F || c == 0x3E || c == 0x3C }

    static func lowerString(_ s: ArraySlice<UInt8>) -> String {
        String(decoding: s.map(lower), as: UTF8.self)
    }

    static func localName(_ q: String) -> String {
        guard let colon = q.lastIndex(of: ":") else { return q }
        return String(q[q.index(after: colon)...])
    }

    /// Decodes character references in text; leaves unknown entities as written.
    public static func decodeText(_ s: ArraySlice<UInt8>) -> String {
        let hasReference = s.withUnsafeBytes { $0.count > 0 && memchr($0.baseAddress!, 0x26, $0.count) != nil }
        guard hasReference else { return String(decoding: s, as: UTF8.self) }
        var out = [UInt8]()
        out.reserveCapacity(s.count)
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c != 0x26 { out.append(c); i += 1; continue }
            // Find ';' within 32 bytes.
            var j = i + 1
            while j < s.endIndex && j - i <= 33 && s[j] != 0x3B && s[j] != 0x26 && !isSpace(s[j]) && s[j] != 0x3C { j += 1 }
            guard j < s.endIndex, s[j] == 0x3B, j > i + 1 else { out.append(c); i += 1; continue }
            let body = s[(i + 1)..<j]
            var scalar: UInt32?
            if body.first == 0x23 { // &#...;
                let digits = body.dropFirst()
                if let f = digits.first, f == 0x78 || f == 0x58 {
                    scalar = UInt32(String(decoding: digits.dropFirst(), as: UTF8.self), radix: 16)
                } else {
                    scalar = UInt32(String(decoding: digits, as: UTF8.self), radix: 10)
                }
                if let v = scalar, v == 0 || (v >= 0xD800 && v <= 0xDFFF) || v > 0x10FFFF { scalar = 0xFFFD }
                if scalar == nil { scalar = 0xFFFD }
            } else {
                scalar = HTMLEntities.table[String(decoding: body, as: UTF8.self)]
            }
            if let v = scalar, let u = Unicode.Scalar(v) {
                out.append(contentsOf: Array(String(Character(u)).utf8))
                i = j + 1
            } else {
                out.append(c); i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Walks `name="value"` pairs in a raw tag. `body` returns false to stop.
    static func forEachAttribute(_ raw: ArraySlice<UInt8>, _ body: (String, String) -> Bool) {
        var i = raw.startIndex
        let end = raw.endIndex
        while i < end {
            while i < end && (isSpace(raw[i]) || raw[i] == 0x2F) { i += 1 }
            guard i < end else { return }
            let nameStart = i
            while i < end && !isSpace(raw[i]) && raw[i] != 0x3D && raw[i] != 0x2F { i += 1 }
            let name = lowerString(raw[nameStart..<i])
            while i < end && isSpace(raw[i]) { i += 1 }
            var value = ""
            if i < end && raw[i] == 0x3D {
                i += 1
                while i < end && isSpace(raw[i]) { i += 1 }
                if i < end && (raw[i] == 0x22 || raw[i] == 0x27) {
                    let q = raw[i]; i += 1
                    let vs = i
                    while i < end && raw[i] != q { i += 1 }
                    value = decodeText(raw[vs..<i])
                    if i < end { i += 1 }
                } else {
                    let vs = i
                    while i < end && !isSpace(raw[i]) { i += 1 }
                    value = decodeText(raw[vs..<i])
                }
            }
            if name.isEmpty { if i < end { i += 1 }; continue }
            if !body(name, value) { return }
        }
    }
}
