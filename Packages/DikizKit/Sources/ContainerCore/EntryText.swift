import Core
import Foundation

/// Text of an entry, ready for a text view.
public struct EntryText: Sendable {
    public var text: String
    public var encoding: String
    /// Decoded bytes the text comes from, and the size of the whole entry when it is known.
    public var shownBytes: Int
    public var totalBytes: UInt64?
    /// The entry goes on after `shownBytes` (cut at the limit, or damaged there).
    public var truncated: Bool
    /// Minified JSON or XML was indented; over-long lines were folded; `.env` values were masked.
    public var reformatted = false
    public var folded = false
    public var masked = false
    /// UTF-16 length of the text before the first line that is too long to colour.
    public var colourable: Int

    /// Prepares decoded text off the main thread. A text view lays out a whole line at once: one
    /// 2 MB line takes seconds and about 1 GB. It also lays out every line before it draws,
    /// so their number is limited too.
    init(decoded: String, name: String, encoding: String, shownBytes: Int, totalBytes: UInt64?, truncated: Bool) {
        self.encoding = encoding
        self.shownBytes = shownBytes
        self.totalBytes = totalBytes
        self.truncated = truncated
        var source = decoded
        if LineFolding.longest(source) > Limits.longLineFold, let nice = Reindent.format(source, name: name) {
            source = nice.text
            reformatted = true
            if let used = nice.cutAt { self.truncated = true; self.shownBytes = min(shownBytes, used) }
        }
        if let n = LineFolding.offset(ofLine: ArchiveLimits.entryTextLines, in: source) {
            self.truncated = true
            self.shownBytes = Int(Double(self.shownBytes) * Double(n) / Double(source.utf8.count))      // exact for UTF-8
            source = String(decoding: source.utf8.prefix(n), as: UTF8.self)
        }
        let lines = LineFolding.fold(source)
        text = lines.text
        folded = lines.folded
        colourable = lines.colourable
    }
}

/// Lines longer than `Limits.longLineFold` (UTF-16 units) are broken into pieces of that length.
enum LineFolding {
    /// Length in bytes of the longest line.
    static func longest(_ text: String) -> Int {
        var text = text
        return text.withUTF8 { b in
            var best = 0, start = 0
            for i in 0..<b.count where b[i] == 10 || b[i] == 13 { best = max(best, i - start); start = i + 1 }
            return max(best, b.count - start)
        }
    }

    /// Where line `n` (from 0) starts in the UTF-8 text, or nil when there are not that many lines.
    static func offset(ofLine n: Int, in text: String) -> Int? {
        var text = text
        return text.withUTF8 { b in
            guard let base = b.baseAddress else { return nil }
            let end: Int32 = memchr(base, 10, b.count) != nil ? 10 : 13
            var at = 0
            for _ in 0..<n {
                guard let hit = memchr(base + at, end, b.count - at) else { return nil }
                at = UnsafeRawPointer(hit) - UnsafeRawPointer(base) + 1
            }
            return at < b.count ? at : nil
        }
    }

    static func fold(_ text: String, limit: Int = Limits.longLineFold) -> (text: String, folded: Bool, colourable: Int) {
        // Never more UTF-16 units than UTF-8 bytes, so short lines need no second look.
        guard longest(text) > Limits.longLineNoColour else { return (text, false, text.utf16.count) }
        var source = text
        var out = [UInt8]()
        out.reserveCapacity(text.utf8.count + text.utf8.count / limit + 1)
        var units = 0, lineStart = 0, column = 0       // UTF-16 counts in the output
        var colourable: Int?
        var folded = false
        source.withUTF8 { b in
            for byte in b {
                if byte & 0xC0 != 0x80 {                // first byte of a character
                    let width = byte >= 0xF0 ? 2 : 1
                    if byte == 10 || byte == 13 {
                        lineStart = units + 1
                        column = -1
                    } else if column + width > limit {
                        out.append(10)
                        units += 1
                        column = 0
                        folded = true
                    }
                    column += width
                    units += width
                    if column > Limits.longLineNoColour, colourable == nil { colourable = lineStart }
                }
                out.append(byte)
            }
        }
        return (folded ? String(decoding: out, as: UTF8.self) : text, folded, colourable ?? units)
    }
}

/// Indents minified JSON and XML byte by byte. Nothing is evaluated: strings, comments, entities and
/// DTDs are copied as they are, and damaged or cut input is still indented. The Highlight module's
/// `TextCore.JSONPretty`/`XMLPretty` do the same for files; this copy can go once both are merged.
enum Reindent {
    static let maxIndent = 32                       // levels; hostile nesting must not blow up the output
    static let maxOutput = 6 << 20                  // the rest is left out

    private static let jsonExtensions: Set<String> = ["json", "geojson", "topojson", "jsonl", "ndjson", "map", "webmanifest", "har", "ipynb", "gltf"]
    private static let xmlExtensions: Set<String> = ["xml", "svg", "plist", "xhtml", "rss", "atom", "kml", "gpx", "xsd", "xsl", "xslt", "wsdl",
                                                     "resx", "xaml", "xib", "storyboard", "nuspec", "dae"]

