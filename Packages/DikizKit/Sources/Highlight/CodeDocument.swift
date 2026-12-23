import AppKit
import Core
import SecretSniff
import TextCore

/// Everything the code preview shows for one file, prepared off the main thread:
/// display text (decoded, possibly masked, pretty-printed, ANSI-stripped, wrapped), language,
/// chips for the info bar, an optional summary panel and overlay runs.
public struct CodeDocument: @unchecked Sendable {
    public enum ColourMode: Sendable { case full, visibleOnly, none }

    public struct Chip: Sendable, Equatable {
        public var text: String
        public var emphasis: Bool
        public init(_ text: String, emphasis: Bool = false) { self.text = text; self.emphasis = emphasis }
    }

    public struct SummarySection: Sendable, Equatable {
        public var title: String
        public var rows: [String]
        public init(title: String, rows: [String]) { self.title = title; self.rows = rows }
    }

    public enum LineNumbers: Sendable {
        case source
        /// Display lines map to source lines; continuations of wrapped lines get no number.
        case mapped(sourceLine: [Int], continuation: [Bool])
        case none
    }

    /// A colour literal in `text` and its colour.
    public struct Swatch: Sendable { public var range: NSRange; public var rgba: (Double, Double, Double, Double) }

    public var fileName: String
    public var text: String
    public var languageID: String
    public var chips: [Chip] = []
    public var summary: [SummarySection] = []
    public var lineNumbers: LineNumbers = .source
    /// Whether a display line is the next piece of a long line that was broken up; empty when none was.
    public var continuesLine: [Bool] = []
    public var ansiRuns: [ANSI.Run] = []
    public var isDiff = false
    /// Diffs: what each display line is (header, hunk, added, ...).
    public var diffLines: [DiffStats.LineKind] = []
    public var swatches: [Swatch] = []
    public var colourMode: ColourMode = .full
    public var scrollToEnd = false
    /// The file holds values that are hidden by default (env files, VPN keys): show the reveal control.
    public var hasMaskableValues = false
    /// Those values are currently hidden (the reveal control prepares the document again without).
    public var valuesMasked = false
    /// Line index of `text`, built once and shared with the colourer and the gutter.
    public var lineIndex: LineIndex?
    /// Inputs kept for re-preparing (env reveal).
    public var source: DecodedText?
    public var catalogEntryID: String?
    public var isLog = false

    /// Result of loading a file for the code preview.
    public enum Outcome: @unchecked Sendable {
        case document(CodeDocument)
        case secret
        case binary(kind: String?, size: Int64)
        case transportStream(MPEGTS.Info?, size: Int64)
    }

    static let logExtensions: Set<String> = ["log", "out", "err"]
    /// Catalog entries that claim bare suffixes through dyn ids (`.mod`, `.test`, `.keys`, ...).
    static let suffixClaimEntries: Set<String> = ["env", "go-module-files"]

    /// Reads and prepares `url`. Never runs file content; reads at most the policy limits.
    public static func load(url: URL, catalogEntryID: String? = nil, maskEnvValues: Bool = true) throws -> Outcome {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        if let id = catalogEntryID, suffixClaimEntries.contains(id) {
            // These claims take every file with the suffix, camcorder `.MOD` videos of several GB
            // included: a binary gets its card after the name rules and the content rules on the
            // head (the card shows no content), without reading 2 MB first.
            let head = try FileReading.prefix(of: url, maxBytes: 64 * 1024)
            if TextDecoding.looksBinary(head), !MPEGTS.isTransportStream(head) {
                if SecretSniff.check(url: url, prefix: head).isSecret { return .secret }
                return .binary(kind: ContentSniff.binaryKind(head), size: FileReading.size(of: url) ?? 0)
            }
        }
        if SecretSniff.check(url: url).isSecret { return .secret }
        let size = FileReading.size(of: url) ?? 0
        let head = try FileReading.prefix(of: url, maxBytes: 64 * 1024)
        if MPEGTS.isTransportStream(head) {
            let more = (try? FileReading.prefix(of: url, maxBytes: 1 << 20)) ?? head
            return .transportStream(MPEGTS.info(more, totalBytes: size), size: size)
        }
        if TextDecoding.looksBinary(head) { return .binary(kind: ContentSniff.binaryKind(head), size: size) }
        let isLog = logExtensions.contains(ext) || catalogEntryID == "logs"
        let decoded: DecodedText?
        if isLog, size > Int64(Limits.textFullColourBytes) {
            decoded = try TextDecoding.readTail(url, maxBytes: Limits.textShownBytesWhenHuge)
        } else if size > Int64(Limits.textVisibleColourBytes) {
            decoded = try TextDecoding.read(url, maxBytes: Limits.textShownBytesWhenHuge)
        } else {
            decoded = try TextDecoding.read(url, maxBytes: Int(max(size, 1)) + 4)
        }
        guard let decoded else { return .binary(kind: ContentSniff.binaryKind(head), size: size) }
        // check(url:) above saw only the first scanBytes. A log shows its tail and files up to
        // 8 MB are shown whole: scan exactly the text that will be displayed.
        if decoded.fromEnd || size > Int64(SecretSniff.scanBytes),
           SecretSniff.checkShown(text: decoded.text, fileName: name).isSecret { return .secret }
        return .document(prepare(decoded: decoded, fileName: name, catalogEntryID: catalogEntryID, maskEnvValues: maskEnvValues, isLog: isLog))
    }

