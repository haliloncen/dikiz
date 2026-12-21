import Foundation

/// Small pre-passes for Markdown dialects (plan: "MarkdownCore üstüne küçük ön işlem").
public enum MarkdownVariants {
    // MARK: MDX

    /// MDX: top-level `import`/`export` statements and JSX component blocks become `jsx` code
    /// blocks; `{/* comments */}` lines are dropped. Fenced code is left alone.
    public static func preprocessMDX(_ text: String) -> String {
        var out: [Substring] = []
        var pending: [Substring] = []
        var inFence: String?
        var mode = 0 // 0 normal, 1 import/export block, 2 JSX block
        func flush() {
            if !pending.isEmpty {
                out.append("```jsx")
                out.append(contentsOf: pending)
                out.append("```")
                pending.removeAll()
            }
            mode = 0
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fence = inFence {
                out.append(line)
                if trimmed.hasPrefix(fence) { inFence = nil }
                continue
            }
            if mode != 0 {
                if trimmed.isEmpty { flush(); out.append(line); continue }
                pending.append(line)
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence = String(trimmed.prefix(3))
                out.append(line)
                continue
            }
            if trimmed.hasPrefix("{/*") && trimmed.hasSuffix("*/}") { continue }
            if line.hasPrefix("import ") || line.hasPrefix("export ") {
                mode = 1
                pending.append(line)
                continue
            }
            if line.hasPrefix("<"), let second = line.dropFirst().first, second.isUppercase {
                mode = 2
                pending.append(line)
                continue
            }
            out.append(line)
        }
        flush()
        return out.joined(separator: "\n")
    }

    // MARK: DocC tutorials

    /// DocC tutorial and article directives (`@Tutorial { @Intro(title:) { … } @Section … @Steps { @Step { … } } }`)
    /// become Markdown: titles turn into headings, steps are numbered, `@Code`/`@Image`/`@Video` become
    /// a line naming the file, choices a list, and block content is dedented so its prose is not read as
    /// an indented code block. Metadata-style blocks are dropped. Fenced code keeps its own indentation.
    /// Only DocC's own directive names (or an `@Name … {` line that opens a block) are directives: a prose
    /// line such as "@State keeps the value." stays text. An argument list that does not close within
    /// `maxPendingLines` lines or `maxPendingBytes` is shown as text instead of swallowing what follows.
    public static func preprocessDocC(_ text: String, language: String? = nil) -> String {
        struct Block { var name: String; var indent: Int?; var skip: Bool }
        var out: [String] = []
        var stack: [Block] = []
        var fence: (marker: String, indent: Int)?
        var stepNumber = 0
        var pendingPrefix: String?
        var pendingLines: [Substring] = [] // a directive whose argument list runs over several lines
        var pendingTime: String? // "20 min": shown under the title
        let skipped: Set<String> = ["Metadata", "Options", "Comment", "Justification", "Redirected", "TechnologyRoot", "PageColor",
                                    "PageKind", "PageImage", "CallToAction", "Available", "DisplayName", "SupportedLanguage", "TitleHeading"]
        let known = skipped.union(doccDirectives)
        func para(_ s: String) { if out.last?.isEmpty == false { out.append("") }; out.append(s); out.append("") }
        func leading(_ line: Substring) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }
        var skipping: Bool { stack.contains { $0.skip } }

        func handle(_ directive: String) {
            var rest = Substring(directive.dropFirst())
            let name = String(rest.prefix { $0.isLetter || $0.isNumber })
            rest = rest.dropFirst(name.count)
            var args: [String: String] = [:]
            if rest.first == "(", let close = rest.lastIndex(of: ")") {
                args = arguments(rest[rest.index(after: rest.startIndex)..<close])
                rest = rest[rest.index(after: close)...]
            }
            let opens = rest.trimmingCharacters(in: .whitespaces).hasPrefix("{")
            let skip = skipped.contains(name)
            if opens { stack.append(Block(name: name, indent: nil, skip: skip)) }
            if skip || stack.dropLast(opens ? 1 : 0).contains(where: { $0.skip }) { return }
            let title = args["title"] ?? args["name"]
            switch name {
            case "Tutorials", "Intro", "Article":
                if let title { para("# " + title) }
                if let time = pendingTime { para(time); pendingTime = nil }
            case "Tutorial":
                if let time = args["time"].flatMap({ Int($0) }) { pendingTime = "*\(MDStrings.format(.doccMinutes, time, language: language))*" }
            case "Volume", "Chapter", "Section":
                if let time = pendingTime { para(time); pendingTime = nil }
                if let title { para("## " + title) }
            case "Steps":
                stepNumber = 0
            case "Step":
                stepNumber += 1
                para("### " + MDStrings.format(.doccStep, stepNumber, language: language))
            case "Assessments":
                para("## " + MDStrings.text(.doccAssessments, language: language))
            case "Choice":
                pendingPrefix = args["isCorrect"] == "true" ? "- ✓ " : "- "
            case "Code":
                let file = [args["name"], args["file"]].compactMap { $0 }.map { "`\($0)`" }
                if !file.isEmpty { para(file.joined(separator: " · ")) }
            case "Image", "Video":
                let what = args["alt"].flatMap { $0.isEmpty ? nil : $0 } ?? args["source"] ?? ""
                if !what.isEmpty { para("*\(what)*") }
            case "TutorialReference", "Link":
                if let target = args["tutorial"] ?? args["destination"] { para("- " + target) }
            default:
                break
            }
        }

