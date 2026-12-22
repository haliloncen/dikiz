import Core
import Foundation
import SwiftHighlight
import TextCore

/// A block of the shown text that can be closed. `line` stays visible and carries the arrow; the
/// `hidden` lines go away. After it comes "…" and then `tail`, the end of the block in the
/// language's own words: `"scripts": { … },`, `<ul> … </ul>`, `def name … end`, `web: …`.
public struct Fold: Sendable, Equatable {
    public var line: Int
    public var hidden: Range<Int>
    /// UTF-16 range in the document, inside the last hidden line. Nil when nothing closes the
    /// block (Python, YAML) or when its last line also opens the next one (`} else {`) and so stays
    /// visible.
    public var tail: NSRange?
    public var isComment = false
}

/// Finds the blocks of a document. Brackets and tags come from the highlighter's tokens, so those in
/// strings, comments, regular expressions and keys do not count.
enum FoldScanner {
    struct Style: OptionSet, Sendable {
        let rawValue: Int
        /// `{ … }`, `[ … ]`, `( … )`
        static let brackets = Style(rawValue: 1)
        /// `<a> … </a>`
        static let tags = Style(rawValue: 2)
        /// `[section]` up to the next one
        static let sections = Style(rawValue: 4)
        /// A line and the deeper ones after it
        static let indentation = Style(rawValue: 8)
        /// With `indentation`: `end`, `fi`, `done`, … at the depth of the first line close the block
        static let endWords = Style(rawValue: 16)
        /// `\begin{a} … \end{a}`
        static let environments = Style(rawValue: 32)
        /// `@interface … @end`
        static let atWords = Style(rawValue: 128)
        /// `indentation`, but only when nothing else was found
        static let indentationIfNothingElse = Style(rawValue: 64)
    }

    static func style(for languageID: String) -> Style {
        if let plus = languageID.firstIndex(of: "+") { // a template over a base language
            let base = style(for: String(languageID[languageID.index(after: plus)...]))
            return base.isEmpty ? .indentation : base
        }
        switch languageID {
        case "plaintext", "diff", "log", "m3u", "pgn", "symbols", "xcconfig", "xcfilelist", "gitignore", "gosum", "dotenv", "markdown":
            return []
        case "html", "xml", "vue", "svelte", "astro": return .tags
        case "tsx", "javascript": return [.brackets, .tags]
        case "ini": return .sections
        case "toml", "godot-resource": return [.sections, .brackets]
        case "conf": return [.sections, .brackets, .indentationIfNothingElse]
        case "latex": return .environments
        case "python", "gdscript", "yaml", "haskell", "fsharp", "ocaml", "erlang", "just", "makefile", "dockerfile",
             "yarnlock", "gemlock", "bibtex", "asm", "batch", "sql": return .indentation
        case "ruby", "lua", "shell", "elixir", "julia", "matlab", "pascal", "ada", "fortran", "vb", "vim", "cmake",
             "applescript", "dylan": return [.indentation, .endWords]
        case "objective-c": return [.brackets, .atWords]
        default: return .brackets
        }
    }

    /// The blocks in the order of their lines, at most one per line. `wrapped[i]`: display line `i`
    /// continues the one before (a long line broken up for display); empty when there are none.
    static func folds(text: NSString, index: LineIndex, language: Language, languageID: String, wrapped: [Bool] = [],
                      registry: LanguageRegistry = CodeLanguages.registry, shouldStop: () -> Bool = { false }) -> [Fold] {
        let style = style(for: languageID)
        guard !style.isEmpty, index.count > 2 else { return [] }
        var scan = Scan(text: text, index: index, style: style, languageID: languageID, wrapped: wrapped)
        let tokenizer = LineTokenizer(language: language, state: LineState(language: language), registry: registry)
        for line in 0..<scan.count {
            if line % 1_024 == 0, shouldStop() { return [] }
            scan.read(line, tokenizer)
        }
        return scan.finish()
    }

