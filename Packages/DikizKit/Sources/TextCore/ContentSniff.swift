import Foundation

/// Magic-byte and shape checks on the first bytes of a file. Pure functions on `Data`, no I/O.
public enum ContentSniff {
    /// Short human name of a well-known binary format, or nil. English: the previews look it up in their tables
    /// (Highlight's `L10n.t`), so a new name needs a key there.
    public static func binaryKind(_ data: Data) -> String? {
        let b = [UInt8](data.prefix(16))
        func starts(_ m: [UInt8], at o: Int = 0) -> Bool { b.count >= o + m.count && Array(b[o..<(o + m.count)]) == m }
        if MPEGTS.isTransportStream(data) { return "MPEG-2 transport stream" }
        if starts([0xCF, 0xFA, 0xED, 0xFE]) || starts([0xCE, 0xFA, 0xED, 0xFE]) || starts([0xFE, 0xED, 0xFA, 0xCF])
            || starts([0xFE, 0xED, 0xFA, 0xCE]) { return "Mach-O" }
        if starts([0xCA, 0xFE, 0xBA, 0xBE]) { return b.count >= 8 && b[7] < 0x30 ? "Mach-O universal" : "Java class" }
        if starts([0x7F, 0x45, 0x4C, 0x46]) { return "ELF" }
        if starts([0x4D, 0x5A]) { return "Windows executable" }
        if starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06]) { return "ZIP archive" }
        if starts([0x1F, 0x8B]) { return "gzip" }
        if starts([0x28, 0xB5, 0x2F, 0xFD]) { return "Zstandard" }
        if starts([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return "xz" }
        if starts([0x42, 0x5A, 0x68]) { return "bzip2" }
        if starts([0x25, 0x50, 0x44, 0x46]) { return "PDF" }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "PNG" }
        if starts([0xFF, 0xD8, 0xFF]) { return "JPEG" }
        if starts([0x47, 0x49, 0x46, 0x38]) { return "GIF" }
        if starts(Array("SQLite format 3".utf8)) { return "SQLite" }
        if starts(Array("bplist".utf8)) { return "binary property list" }
        if starts(Array("RSRC".utf8)) { return "Godot binary resource" }
        if starts([0x00, 0x61, 0x73, 0x6D]) { return "WebAssembly" }
        if starts(Array("ftyp".utf8), at: 4) { return "MPEG-4 / QuickTime" }
        if starts(Array("RIFF".utf8)) { return "RIFF (WAV/AVI/WebP)" }
        if starts([0x1A, 0x45, 0xDF, 0xA3]) { return "Matroska / WebM" }
        // Pack header: camcorder .MOD/.TOD (JVC, Panasonic, Canon), .mpg, .vob.
        if starts([0x00, 0x00, 0x01, 0xBA]) { return "MPEG program stream video (MOD/TOD, MPG, VOB)" }
        if starts(Array("ID3".utf8)) { return "MP3" }
        if starts(Array("!<arch>".utf8)) { return "ar archive" }
        if starts(Array("FasdUAS".utf8)) { return "Compiled AppleScript" }
        if starts(Array("CPCH".utf8)) { return "Clang precompiled header" }
        if starts([0x01, 0x66, 0x63, 0x70]) { return "X11 PCF font" }
        if b.count >= 2, b[0] == 0x80, (2...5).contains(b[1]) { return "Python pickle" }
        return trackerModule(data)
    }

    /// Tracker music modules (ProTracker `.mod`, FastTracker `.xm`, Impulse Tracker `.it`,
    /// Scream Tracker `.s3m`). Their extensions share dyn ids with go.mod and friends.
    public static func trackerModule(_ data: Data) -> String? {
        let b = [UInt8](data.prefix(1_084))
        func ascii(_ o: Int, _ n: Int) -> String? {
            guard b.count >= o + n else { return nil }
            return String(bytes: b[o..<(o + n)], encoding: .ascii)
        }
        if ascii(0, 17) == "Extended Module: " { return "FastTracker module (XM)" }
        if ascii(0, 4) == "IMPM" { return "Impulse Tracker module (IT)" }
        if ascii(44, 4) == "SCRM" { return "Scream Tracker module (S3M)" }
        if let tag = ascii(1_080, 4) {
            let known = ["M.K.", "M!K!", "M&K!", "FLT4", "FLT8", "4CHN", "6CHN", "8CHN", "CD81", "OKTA", "OCTA", "TDZ4"]
            if known.contains(tag) || (tag.hasSuffix("CH") && Int(tag.prefix(2)) != nil) { return "ProTracker module (MOD)" }
        }
        return nil
    }

    /// Template engine by its delimiters (`.tmpl` and other engine-neutral template names).
    public enum TemplateEngine: Equatable, Sendable { case jinja, go, handlebars, erb }

    /// Characters `templateEngine` looks at: the first delimiter of a `.tmpl` file may come after
    /// a licence or comment header. Callers pass at least this much (`CodeLanguages.contentHead`).
    public static let templateScanLength = 16_384

    /// Markers only Go templates write: actions on `.` and `$`, Go comments, control words inside
    /// `{{ }}` (Jinja writes them in `{% %}`, Handlebars after `#`).
    static let goTemplateMarkers = [
        "{{ .", "{{.", "{{- .", "{{/*", "{{- /*", "{{ $", "{{$", "{{- $",
        "{{ end }}", "{{end}}", "{{ end -}}", "{{end -}}", "{{- end }}", "{{- end -}}",
        "{{ if ", "{{if ", "{{- if ", "{{ else if ", "{{- else if ", "{{ with ", "{{with ", "{{- with ",
        "{{ range ", "{{range ", "{{- range ", "{{ define ", "{{define ", "{{- define ",
        "{{ template ", "{{template ", "{{- template ", "{{ block ", "{{- block ",
    ]

    public static func templateEngine(_ text: String) -> TemplateEngine? {
        let head = String(text.prefix(templateScanLength))
        if head.contains("<%=") || head.contains("<% ") || head.contains("<%-") { return .erb }
        // Handlebars blocks, partials and comments; `{{/*` is a Go comment, not a closing tag.
        if head.contains("{{#") || head.contains("{{>") || head.contains("{{!") || hasHandlebarsClose(head) { return .handlebars }
        if goTemplateMarkers.contains(where: head.contains) { return .go }
        // Jinja statements and comments; `${#arr[@]}` (shell array length) is not a comment.
        if head.contains("{%") || hasJinjaComment(head) { return .jinja }
        guard head.contains("{{") else { return nil }
        // `{{-`/`-}}` trim whitespace in Go and in Jinja; a Jinja file nearly always has `{%` too.
        if head.contains("{{-") || head.contains("-}}") { return .go }
        return pipelineEngine(head)
    }

    /// `{{/name}}` closes a Handlebars block; `{{/* ... */}}` is a Go comment.
    static func hasHandlebarsClose(_ head: String) -> Bool {
        var rest = head[...]
        while let r = rest.range(of: "{{/") {
            if rest[r.upperBound...].first != "*" { return true }
            rest = rest[r.upperBound...]
        }
        return false
    }

    /// `{# ... #}` not preceded by `$` (`${#arr[@]}`) or `{` (`{{#each}}`).
    static func hasJinjaComment(_ head: String) -> Bool {
        var rest = head[...]
        while let r = rest.range(of: "{#") {
            let before = r.lowerBound > head.startIndex ? head[head.index(before: r.lowerBound)] : " "
            if before != "$", before != "{", rest[r.upperBound...].contains("#}") { return true }
            rest = rest[r.upperBound...]
        }
        return false
    }

    /// `{{ a | b }}` without other markers. Jinja filters take parenthesised arguments
    /// (`| default("x")`), Go functions space-separated ones (`{{ env "X" | quote }}`, `| nindent 4`).
    /// Plain pipes (`{{ name | upper }}`) count as Jinja; no pipe at all as Go.
    static func pipelineEngine(_ head: String) -> TemplateEngine {
        var go = 0, jinja = 0, pipes = 0, expressions = 0
        var rest = head[...]
        let jinjaWords: Set<String> = ["if", "else", "and", "or", "not", "is", "in"]
        while expressions < 64, let open = rest.range(of: "{{"), let close = rest[open.upperBound...].range(of: "}}") {
            expressions += 1
            let expr = rest[open.upperBound..<close.lowerBound]
            rest = rest[close.upperBound...]
            guard expr.contains("|"), !expr.contains("||") else { continue }
            pipes += 1
            for segment in expr.split(separator: "|") {
                let s = segment.trimmingCharacters(in: CharacterSet(charactersIn: " \t-"))
                let ident = s.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                guard !ident.isEmpty else { continue }
                let after = s.dropFirst(ident.count)
                if after.first == "(" { jinja += 1; continue }
                guard after.first == " " else { continue }
                let arg = after.drop { $0 == " " }
                guard let c = arg.first, !jinjaWords.contains(String(arg.prefix { $0.isLetter })) else { continue }
                if c == "\"" || c == "`" || c == "." || c == "$" || c.isNumber || c.isLetter { go += 1 }
            }
        }
        if go > jinja { return .go }
        return pipes > 0 ? .jinja : .go
    }

    /// Python source, judged by statements no other common language writes this way.
    public static func looksLikePython(_ text: String) -> Bool {
        let head = String(text.prefix(8_192))
        if head.hasPrefix("#!"), let first = head.split(separator: "\n").first { return first.contains("python") }
        let strong = ["__import__(", "__requires__", "__name__ ==", "__name__==", "if __name__", "__all__ =", "def __init__(self"]
        if strong.contains(where: head.contains) { return true }
        var score = 0
        for line in head.split(separator: "\n", maxSplits: 200).prefix(200) {
            let t = line.drop { $0 == " " || $0 == "\t" }
            if t.hasPrefix("import ") && !t.contains(";") && !t.contains("{") && !t.contains("\"") { score += 1 }
            if t.hasPrefix("from ") && t.contains(" import ") { score += 2 }
            if (t.hasPrefix("def ") || t.hasPrefix("class ")) && t.hasSuffix(":") { score += 2 }
            if t.hasPrefix("elif ") || t.hasPrefix("except") && t.hasSuffix(":") { score += 1 }
        }
        return score >= 2
    }

    /// Common Lisp (`.cl` is also OpenCL): the first code line opens a form or is a `;` comment.
    public static func looksLikeLisp(_ text: String) -> Bool {
        for line in text.prefix(4_096).split(separator: "\n") {
            let t = line.drop { $0 == " " || $0 == "\t" }
            if t.isEmpty { continue }
            if t.hasPrefix(";") || t.hasPrefix("(") { return !t.hasPrefix("(*") }
            return false
        }
        return false
    }

    /// LLVM IR text (`.ll` is also Lex for C++).
    public static func looksLikeLLVMIR(_ text: String) -> Bool {
        let head = String(text.prefix(8_192))
        return head.contains("; ModuleID") || head.contains("target datalayout") || head.contains("target triple")
            || head.contains("\ndefine ") || head.hasPrefix("define ")
    }

    /// True when the text looks minified: very long lines relative to its size.
    public static func looksMinified(longestLine: Int, lineCount: Int, length: Int) -> Bool {
        if longestLine >= 4_000 { return true }
        guard length >= 2_000 else { return false }
        return lineCount > 0 && length / lineCount > 500
    }

    /// `.cfg`: TOML (`key = "x"`, `[a.b]`, `[[x]]`) or INI/Klipper style (`key: value`, `[section name]`).
    public static func cfgLooksLikeTOML(_ text: String) -> Bool {
        var toml = 0, ini = 0
        for line in text.split(separator: "\n", maxSplits: 400, omittingEmptySubsequences: true).prefix(400) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") || t.hasPrefix(";") { continue }
            if t.hasPrefix("[[") { toml += 3; continue }
            if t.hasPrefix("[") {
                if t.contains(" ") && !t.contains("\"") { ini += 2 } else if t.contains(".") { toml += 1 }
                continue
            }
            if let eq = t.firstIndex(of: "=") {
                let value = t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\"") || value.hasPrefix("[") || value.hasPrefix("{") || value == "true" || value == "false" { toml += 1 }
            } else if t.contains(":") { ini += 1 }
        }
        return toml > ini
    }

    /// `.m`: Objective-C or MATLAB/Octave.
    public static func mLooksLikeMATLAB(_ text: String) -> Bool {
        let head = String(text.prefix(8_192))
        let objc = ["#import", "#include", "@interface", "@implementation", "@end", "#pragma", "NS_ASSUME"]
        if objc.contains(where: { head.contains($0) }) { return false }
        let matlab = ["function ", "end\n", "% ", "%%", "disp(", "fprintf(", "zeros(", "ones(", "plot("]
        return matlab.filter { head.contains($0) }.count >= 2
    }

    /// `.r` / `.R`: R language or Apple Rez.
    public static func rLooksLikeRez(_ text: String) -> Bool {
        let head = String(text.prefix(8_192))
        return head.contains("resource '") || head.contains("#include \"Types.r\"") || head.contains("type '")
    }

    /// `.fs`: F# or a GLSL fragment shader.
    public static func fsLooksLikeGLSL(_ text: String) -> Bool {
        let head = String(text.prefix(8_192))
        let glsl = ["#version", "gl_FragColor", "gl_FragCoord", "uniform ", "varying ", "precision ", "void main"]
        return glsl.filter { head.contains($0) }.count >= 2
    }

    /// `.pl`: Perl or Prolog.
    public static func plLooksLikeProlog(_ text: String) -> Bool {
        let head = String(text.prefix(8_192))
        if head.hasPrefix("#!") || head.contains("use strict") || head.contains("my $") || head.contains("sub ") { return false }
        return head.contains(":- ") || head.contains(":-\n")
    }
}

