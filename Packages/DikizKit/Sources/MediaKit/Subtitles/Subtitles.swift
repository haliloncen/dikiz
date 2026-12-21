import Foundation

/// One subtitle cue.
public struct SubtitleCue: Equatable, Sendable {
    public var index: Int
    public var start: Double
    public var end: Double
    public var text: String
    /// ASS/SSA style or WebVTT voice, if any.
    public var speaker: String?
}

/// Parsed subtitle document.
public struct SubtitleDocument: Equatable, Sendable {
    public enum Format: String, Sendable { case srt = "SubRip", vtt = "WebVTT", ass = "Advanced SubStation Alpha", ssa = "SubStation Alpha", sbv = "SubViewer" }
    public var format: Format
    public var cues: [SubtitleCue]
    public var title: String?
    /// Lines that looked like cues but could not be parsed.
    public var skipped: Int

    public var duration: Double { cues.map(\.end).max() ?? 0 }

    /// Stable text dump (golden tests).
    public func dump() -> String {
        var out = "format: \(format.rawValue)\ncues: \(cues.count)\nskipped: \(skipped)\nduration: \(Fmt.timestamp(duration))\n"
        if let title { out += "title: \(title)\n" }
        for c in cues {
            out += "#\(c.index) \(Fmt.timestamp(c.start)) --> \(Fmt.timestamp(c.end))"
            if let s = c.speaker { out += " [\(s)]" }
            out += " | " + c.text.replacingOccurrences(of: "\n", with: " / ") + "\n"
        }
        return out
    }
}

/// Parsers for SRT, WebVTT, ASS/SSA and SBV. Tolerant: unparseable blocks are counted and skipped.
public enum SubtitleParser {
    /// Hard cap so a giant or hostile file cannot make the preview slow.
    public static let maxCues = 50_000

    public static func parse(_ text: String, fileExtension ext: String) -> SubtitleDocument {
        let t = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var normalized = t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        normalized.makeContiguousUTF8()
        switch ext.lowercased() {
        case "vtt": return parseVTT(normalized)
        case "ass": return parseASS(normalized, format: .ass)
        case "ssa": return parseASS(normalized, format: .ssa)
        case "sbv": return parseSBV(normalized)
        default:
            if normalized.hasPrefix("WEBVTT") { return parseVTT(normalized) }
            if normalized.contains("[Script Info]") || normalized.contains("[Events]") { return parseASS(normalized, format: .ass) }
            return parseSRT(normalized)
        }
    }

    // MARK: time stamps

    /// "01:02:03,456", "01:02:03.456", "02:03.456" (VTT), "0:01:02.34" (ASS, centiseconds).
    static func time(_ s: Substring) -> Double? {
        let str = s.trimmingCharacters(in: .whitespaces)
        guard !str.isEmpty, str.count < 20 else { return nil }
        let main: Substring, frac: Substring
        if let dot = str.lastIndex(where: { $0 == "," || $0 == "." }) {
            main = str[..<dot]; frac = str[str.index(after: dot)...]
        } else { main = Substring(str); frac = "" }
        let parts = main.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (i, p) in parts.enumerated() {
            // Minutes and seconds are 0-59; only a leading component (hours, or minutes in mm:ss) may exceed that.
            guard let v = Int(p), v >= 0, i == 0 || v < 60 else { return nil }
            total = total * 60 + Double(v)
        }
        if !frac.isEmpty {
            guard frac.count <= 3, let f = Int(frac), f >= 0 else { return nil }
            total += Double(f) / pow(10, Double(frac.count))
        }
        // 10,000 hours: no subtitle runs longer, and damaged files claim times no clock can show.
        return total < 36_000_000 ? total : nil
    }

    /// "start --> end [settings]".
    static func arrow(_ line: Substring) -> (Double, Double)? {
        guard let r = line.range(of: "-->") else { return nil }
        let left = line[..<r.lowerBound]
        let rightAll = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let right = rightAll.split(separator: " ", maxSplits: 1).first ?? Substring(rightAll)
        guard let a = time(left), let b = time(right) else { return nil }
        return (a, b)
    }