    /// Closing words of `endWords` languages, in lower case.
    private static let endWords: Set<String> = [
        "end", "fi", "done", "esac", "endif", "endfunction", "endfunc", "endfor", "endforeach", "endwhile", "endtry", "endmacro",
        "endblock", "endclass", "endswitch", "endcase", "enddo", "endprogram", "endmodule", "endsubroutine", "endsub",
        "endselect", "until", "wend", "next", "loop",
    ]
    /// HTML elements without an end tag.
    private static let voidElements: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
    ]
    private static let commentEnds = ["*/", "-->", "=end", "=cut", "#>", "--]]", "]]", "-}", "*)", "|#", "%}", "}"]

    /// What a scope means for the scan.
    private enum Role: UInt8 { case code, tagName, comment, lineComment, string, other }

    private struct Open { var id: Int; var line: Int }

    /// A block in (logical) lines: `last` belongs to it; `closer` is the UTF-16 offset of what closes
    /// it on `last`.
    private struct Block { var line: Int; var last: Int; var closer: Int?; var isComment = false }

    private struct Scan {
        let text: NSString
        let index: LineIndex
        let style: Style
        let isYAML: Bool
        let isMarkup: Bool
        let foldsTagCase: Bool
        /// Logical line → its first display line; empty when no line is broken up.
        private var firstDisplayLine: [Int] = []

        private var roles: [Scope: Role] = [:]
        private var blocks: [Block] = []
        /// The block that begins on a line (index in `blocks`), or -1. The innermost one wins: it closes first.
        private var blockOnLine: [Int32]

        // Brackets, tags, environments
        private var stack: [Open] = []
        private var openCount = [0, 0, 0]
        private var nameIDs: [String: Int] = [:]
        private var pendingTag: (name: String, line: Int)?
        // Comments
        private var commentLine: Int?
        // Sections
        private var section: Int?
        private var sectionLast = 0
        // Indentation
        private var levels: [(indent: Int, line: Int, opensBracket: Bool, isTemplate: Bool)] = []
        private var lastContent = 0
        private var commentsSince: [(line: Int, indent: Int)] = []

        init(text: NSString, index: LineIndex, style: Style, languageID: String, wrapped: [Bool]) {
            self.text = text
            self.index = index
            self.style = style
            isYAML = languageID == "yaml" || languageID.hasSuffix("+yaml")
            isMarkup = style.contains(.tags) && !style.contains(.brackets)
            foldsTagCase = languageID != "xml" && languageID != "tsx" && languageID != "javascript"
            if wrapped.contains(true) {
                for line in 0..<index.count where line >= wrapped.count || !wrapped[line] { firstDisplayLine.append(line) }
            }
            let n = firstDisplayLine.isEmpty ? index.count : firstDisplayLine.count
            blockOnLine = [Int32](repeating: -1, count: n)
        }

        var count: Int { blockOnLine.count }

        /// Display lines of a logical line.
        private func display(_ line: Int) -> Range<Int> {
            if firstDisplayLine.isEmpty { return line..<line + 1 }
            return firstDisplayLine[line]..<(line + 1 < firstDisplayLine.count ? firstDisplayLine[line + 1] : index.count)
        }

        private mutating func role(_ scope: Scope) -> Role {
            if let r = roles[scope] { return r }
            let r: Role
            if scope.isWithin(.tag) { r = .tagName }
            else if scope.isWithin(.commentLine) { r = .lineComment }
            else if scope.isWithin(.comment) { r = .comment }
            else if scope.isWithin(.string) { r = .string }
            else if scope.isWithin(.punctuation), !scope.isWithin(.interpolation) { r = .code }
            else { r = .other }
            roles[scope] = r
            return r
        }

        // MARK: One line

        mutating func read(_ line: Int, _ tokenizer: LineTokenizer) {
            let shown = display(line)
            var string = ""
            for l in shown { string += text.substring(with: index.contentRange(of: l, in: text)) }
            // Like the colourer: such a line is content, its brackets are not looked at.
            guard string.utf16.count <= Limits.longLineNoColour * 8 else {
                note(content: line, indent: nil)
                return
            }
            let before = tokenizer.state
            let tokens = tokenizer.tokenize(string)
            string.makeContiguousUTF8()
            let bytes = Array(string.utf8)
            let start = bytes.firstIndex { $0 != 0x20 && $0 != 0x09 }
            let continues = !before.isRoot && before.stateNames.last != "root"

            readComment(line, bytes: bytes, tokens: tokens, after: tokenizer.state, string: string)
            guard let start else { return } // blank

            let first = tokens.first { $0.range.contains(start) }
            let firstRole = first.map { role($0.scope) }
            var end = bytes.count
            while end > start, bytes[end - 1] == 0x20 || bytes[end - 1] == 0x09 { end -= 1 }
            let onlyComment = (firstRole == .comment || firstRole == .lineComment) && (first?.range.upperBound ?? 0) >= end
            let inString = continues && firstRole == .string && first?.range.lowerBound == 0

            let depthBefore = stack.count
            // A script's own language may start only with the line after its tag.
            let embedded = before.language !== before.rootLanguage || tokenizer.state.language !== before.rootLanguage
            let net = readBrackets(line, bytes: bytes, tokens: tokens, string: string, embedded: embedded)

            if style.contains(.sections), !onlyComment {
                let isHeader = bytes[start] == 0x5B && depthBefore == 0 && stack.isEmpty && !inString && bytes[start..<end].contains(0x5D)
                if isHeader { closeSection(); section = line; sectionLast = line } else { sectionLast = line }
            }
            if !style.isDisjoint(with: [.indentation, .indentationIfNothingElse]) {
                if inString {
                    note(content: line, indent: nil)
                } else if onlyComment {
                    commentsSince.append((line, indent(of: bytes, start)))
                } else {
                    let here = indent(of: bytes, start)
                    closeLevels(to: here, at: line, bytes: bytes, start: start)
                    levels.append((here, line, net > 0, isTemplate(bytes, start)))
                    note(content: line, indent: here)
                }
            }
        }

        private mutating func note(content line: Int, indent: Int?) {
            lastContent = line
            commentsSince.removeAll(keepingCapacity: true)
        }

        private mutating func add(_ block: Block) {
            guard blockOnLine[block.line] < 0 else { return }
            blockOnLine[block.line] = Int32(blocks.count)
            blocks.append(block)
        }

        /// UTF-16 offset in the document of byte `offset` of logical line `line`.
        private func position(_ offset: Int, in string: String, line: Int) -> Int {
            let utf8 = string.utf8, start = index.starts[display(line).lowerBound]
            if utf8.count == string.utf16.count { return start + offset } // ASCII
            return start + string.utf16.distance(from: string.startIndex, to: utf8.index(utf8.startIndex, offsetBy: offset))
        }

        // MARK: Comments over several lines

        private mutating func readComment(_ line: Int, bytes: [UInt8], tokens: [Token], after: LineState, string: String) {
            let isOpen: Bool = {
                guard !after.isRoot, let name = after.stateNames.last else { return false }
                return name.hasSuffix("omment") || name == "pod"
            }()
            if let first = commentLine {
                guard !isOpen else { return }
                commentLine = nil
                guard line - first >= 2 else { return }
                let end = tokens.first.map { role($0.scope) == .comment ? $0.range.upperBound : 0 } ?? 0
                let rest = bytes[min(end, bytes.count)...].contains { $0 != 0x20 && $0 != 0x09 }
                if rest || end == 0 {
                    add(Block(line: first, last: line - 1, closer: nil, isComment: true))
                } else {
                    let comment = String(decoding: bytes[..<end], as: UTF8.self)
                    let mark = FoldScanner.commentEnds.first { comment.hasSuffix($0) }
                    add(Block(line: first, last: line, closer: mark.map { position(end - $0.utf8.count, in: string, line: line) }, isComment: true))
                }
            } else if isOpen {
                commentLine = line
            }
        }

        // MARK: Brackets, tags, environments

        private mutating func id(_ name: String) -> Int {
            if let id = nameIDs[name] { return id }
            openCount.append(0)
            nameIDs[name] = openCount.count - 1
            return openCount.count - 1
        }

        private mutating func open(_ id: Int, _ line: Int) {
            stack.append(Open(id: id, line: line))
            openCount[id] += 1
        }

        /// Closes the innermost open `id`; whatever is open inside it has no end of its own (`<li>`).
        private mutating func close(_ id: Int, _ line: Int, closers: inout [(line: Int, offset: Int)], offset: Int) {
            guard openCount[id] > 0 else { return }
            while let top = stack.popLast() {
                openCount[top.id] -= 1
                if top.id == id {
                    if line - top.line >= 2 { closers.append((top.line, offset)) }
                    return
                }
            }
        }

        /// Returns how many more brackets the line opens than it closes.
        private mutating func readBrackets(_ line: Int, bytes: [UInt8], tokens: [Token], string: String, embedded: Bool) -> Int {
            var closers: [(line: Int, offset: Int)] = []
            var net = 0
            let tags = style.contains(.tags)
            // Markup: brackets count only in the scripts and style sheets inside it.
            let brackets = style.contains(.brackets) || (isMarkup && embedded)
            let counts = brackets || !style.isDisjoint(with: [.indentation, .sections, .indentationIfNothingElse])
            var t = 0
            var i = 0
            while i < bytes.count {
                let c = bytes[i]
                defer { i += 1 }
                let isBracket = c == 0x7B || c == 0x7D || c == 0x5B || c == 0x5D || c == 0x28 || c == 0x29
                guard isBracket ? counts : (tags && (c == 0x3C || c == 0x3E)) || (c == 0x5C && style.contains(.environments)) else { continue }
                while t < tokens.count, tokens[t].range.upperBound <= i { t += 1 }
                let token = t < tokens.count && tokens[t].range.lowerBound <= i ? tokens[t] : nil
                let role = token.map { self.role($0.scope) } ?? .code
                switch c {
                case 0x7B, 0x5B, 0x28:
                    guard role == .code else { continue }
                    net += 1
                    if brackets { open(c == 0x7B ? 0 : c == 0x5B ? 1 : 2, line) }
                case 0x7D, 0x5D, 0x29:
                    guard role == .code else { continue }
                    net -= 1
                    if brackets { close(c == 0x7D ? 0 : c == 0x5D ? 1 : 2, line, closers: &closers, offset: i) }
                case 0x3C: // <
                    guard role == .code, token != nil else { continue }
                    let isEnd = i + 1 < bytes.count && bytes[i + 1] == 0x2F
                    let at = i + (isEnd ? 2 : 1)
                    guard let name = tokens[t...].prefix(3).first(where: { $0.range.lowerBound == at && self.role($0.scope) == .tagName }) else {
                        // <> … </>
                        continue
                    }
                    var text = String(decoding: bytes[name.range], as: UTF8.self)
                    if foldsTagCase { text = text.lowercased() }
                    if isEnd {
                        pendingTag = nil
                        close(id(text), line, closers: &closers, offset: i)
                    } else {
                        pendingTag = (text, line)
                    }
                case 0x3E: // >
                    guard role == .code, token != nil, let tag = pendingTag else { continue }
                    pendingTag = nil
                    let isEmpty = i > 0 && bytes[i - 1] == 0x2F
                    if !isEmpty, !(foldsTagCase && FoldScanner.voidElements.contains(tag.name)) { open(id(tag.name), tag.line) }
                default: // \begin{name}, \end{name}
                    guard role != .comment, role != .lineComment else { continue }
                    let rest = bytes[(i + 1)...]
                    let isBegin = rest.starts(with: Array("begin{".utf8)), isEnd = rest.starts(with: Array("end{".utf8))
                    guard isBegin || isEnd, let brace = rest.firstIndex(of: 0x7D), let from = rest.firstIndex(of: 0x7B) else { continue }
                    let name = id("\\" + String(decoding: bytes[(from + 1)..<brace], as: UTF8.self))
                    if isBegin { open(name, line) } else { close(name, line, closers: &closers, offset: i) }
                }
            }
            if style.contains(.atWords), let start = bytes.firstIndex(where: { $0 != 0x20 && $0 != 0x09 }), bytes[start] == 0x40,
               tokens.first.map({ self.role($0.scope) }) != .comment {
                let word = bytes[start...].prefix { $0 == 0x40 || ($0 | 0x20) >= 0x61 && ($0 | 0x20) <= 0x7A }
                switch String(decoding: word, as: UTF8.self) {
                case "@interface", "@implementation": open(id("@"), line)
                case "@protocol" where bytes.last != 0x3B: open(id("@"), line)
                case "@end": close(id("@"), line, closers: &closers, offset: start)
                default: break
                }
            }
            // A line that also opens a block (`} else {`) stays visible, so the block before it ends above.
            let opensNext = stack.last?.line == line || pendingTag?.line == line
            for closer in closers {
                add(opensNext ? Block(line: closer.line, last: line - 1, closer: nil)
                              : Block(line: closer.line, last: line, closer: position(closer.offset, in: string, line: line)))
            }
            return net
        }

        // MARK: Sections

        private mutating func closeSection() {
            if let section, sectionLast > section { add(Block(line: section, last: sectionLast, closer: nil)) }
            section = nil
        }

        // MARK: Indentation

        /// Depth of a line. YAML lists may stand at the depth of their key, so an item counts as a
        /// little deeper than a key in the same column.
        private func indent(of bytes: [UInt8], _ start: Int) -> Int {
            var column = 0
            for b in bytes[..<start] { column += b == 0x09 ? 4 - column % 4 : 1 }
            guard isYAML else { return column }
            let isItem = bytes[start] == 0x2D && (start + 1 == bytes.count || bytes[start + 1] == 0x20)
            return column * 2 + (isItem ? 1 : 0)
        }

        private func isTemplate(_ bytes: [UInt8], _ start: Int) -> Bool {
            guard start + 1 < bytes.count else { return false }
            let a = bytes[start], b = bytes[start + 1]
            return (a == 0x7B && (b == 0x7B || b == 0x25)) || (a == 0x3C && b == 0x25)
        }

        /// The first word, after a template's opening delimiter.
        private func firstWord(_ bytes: [UInt8], _ start: Int) -> String {
            var i = start
            while i < bytes.count, [0x7B, 0x25, 0x3C, 0x2D, 0x20].contains(bytes[i]) { i += 1 }
            var j = i
            while j < bytes.count, (bytes[j] | 0x20) >= 0x61 && (bytes[j] | 0x20) <= 0x7A || bytes[j] == 0x5F { j += 1 }
            return String(decoding: bytes[i..<j], as: UTF8.self).lowercased()
        }

        /// Ends the levels that are not above depth `here`. `line`: the line that ends them; nil at the end.
        private mutating func closeLevels(to here: Int, at line: Int?, bytes: [UInt8] = [], start: Int = 0) {
            while let level = levels.last, level.indent >= here {
                levels.removeLast()
                var last = lastContent
                for comment in commentsSince { if comment.indent > level.indent { last = comment.line } else { break } }
                guard last > level.line else { continue }
                var block = Block(line: level.line, last: last, closer: nil)
                if let line, level.indent == here, closes(bytes, start, level.opensBracket, level.isTemplate) {
                    block.last = line
                    block.closer = index.starts[display(line).lowerBound] + start // indentation is ASCII
                }
                add(block)
            }
        }

        private func closes(_ bytes: [UInt8], _ start: Int, _ opensBracket: Bool, _ headerIsTemplate: Bool) -> Bool {
            let c = bytes[start]
            if c == 0x7D || c == 0x5D || c == 0x29 { return opensBracket }
            if isTemplate(bytes, start) { return headerIsTemplate && firstWord(bytes, start).hasPrefix("end") }
            return style.contains(.endWords) && !headerIsTemplate && FoldScanner.endWords.contains(firstWord(bytes, start))
        }

        // MARK: Result

        mutating func finish() -> [Fold] {
            closeSection()
            if style.contains(.indentation) || (style.contains(.indentationIfNothingElse) && blocks.isEmpty) { closeLevels(to: 0, at: nil) }
            else if style.contains(.indentationIfNothingElse) { levels = [] }
            var folds: [Fold] = []
            folds.reserveCapacity(blocks.count)
            for line in blockOnLine.indices where blockOnLine[line] >= 0 {
                var block = blocks[Int(blockOnLine[line])]
                // The closing line stays visible when a block begins on it (`else`, `end.map do`) or when it is a
                // long line shown in pieces.
                if block.closer != nil, blockOnLine[block.last] >= 0 || display(block.last).count > 1 {
                    block.last -= 1
                    block.closer = nil
                }
                let hidden = display(block.line).upperBound..<display(block.last).upperBound
                guard !hidden.isEmpty else { continue }
                var tail: NSRange?
                if let closer = block.closer {
                    let content = index.contentRange(of: hidden.upperBound - 1, in: text)
                    tail = NSRange(location: closer, length: max(0, NSMaxRange(content) - closer))
                }
                folds.append(Fold(line: display(block.line).upperBound - 1, hidden: hidden, tail: tail, isComment: block.isComment))
            }
            return folds
        }
    }
}