/// MPEG-2 transport stream (`.ts`, `.mts`, `.m2ts`): 188-byte packets starting with 0x47, or
/// 192-byte M2TS packets with a 4-byte timestamp. Used to tell video from TypeScript.
public enum MPEGTS {
    public struct Info: Equatable, Sendable {
        public var packetSize: Int
        public var packets: Int
        /// Elementary stream kinds from the first PMT ("H.264 video", "AAC audio", ...).
        public var streams: [String]
        public var programs: Int
    }

    /// Packet size if the data is a transport stream (checks 3 consecutive sync bytes).
    public static func packetSize(_ data: Data) -> Int? {
        let b = data
        func sync(_ o: Int) -> Bool { o < b.count && b[b.startIndex + o] == 0x47 }
        if sync(0), sync(188), sync(376) { return 188 }
        if sync(4), sync(196), sync(388) { return 192 }
        return nil
    }

    public static func isTransportStream(_ data: Data) -> Bool { packetSize(data) != nil }

    /// Reads PAT and PMT from the first packets. Never throws; unknown or damaged data gives
    /// whatever was found. `totalBytes` is used for the packet count.
    public static func info(_ data: Data, totalBytes: Int64) -> Info? {
        guard let size = packetSize(data) else { return nil }
        let offset = size == 192 ? 4 : 0
        let bytes = [UInt8](data)
        var pmtPIDs = Set<Int>()
        var streams: [String] = []
        var seenStreamPIDs = Set<Int>()
        var programs = 0
        var p = offset
        var steps = 0
        while p + 188 <= bytes.count, steps < 20_000 {
            steps += 1
            defer { p += size }
            guard bytes[p] == 0x47 else { continue }
            let pusi = bytes[p + 1] & 0x40 != 0
            let pid = (Int(bytes[p + 1] & 0x1F) << 8) | Int(bytes[p + 2])
            let afc = (bytes[p + 3] >> 4) & 0x3
            var q = p + 4
            if afc == 2 || afc == 0 { continue }
            if afc == 3 { q += 1 + Int(bytes[q]); if q >= p + 188 { continue } }
            guard pusi else { continue }
            q += 1 + Int(bytes[q]) // pointer field
            guard q + 8 < p + 188 else { continue }
            let tableID = bytes[q]
            let sectionLength = (Int(bytes[q + 1] & 0x0F) << 8) | Int(bytes[q + 2])
            let end = min(p + 188, q + 3 + sectionLength) - 4 // minus CRC
            if pid == 0, tableID == 0x00 {
                var e = q + 8
                while e + 4 <= end {
                    let program = (Int(bytes[e]) << 8) | Int(bytes[e + 1])
                    let pmt = (Int(bytes[e + 2] & 0x1F) << 8) | Int(bytes[e + 3])
                    if program != 0 { pmtPIDs.insert(pmt); programs += 1 }
                    e += 4
                }
            } else if pmtPIDs.contains(pid), tableID == 0x02, q + 12 <= end {
                let infoLength = (Int(bytes[q + 10] & 0x0F) << 8) | Int(bytes[q + 11])
                var e = q + 12 + infoLength
                while e + 5 <= end {
                    let type = bytes[e]
                    let esPID = (Int(bytes[e + 1] & 0x1F) << 8) | Int(bytes[e + 2])
                    let esInfo = (Int(bytes[e + 3] & 0x0F) << 8) | Int(bytes[e + 4])
                    if seenStreamPIDs.insert(esPID).inserted { streams.append(streamName(type)) }
                    e += 5 + esInfo
                }
                if !streams.isEmpty { break }
            }
        }
        let packets = Int(totalBytes / Int64(size))
        return Info(packetSize: size, packets: packets, streams: streams, programs: programs)
    }

    static func streamName(_ type: UInt8) -> String {
        switch type {
        case 0x01: return "MPEG-1 video"
        case 0x02: return "MPEG-2 video"
        case 0x03, 0x04: return "MPEG audio"
        case 0x0F: return "AAC audio"
        case 0x11: return "AAC (LATM) audio"
        case 0x1B: return "H.264 video"
        case 0x24: return "HEVC video"
        case 0x81: return "AC-3 audio"
        case 0x87: return "E-AC-3 audio"
        case 0x06: return "private data"
        case 0x15: return "metadata"
        default: return String(format: "stream type 0x%02X", type)
        }
    }
}
