import Foundation

/// Manual pages: a roff subset (man(7) and mdoc(7) macros, common escapes) rendered to HTML.
/// No external programs, no `.so` includes, no macro definitions are executed; unknown
/// requests are ignored. Good enough for reading a page, not a full troff.
public struct ManPage {
    public var title = ""
    public var section = ""
    public var date = ""
    public var source = ""
    public var manual = ""
    /// NAME section as text ("ls — list directory contents").
    public var nameLine: String?
    /// First SYNOPSIS lines as text.
    public var synopsis: [String] = []
    public var html = ""

    /// True when the text starts like a roff manual page (`.TH`, `.Dd`, `.Dt`, `.Sh`, `.SH`).
    public static func isRoff(_ text: String) -> Bool {
        // Normalised first: Swift treats CR LF as one character, so "\n" would not split it.
        var checked = 0
        for line in MarkdownHTML.normalise(String(text.prefix(64 * 1024))).split(separator: "\n", omittingEmptySubsequences: true) {
            if checked > 60 { return false }
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix(".\\\"") || l.hasPrefix("'\\\"") || l == "." || l.hasPrefix(".\\#")
                || l.hasPrefix("\\\"") { continue } // comments (licence headers can be long)
            checked += 1
            for m in [".TH ", ".Dd", ".Dt ", ".Sh ", ".SH ", ".so ", ".ig", ".de ", ".ds ", ".nr ", ".if ", ".ie ", ".Os", ".lf ", ".IX ", ".tr "] where l.hasPrefix(m) {
                return true
            }
            if l.hasPrefix(".") { continue }
            return false
        }
        return false
    }

    public static func render(_ input: String, language: String? = nil) -> ManPage {
        var r = Renderer(language: language)
        r.run(MarkdownHTML.normalise(input))
        return r.finish()
    }

    // MARK: - Escapes

    static let specialChars: [String: String] = [
        "em": "—", "en": "–", "bu": "•", "co": "©", "rg": "®", "tm": "™", "lq": "“", "rq": "”", "oq": "‘",
        "cq": "’", "aq": "'", "dq": "\"", "ha": "^", "ti": "~", "dg": "†", "dd": "‡", "de": "°", "mu": "×",
        "+-": "±", "<=": "≤", ">=": "≥", "!=": "≠", "->": "→", "<-": "←", "<>": "↔", "sc": "§", "Fo": "«",
        "Fc": "»", "fo": "‹", "fc": "›", "ga": "`", "rs": "\\", "lB": "[", "rB": "]", "lC": "{", "rC": "}",
        "ba": "|", "br": "│", "pl": "+", "mi": "−", "eq": "=", "sl": "/", "fm": "′", "sd": "″", "hy": "‐",
        "ul": "_", "Do": "$", "at": "@", "sh": "#", "ss": "ß", "ps": "¶", "ct": "¢", "Po": "£", "Ye": "¥",
        "Eu": "€", "eu": "€", "aa": "´", "a\"": "˝", "ff": "ff", "fi": "fi", "fl": "fl", "OK": "✓", "pd": "∂",
        "if": "∞", "is": "∫", "sr": "√", "ca": "∩", "cu": "∪", "*a": "α", "*b": "β", "*g": "γ", "*d": "δ",
        "*e": "ε", "*l": "λ", "*m": "μ", "*p": "π", "*s": "σ", "*t": "τ", "*W": "Ω", "~~": "≈", "==": "≡",
        // l10n-scan: off (letters of roff escapes)
        ":a": "ä", ":o": "ö", ":u": "ü", ":A": "Ä", ":O": "Ö", ":U": "Ü", ",c": "ç", ",C": "Ç", "'e": "é",
        // l10n-scan: on
        "`e": "è", "^e": "ê", "'a": "á", "`a": "à", "~n": "ñ", "rq ": "”", "Bq": "„", "bq": "‚", "an": "-",
    ]
    static let strings: [String: String] = ["lq": "“", "rq": "”", "R": "®", "Tm": "™", "Lq": "“", "Rq": "”", "S": "", "Am": "&", "Ba": "|", "Ge": "≥", "Le": "≤", "Gt": ">", "Lt": "<", "Pi": "π", "Ne": "≠", "Pm": "±", "Na": "NaN", "If": "∞", "Ba ": "|"]

    enum Font { case roman, bold, italic, code }