        // `time: 20, title: "A, b"` → ["time": "20", "title": "A, b"].
        func arguments(_ s: Substring) -> [String: String] {
            var result: [String: String] = [:]
            var i = s.startIndex
            while i < s.endIndex {
                while i < s.endIndex, s[i] == " " || s[i] == "," { i = s.index(after: i) }
                let keyStart = i
                while i < s.endIndex, s[i] != ":" { i = s.index(after: i) }
                guard i < s.endIndex else { break }
                let key = s[keyStart..<i].trimmingCharacters(in: .whitespaces)
                i = s.index(after: i)
                while i < s.endIndex, s[i] == " " { i = s.index(after: i) }
                var value = ""
                if i < s.endIndex, s[i] == "\"" {
                    i = s.index(after: i)
                    while i < s.endIndex, s[i] != "\"" {
                        if s[i] == "\\", s.index(after: i) < s.endIndex { i = s.index(after: i) }
                        value.append(s[i]); i = s.index(after: i)
                    }
                    if i < s.endIndex { i = s.index(after: i) }
                } else {
                    while i < s.endIndex, s[i] != "," { value.append(s[i]); i = s.index(after: i) }
                    value = value.trimmingCharacters(in: .whitespaces)
                }
                if !key.isEmpty { result[key] = value }
            }
            return result
        }


        /// `@Name`, `@Name(…)` or `@Name … {`: a DocC name, or any name opening a block (its `}` must pop it).
        func isDirective(_ trimmed: String) -> Bool {
            guard trimmed.hasPrefix("@"), trimmed.dropFirst().first?.isLetter == true else { return false }
            let name = trimmed.dropFirst().prefix { $0.isLetter || $0.isNumber }
            if known.contains(String(name)) { return true }
            let rest = trimmed.dropFirst(1 + name.count).trimmingCharacters(in: .whitespaces)
            guard rest.hasSuffix("{") else { return false }
            let args = rest.dropLast().trimmingCharacters(in: .whitespaces)
            return args.isEmpty || (args.hasPrefix("(") && args.hasSuffix(")"))
        }