/// Which blocks of a document are closed.
struct FoldState: Sendable {
    let folds: [Fold]
    /// Indices in `folds`.
    private(set) var closed = IndexSet()
    /// The hidden lines: ascending, apart from each other.
    private(set) var hidden: [Range<Int>] = []

    init(_ folds: [Fold]) { self.folds = folds }

    /// The block that begins on `line`.
    func fold(onLine line: Int) -> Int? {
        let i = firstFold(from: line)
        return i < folds.count && folds[i].line == line ? i : nil
    }

    func isClosed(_ fold: Int) -> Bool { closed.contains(fold) }

    /// The hidden range `line` is in.
    func hiddenRange(containing line: Int) -> Range<Int>? {
        var lo = 0, hi = hidden.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if hidden[mid].upperBound <= line { lo = mid + 1 } else { hi = mid }
        }
        return lo < hidden.count && hidden[lo].contains(line) ? hidden[lo] : nil
    }

    /// First block at or after `line`.
    private func firstFold(from line: Int) -> Int {
        var lo = 0, hi = folds.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if folds[mid].line < line { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// The blocks that begin inside `fold`.
    func nested(in fold: Int) -> Range<Int> {
        fold + 1..<max(fold + 1, firstFold(from: folds[fold].hidden.upperBound))
    }

    /// The one block around everything else (the outer `{ … }` of a JSON file, a file's only class).
    /// "Fold all" leaves it open: closed, it would hide the very overview one asks for.
    var root: Int? {
        var found: Int?
        var end = 0
        for (i, fold) in folds.enumerated() where fold.line >= end {
            if !fold.isComment {
                if found != nil { return nil }
                found = i
            }
            end = fold.hidden.upperBound
        }
        return found.flatMap { nested(in: $0).isEmpty ? nil : $0 }
    }

    /// Closes an open block or opens a closed one; `nested`: with every block inside it.
    mutating func toggle(_ fold: Int, nested: Bool = false) {
        let close = !closed.contains(fold)
        var changed = IndexSet(integer: fold)
        if nested { changed.insert(integersIn: self.nested(in: fold)) }
        if close { closed.formUnion(changed) } else { closed.subtract(changed) }
        update()
    }

    mutating func closeAll() {
        closed = IndexSet(folds.indices)
        if let root { closed.remove(root) }
        update()
    }

    mutating func openAll() {
        closed = []
        update()
    }

    /// Closes the blocks that were closed in `other` and are the same here (the text was prepared again).
    mutating func adopt(_ other: FoldState) {
        closed = IndexSet(other.closed.compactMap { i in
            fold(onLine: other.folds[i].line).flatMap { folds[$0].hidden == other.folds[i].hidden ? $0 : nil }
        })
        update()
    }

    private mutating func update() {
        hidden.removeAll(keepingCapacity: true)
        for i in closed { // ascending by line
            let lines = folds[i].hidden
            if let last = hidden.last, last.upperBound >= lines.lowerBound {
                if lines.upperBound > last.upperBound { hidden[hidden.count - 1] = last.lowerBound..<lines.upperBound }
            } else {
                hidden.append(lines)
            }
        }
    }
}