    /// Converts one roff text line to HTML; `font` persists across lines.
    static func inline(_ s: String, font: inout Font, previous: inout Font) -> String {
        var out = ""
        var text = ""
        func flush() { if !text.isEmpty { out += HTMLText.escape(text); text = "" } }
        func open(_ f: Font) -> String {
            switch f { case .bold: return "<b>"; case .italic: return "<i>"; case .code: return "<code>"; case .roman: return "" }
        }
        func close(_ f: Font) -> String {
            switch f { case .bold: return "</b>"; case .italic: return "</i>"; case .code: return "</code>"; case .roman: return "" }
        }
        func setFont(_ f: Font) {
            flush()
            out += close(font)
            previous = font
            font = f
            out += open(font)
        }
        out += open(font)
        let chars = Array(s.unicodeScalars)
        var i = 0
        func readName() -> String {
            // after an escape letter: (xx, [name], or single char
            guard i < chars.count else { return "" }
            if chars[i] == "(" {
                let end = min(i + 3, chars.count)
                let name = String(String.UnicodeScalarView(chars[(i + 1)..<end]))
                i = end
                return name
            }
            if chars[i] == "[" {
                var j = i + 1
                while j < chars.count && chars[j] != "]" && j - i < 64 { j += 1 }
                let name = String(String.UnicodeScalarView(chars[(i + 1)..<min(j, chars.count)]))
                i = min(j + 1, chars.count)
                return name
            }
            let name = String(chars[i])
            i += 1
            return name
        }
        func skipDelimited() {
            guard i < chars.count else { return }
            let d = chars[i]
            var j = i + 1
            while j < chars.count && chars[j] != d && j - i < 400 { j += 1 }
            i = min(j + 1, chars.count)
        }
        while i < chars.count {
            let c = chars[i]
            guard c == "\\" else { text.unicodeScalars.append(c); i += 1; continue }
            i += 1
            guard i < chars.count else { break }
            let e = chars[i]
            i += 1
            switch e {
            case "f":
                let name = readName()
                switch name {
                case "B", "3", "CB": setFont(.bold)
                case "I", "2", "CI": setFont(.italic)
                case "R", "1", "": setFont(.roman)
                case "P": setFont(previous)
                case "C", "CW", "CR", "CO", "4": setFont(.code)
                default: setFont(.roman)
                }
            case "(", "[":
                i -= 1
                let name = readName()
                if name.hasPrefix("u"), name.count >= 5, let v = UInt32(name.dropFirst(), radix: 16), let u = Unicode.Scalar(v) {
                    text.unicodeScalars.append(u)
                } else if name.hasPrefix("char"), let v = UInt32(name.dropFirst(4)), let u = Unicode.Scalar(v) {
                    text.unicodeScalars.append(u)
                } else {
                    text += specialChars[name] ?? ""
                }
            case "*":
                let name = readName()
                text += strings[name] ?? ""
            case "-": text += "-"
            case "e", "\\": text += "\\"
            case "&", "|", "^", ")", ",", "/", "%", ":", "{", "}", "c", "d", "u", "r", "p", "a", "z", "!":
                break
            case " ", "~", "0": text += "\u{00A0}"
            case "t": text += "\t"
            case "'": text += "´"
            case "`": text += "`"
            case ".": text += "."
            case "\"", "#":
                i = chars.count // comment
            case "s":
                if i < chars.count, chars[i] == "+" || chars[i] == "-" { i += 1 }
                if i < chars.count, chars[i] == "(" { i = min(i + 3, chars.count) }
                else if i < chars.count, chars[i] == "[" || chars[i] == "'" { skipDelimitedBracket(chars, &i) }
                else { while i < chars.count, chars[i].properties.numericType != nil { i += 1 } }
            case "n", "g", "k", "F", "m", "M", "V", "Y", "$":
                if i < chars.count, chars[i] == "+" || chars[i] == "-" { i += 1 }
                _ = readName()
            case "N":
                if i < chars.count {
                    let d = chars[i]
                    var j = i + 1
                    var num = ""
                    while j < chars.count && chars[j] != d && num.count < 8 { num.unicodeScalars.append(chars[j]); j += 1 }
                    i = min(j + 1, chars.count)
                    if let v = UInt32(num), let u = Unicode.Scalar(v) { text.unicodeScalars.append(u) }
                }
            case "v", "h", "w", "l", "L", "o", "X", "D", "Z", "b", "x", "R", "A", "B", "C", "S", "H", "T", "W", "y", "O":
                skipDelimited()
            default:
                text.unicodeScalars.append(e)
            }
        }
        flush()
        out += close(font)
        return out
    }

    static func skipDelimitedBracket(_ chars: [Unicode.Scalar], _ i: inout Int) {
        let open = chars[i]
        let close: Unicode.Scalar = open == "[" ? "]" : open
        var j = i + 1
        while j < chars.count && chars[j] != close && j - i < 64 { j += 1 }
        i = min(j + 1, chars.count)
    }