    /// Longest markup removed as one piece; a '<' or '{' without an end this close is text.
    static let maxTagBytes = 256

    /// Removes HTML-like tags (<i>, <font ...>, <c.x>, <v Name>) and keeps their text. With
    /// `overrides`, also ASS codes such as `{\an8}`, which many SRT files carry.
    /// One pass over the bytes: the next closing byte is remembered, so a cue full of '<' stays linear.
    static func stripTags(_ s: String, overrides: Bool = false) -> (String, String?) {
        let b = Array(s.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var speaker: String?
        var nextAngle = -1, nextBrace = -1
        /// First `byte` after `i`; searched only when the remembered one lies behind.
        func closing(_ byte: UInt8, after i: Int, _ known: inout Int) -> Int? {
            if known <= i { known = b[(i + 1)...].firstIndex(of: byte) ?? b.count }
            return known < b.count && known - i <= maxTagBytes ? known : nil
        }
        var i = 0
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "<"), let close = closing(UInt8(ascii: ">"), after: i, &nextAngle) {
                if i + 2 < close, b[i + 1] == UInt8(ascii: "v"), b[i + 2] == UInt8(ascii: " ") || b[i + 2] == UInt8(ascii: ".") {
                    let name = String(decoding: b[(i + 1)..<close], as: UTF8.self).drop(while: { $0 != " " }).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { speaker = name }
                }
                i = close + 1
            } else if overrides, c == UInt8(ascii: "{"), i + 1 < b.count, b[i + 1] == UInt8(ascii: "\\"),
                      let close = closing(UInt8(ascii: "}"), after: i, &nextBrace) {
                i = close + 1
            } else {
                out.append(c)
                i += 1
            }
        }
        var text = String(decoding: out, as: UTF8.self)
        if out.contains(UInt8(ascii: "&")) {
            text = text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), speaker)
    }

    // MARK: formats

    /// Longest block kept: a cue has a handful of lines, a damaged file can have millions.
    static let maxBlockLines = 200

    /// The lines of `text` one at a time. Splitting the whole text first took over 1 GB for a 16 MB
    /// file of empty lines, more than an extension may use.
    struct Lines: Sequence, IteratorProtocol {
        private var rest: Substring?
        init(_ text: String) { rest = text[...] }
        mutating func next() -> Substring? {
            guard let text = rest else { return nil }
            guard let end = text.utf8.firstIndex(of: 0x0A) else { rest = nil; return text }
            rest = text[text.utf8.index(after: end)...]
            return text[..<end]
        }
    }

    /// Blocks of lines separated by blank lines.
    struct Blocks: Sequence, IteratorProtocol {
        private var lines: Lines
        init(_ text: String) { lines = Lines(text) }
        mutating func next() -> [Substring]? {
            var block: [Substring] = []
            while let line = lines.next() {
                if line.utf8.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) {
                    if !block.isEmpty { return block }
                } else if block.count < maxBlockLines { block.append(line) }
            }
            return block.isEmpty ? nil : block
        }
    }

    static func parseSRT(_ text: String) -> SubtitleDocument {
        var doc = SubtitleDocument(format: .srt, cues: [], title: nil, skipped: 0)
        for block in Blocks(text) {
            guard doc.cues.count < maxCues else { break }
            guard let arrowIdx = block.prefix(3).firstIndex(where: { $0.contains("-->") }), let (a, b) = arrow(block[arrowIdx]) else {
                doc.skipped += 1; continue
            }
            let declared = arrowIdx > 0 ? Int(block[arrowIdx - 1].trimmingCharacters(in: .whitespaces)) : nil
            let (body, speaker) = stripTags(block[(arrowIdx + 1)...].joined(separator: "\n"), overrides: true)
            doc.cues.append(SubtitleCue(index: declared ?? doc.cues.count + 1, start: a, end: b, text: body, speaker: speaker))
        }
        return doc
    }

    static func parseVTT(_ text: String) -> SubtitleDocument {
        var doc = SubtitleDocument(format: .vtt, cues: [], title: nil, skipped: 0)
        for (n, block) in Blocks(text).enumerated() {
            guard doc.cues.count < maxCues else { break }
            if n == 0, block.first?.hasPrefix("WEBVTT") == true {
                let rest = block[0].dropFirst(6).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { doc.title = rest.hasPrefix("-") ? String(rest.dropFirst()).trimmingCharacters(in: .whitespaces) : rest }
                continue
            }
            let first = block[0]
            if first.hasPrefix("NOTE") || first.hasPrefix("STYLE") || first.hasPrefix("REGION") { continue }
            guard let arrowIdx = block.prefix(2).firstIndex(where: { $0.contains("-->") }), let (a, b) = arrow(block[arrowIdx]) else {
                doc.skipped += 1; continue
            }
            let (body, speaker) = stripTags(block[(arrowIdx + 1)...].joined(separator: "\n"))
            doc.cues.append(SubtitleCue(index: doc.cues.count + 1, start: a, end: b, text: body, speaker: speaker))
        }
        return doc
    }

    static func parseSBV(_ text: String) -> SubtitleDocument {
        var doc = SubtitleDocument(format: .sbv, cues: [], title: nil, skipped: 0)
        for block in Blocks(text) {
            guard doc.cues.count < maxCues else { break }
            let times = block[0].split(separator: ",", maxSplits: 1)
            guard times.count == 2, let a = time(times[0]), let b = time(times[1]) else { doc.skipped += 1; continue }
            let (body, _) = stripTags(block.dropFirst().joined(separator: "\n"))
            doc.cues.append(SubtitleCue(index: doc.cues.count + 1, start: a, end: b, text: body, speaker: nil))
        }
        return doc
    }

    /// ASS override blocks ({\b1}, {\pos(..)}) removed; \N, \n line breaks; \h hard space.
    static func cleanASS(_ s: Substring) -> String {
        var out = ""
        var depth = 0
        var prevBackslash = false
        for ch in s {
            if ch == "{" { depth += 1; continue }
            if ch == "}" { depth = max(0, depth - 1); continue }
            if depth > 0 { continue }
            if prevBackslash {
                prevBackslash = false
                switch ch {
                case "N", "n": out.append("\n")
                case "h": out.append(" ")
                default: out.append("\\"); out.append(ch)
                }
                continue
            }
            if ch == "\\" { prevBackslash = true; continue }
            out.append(ch)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseASS(_ text: String, format: SubtitleDocument.Format) -> SubtitleDocument {
        var doc = SubtitleDocument(format: format, cues: [], title: nil, skipped: 0)
        var section = ""
        var fields = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        for raw in Lines(text) {
            guard doc.cues.count < maxCues else { break }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") { section = line.lowercased(); continue }
            if section == "[script info]", line.lowercased().hasPrefix("title:") {
                let v = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { doc.title = v }
                continue
            }
            guard section == "[events]" else { continue }
            if line.lowercased().hasPrefix("format:") {
                fields = line.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            guard line.hasPrefix("Dialogue:") else { continue }
            let values = line.dropFirst(9).split(separator: ",", maxSplits: max(0, fields.count - 1), omittingEmptySubsequences: false)
            guard values.count == fields.count,
                  let si = fields.firstIndex(of: "start"), let ei = fields.firstIndex(of: "end"), let ti = fields.firstIndex(of: "text"),
                  let a = time(values[si]), let b = time(values[ei]) else { doc.skipped += 1; continue }
            var speaker: String?
            if let ni = fields.firstIndex(of: "name") {
                let n = values[ni].trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { speaker = n }
            }
            if speaker == nil, let st = fields.firstIndex(of: "style") {
                let s = values[st].trimmingCharacters(in: .whitespaces)
                if !s.isEmpty && s.lowercased() != "default" { speaker = s }
            }
            doc.cues.append(SubtitleCue(index: doc.cues.count + 1, start: a, end: b, text: cleanASS(values[ti]), speaker: speaker))
        }
        doc.cues.sort { $0.start < $1.start || ($0.start == $1.start && $0.index < $1.index) }
        return doc
    }
}