    /// Languages whose files are checked for VPN keys (`TextMasking.vpnLanguages`).
    static var vpnLanguages: Set<String> { TextMasking.vpnLanguages }

    /// Suffixes the `env` catalog entry claims for `.env.<x>` names (`TextMasking.envClaimSuffixes`).
    static var envClaimSuffixes: Set<String> { TextMasking.envClaimSuffixes }

    /// The text pipeline (pure; used by tests with in-memory text). `maskEnvValues` follows the
    /// user's setting for env files; every other secret value (`maskVPNKeys`) is hidden whatever
    /// it says, until the reveal control is used.
    public static func prepare(decoded: DecodedText, fileName name: String, catalogEntryID: String? = nil,
                               maskEnvValues: Bool = true, maskVPNKeys: Bool = true, isLog: Bool = false) -> CodeDocument {
        let ext = (name as NSString).pathExtension.lowercased()
        var text = decoded.text
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var lang = CodeLanguages.languageID(forFileName: name, content: CodeLanguages.contentHead(text, fileName: name))
        if isLog, lang == "plaintext" { lang = "log" }
        var doc = CodeDocument(fileName: name, text: text, languageID: lang)
        doc.source = decoded
        doc.catalogEntryID = catalogEntryID
        doc.isLog = isLog
        var extraChips: [Chip] = []

        if decoded.truncated {
            let shown = Int64(text.utf8.count)
            extraChips.append(Chip(decoded.fromEnd ? L10n.showingLast(shown, of: decoded.totalBytes)
                                                    : L10n.showingFirst(shown, of: decoded.totalBytes), emphasis: true))
        }

        // Secret values (TextMasking, the one entry point the thumbnails use too): env files by
        // name, templates included, follow the env setting; everything else (VPN keys, env-suffix
        // files, config keys, property lists, tokens, URL passwords, sensitive assignments in
        // shell startup files) is hidden whatever it says. The reveal control prepares the
        // document again with both off.
        if let masked = TextMasking.mask(text, fileName: name, languageID: lang) {
            var hide = maskVPNKeys
            switch masked.format {
            case .env:
                extraChips.append(Chip(L10n.keys(masked.keys)))
                hide = maskEnvValues
            case .vpn(let kind):
                lang = "conf"
                extraChips.append(Chip(kind.rawValue, emphasis: true))
            case .envSuffix(let envLike):
                if envLike {
                    lang = "dotenv"
                    extraChips.append(Chip(L10n.keys(masked.keys)))
                }
            case .config, .xml, .credentials:
                break
            }
            doc.hasMaskableValues = masked.maskedValues > 0
            if hide, doc.hasMaskableValues { doc.valuesMasked = true; text = masked.text }
        }
        if doc.valuesMasked { extraChips.append(Chip(L10n.valuesHidden, emphasis: true)) }

        switch ext {
        case "jsonl", "ndjson":
            let s = JSONLinesSummary.parse(text, truncated: decoded.truncated)
            text = s.display
            lang = "json"
            doc.lineNumbers = .none
            extraChips.append(Chip(L10n.records(s.records, partial: s.partial)))
            if s.invalidCount > 0 { extraChips.append(Chip(L10n.invalid(s.invalidCount), emphasis: true)) }
            if s.checkedRecords < s.records { extraChips.append(Chip(L10n.checkedFirst(s.checkedRecords))) }
            if s.shownRecords < s.records { extraChips.append(Chip(L10n.showingRecords(s.shownRecords), emphasis: true)) }
        case "map":
            if let s = SourceMapSummary.parse(text) {
                lang = "json"
                extraChips.append(Chip(L10n.sources(s.sources.count, partial: s.sourcesCut)))
                if let v = s.version { extraChips.append(Chip("v\(v)")) }
                doc.summary.append(SummarySection(title: L10n.sourcesTitle, rows: s.sources.prefix(2_000).map { $0 }))
            }
        case "tex", "sty", "cls", "ltx":
            let o = LaTeXOutline.parse(text)
            if let c = o.documentClass { extraChips.append(Chip(c)) }
            var rows: [String] = []
            if let t = o.title { rows.append("“\(t)”") }
            let top = o.headings.map(\.level).min() ?? 0
            for h in o.headings.prefix(1_000) {
                rows.append(String(repeating: "  ", count: max(0, h.level - top)) + h.title + "  ·\(h.line)")
            }
            if !rows.isEmpty { doc.summary.append(SummarySection(title: L10n.outline, rows: rows)) }
        case "bib":
            let entries = BibTeXEntry.parse(text)
            extraChips.append(Chip(L10n.entries(entries.count)))
            if !entries.isEmpty {
                doc.summary.append(SummarySection(title: L10n.bibliography, rows: entries.prefix(1_000).map { e in
                    let year = e.fields["year"].map { " (\($0))" } ?? ""
                    let title = e.fields["title"] ?? ""
                    let author = e.fields["author"].map { " — \($0)" } ?? ""
                    return "[\(e.key)] \(title)\(year)\(author)"
                }))
            }
        case "scad":
            let params = SCADParameter.parse(text)
            if !params.isEmpty {
                extraChips.append(Chip(L10n.parameters(params.count)))
                var rows: [String] = []
                var lastGroup: String?? = .none
                for p in params.prefix(500) {
                    if lastGroup != .some(p.group), let g = p.group { rows.append("[\(g)]") }
                    lastGroup = .some(p.group)
                    var row = "\(p.name) = \(p.value)"
                    if let h = p.hint, !h.isEmpty { row += "  \(h)" }
                    if let d = p.description, !d.isEmpty { row += "  — \(d)" }
                    rows.append(row)
                }
                doc.summary.append(SummarySection(title: L10n.customizer, rows: rows))
            }
        default: break
        }

        if LockfileSummary.isLockfileName(name), let s = LockfileSummary.parse(fileName: name, text: text) {
            if lang == "plaintext" { lang = s.language }
            // A cut JSON file cannot be parsed, so there may be no count.
            extraChips.append(Chip(s.packages == 0 && decoded.truncated ? s.manager
                                    : "\(s.manager) · \(L10n.packages(s.packages, partial: decoded.truncated))"))
        }

        switch lang {
        case "yaml":
            let y = YAMLSummary.parse(text, path: name)
            if let f = y.flavour { extraChips.append(Chip(f, emphasis: true)) }
            var seen = Set<String>()
            let kinds = y.kinds.filter { seen.insert($0).inserted }
            if !kinds.isEmpty { extraChips.append(Chip(kinds.prefix(4).joined(separator: ", ") + (kinds.count > 4 ? "…" : ""))) }
            if y.documents > 1 { extraChips.append(Chip(L10n.documents(y.documents))) }
        case "diff":
            let d = DiffStats.parse(text)
            doc.isDiff = true
            doc.diffLines = d.lines
            extraChips.append(Chip(L10n.files(d.files)))
            extraChips.append(Chip("+\(L10n.fmt(d.additions)) −\(L10n.fmt(d.deletions))", emphasis: true))
            if !d.fileNames.isEmpty { doc.summary.append(SummarySection(title: L10n.changedFiles, rows: Array(d.fileNames.prefix(1_000)))) }
        case "log":
            let parsed = ANSI.parse(text)
            text = parsed.text
            doc.ansiRuns = parsed.runs
            if decoded.fromEnd { doc.scrollToEnd = true; doc.lineNumbers = .none }
        case "godot-resource":
            if ["tscn", "tres", "escn"].contains(ext), let scene = GodotScene.parse(text) {
                doc.summary += godotSummary(scene)
                if !scene.nodes.isEmpty { extraChips.append(Chip(L10n.nodes(scene.nodes.count))) }
                if let t = scene.resourceType { extraChips.append(Chip(t)) }
                if let uid = scene.uid { extraChips.append(Chip(uid)) }
            }
        default: break
        }

        // Minified JSON/XML: pretty-print before display (TextKit cannot lay out MB-long lines).
        var index0 = LineIndex(text as NSString)
        let minified = ContentSniff.looksMinified(longestLine: index0.longestLine, lineCount: index0.count, length: index0.length)
        if minified, lang == "json" || lang == "xml" {
            text = lang == "json" ? JSONPretty.format(text) : XMLPretty.format(text)
            index0 = LineIndex(text as NSString)
            extraChips.append(Chip(L10n.prettyPrinted, emphasis: true))
        } else if minified, let flavour = CodeLanguages.prettyFlavours[lang], let f = CodePretty.format(text, flavour) {
            text = f.text
            index0 = LineIndex(text as NSString)
            extraChips.append(Chip(L10n.prettyPrinted, emphasis: true))
            // One minified line: number what is shown. One long line in a written file: keep the
            // source's line numbers.
            if (f.sourceLine.last ?? 0) > 10 { doc.lineNumbers = .mapped(sourceLine: f.sourceLine, continuation: f.isContinuation) }
        } else if minified, lang == "html" || CodeLanguages.prettyFlavours[lang] != nil {
            extraChips.append(Chip(L10n.minified, emphasis: true))
        }

        // Hard-wrap what is still too long for TextKit.
        if let wrapped = LongLines.wrap(text, index: index0) {
            // ANSI runs refer to the unwrapped text; drop them for wrapped logs (rare).
            if !doc.ansiRuns.isEmpty { doc.ansiRuns = [] }
            text = wrapped.text
            index0 = LineIndex(text as NSString)
            doc.continuesLine = wrapped.isContinuation
            switch doc.lineNumbers {
            case .source: doc.lineNumbers = .mapped(sourceLine: wrapped.sourceLine, continuation: wrapped.isContinuation)
            case let .mapped(source, continuation):
                doc.lineNumbers = .mapped(sourceLine: wrapped.sourceLine.map { source[$0] },
                                          continuation: zip(wrapped.sourceLine, wrapped.isContinuation).map { continuation[$0] || $1 })
            case .none: break
            }
            if doc.isDiff { doc.diffLines = wrapped.sourceLine.map { $0 < doc.diffLines.count ? doc.diffLines[$0] : .other } }
            extraChips.append(Chip(L10n.wrapped(wrapped.wrappedLines)))
        }

        if ["css", "scss", "vue", "svelte"].contains(lang) { doc.swatches = CSSColours.swatches(in: text) }

        let finalIndex = index0
        doc.text = text
        doc.lineIndex = finalIndex
        doc.languageID = lang
        var chips = [Chip(CodeLanguages.displayName(lang), emphasis: true)]
        if decoded.encodingName != "UTF-8" { chips.append(Chip(decoded.encodingName)) }
        if decoded.lineEnding == .crlf || decoded.lineEnding == .cr || decoded.lineEnding == .mixed { chips.append(Chip(decoded.lineEnding.rawValue)) }
        chips.append(Chip(L10n.lines(finalIndex.count)))
        doc.chips = chips + extraChips
        if lang == "plaintext" {
            doc.colourMode = .none
        } else if finalIndex.length > Limits.textFullColourBytes {
            doc.colourMode = .visibleOnly
            doc.chips.append(Chip(L10n.colouringVisibleOnly))
        }
        return doc
    }