    /// Splits request arguments: whitespace separated, "double quoted" allowed, `""` = `"`.
    static func arguments(_ s: Substring) -> [String] {
        var args: [String] = []
        var cur = ""
        var inQuote = false
        var hasToken = false
        var chars = Array(s)
        if chars.count > 4096 { chars = Array(chars.prefix(4096)) }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\" && i + 1 < chars.count {
                if chars[i + 1] == "\"" && !inQuote { break } // comment
                cur.append(c); cur.append(chars[i + 1]); i += 2; hasToken = true; continue
            }
            if inQuote {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { cur.append("\""); i += 2; continue }
                    // The closing quote ends the argument even without a space after it (mandoc):
                    // `.BR "libpng"(3),` is two arguments, `libpng` and `(3),`.
                    inQuote = false; i += 1
                    args.append(cur); cur = ""; hasToken = false
                    continue
                }
                cur.append(c); i += 1; continue
            }
            if c == "\"" && !hasToken { inQuote = true; hasToken = true; i += 1; continue }
            if c == " " || c == "\t" {
                if hasToken { args.append(cur); cur = ""; hasToken = false }
                i += 1; continue
            }
            cur.append(c); hasToken = true; i += 1
        }
        if hasToken { args.append(cur) }
        return args
    }

    // MARK: - Renderer

    struct Renderer {
        let language: String?
        var out = ""
        var page = ManPage()
        var font: Font = .roman
        var previousFont: Font = .roman
        var paragraphOpen = false
        var preformatted = false
        /// Open `.RS`/`Bd` blocks; true when the block is nested in a `<dl>` item (`<dd>`, not `<div>`).
        var indents: [Bool] = []
        var dlOpen = false
        var termPending = false     // .TP: next text line is the term
        var ddOpen = false
        var currentSection = ""
        var nameBuffer = ""
        var synopsisLines: [String] = []
        var listStack: [String] = [] // mdoc lists: "ul", "ol", "dl"
        var itemOpen: [Bool] = []
        var mdocName = ""
        var conditionalSkip = false
        var lastIeTaken = true
        var conditions = 0          // conditions around the current line, on the line itself
        var skipDepth = 0           // inside \{ ... \} of a false conditional
        var ignoreUntilDots = false // .de / .ig blocks
        var lines = 0
        var redirect = ""           // .so target
        var reference: [(field: String, html: String)]? // open .Rs block

        init(language: String?) { self.language = language }

        mutating func finish() -> ManPage {
            closeAll()
            if out.isEmpty && !redirect.isEmpty {
                out = "<p>→ <code>\(HTMLText.escape(redirect))</code></p>\n"
                nameBuffer = "→ " + redirect
            }
            var p = page
            p.html = out
            p.nameLine = nameBuffer.isEmpty ? nil : HTMLText.collapseWhitespace(nameBuffer)
            p.synopsis = Array(synopsisLines.prefix(8))
            return p
        }

        // Text capture for NAME/SYNOPSIS (plain text without tags).
        mutating func capture(_ plain: String, continuing: Bool = false) {
            let section = currentSection.uppercased()
            // l10n-scan: off (a section name in Turkish manual pages)
            if section == "NAME" || section == "İSİM" { nameBuffer += plain + " " }
            // l10n-scan: on
            else if section == "SYNOPSIS" && synopsisLines.count < 16 {
                let t = HTMLText.collapseWhitespace(plain)
                if t.isEmpty { return }
                if continuing, let last = synopsisLines.popLast() {
                    synopsisLines.append(HTMLText.clip(last + " " + t, 200))
                } else {
                    synopsisLines.append(t)
                }
            }
        }

        static func plain(_ html: String) -> String {
            HTMLSanitizer.decodeEntities(html.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression))
        }

        mutating func text(_ html: String) {
            if preformatted {
                out += html + "\n"
                capture(Renderer.plain(html))
                return
            }
            if termPending {
                out += "<dt>\(html)</dt>"
                termPending = false
                capture(Renderer.plain(html))
                return
            }
            let continuing = paragraphOpen
            if dlOpen && !ddOpen {
                out += "<dd>"
                ddOpen = true
                paragraphOpen = true
            } else if !paragraphOpen {
                out += "<p>"
                paragraphOpen = true
            } else {
                out += "\n"
            }
            out += html
            capture(Renderer.plain(html), continuing: continuing)
        }

        mutating func closeParagraph() {
            if preformatted { return }
            if ddOpen { out += "</dd>\n"; ddOpen = false; paragraphOpen = false }
            if paragraphOpen { out += "</p>\n"; paragraphOpen = false }
        }

        mutating func closeDL() {
            closeParagraph()
            if termPending { out += "<dt></dt>"; termPending = false }
            if dlOpen { out += "</dl>\n"; dlOpen = false }
        }

        /// Writes a bibliography entry: authors first, then the other fields in source order.
        mutating func closeReference() {
            guard let fields = reference else { return }
            reference = nil
            let authors = fields.filter { $0.field == "%A" }.map(\.html)
            var parts = fields.filter { $0.field != "%A" }.map(\.html)
            if authors.count > 1 { parts.insert(authors.dropLast().joined(separator: ", ") + " and " + authors[authors.count - 1], at: 0) }
            else if let author = authors.first { parts.insert(author, at: 0) }
            if !parts.isEmpty { text(parts.joined(separator: ", ") + ".") }
        }

        mutating func closeAll() {
            closeReference()
            if preformatted { out += "</pre>\n"; preformatted = false }
            closeDL()
            closeParagraph()
            while !listStack.isEmpty { closeList() }
            while !indents.isEmpty { closeIndent() }
            closeDL()
        }

        /// Indented block; inside a `.TP`/`.IP` list it continues that item.
        mutating func openIndent() {
            closeParagraph()
            if termPending { out += "<dt></dt>"; termPending = false }
            indents.append(dlOpen)
            out += dlOpen ? "<dd>\n" : "<div class=\"indent\">\n"
            dlOpen = false
        }

        mutating func closeIndent() {
            closeDL()
            guard let nested = indents.popLast() else { return }
            out += nested ? "</dd>\n" : "</div>\n"
            dlOpen = nested
        }

        mutating func closeList() {
            closeParagraph()
            guard let kind = listStack.popLast() else { return }
            if itemOpen.popLast() == true { out += kind == "dl" ? "</dd>\n" : "</li>\n" }
            out += "</\(kind)>\n"
        }

        mutating func inline(_ s: String) -> String {
            ManPage.inline(s, font: &font, previous: &previousFont)
        }

        /// A font macro (`.B`, `.BR`, ...): each argument starts in its font, as groff's `\f[B]arg\f[R]...`,
        /// and font changes inside an argument (`"\-h\fP, \fB\-?"`) stay inside the macro, as in
        /// groff (`.ft R` at the end) and mandoc; they never leak into the following lines.
        mutating func fontMacro(_ pieces: [(Font, String)]) -> String {
            var roff = ""
            for (f, text) in pieces {
                switch f {
                case .bold: roff += "\\fB"
                case .italic: roff += "\\fI"
                case .code: roff += "\\f(CW"
                case .roman: roff += "\\fR"
                }
                roff += text
            }
            var scoped: Font = .roman
            var previous: Font = .roman
            return ManPage.inline(roff, font: &scoped, previous: &previous)
        }

        mutating func run(_ input: String) {
            var physical = input.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if physical.count > 200_000 { physical = Array(physical.prefix(200_000)) }
            // Join continuation lines ending in a single backslash.
            var logical: [String] = []
            var acc = ""
            for l in physical {
                if l.hasSuffix("\\") && !l.hasSuffix("\\\\") { acc += String(l.dropLast()); continue }
                logical.append(acc + l)
                acc = ""
            }
            if !acc.isEmpty { logical.append(acc) }
            for line in logical { process(line) }
        }

        mutating func process(_ rawLine: String) {
            lines += 1
            var line = rawLine
            if ignoreUntilDots {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("..") { ignoreUntilDots = false }
                return
            }
            if skipDepth > 0 {
                if line.contains("\\}") { skipDepth -= 1 }
                if line.contains("\\{") { skipDepth += 1 }
                return
            }
            line = line.replacingOccurrences(of: "\\}", with: "")
            if line.hasPrefix(".\\\"") || line.hasPrefix("'\\\"") || line.hasPrefix(".\\#") { return }
            if line.hasPrefix(".") || line.hasPrefix("'") {
                request(String(line.dropFirst()))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if preformatted { out += "\n" } else { closeParagraph() }
            } else {
                if line.hasPrefix(" ") && !preformatted && (paragraphOpen || ddOpen) { out += "<br>" }
                text(inline(line))
            }
        }

        mutating func request(_ body: String) {
            let trimmed = body.drop(while: { $0 == " " || $0 == "\t" })
            let name = String(trimmed.prefix(while: { !$0.isWhitespace }))
            let rest = trimmed.dropFirst(name.count)
            if name.isEmpty { return }
            // The text of a condition is a line of its own, often another request (`.if n .if t .br`).
            if name == "if" || name == "ie" || name == "el" { conditional(name, rest: rest); return }
            let args = ManPage.arguments(rest)
            if name.hasPrefix("%") || name.count >= 2 && name.first!.isUppercase && name.dropFirst().first!.isLowercase {
                if mdoc(name, args: args, rest: rest) { return }
            }
            man(name, args: args, rest: rest)
        }

        // MARK: man(7)

        mutating func man(_ name: String, args: [String], rest: Substring) {
            switch name {
            case "TH":
                page.title = args.count > 0 ? ManPage.plainInline(args[0]) : ""
                page.section = args.count > 1 ? ManPage.plainInline(args[1]) : ""
                page.date = args.count > 2 ? ManPage.plainInline(args[2]) : ""
                page.source = args.count > 3 ? ManPage.plainInline(args[3]) : ""
                page.manual = args.count > 4 ? ManPage.plainInline(args[4]) : ""
            case "SH", "SS", "Sh", "Ss":
                closeAll()
                font = .roman // groff and mandoc reset the font at every heading and paragraph
                let title = args.isEmpty ? "" : args.map { inline($0) }.joined(separator: " ")
                font = .roman
                let level = (name == "SH" || name == "Sh") ? 2 : 3
                if level == 2 { currentSection = ManPage.Renderer.plain(title).trimmingCharacters(in: .whitespaces) }
                out += "<h\(level)>\(title)</h\(level)>\n"
            case "PP", "LP", "P", "Pp", "Lp", "HP", "sp", "ne":
                if name == "sp" && preformatted { out += "\n"; return }
                if name == "ne" { return }
                if name != "sp" { font = .roman }
                closeDL()
                closeParagraph()
            case "TP", "TQ":
                font = .roman
                closeParagraph()
                if !dlOpen { out += "<dl>\n"; dlOpen = true }
                termPending = true
            case "IP":
                font = .roman
                closeParagraph()
                let tag = args.first.map { inline($0) } ?? ""
                if !dlOpen { out += "<dl>\n"; dlOpen = true }
                out += "<dt>\(tag)</dt>"
            case "RS":
                openIndent()
            case "RE":
                closeIndent()
            case "B", "I", "SB", "SM", "CW", "BX":
                let content = args.isEmpty ? "" : args.joined(separator: " ")
                let f: Font
                switch name {
                case "B", "SB", "BX": f = .bold
                case "I": f = .italic
                case "CW": f = .code
                default: f = font
                }
                if !content.isEmpty { text(fontMacro([(f, content)])) }
            case "BR", "BI", "IB", "IR", "RB", "RI":
                let fonts = Array(name).map { $0 == "B" ? Font.bold : $0 == "I" ? Font.italic : Font.roman }
                let html = fontMacro(args.enumerated().map { (fonts[$0.offset % 2], $0.element) })
                if !html.isEmpty { text(html) }
            case "nf", "EX", "Vb", "Bd":
                closeDL()
                closeParagraph()
                if !preformatted { out += "<pre>"; preformatted = true }
            case "fi", "EE", "Ve", "Ed":
                if preformatted { out += "</pre>\n"; preformatted = false }
            case "br":
                if preformatted { return }
                if paragraphOpen || ddOpen { out += "<br>" }
            case "UR", "MT":
                if let url = args.first { text("<span class=\"url\">\(HTMLText.escape(ManPage.plainInline(url)))</span>") }
            case "UE", "ME":
                break
            case "SY":
                closeParagraph()
                text("<b>\(inline(args.joined(separator: " ")))</b>")
            case "OP":
                text("[<b>\(inline(args.first ?? ""))</b>\(args.count > 1 ? " <i>\(inline(args[1]))</i>" : "")]")
            case "YS":
                closeParagraph()
            case "ft":
                switch args.first ?? "R" {
                case "B", "3": font = .bold
                case "I", "2": font = .italic
                case "C", "CW", "CR": font = .code
                case "P": font = previousFont
                default: font = .roman
                }
            case "de", "de1", "am", "ig", "am1", "dei":
                ignoreUntilDots = true
            case "TS":
                closeDL(); closeParagraph()
                if !preformatted { out += "<pre class=\"tbl\">"; preformatted = true }
            case "TE":
                if preformatted { out += "</pre>\n"; preformatted = false }
            case "so":
                // Never followed (file access); a page that is only a redirect names its target.
                if redirect.isEmpty { redirect = ManPage.plainInline(args.first ?? "") }
            case "EQ", "EN", "mso", "nr", "ds", "ds1", "as", "rm", "rn", "tr", "ad", "na", "hy", "nh", "in", "ti", "ll", "lt",
                 "pl", "po", "ta", "ns", "rs", "PD", "IX", "UC", "AT", "DT", "hw", "cc", "c2", "ec", "eo", "lf", "ss", "cs",
                 "bp", "pc", "ps", "vs", "fam", "ev", "di", "da", "wh", "ch", "it", "nx", "pso", "tm", "ab", "ex", "cu", "ul", "cf",
                 "mk", "rt", "sv", "os", "lc", "fc", "mc", "nm", "nn", "pn", "c.":
                break
            default:
                // Unknown macro with arguments: show its arguments as text (better than losing them).
                if !args.isEmpty && name.count <= 3 && name.allSatisfy({ $0.isLetter }) { text(inline(args.joined(separator: " "))) }
            }
        }

        static let maxConditions = 32

        mutating func conditional(_ name: String, rest: Substring) {
            var r = rest.drop(while: { $0 == " " })
            var take: Bool
            if name == "el" {
                take = !lastIeTaken
            } else {
                var cond = r.prefix(while: { !$0.isWhitespace })
                r = r.dropFirst(cond.count).drop(while: { $0 == " " })
                var negate = false
                if cond.hasPrefix("!") { negate = true; cond = cond.dropFirst() }
                take = cond == "n" // nroff mode; troff, \n(.g etc. are false
                if negate { take.toggle() }
                if name == "ie" { lastIeTaken = take }
            }
            var body = String(r)
            let opensBlock = body.hasPrefix("\\{")
            if opensBlock { body = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            if take {
                // Pages nest two or three; beyond the limit the rest of the line is left out.
                guard !body.isEmpty, conditions < Renderer.maxConditions else { return }
                conditions += 1
                process(body)
                conditions -= 1
            } else if opensBlock && !body.contains("\\}") {
                skipDepth += 1
            }
        }

        // MARK: mdoc(7)

        /// Returns false when `name` is not an mdoc block macro (then man() handles it).
        mutating func mdoc(_ name: String, args: [String], rest: Substring) -> Bool {
            switch name {
            case "Dd":
                page.date = args.joined(separator: " ").replacingOccurrences(of: "$Mdocdate: ", with: "").replacingOccurrences(of: " $", with: "")
            case "Dt":
                page.title = args.first ?? ""
                page.section = args.count > 1 ? args[1] : ""
                page.manual = args.count > 2 && args[2].contains(" ") ? args[2] : ManPage.manualNames[String(page.section.prefix(1))] ?? ""
            case "Os":
                page.source = args.joined(separator: " ")
            case "Sh", "Ss":
                man(name, args: args, rest: rest)
            case "Pp", "Lp":
                closeParagraph()
            case "Nd":
                text("— " + mdocInline(args[...]))
            case "Bl":
                closeParagraph()
                let kind = args.contains("-enum") ? "ol" : (args.contains("-bullet") || args.contains("-dash") || args.contains("-hyphen") || args.contains("-item")) ? "ul" : "dl"
                listStack.append(kind)
                itemOpen.append(false)
                out += "<\(kind)>\n"
            case "It":
                guard let kind = listStack.last else { text(mdocInline(args[...])); return true }
                closeParagraph()
                if itemOpen.last == true { out += kind == "dl" ? "</dd>\n" : "</li>\n" }
                if kind == "dl" {
                    out += "<dt>\(mdocInline(args[...]))</dt><dd>"
                } else {
                    out += "<li>"
                    if !args.isEmpty { out += mdocInline(args[...]) }
                }
                itemOpen[itemOpen.count - 1] = true
            case "El":
                closeList()
            case "Bd":
                closeParagraph()
                if args.contains("-literal") || args.contains("-unfilled") {
                    if !preformatted { out += "<pre>"; preformatted = true }
                } else {
                    openIndent()
                }
            case "Ed":
                if preformatted { out += "</pre>\n"; preformatted = false }
                else { closeIndent() }
            case "D1", "Dl":
                closeParagraph()
                let content = name == "Dl" ? "<code>\(mdocInline(args[...]))</code>" : mdocInline(args[...])
                out += "<div class=\"indent\">\(content)</div>\n"
                capture(Renderer.plain(content))
            case "Nm" where currentSection.uppercased() == "SYNOPSIS":
                closeParagraph()
                text(mdocInline(([name] + args)[...]))
            case "Rs":
                closeReference()
                if currentSection.uppercased() == "SEE ALSO" { closeParagraph() }
                reference = []
            case "Re":
                closeReference()
            case _ where name.hasPrefix("%"):
                let html = mdocInline(args[...])
                if html.isEmpty { break }
                let styled = ["%B", "%I", "%J", "%T"].contains(name) ? "<i>\(html)</i>" : html
                if reference != nil { reference!.append((name, styled)) } else { text(styled) }
            case "Bf", "Ef", "Bk", "Ek":
                break
            default:
                if ManPage.callable.contains(name) {
                    let html = mdocInline(([name] + args)[...])
                    if !html.isEmpty { text(html) }
                    return true
                }
                return false
            }
            return true
        }

        static let enclosures: [String: (String, String)] = [
            "Op": ("[", "]"), "Dq": ("“", "”"), "Qq": ("\"", "\""), "Sq": ("‘", "’"), "Pq": ("(", ")"),
            "Bq": ("[", "]"), "Brq": ("{", "}"), "Aq": ("⟨", "⟩"), "Ql": ("‘", "’"),
        ]
        static let openers: [String: String] = ["Oo": "[", "Do": "“", "Qo": "\"", "So": "‘", "Po": "(", "Bo": "[", "Bro": "{", "Ao": "⟨"]
        static let closers: [String: String] = ["Oc": "]", "Dc": "”", "Qc": "\"", "Sc": "’", "Pc": ")", "Bc": "]", "Brc": "}", "Ac": "⟩"]
        static let closingPunct: Set<String> = [".", ",", ";", ":", ")", "]", "?", "!", "}"]
        static let openingPunct: Set<String> = ["(", "["]

        /// Inline mdoc: callable macros and their arguments to HTML.
        mutating func mdocInline(_ tokens: ArraySlice<String>, depth: Int = 0) -> String {
            var out = ""
            var noSpace = true
            var i = tokens.startIndex
            func append(_ piece: String, isPunct: Bool = false, opening: Bool = false) {
                if !noSpace && !isPunct && !out.isEmpty { out += " " }
                out += piece
                noSpace = opening
            }
            while i < tokens.endIndex {
                let t = tokens[i]
                if depth < 8, let (o, c) = Renderer.enclosures[t] {
                    let inner = mdocInline(tokens[(i + 1)...], depth: depth + 1)
                    // Trailing punctuation stays outside the enclosure.
                    var core = inner
                    var tail = ""
                    while let last = core.last, Renderer.closingPunct.contains(String(last)), last != ")" && last != "]" {
                        tail = String(last) + tail
                        core.removeLast()
                    }
                    append(o + core.trimmingCharacters(in: .whitespaces) + c + tail)
                    return out
                }
                if let o = Renderer.openers[t] { append(o, opening: true); i += 1; continue }
                if let c = Renderer.closers[t] { out += c; noSpace = false; i += 1; continue }
                if Renderer.closingPunct.contains(t) { out += HTMLText.escape(t); noSpace = false; i += 1; continue }
                if Renderer.openingPunct.contains(t) { append(HTMLText.escape(t), opening: true); i += 1; continue }
                if t == "Ns" { noSpace = true; i += 1; continue }
                if t == "Ap" { out += "'"; noSpace = true; i += 1; continue }
                if t == "Ta" { out += " "; noSpace = true; i += 1; continue }
                if t == "Pf" {
                    if i + 1 < tokens.endIndex { append(inline(tokens[i + 1])); noSpace = true; i += 2 } else { i += 1 }
                    continue
                }
                if ManPage.callable.contains(t) {
                    // Collect plain arguments up to the next macro or punctuation.
                    var j = i + 1
                    var argsList: [String] = []
                    while j < tokens.endIndex, !ManPage.callable.contains(tokens[j]), Renderer.enclosures[tokens[j]] == nil,
                          Renderer.openers[tokens[j]] == nil, Renderer.closers[tokens[j]] == nil,
                          !Renderer.closingPunct.contains(tokens[j]), !["Ns", "Ap", "Ta", "Pf"].contains(tokens[j]) {
                        argsList.append(tokens[j]); j += 1
                    }
                    append(styled(t, argsList))
                    i = j
                    continue
                }
                append(inline(t))
                i += 1
            }
            return out
        }

        mutating func styled(_ macro: String, _ args: [String]) -> String {
            let text = args.map { inline($0) }.joined(separator: " ")
            switch macro {
            case "Nm":
                if mdocName.isEmpty, !args.isEmpty { mdocName = args.joined(separator: " ") }
                return "<b>\(args.isEmpty ? HTMLText.escape(mdocName) : text)</b>"
            case "Fl":
                if args.isEmpty { return "<b>-</b>" }
                return args.map { "<b>-\(inline($0))</b>" }.joined(separator: " ")
            case "Cm", "Sy", "Ic", "Fd", "In", "Cd":
                return macro == "In" ? "<b>&lt;\(text)&gt;</b>" : "<b>\(text)</b>"
            case "Ar":
                return "<i>\(args.isEmpty ? "file …" : text)</i>"
            case "Em", "Pa", "Va", "Fa", "Ft", "Ev", "Dv", "Er", "Ad", "Sx", "Tn", "Ms", "Lb", "An", "Mt", "Lk", "Ot":
                return macro == "Ev" || macro == "Dv" || macro == "Er" ? "<code>\(text)</code>" : "<i>\(text)</i>"
            case "Li":
                return "<code>\(text)</code>"
            case "Xr":
                guard let first = args.first else { return "" }
                return "<b>\(inline(first))</b>" + (args.count > 1 ? "(\(inline(args[1])))" : "")
            case "Fn", "Fo":
                guard let fn = args.first else { return "" }
                let params = args.dropFirst().map { "<i>\(inline($0))</i>" }.joined(separator: ", ")
                return "<b>\(inline(fn))</b>(\(params))"
            case "Fc":
                return ")"
            case "No":
                return text
            case "Bx", "Ox", "Nx", "Fx", "Dx", "Bsx", "Ux", "At":
                let names = ["Bx": "BSD", "Ox": "OpenBSD", "Nx": "NetBSD", "Fx": "FreeBSD", "Dx": "DragonFly", "Bsx": "BSD/OS", "Ux": "UNIX", "At": "AT&T UNIX"]
                return HTMLText.escape(names[macro] ?? "") + (args.isEmpty ? "" : " " + text)
            case "St":
                return HTMLText.escape(args.first.map { ManPage.standards[$0] ?? $0 } ?? "")
            case "Rv":
                return HTMLText.escape("The function returns the value 0 if successful; otherwise the value -1 is returned and errno is set.")
            case "Ex":
                return HTMLText.escape("The utility exits 0 on success, and >0 if an error occurs.")
            default:
                return text
            }
        }
    }

    static let callable: Set<String> = [
        "Ad", "An", "Ap", "Ar", "At", "Bsx", "Bx", "Cd", "Cm", "Dv", "Dx", "Em", "Er", "Ev", "Ex", "Fa", "Fc", "Fd",
        "Fl", "Fn", "Fo", "Ft", "Fx", "Ic", "In", "Lb", "Li", "Lk", "Ms", "Mt", "Nm", "No", "Ns", "Nx", "Ot", "Ox",
        "Pa", "Pf", "Rv", "St", "Sx", "Sy", "Ta", "Tn", "Ux", "Va", "Xr", "Op", "Dq", "Qq", "Sq", "Pq", "Bq", "Brq",
        "Aq", "Ql", "Oo", "Oc", "Do", "Dc", "Qo", "Qc", "So", "Sc", "Po", "Pc", "Bo", "Bc", "Bro", "Brc", "Ao", "Ac",
    ]
    static let standards: [String: String] = [
        "-p1003.1": "IEEE Std 1003.1 (“POSIX.1”)", "-p1003.1-2008": "IEEE Std 1003.1-2008 (“POSIX.1”)",
        "-p1003.2": "IEEE Std 1003.2 (“POSIX.2”)", "-isoC": "ISO/IEC 9899:1990 (“ISO C90”)",
        "-isoC-99": "ISO/IEC 9899:1999 (“ISO C99”)", "-susv2": "Version 2 of the Single UNIX Specification (“SUSv2”)",
        "-susv3": "Version 3 of the Single UNIX Specification (“SUSv3”)", "-xpg4.2": "X/Open Portability Guide Issue 4, Version 2 (“XPG4.2”)",
    ]

    /// Manual names mdoc(7) prints for each section.
    static let manualNames = [
        "1": "General Commands Manual", "2": "System Calls Manual", "3": "Library Functions Manual", "4": "Kernel Interfaces Manual",
        "5": "File Formats Manual", "6": "Games Manual", "7": "Miscellaneous Information Manual", "8": "System Manager’s Manual",
        "9": "Kernel Developer’s Manual",
    ]

    /// Plain text of a roff string (escapes resolved, fonts dropped).
    static func plainInline(_ s: String) -> String {
        var f = Font.roman, p = Font.roman
        return Renderer.plain(inline(s, font: &f, previous: &p))
    }

    // MARK: - Page

    /// Full HTML body with the header line.
    public func bodyHTML(language: String?) -> String {
        let titleText = title.isEmpty ? MDStrings.text(.manualPage, language: language) : "\(title)(\(section))"
        let head = "<div class=\"man-head\"><span>\(HTMLText.escape(titleText))</span><span>\(HTMLText.escape(manual))</span><span>\(HTMLText.escape(titleText))</span></div>\n"
        let foot = (date.isEmpty && source.isEmpty) ? "" : "<div class=\"man-head\"><span>\(HTMLText.escape(source))</span><span>\(HTMLText.escape(date))</span><span></span></div>\n"
        return head + html + foot
    }
}