        func process(_ raw: Substring, asText: Bool = false) {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let f = fence {
                if !skipping { out.append(String(line.dropFirst(min(leading(line), f.indent)))) }
                if trimmed.hasPrefix(f.marker) { fence = nil }
                return
            }
            // A directive whose argument list runs over several lines.
            if !pendingLines.isEmpty {
                pendingLines.append(line)
                let pending = pendingLines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                if pending.contains(")") {
                    pendingLines = []
                    handle(pending)
                } else if pendingLines.count >= maxPendingLines || pending.utf8.count > maxPendingBytes {
                    // Never closes (a truncated file, a stray "("): the lines are text, the rest is read again.
                    let buffered = pendingLines
                    pendingLines = []
                    process(buffered[0], asText: true)
                    for l in buffered.dropFirst() { process(l) }
                }
                return
            }
            if !asText, isDirective(trimmed) {
                if trimmed.contains("("), !trimmed.contains(")") { pendingLines = [line]; return }
                handle(trimmed)
                return
            }
            if trimmed == "}" {
                if !stack.isEmpty { stack.removeLast() }
                return
            }
            if skipping { return }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let indent = stack.isEmpty ? 0 : leading(line)
                fence = (String(trimmed.prefix(3)), indent)
                out.append(String(line.dropFirst(indent)))
                return
            }
            if trimmed.isEmpty { out.append(""); return }
            // Inside a directive the first content line sets the block's indentation; top-level Markdown is left as is.
            var indent = 0
            if !stack.isEmpty {
                let own = leading(line)
                if stack[stack.count - 1].indent == nil { stack[stack.count - 1].indent = own }
                indent = min(own, stack[stack.count - 1].indent ?? 0)
            }
            var content = String(line.dropFirst(indent))
            if let prefix = pendingPrefix { content = prefix + content; pendingPrefix = nil }
            out.append(content)
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) { process(raw) }
        // The file ends inside an argument list: shown as text, like an over-long one.
        while !pendingLines.isEmpty {
            let buffered = pendingLines
            pendingLines = []
            process(buffered[0], asText: true)
            for l in buffered.dropFirst() { process(l) }
        }
        return out.joined(separator: "\n")
    }

    /// An argument list longer than this is not one: its lines are shown as text.
    static let maxPendingLines = 10
    static let maxPendingBytes = 2_048

    /// DocC directive names besides the dropped metadata ones (tutorials, articles, layout, resources).
    static let doccDirectives: Set<String> = [
        "Tutorials", "Tutorial", "Intro", "Article", "Volume", "Chapter", "Section", "Steps", "Step", "Assessments",
        "MultipleChoice", "Choice", "Code", "Image", "Video", "ContentAndMedia", "Stack", "TutorialReference", "Link",
        "Resources", "Documentation", "SampleCode", "Downloads", "Videos", "Forums", "XcodeRequirement", "Row", "Column",
        "TabNavigator", "Tab", "Small", "Snippet", "DeprecationSummary", "Links", "DocumentationExtension",
        "AutomaticTitleHeading", "AutomaticSeeAlso", "AutomaticArticleSubheading", "TopicsVisualStyle", "AlternateRepresentation",
    ]

    // MARK: R Markdown / Quarto

    /// R Markdown and Quarto: chunk headers (```{r label, echo=FALSE}) already map to languages
    /// in the walker. Quarto/Pandoc callout divs (`::: {.callout-note}` … `:::`) become
    /// callout blockquotes; other fenced div lines are dropped (their content stays).
    public static func preprocessRMarkdown(_ text: String) -> String {
        guard text.contains(":::") else { return text }
        var out: [String] = []
        var calloutDepth: [Bool] = [] // stack: true = callout (lines get "> ")
        var callouts = 0 // how many entries are true
        var inFence: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let quote = callouts > 0 ? "> " : ""
            if let fence = inFence {
                out.append(quote + line)
                if trimmed.hasPrefix(fence) { inFence = nil }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence = String(trimmed.prefix(3))
                out.append(quote + line)
                continue
            }
            if trimmed.hasPrefix(":::") {
                let rest = trimmed.drop(while: { $0 == ":" }).trimmingCharacters(in: .whitespaces)
                if rest.isEmpty {
                    if calloutDepth.popLast() == true { callouts -= 1 }
                    out.append("")
                    continue
                }
                if let range = rest.range(of: ".callout-") {
                    let type = rest[range.upperBound...].prefix(while: { $0.isLetter })
                    var title = ""
                    if let t = rest.range(of: "title=\"") {
                        title = String(rest[t.upperBound...].prefix(while: { $0 != "\"" }))
                    }
                    calloutDepth.append(true)
                    callouts += 1
                    out.append("")
                    out.append("> [!\(type.isEmpty ? "note" : String(type))] \(title)")
                } else {
                    calloutDepth.append(false)
                }
                continue
            }
            out.append(quote + line)
        }
        return out.joined(separator: "\n")
    }

    // MARK: Mermaid

    /// First keywords of every Mermaid diagram type we know (case-sensitive like Mermaid).
    public static let mermaidKeywords: [String] = [
        "graph", "flowchart", "sequenceDiagram", "classDiagram", "classDiagram-v2", "stateDiagram",
        "stateDiagram-v2", "erDiagram", "journey", "gantt", "pie", "quadrantChart", "requirementDiagram",
        "requirement", "gitGraph", "C4Context", "C4Container", "C4Component", "C4Dynamic", "C4Deployment",
        "mindmap", "timeline", "zenuml", "sankey-beta", "sankey", "xychart-beta", "xychart", "block-beta",
        "block", "packet-beta", "packet", "kanban", "architecture-beta", "architecture", "radar-beta",
        "radar", "treemap-beta", "treemap", "venn-beta", "venn", "ishikawa", "cynefin", "eventmodeling",
        "railroad", "wardley", "usecase", "info", "treeView", "agentflow",
    ]

    /// The Mermaid diagram type of `text`, or nil when it does not start like a Mermaid file
    /// (a `.mmd` MultiMarkdown document). Skips `%%` comments and a `---` config block.
    public static func mermaidType(_ text: String) -> String? {
        var inConfig = false
        var lines = 0
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            lines += 1
            if lines > 200 { return nil }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("%%") { continue }
            if line == "---" { inConfig.toggle(); continue }
            if inConfig { continue }
            let word = line.prefix(while: { !$0.isWhitespace && $0 != ":" && $0 != "{" && $0 != ";" })
            let w = String(word)
            if mermaidKeywords.contains(w) { return w.replacingOccurrences(of: "-beta", with: "").replacingOccurrences(of: "-v2", with: "") }
            return nil
        }
        return nil
    }
}