    /// Indented text, or nil when the text is neither JSON nor XML. `cutAt`: input bytes used when the
    /// output got too long.
    static func format(_ text: String, name: String) -> (text: String, cutAt: Int?)? {
        let ext = (name as NSString).pathExtension.lowercased()
        let head = text.utf8.lazy.filter { $0 > 0x20 }.prefix(5).map { $0 }
        guard let first = head.first else { return nil }
        let quote = UInt8(ascii: "\"")
        if first == UInt8(ascii: "{") || first == UInt8(ascii: "["),
           jsonExtensions.contains(ext) || head.dropFirst().first == quote || head.starts(with: "[{\"".utf8) {
            return run(text, json)
        }
        if first == UInt8(ascii: "<"), xmlExtensions.contains(ext) || head.starts(with: "<?xml".utf8) { return run(text, xml) }
        return nil
    }

    private struct Output {
        var bytes = [UInt8]()
        var depth = 0
        var lines = 0
        var isFull: Bool { bytes.count >= Reindent.maxOutput || lines >= ArchiveLimits.entryTextLines }

        mutating func newLine() {
            if bytes.isEmpty { return }
            lines += 1
            bytes.append(10)
            bytes.append(contentsOf: repeatElement(0x20, count: 2 * min(max(depth, 0), Reindent.maxIndent)))
        }
    }

    private static func run(_ text: String, _ body: (UnsafeBufferPointer<UInt8>, inout Output) -> Int) -> (text: String, cutAt: Int?) {
        var source = text
        var out = Output()
        out.bytes.reserveCapacity(text.utf8.count * 2)
        let cutAt: Int? = source.withUTF8 { b in
            let used = body(b, &out)
            return used < b.count ? used : nil
        }
        return (String(decoding: out.bytes, as: UTF8.self), cutAt)
    }

    /// Returns how many input bytes were used.
    private static func json(_ b: UnsafeBufferPointer<UInt8>, _ out: inout Output) -> Int {
        var i = 0
        var recordEnded = false
        while i < b.count, !out.isFull {
            let c = b[i]
            i += 1
            if c == 0x20 || (0x09...0x0D).contains(c) { continue }
            if recordEnded, c != UInt8(ascii: ",") { out.newLine() }          // JSON Lines: one record after the other
            recordEnded = false
            switch c {
            case UInt8(ascii: "\""):
                let start = i - 1
                while i < b.count, b[i] != c { i += b[i] == UInt8(ascii: "\\") ? 2 : 1 }
                i = min(i + 1, b.count)
                out.bytes.append(contentsOf: b[start..<i])
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                out.bytes.append(c)
                while i < b.count, b[i] <= 0x20 { i += 1 }
                if i < b.count, b[i] == c + 2 { out.bytes.append(b[i]); i += 1 } else { out.depth += 1; out.newLine() }   // "}" and "]" are two after
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                out.depth -= 1
                out.newLine()
                out.bytes.append(c)
                recordEnded = out.depth <= 0
            case UInt8(ascii: ","):
                out.bytes.append(c)
                out.newLine()
            case UInt8(ascii: ":"):
                out.bytes.append(c)
                out.bytes.append(0x20)
            default:
                out.bytes.append(c)
            }
        }
        return i
    }

    /// Returns how many input bytes were used. An element with only text stays on one line.
    private static func xml(_ b: UnsafeBufferPointer<UInt8>, _ out: inout Output) -> Int {
        var i = 0
        var afterText = false, afterOpening = false

        func has(_ s: StaticString) -> Bool {
            i + s.utf8CodeUnitCount <= b.count && memcmp(b.baseAddress! + i, s.utf8Start, s.utf8CodeUnitCount) == 0
        }
        func skip(past end: StaticString) {
            let n = end.utf8CodeUnitCount
            let rest = b.count - i
            let hit = memmem(b.baseAddress! + i, rest, end.utf8Start, n)
            i = hit.map { UnsafeRawPointer($0) - UnsafeRawPointer(b.baseAddress!) + n } ?? b.count
        }
        while i < b.count, !out.isFull {
            let start = i
            if b[i] != UInt8(ascii: "<") {
                while i < b.count, b[i] != UInt8(ascii: "<") { i += 1 }
                if b[start..<i].allSatisfy({ $0 <= 0x20 }) { continue }       // only layout between two tags
                out.bytes.append(contentsOf: b[start..<i])
                afterText = true
                continue
            }
            let closing = has("</")
            var opening = false
            if has("<!--") { skip(past: "-->") } else if has("<![CDATA[") { skip(past: "]]>") } else if has("<?") { skip(past: "?>") } else {
                var quote: UInt8 = 0
                while i < b.count {
                    let c = b[i]
                    i += 1
                    if quote != 0 { if c == quote { quote = 0 } } else if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") { quote = c } else if c == UInt8(ascii: ">") { break }
                }
                opening = !closing && b[start + 1 < b.count ? start + 1 : start] != UInt8(ascii: "!") && b[max(start, i - 2)] != UInt8(ascii: "/")
            }
            if closing { out.depth -= 1 }
            if !afterText && !(closing && afterOpening) { out.newLine() }
            out.bytes.append(contentsOf: b[start..<i])
            if opening { out.depth += 1 }
            afterOpening = opening
            afterText = false
        }
        return i
    }
}
