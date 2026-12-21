import Foundation
import SecretSniff

/// Jupyter notebook (nbformat 4, basic nbformat 3) model and HTML rendering.
public struct Notebook {
    public enum CellType: String { case markdown, code, raw }

    public enum Output {
        case stream(name: String, text: String)
        /// mime type -> value (String; images are base64).
        case data(bundle: [String: String], executionCount: Int?)
        case error(name: String, value: String, traceback: [String])
    }

    public struct Cell {
        public var type: CellType
        public var source: String
        public var executionCount: Int?
        public var outputs: [Output]
        /// attachment name -> data: URI
        public var attachments: [String: String]
    }

    public var nbformat: Int
    public var language: String
    public var kernelName: String?
    public var cells: [Cell]

    public enum ParseError: Error { case notJSON, notNotebook }

    static let maxCells = 10_000
    static let maxOutputsPerCell = 200

    // MARK: Parsing

    /// Cell sources and text outputs with credentials hidden (`TextMasking`): code cells and rich
    /// outputs get the source-code rules (token formats, URL passwords, string literals given to
    /// a sensitive name: `os.environ["OPENAI_API_KEY"] = "…"`); markdown cells the Markdown rules
    /// (front matter, fenced code by its language, `Password: …` prose, table cells); printed
    /// output and error tracebacks the plain-text rules (also `NAME=value`). Images stay as they are.
    public func masked() -> Notebook {
        func mask(_ text: String, _ language: String) -> String {
            TextMasking.mask(text, fileName: "", languageID: language)?.text ?? text
        }
        var copy = self
        for i in copy.cells.indices {
            let cell = copy.cells[i]
            copy.cells[i].source = mask(cell.source, cell.type == .code ? "code" : "markdown")
            copy.cells[i].outputs = cell.outputs.map { output in
                switch output {
                case .stream(let name, let text):
                    return .stream(name: name, text: mask(text, "plaintext"))
                case .data(let bundle, let count):
                    var shown = bundle
                    for (mime, value) in bundle where mime.hasPrefix("text/") || mime.contains("json") || mime.contains("javascript") {
                        shown[mime] = mask(value, mime == "text/plain" ? "plaintext" : "code")
                    }
                    return .data(bundle: shown, executionCount: count)
                case .error(let name, let value, let traceback):
                    return .error(name: name, value: mask(value, "plaintext"), traceback: traceback.map { mask($0, "plaintext") })
                }
            }
        }
        return copy
    }

    public static func parse(_ data: Data) throws -> Notebook {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let root = obj as? [String: Any] else { throw ParseError.notJSON }
        let nbformat = (root["nbformat"] as? Int) ?? 4
        let meta = root["metadata"] as? [String: Any] ?? [:]
        let kernelspec = meta["kernelspec"] as? [String: Any]
        let langInfo = meta["language_info"] as? [String: Any]
        let language = (kernelspec?["language"] as? String) ?? (langInfo?["name"] as? String)
            ?? (meta["language"] as? String) ?? "python"
        var cells: [Cell] = []
        if let list = root["cells"] as? [Any] {
            for case let c as [String: Any] in list.prefix(maxCells) { if let cell = cellV4(c) { cells.append(cell) } }
        } else if let sheets = root["worksheets"] as? [Any], let sheet = sheets.first as? [String: Any],
                  let list = sheet["cells"] as? [Any] {
            for case let c as [String: Any] in list.prefix(maxCells) { if let cell = cellV3(c) { cells.append(cell) } }
        } else {
            throw ParseError.notNotebook
        }
        return Notebook(nbformat: nbformat, language: language.lowercased(),
                        kernelName: kernelspec?["display_name"] as? String, cells: cells)
    }

    /// `source` is a string or a list of strings.
    static func multiline(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let a = v as? [Any] { return a.compactMap { $0 as? String }.joined() }
        return ""
    }