    static func godotSummary(_ scene: GodotScene) -> [SummarySection] {
        var out: [SummarySection] = []
        if !scene.nodes.isEmpty {
            out.append(SummarySection(title: L10n.sceneTree, rows: scene.nodes.prefix(2_000).map { n in
                let indent = String(repeating: "  ", count: min(n.depth, 20))
                let type = n.type.map { " (\($0))" } ?? (n.instance != nil ? " (instance)" : "")
                return indent + n.name + type
            }))
        }
        if !scene.extResources.isEmpty {
            out.append(SummarySection(title: L10n.externalResources, rows: scene.extResources.prefix(1_000).map {
                "\($0.type): \($0.path ?? "?")"
            }))
        }
        var counts: [String] = []
        if scene.subResources > 0 { counts.append("\(scene.subResources) \(L10n.subResources)") }
        if scene.connections > 0 { counts.append("\(scene.connections) \(L10n.connections)") }
        if !counts.isEmpty { out.append(SummarySection(title: L10n.summary, rows: counts)) }
        return out
    }
}

/// CSS colour literals. The view draws a small colour square before each; the text is not changed,
/// so copied text is the file's own.
public enum CSSColours {
    /// Parses `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()/rgba()`, `hsl()/hsla()`.
    public static func parse(_ s: String) -> (Double, Double, Double, Double)? {
        let lower = s.lowercased()
        if lower.hasPrefix("#") {
            let hex = Array(lower.dropFirst())
            func h(_ c: Character) -> Double? { c.hexDigitValue.map(Double.init) }
            let vals = hex.compactMap(h)
            guard vals.count == hex.count else { return nil }
            switch vals.count {
            case 3: return (vals[0] / 15, vals[1] / 15, vals[2] / 15, 1)
            case 4: return (vals[0] / 15, vals[1] / 15, vals[2] / 15, vals[3] / 15)
            case 6: return ((vals[0] * 16 + vals[1]) / 255, (vals[2] * 16 + vals[3]) / 255, (vals[4] * 16 + vals[5]) / 255, 1)
            case 8: return ((vals[0] * 16 + vals[1]) / 255, (vals[2] * 16 + vals[3]) / 255, (vals[4] * 16 + vals[5]) / 255, (vals[6] * 16 + vals[7]) / 255)
            default: return nil
            }
        }
        guard let open = lower.firstIndex(of: "("), let close = lower.lastIndex(of: ")"), open < close else { return nil }
        let fn = lower[..<open]
        let args = lower[lower.index(after: open)..<close]
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map(String.init).filter { !$0.isEmpty }
        func num(_ a: String, scale: Double) -> Double? {
            if a.hasSuffix("%") { return Double(a.dropLast()).map { $0 / 100 } }
            return Double(a.replacingOccurrences(of: "deg", with: "")).map { $0 / scale }
        }
        guard args.count >= 3 else { return nil }
        let alpha = args.count >= 4 ? (num(args[3], scale: 1) ?? 1) : 1
        if fn == "rgb" || fn == "rgba" {
            guard let r = num(args[0], scale: 255), let g = num(args[1], scale: 255), let b = num(args[2], scale: 255) else { return nil }
            return (clamp(r), clamp(g), clamp(b), clamp(alpha))
        }
        if fn == "hsl" || fn == "hsla" {
            guard let h = num(args[0], scale: 360), let sat = num(args[1], scale: 100), let lRaw = num(args[2], scale: 100) else { return nil }
            // HSL → HSB: v = l + s·min(l, 1−l); s_v = v == 0 ? 0 : 2(1 − l/v)
            let l = clamp(lRaw)
            let v = clamp(l + clamp(sat) * min(l, 1 - l))
            let sv = v == 0 ? 0 : 2 * (1 - l / v)
            var hue = h.truncatingRemainder(dividingBy: 1)
            if hue < 0 { hue += 1 }
            let hsb = NSColor(hue: CGFloat(hue), saturation: CGFloat(clamp(sv)), brightness: CGFloat(v), alpha: 1)
            guard let rgb = hsb.usingColorSpace(.sRGB) else { return nil }
            return (Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent), clamp(alpha))
        }
        return nil
    }

    static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }

    static let pattern = try! NSRegularExpression(
        pattern: #"(?<![\w#&-])#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{4}|[0-9a-fA-F]{3})(?![\w-])|\b(?:rgba?|hsla?)\([^()\n]{3,60}\)"#)

    /// Colour literals in declaration values (at most `limit`). `#fade { … }` is an ID selector:
    /// a literal counts only after the `:` of its declaration, and when no `{` follows first.
    public static func swatches(in text: String, limit: Int = 5_000) -> [CodeDocument.Swatch] {
        let ns = text as NSString
        let n = ns.length
        let units = UnsafeMutablePointer<unichar>.allocate(capacity: max(1, n))
        defer { units.deallocate() }
        ns.getCharacters(units, range: NSRange(location: 0, length: n))
        var found: [CodeDocument.Swatch] = []
        var scanned = 0            // everything before this offset has been looked at
        var sawColon = false       // since the last `{`, `}` or `;`
        pattern.enumerateMatches(in: text, range: NSRange(location: 0, length: n)) { m, _, stop in
            guard let m else { return }
            while scanned < m.range.location {
                switch units[scanned] {
                case 58: sawColon = true
                case 59, 123, 125: sawColon = false
                default: break
                }
                scanned += 1
            }
            guard sawColon else { return }
            var i = NSMaxRange(m.range)
            let lookahead = min(n, i + 400)
            while i < lookahead {
                let c = units[i]
                if c == 59 || c == 125 { break }
                if c == 123 { return } // a:hover #fade {
                i += 1
            }
            if let c = parse(ns.substring(with: m.range)) { found.append(CodeDocument.Swatch(range: m.range, rgba: c)) }
            if found.count >= limit { stop.pointee = true }
        }
        return found
    }
}