    static func cellV4(_ c: [String: Any]) -> Cell? {
        guard let typeName = c["cell_type"] as? String else { return nil }
        let type = CellType(rawValue: typeName) ?? .raw
        var outputs: [Output] = []
        for case let o as [String: Any] in (c["outputs"] as? [Any] ?? []).prefix(maxOutputsPerCell) {
            switch o["output_type"] as? String {
            case "stream":
                outputs.append(.stream(name: o["name"] as? String ?? "stdout", text: multiline(o["text"])))
            case "execute_result", "display_data", "update_display_data":
                var bundle: [String: String] = [:]
                for (k, v) in o["data"] as? [String: Any] ?? [:] {
                    if let s = v as? String { bundle[k] = s }
                    else if let a = v as? [Any] { bundle[k] = a.compactMap { $0 as? String }.joined() }
                    else if JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys]) {
                        bundle[k] = String(decoding: d, as: UTF8.self)
                    }
                }
                outputs.append(.data(bundle: bundle, executionCount: o["execution_count"] as? Int))
            case "error":
                outputs.append(.error(name: o["ename"] as? String ?? "Error", value: o["evalue"] as? String ?? "",
                                      traceback: (o["traceback"] as? [Any] ?? []).compactMap { $0 as? String }))
            default:
                break
            }
        }
        var attachments: [String: String] = [:]
        for (name, v) in c["attachments"] as? [String: Any] ?? [:] {
            guard let mimes = v as? [String: Any] else { continue }
            for mime in ["image/png", "image/jpeg", "image/gif", "image/svg+xml", "image/webp"] {
                if let b64 = multilineOrString(mimes[mime]) {
                    attachments[name] = "data:\(mime);base64,\(compactBase64(b64, mime: mime))"
                    break
                }
            }
        }
        return Cell(type: type, source: multiline(c["source"]), executionCount: c["execution_count"] as? Int,
                    outputs: outputs, attachments: attachments)
    }

    static func multilineOrString(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let a = v as? [Any] { return a.compactMap { $0 as? String }.joined() }
        return nil
    }

    /// SVG data is plain text in notebooks; images are base64 (possibly with newlines).
    static func compactBase64(_ s: String, mime: String) -> String {
        if mime == "image/svg+xml" { return Data(s.utf8).base64EncodedString() }
        return s.filter { !$0.isWhitespace }
    }

    static func cellV3(_ c: [String: Any]) -> Cell? {
        guard let typeName = c["cell_type"] as? String else { return nil }
        switch typeName {
        case "heading":
            let level = max(1, min(6, c["level"] as? Int ?? 1))
            return Cell(type: .markdown, source: String(repeating: "#", count: level) + " " + multiline(c["source"]),
                        executionCount: nil, outputs: [], attachments: [:])
        case "markdown":
            return Cell(type: .markdown, source: multiline(c["source"]), executionCount: nil, outputs: [], attachments: [:])
        case "code":
            var outputs: [Output] = []
            for case let o as [String: Any] in (c["outputs"] as? [Any] ?? []).prefix(maxOutputsPerCell) {
                switch o["output_type"] as? String {
                case "stream":
                    outputs.append(.stream(name: o["stream"] as? String ?? "stdout", text: multiline(o["text"])))
                case "pyerr":
                    outputs.append(.error(name: o["ename"] as? String ?? "Error", value: o["evalue"] as? String ?? "",
                                          traceback: (o["traceback"] as? [Any] ?? []).compactMap { $0 as? String }))
                default:
                    var bundle: [String: String] = [:]
                    let map = ["png": "image/png", "jpeg": "image/jpeg", "svg": "image/svg+xml", "html": "text/html",
                               "latex": "text/latex", "text": "text/plain", "json": "application/json"]
                    for (k, mime) in map { if let v = multilineOrString(o[k]) { bundle[mime] = v } }
                    if !bundle.isEmpty { outputs.append(.data(bundle: bundle, executionCount: o["prompt_number"] as? Int)) }
                }
            }
            return Cell(type: .code, source: multiline(c["input"]), executionCount: c["prompt_number"] as? Int,
                        outputs: outputs, attachments: [:])
        default:
            return Cell(type: .raw, source: multiline(c["source"]), executionCount: nil, outputs: [], attachments: [:])
        }
    }

    // MARK: Queries

    /// Base64 data and mime type of the first image output (thumbnails).
    public var firstImage: (mime: String, base64: String)? {
        for cell in cells {
            for output in cell.outputs {
                guard case .data(let bundle, _) = output else { continue }
                for mime in ["image/png", "image/jpeg"] {
                    if let b64 = bundle[mime] { return (mime, b64.filter { !$0.isWhitespace }) }
                }
            }
        }
        return nil
    }

    /// Title: first Markdown heading.
    public var title: String? {
        for cell in cells where cell.type == .markdown {
            for line in cell.source.split(separator: "\n") where line.hasPrefix("#") {
                let t = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { return t }
            }
        }
        return nil
    }

    // MARK: HTML

    /// Caps for embedded data (memory and page size).
    static let maxImageBytesTotal = 48 * 1024 * 1024
    static let maxTextOutput = 200 * 1024

    public func html(language uiLanguage: String? = nil) -> (body: String, hasMath: Bool, hasMermaid: Bool) {
        var out = ""
        var hasMath = false, hasMermaid = false
        var imageBudget = Notebook.maxImageBytesTotal
        let kernel = kernelName ?? language.capitalized
        out += "<div class=\"nb-header\">\(HTMLText.escape(MDStrings.text(.notebook, language: uiLanguage))) · \(HTMLText.escape(kernel)) · \(HTMLText.escape(MDStrings.format(.cellsCount, cells.count, language: uiLanguage)))</div>\n"
        let codeLabel = CodeColoring.label(fromInfo: language)
        for cell in cells {
            switch cell.type {
            case .markdown:
                var options = MarkdownOptions()
                options.frontmatter = false
                options.attachments = cell.attachments
                options.language = uiLanguage
                let doc = MarkdownHTML.document(cell.source, options: options)
                hasMath = hasMath || doc.hasMath
                hasMermaid = hasMermaid || doc.hasMermaid
                out += "<div class=\"cell markdown\"><div class=\"prompt\"></div><div class=\"content\">\(doc.html)</div></div>\n"
            case .raw:
                out += "<div class=\"cell raw\"><div class=\"prompt\"></div><div class=\"content\"><pre><code>\(HTMLText.escape(cell.source))</code></pre></div></div>\n"
            case .code:
                let n = cell.executionCount.map(String.init) ?? " "
                out += "<div class=\"cell code\"><div class=\"prompt\">In [\(n)]:</div><div class=\"content\"><pre class=\"code\" data-lang=\"\(HTMLText.escape(codeLabel))\"><code>\(CodeColoring.html(code: cell.source, label: codeLabel))</code></pre></div></div>\n"
                if cell.outputs.isEmpty { continue }
                var outputHTML = ""
                var outCount: Int?
                for output in cell.outputs {
                    let (h, math, count) = Notebook.outputHTML(output, imageBudget: &imageBudget, language: uiLanguage)
                    outputHTML += h
                    hasMath = hasMath || math
                    if outCount == nil { outCount = count }
                }
                let prompt = outCount.map { "Out[\($0)]:" } ?? ""
                out += "<div class=\"cell outputs\"><div class=\"prompt out\">\(prompt)</div><div class=\"content\">\(outputHTML)</div></div>\n"
            }
        }
        return (out, hasMath, hasMermaid)
    }

    static func clipped(_ text: String, language: String?) -> String {
        if text.utf8.count <= maxTextOutput { return text }
        return String(text.prefix(maxTextOutput)) + "\n… " + MDStrings.text(.outputOmitted, language: language)
    }

    static func outputHTML(_ output: Output, imageBudget: inout Int, language: String?) -> (String, Bool, Int?) {
        switch output {
        case .stream(let name, let text):
            let cls = name == "stderr" ? "output stderr" : "output stream"
            return ("<div class=\"\(cls)\"><pre>\(HTMLText.ansiToHTML(clipped(text, language: language)))</pre></div>", false, nil)
        case .error(let name, let value, let traceback):
            let body = traceback.isEmpty ? "\(name): \(value)" : traceback.joined(separator: "\n")
            return ("<div class=\"output error\"><pre>\(HTMLText.ansiToHTML(clipped(body, language: language)))</pre></div>", false, nil)
        case .data(let bundle, let count):
            for mime in ["image/png", "image/jpeg", "image/gif"] {
                if let b64 = bundle[mime] {
                    let compact = b64.filter { !$0.isWhitespace }
                    if compact.utf8.count > imageBudget || !compact.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=" }) {
                        return ("<div class=\"output\"><p class=\"output-note\">\(HTMLText.escape(MDStrings.text(.outputOmitted, language: language)))</p></div>", false, count)
                    }
                    imageBudget -= compact.utf8.count
                    return ("<div class=\"output\"><img src=\"data:\(mime);base64,\(compact)\" alt=\"\"></div>", false, count)
                }
            }
            if let svg = bundle["image/svg+xml"] {
                let b64 = Data(svg.utf8).base64EncodedString()
                if b64.utf8.count <= imageBudget {
                    imageBudget -= b64.utf8.count
                    return ("<div class=\"output\"><img src=\"data:image/svg+xml;base64,\(b64)\" alt=\"\"></div>", false, count)
                }
            }
            if let html = bundle["text/html"] {
                let safe = HTMLSanitizer.sanitize(clipped(html, language: language), policy: HTMLSanitizer.notebookPolicy())
                // Plotly, Bokeh and Altair write an empty <div> plus a script: use another representation.
                if safe.contains("<img src=") || !HTMLPlainText.extract(safe, maxCharacters: 16).isEmpty {
                    return ("<div class=\"output\"><div class=\"html-output\">\(safe)</div></div>", false, count)
                }
            }
            if let md = bundle["text/markdown"] {
                var options = MarkdownOptions()
                options.frontmatter = false
                options.language = language
                let doc = MarkdownHTML.document(clipped(md, language: language), options: options)
                return ("<div class=\"output\">\(doc.html)</div>", doc.hasMath, count)
            }
            if let latex = bundle["text/latex"] {
                var tex = latex.trimmingCharacters(in: .whitespacesAndNewlines)
                if tex.hasPrefix("$$") && tex.hasSuffix("$$") && tex.count >= 4 { tex = String(tex.dropFirst(2).dropLast(2)) }
                else if tex.hasPrefix("$") && tex.hasSuffix("$") && tex.count >= 2 { tex = String(tex.dropFirst().dropLast()) }
                return ("<div class=\"output\"><span class=\"math display\">\(HTMLText.escape(tex))</span></div>", true, count)
            }
            if let json = bundle["application/json"] {
                return ("<div class=\"output\"><pre class=\"code\"><code>\(CodeColoring.html(code: clipped(json, language: language), label: "json"))</code></pre></div>", false, count)
            }
            if let text = bundle["text/plain"] {
                if bundle.keys.contains(where: { $0.hasPrefix("application/vnd.jupyter.widget") }) {
                    return ("<div class=\"output\"><p class=\"output-note\">\(HTMLText.escape(MDStrings.text(.widgetOutput, language: language)))</p></div>", false, count)
                }
                return ("<div class=\"output\"><pre>\(HTMLText.ansiToHTML(clipped(text, language: language)))</pre></div>", false, count)
            }
            if bundle.keys.contains(where: { $0.hasPrefix("application/vnd.jupyter.widget") }) {
                return ("<div class=\"output\"><p class=\"output-note\">\(HTMLText.escape(MDStrings.text(.widgetOutput, language: language)))</p></div>", false, count)
            }
            if bundle["text/html"] != nil {
                return ("<div class=\"output\"><p class=\"output-note\">\(HTMLText.escape(MDStrings.text(.widgetOutput, language: language)))</p></div>", false, count)
            }
            return ("", false, count)
        }
    }
}
