import AppKit
import Core
import RenderKit
import TextCore
import XCTest
@testable import Highlight

/// Which blocks each language has, and what stays on screen when they are closed.
final class FoldScannerTests: XCTestCase {
    private func state(_ text: String, _ language: String, wrapped: [Bool] = []) -> (FoldState, LineIndex) {
        let ns = text as NSString, index = LineIndex(ns)
        return (FoldState(FoldScanner.folds(text: ns, index: index, language: CodeLanguages.language(language), languageID: language, wrapped: wrapped)), index)
    }

    /// The lines on screen, with their numbers; "…" and the end of the block after closed ones.
    private func shown(_ text: String, _ state: FoldState, _ index: LineIndex) -> [String] {
        let ns = text as NSString
        var lines: [String] = []
        var line = 0
        while line < index.count {
            var s = "\(line + 1) " + ns.substring(with: index.contentRange(of: line, in: ns))
            if let hidden = state.hidden.first(where: { $0.contains(line) }) { line = hidden.upperBound; continue }
            if let fold = state.fold(onLine: line), state.isClosed(fold) { s += " …" + (state.folds[fold].tail.map { " " + ns.substring(with: $0) } ?? "") }
            lines.append(s)
            line += 1
        }
        return lines
    }

    private func check(_ language: String, _ text: String, close: Int..., shows expected: [String], wrapped: [Bool] = [], line: UInt = #line) {
        var (state, index) = state(text, language, wrapped: wrapped)
        for l in close {
            guard let fold = state.fold(onLine: l - 1) else { return XCTFail("no block on line \(l); blocks: \(state.folds)", line: line) }
            state.toggle(fold)
        }
        XCTAssertEqual(shown(text, state, index), expected, line: line)
    }

    private func headers(_ language: String, _ text: String) -> [Int] { state(text, language).0.folds.map { $0.line + 1 } }

    // MARK: Brackets

    func testJSON() {
        let text = "{\n  \"name\": \"demo\",\n  \"scripts\": {\n    \"build\": \"tsc\",\n    \"note\": \"a { b\"\n  },\n  \"files\": [\"dist\"]\n}"
        XCTAssertEqual(headers("json", text), [1, 3])
        check("json", text, close: 3, shows: ["1 {", "2   \"name\": \"demo\",", "3   \"scripts\": { … },", "7   \"files\": [\"dist\"]", "8 }"])
        check("json", text, close: 1, shows: ["1 { … }"])
    }

    func testBracketsInStringsCommentsAndPatternsDoNotCount() {
        XCTAssertEqual(headers("javascript", "const a = \"{\";\n// {\n/* { */\nconst r = /[{]/;\nconst t = `{ ${x} {`;\nend();\n"), [])
        XCTAssertEqual(headers("swift", "let a = #\"{\"#\nlet b = \"\"\"\n  {\n  \"\"\"\nlet c = \"\\(d[\"{\"]!)\"\n"), [])
        check("javascript", "f(`a ${ {b: 1}.b }\n{`, {\n  c,\n  d\n});", close: 2, shows: ["1 f(`a ${ {b: 1}.b }", "2 {`, { … });"])
    }

    /// `} else {` closes one block and opens the next, so it stays.
    func testLineBetweenTwoBlocksStays() {
        let text = "if (a) {\n  b();\n} else {\n  c();\n}\nd();"
        check("javascript", text, close: 1, shows: ["1 if (a) { …", "3 } else {", "4   c();", "5 }", "6 d();"])
        check("javascript", text, close: 1, 3, shows: ["1 if (a) { …", "3 } else { … }", "6 d();"])
        check("javascript", "x = [\n  1,\n].map((v) => {\n  return v;\n});", close: 1, 3, shows: ["1 x = [ …", "3 ].map((v) => { … });"])
    }

    func testSeveralBracketsOnOneLine() {
        check("javascript", "foo({\n  a: 1,\n  b: 2,\n});\nbar();", close: 1, shows: ["1 foo({ … });", "5 bar();"])
        check("swift", "func f(\n    a: Int,\n    b: Int\n) {\n    g()\n}", close: 1, 4, shows: ["1 func f( …", "4 ) { … }"])
        check("csharp", "class A\n{\n    int b;\n}\n", close: 2, shows: ["1 class A", "2 { … }"])
    }

    func testNothingToHideIsNoBlock() {
        XCTAssertEqual(headers("json", "{\n}\n[\n]\n"), [])
        XCTAssertEqual(headers("json", "[1, 2,\n 3]\nx"), [])
        XCTAssertEqual(headers("json", "{\"a\": {\"b\": 1}}"), [])
        XCTAssertEqual(headers("json", ""), [])
    }

    /// A cut file: what never closes has no end to show.
    func testUnclosedAndStrayBrackets() {
        XCTAssertEqual(headers("json", "{\n  \"a\": {\n    \"b\": [\n      1,\n      2\n    ],\n    \"c\": 1"), [3])
        XCTAssertEqual(headers("javascript", "}\n)\nf(() => {\n  a;\n});\n]\n"), [3])
        XCTAssertEqual(headers("javascript", "f({\n  a: [\n  b\n});\ng();"), [1])
    }

    func testComments() {
        check("javascript", "/*\n * Head\n */\nimport x;", close: 1, shows: ["1 /* … */", "4 import x;"])
        check("swift", "/// A\n/* a /* b */\n   c\n*/ let d = 1\n", close: 2, shows: ["1 /// A", "2 /* a /* b */ …", "4 */ let d = 1"])
        check("html", "<!--\n  a <b>\n-->\n<i>x</i>", close: 1, shows: ["1 <!-- … -->", "4 <i>x</i>"])
        check("css", "/* a\n b\n c */\np { }", close: 1, shows: ["1 /* a … */", "4 p { }"])
    }

    func testObjectiveC() {
        check("objective-c", "@interface A : B\n- (void)c;\n@end\n@protocol D;\n@implementation A\n- (void)c {\n  d();\n}\n@end", close: 1, 5,
              shows: ["1 @interface A : B … @end", "4 @protocol D;", "5 @implementation A … @end"])
    }

    // MARK: Tags

    func testMarkup() {
        let text = "<div class=\"a\"\n     id=\"b\">\n  <br>\n  <img src=\"x\">\n  <p>One\n  <p>Two\n  <ul>\n    <li>1\n    <li>2\n  </ul>\n</div>\n<i/>"
        XCTAssertEqual(headers("html", text), [1, 7])
        check("html", text, close: 7, shows: ["1 <div class=\"a\"", "2      id=\"b\">", "3   <br>", "4   <img src=\"x\">", "5   <p>One", "6   <p>Two", "7   <ul> … </ul>", "11 </div>", "12 <i/>"])
        check("html", "<style>\n  .a {\n    b: c;\n  }\n</style>", close: 2, shows: ["1 <style>", "2   .a { … }", "5 </style>"])
        check("html", "<p>\n text {\n more\n }\n</p>", close: 1, shows: ["1 <p> … </p>"])
        XCTAssertEqual(headers("html", "<p>\n text {\n more\n }\n</p>"), [1])
        check("xml", "<a:b x=\"1>2\">\n  <c/>\n  <D>\n  </D>\n</a:b>", close: 1, shows: ["1 <a:b x=\"1>2\"> … </a:b>"])
        check("tsx", "return (\n  <div className=\"a\">\n    {x.map(y => <Item key={y}/>)}\n  </div>\n);", close: 2, shows: ["1 return (", "2   <div className=\"a\"> … </div>", "5 );"])
    }

    // MARK: Indentation

    func testPython() {
        let text = "def f(a):\n    \"\"\"Doc\nat the margin\n    \"\"\"\n    if a:\n        return 1\n\n    # note\n    return {\n        1: 2,\n    }\n\n\n# about g\ndef g():\n    pass\n"
        check("python", text, close: 1, shows: ["1 def f(a): …", "12 ", "13 ", "14 # about g", "15 def g():", "16     pass"])
        check("python", text, close: 5, 9, shows: ["1 def f(a):", "2     \"\"\"Doc", "3 at the margin", "4     \"\"\"", "5     if a: …", "7 ", "8     # note", "9     return { … }", "12 ", "13 ", "14 # about g", "15 def g():", "16     pass"])
    }

    func testYAML() {
        let text = "services:\n  web:\n    image: nginx\n    ports:\n    - \"80:80\"\n    - \"443:443\"\n\n  # Database\n  db:\n    image: postgres\nscript: |\n  a {\n    b\nlast: 1"
        XCTAssertEqual(headers("yaml", text), [1, 2, 4, 9, 11])
        check("yaml", text, close: 2, shows: ["1 services:", "2   web: …", "7 ", "8   # Database", "9   db:", "10     image: postgres", "11 script: |", "12   a {", "13     b", "14 last: 1"])
        check("yaml", text, close: 4, 11, shows: ["1 services:", "2   web:", "3     image: nginx", "4     ports: …", "7 ", "8   # Database", "9   db:", "10     image: postgres", "11 script: | …", "14 last: 1"])
        check("yaml", "- a: 1\n  b: 2\n- a: 3\n", close: 1, shows: ["1 - a: 1 …", "3 - a: 3"])
    }

    func testEndWords() {
        let shell = "if a; then\n  b\nelif c; then\n  d\nelse\n  e\nfi\nfor x in y; do\n  z\ndone\ncase q in\n  r) s ;;\nesac"
        check("shell", shell, close: 1, 3, 5, 8, 11, shows: ["1 if a; then …", "3 elif c; then …", "5 else … fi", "8 for x in y; do … done", "11 case q in … esac"])
        check("lua", "foo(function(a)\n  return a\nend)\nbar()", close: 1, shows: ["1 foo(function(a) … end)", "4 bar()"])
        check("ruby", "class A\n  def b\n    c\n  end\nend\nending = 1", close: 1, shows: ["1 class A … end", "6 ending = 1"])
        check("ruby", "a = [\n  1,\n  2\n]\nb\n", close: 1, shows: ["1 a = [ … ]", "5 b"])
    }

    // MARK: Sections and environments

    func testSections() {
        check("ini", "; a\n[one]\nb = 1\n\n; two\n[two]\nc = 2\n", close: 2, 6, shows: ["1 ; a", "2 [one] …", "4 ", "5 ; two", "6 [two] …"])
        check("toml", "[a]\nb = [\n  1,\n  2,\n]\n\n[[c]]\nd = 1", close: 2, 7, shows: ["1 [a]", "2 b = [ … ]", "6 ", "7 [[c]] …"])
        check("latex", "\\begin{document}\n\\begin{a}\nx\n\\end{a}\n\\end{document}", close: 2, shows: ["1 \\begin{document}", "2 \\begin{a} … \\end{a}", "5 \\end{document}"])
    }

    func testNoBlocks() {
        let text = "a {\n  b\n  c\n}\n"
        for language in ["plaintext", "diff", "log", "dotenv", "markdown", "gitignore"] { XCTAssertEqual(headers(language, text), [], language) }
    }

    func testLineEndings() {
        check("json", "{\r\n  \"a\": [\r\n    1\r\n  ],\r\n  \"b\": 1\r\n}\r\n", close: 2, shows: ["1 {", "2   \"a\": [ … ],", "5   \"b\": 1", "6 }"])
        check("json", "{\n  \"ç😀\": [\n    1\n  ], \"😀\": 1\n}", close: 2, shows: ["1 {", "2   \"ç😀\": [ … ], \"😀\": 1", "5 }"])
    }

    /// Long lines are shown in pieces; the pieces belong to one line of the file.
    func testWrappedLines() {
        check("json", "{\n  \"a\": [\"xxxx\nyyyy\",\n    1\n  ],\n  \"b\": 1\n}", close: 3, shows: ["1 {", "2   \"a\": [\"xxxx", "3 yyyy\", … ],", "6   \"b\": 1", "7 }"],
              wrapped: [false, false, true, false, false, false, false])
        check("python", "def f():\n    a = 1\n0000\n    b\nc", close: 1, shows: ["1 def f(): …", "5 c"], wrapped: [false, false, true, false, false])
    }

    // MARK: All

    func testFoldAllKeepsTheOuterBlock() {
        var (s, index) = state("{\n  \"a\": {\n    \"b\": [\n      1\n    ]\n  },\n  \"c\": [\n    2\n  ]\n}", "json")
        s.closeAll()
        XCTAssertEqual(shown("{\n  \"a\": {\n    \"b\": [\n      1\n    ]\n  },\n  \"c\": [\n    2\n  ]\n}", s, index), ["1 {", "2   \"a\": { … },", "7   \"c\": [ … ]", "10 }"])
        s.toggle(1)
        XCTAssertEqual(s.hidden, [3..<5, 7..<9], "the block inside stays closed")
        s.toggle(1); s.toggle(1, nested: true)
        XCTAssertEqual(s.hidden, [7..<9], "with Option the blocks inside open too")
        s.openAll()
        XCTAssertEqual(s.hidden, [])
    }

    /// Every sample file with all its blocks closed.
    func testGoldenFolds() throws {
        var out = ""
        for name in allFixtures {
            let doc = try loadDocument(name)
            var (s, index) = state(doc.text, doc.languageID)
            guard !s.folds.isEmpty else { continue }
            s.closeAll()
            out += "=== \(name) (\(doc.languageID))\n" + shown(doc.text, s, index).map { String($0.prefix(160)) }.joined(separator: "\n") + "\n\n"
        }
        if let diff = Golden.checkText(out, golden: goldenURL("folds.txt")) { XCTFail(diff) }
    }

    /// Cut and damaged files: every block still has lines to hide and an end inside them.
    func testDamagedFiles() throws {
        var random = SystemRandomNumberGenerator()
        for name in allFixtures {
            let doc = try loadDocument(name)
            for round in 0..<12 {
                var text = doc.text
                if round > 0 {
                    var c = Array(text)
                    guard c.count > 4 else { continue }
                    for _ in 0..<(1 + c.count / 60) { c[Int.random(in: 0..<c.count, using: &random)] = "{}[]()<>/\"'\n\t `*#é😀".randomElement()! }
                    text = String(c.prefix(Int.random(in: 1...c.count, using: &random)))
                }
                let (s, index) = state(text, doc.languageID)
                var before = -1
                for fold in s.folds {
                    let ok = fold.line > before && fold.hidden.lowerBound == fold.line + 1 && !fold.hidden.isEmpty && fold.hidden.upperBound <= index.count
                    guard ok else { XCTFail("\(name): \(fold) of \(index.count) lines\n\(text)"); return }
                    if let tail = fold.tail {
                        let last = index.contentRange(of: fold.hidden.upperBound - 1, in: text as NSString)
                        guard tail.length > 0, tail.location >= last.location, NSMaxRange(tail) == NSMaxRange(last) else { XCTFail("\(name): tail of \(fold)\n\(text)"); return }
                    }
                    before = fold.line
                }
            }
        }
    }
}

/// Closing blocks in the preview: what is shown, clicks, copying, hidden values, places on the screen.
@MainActor
final class FoldViewTests: XCTestCase {
    override func setUp() async throws { L10n.turkish = false }

    static let package = "{\n  \"name\": \"demo\",\n  \"scripts\": {\n    \"build\": \"tsc\",\n    \"note\": \"a { b\"\n  },\n  \"files\": [\"dist\"],\n  \"keywords\": [\n    \"one\",\n    \"two\"\n  ]\n}\n"

    /// In a window that is never shown, for events.
    private func open(_ text: String, _ name: String, numbers: Bool = true, size: NSSize = NSSize(width: 700, height: 400)) async throws -> (CodePreviewView, NSWindow) {
        let url = try write(text, name, in: tempDirectory())
        var settings = SharedSettings()
        settings.showLineNumbers = numbers
        let made = try await CodePreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: settings))
        let view = try XCTUnwrap(made as? CodePreviewView)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        await view.waitForFolds()
        view.layoutSubtreeIfNeeded()
        return (view, window)
    }

    /// Lines on screen (from 1) and their top edges below that of the visible part.
    private func rows(_ view: CodePreviewView) -> [(line: Int, y: CGFloat)] {
        var rows: [(Int, CGFloat)] = []
        CodeTextLayout.enumerateLines(of: view.textView, in: view.textView.visibleRect, index: view.codeView.lineIndex!) { line, frame, _, _ in
            rows.append((line + 1, frame.minY - view.scrollView.contentView.bounds.minY))
        }
        return rows
    }

    private func click(_ target: NSView, _ point: NSPoint, _ window: NSWindow, option: Bool = false) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: target.convert(point, to: nil), modifierFlags: option ? .option : [], timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let root = try XCTUnwrap(window.contentView?.superview)
        XCTAssertTrue(window.contentView?.hitTest(root.convert(event.locationInWindow, from: nil)) === target, "something else is at \(point)")
        // The panel may be behind another window, and it moves when its background is dragged.
        XCTAssertTrue(target.acceptsFirstMouse(for: event))
        XCTAssertFalse(target.mouseDownCanMoveWindow)
        target.mouseDown(with: event)
    }

    private func arrow(_ view: CodePreviewView, line: Int) throws -> NSPoint {
        let gutter = try XCTUnwrap(view.gutter), y = try XCTUnwrap(rows(view).first { $0.line == line }).y
        return NSPoint(x: gutter.bounds.maxX - 7, y: gutter.convert(NSPoint(x: 0, y: y + view.scrollView.contentView.bounds.minY + 6), from: view.textView).y)
    }

    private func mark(_ view: CodePreviewView, line: Int) -> (dots: NSRect, tail: String?)? {
        var found: (NSRect, String?)?
        CodeTextLayout.enumerateLines(of: view.textView, in: view.textView.visibleRect, index: view.codeView.lineIndex!) { l, frame, _, fragment in
            if l == line - 1, let m = view.folding?.mark(line: l, fragment: fragment) { found = (m.dots.offsetBy(dx: frame.minX, dy: frame.minY), m.tail?.string) }
        }
        return found
    }

    func testClicks() async throws {
        let (view, window) = try await open(Self.package, "package.json")
        let gutter = try XCTUnwrap(view.gutter)
        XCTAssertEqual(rows(view).map(\.line), Array(1...12))
        XCTAssertNil(mark(view, line: 3))
        try click(gutter, arrow(view, line: 3), window)
        XCTAssertEqual(rows(view).map(\.line), [1, 2, 3, 7, 8, 9, 10, 11, 12])
        XCTAssertEqual(mark(view, line: 3)?.tail, "},")
        XCTAssertFalse(view.textView.string.contains("tsc"))
        // A line without a block, then the mark itself.
        try click(gutter, arrow(view, line: 2), window)
        XCTAssertEqual(rows(view).count, 9)
        let dots = try XCTUnwrap(mark(view, line: 3)).dots
        try click(view.textView, NSPoint(x: dots.midX, y: dots.midY), window)
        XCTAssertEqual(rows(view).map(\.line), Array(1...12))
        XCTAssertEqual(view.textView.string, Self.package)
        // Option takes the blocks inside along.
        try click(gutter, arrow(view, line: 1), window, option: true)
        XCTAssertEqual(rows(view).map(\.line), [1])
        try click(gutter, arrow(view, line: 1), window)
        XCTAssertEqual(rows(view).map(\.line), [1, 2, 3, 7, 8, 12])
        try click(gutter, arrow(view, line: 1), window, option: true)
        try click(gutter, arrow(view, line: 1), window, option: true)
        XCTAssertEqual(rows(view).map(\.line), Array(1...12))
    }

    func testFoldAllControl() async throws {
        let (view, _) = try await open(Self.package, "package.json")
        func title() -> String? { (view.header.accessories.first as? InlineControl)?.title }
        XCTAssertEqual(title(), "Fold all")
        view.foldButton?.performClick(nil)
        XCTAssertEqual(rows(view).map(\.line), [1, 2, 3, 7, 8, 12])
        XCTAssertEqual(title(), "Unfold all")
        view.foldButton?.performClick(nil)
        XCTAssertEqual(rows(view).map(\.line), Array(1...12))
        XCTAssertEqual(title(), "Fold all")
        XCTAssertEqual(view.header.accessories.count, 1)
    }

    func testCopyIncludesClosedBlocks() async throws {
        let (view, _) = try await open(Self.package, "package.json")
        let board = NSPasteboard(name: NSPasteboard.Name("dikiz-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        func copied(_ range: NSRange) -> String? {
            view.textView.setSelectedRange(range)
            XCTAssertTrue(view.textView.writeSelection(to: board, types: view.textView.writablePasteboardTypes))
            return board.string(forType: .string)
        }
        view.folding?.toggleAll()
        let shown = view.textView.string as NSString
        XCTAssertEqual(copied(NSRange(location: 0, length: shown.length)), Self.package)
        XCTAssertNotNil(board.data(forType: .rtf))
        // From the closed line into the next one: with the block. The closed line alone: without.
        let start = shown.range(of: "\"scripts\"").location, next = shown.range(of: "\"files\"")
        XCTAssertEqual(copied(NSRange(location: start, length: next.upperBound - start)), "\"scripts\": {\n    \"build\": \"tsc\",\n    \"note\": \"a { b\"\n  },\n  \"files\"")
        XCTAssertEqual(copied(NSRange(location: start, length: 12)), "\"scripts\": {")
        // The selection stays on its text when blocks open.
        view.textView.setSelectedRange(next)
        view.folding?.toggleAll()
        XCTAssertEqual((view.textView.string as NSString).substring(with: view.textView.selectedRange()), "\"files\"")
    }

    /// Closed blocks have their colours, also when they closed before the colouring was done.
    func testColoursSurvive() async throws {
        let text = "{\n" + (0..<4_000).map { "  \"k\($0)\": {\n    \"a\": \($0)\n  },\n" }.joined() + "  \"z\": 1\n}\n"
        let (view, _) = try await open(text, "big.json")
        view.folding?.toggleAll()
        XCTAssertTrue(view.isFullyColoured)
        let (plain, _) = try await open(text, "big.json")
        plain.colourAllNow()
        view.folding?.toggleAll()
        XCTAssertEqual(view.textView.string, text)
        func colours(_ view: CodePreviewView) throws -> [String] {
            let storage = try XCTUnwrap(view.textView.textStorage)
            var runs: [String] = []
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { a, range, _ in
                    runs.append("\(range) \((a[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)?.description ?? "-") \((a[.font] as? NSFont)?.fontName ?? "-")")
                }
            }
            return runs
        }
        XCTAssertEqual(try colours(view), try colours(plain))
        XCTAssertNotNil(view.textView.textLayoutManager)
    }

    /// Showing and hiding values keeps closed blocks closed, and nothing hidden gets into the view.
    func testHiddenValues() async throws {
        let (view, _) = try await open("[Interface]\nPrivateKey = ZmFrZWZha2VmYWtlZmFrZWZha2VmYWtlZmFrZWZha2U=\nAddress = 10.0.0.2/32\n\n[Peer]\nPublicKey = abc=\nEndpoint = a:1\n", "wg0.conf")
        XCTAssertEqual(view.header.accessories.compactMap { ($0 as? InlineControl)?.title }, ["Fold all", "Show values"])
        view.folding?.toggle(line: 0)
        XCTAssertEqual(rows(view).map(\.line), [1, 4, 5, 6, 7])
        view.toggleEnvValuesForTesting()
        XCTAssertEqual(rows(view).map(\.line), [1, 4, 5, 6, 7])
        view.toggleEnvValuesForTesting()
        view.folding?.toggle(line: 0)
        XCTAssertEqual(rows(view).map(\.line), Array(1...7))
        XCTAssertFalse(view.textView.string.contains("ZmFr"))
        view.textView.selectAll(nil)
        view.folding?.toggleAll()
        XCTAssertFalse(try XCTUnwrap(view.folding?.selectedText()).string.contains("ZmFr"))
    }

    func testWithoutLineNumbers() async throws {
        let (view, window) = try await open(Self.package, "package.json", numbers: false)
        XCTAssertFalse(view.showsLineNumbers)
        try click(XCTUnwrap(view.gutter), arrow(view, line: 3), window)
        XCTAssertEqual(rows(view).map(\.line), [1, 2, 3, 7, 8, 9, 10, 11, 12])
        // JSON Lines have no numbers of their own, but each record is a block.
        let (records, _) = try await open("{\"a\": 1, \"b\": 2}\n{\"a\": 2}\n", "a.jsonl")
        XCTAssertFalse(records.showsLineNumbers)
        XCTAssertEqual(records.gutter?.hasArrows, true)
        // Nothing to close: no empty column.
        let (plain, _) = try await open("A=1\nB=2\n", "app.env")
        XCTAssertEqual(plain.gutter?.hasArrows, false)
        let (bare, _) = try await open("a = 1\nb = 2\nc = 3\n", "a.ini", numbers: false)
        XCTAssertNil(bare.gutter)
        XCTAssertTrue(bare.header.accessories.isEmpty)
    }

    func testVoiceOver() async throws {
        let (view, _) = try await open(Self.package, "package.json")
        let gutter = try XCTUnwrap(view.gutter)
        func arrows() throws -> [NSAccessibilityElement] { try XCTUnwrap(gutter.accessibilityChildren() as? [NSAccessibilityElement]) }
        XCTAssertEqual(try arrows().map { $0.accessibilityLabel() }, ["Lines 1 to 12", "Lines 3 to 6", "Lines 8 to 11"])
        XCTAssertEqual(try arrows()[1].accessibilityRole(), .disclosureTriangle)
        XCTAssertTrue(try arrows()[1].accessibilityPerformPress())
        XCTAssertEqual(rows(view).map(\.line), [1, 2, 3, 7, 8, 9, 10, 11, 12])
        XCTAssertEqual(try arrows().map { $0.accessibilityValue() as? Int }, [1, 0, 1])
    }

    /// The find bar looks at the text of the view.
    func testFindingOpensBlocks() async throws {
        let (view, _) = try await open(Self.package, "package.json")
        view.folding?.toggleAll()
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.hideFindInterface.rawValue
        view.textView.performTextFinderAction(item)
        XCTAssertFalse(view.textView.string.contains("tsc"))
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        view.textView.performTextFinderAction(item)
        XCTAssertEqual(view.textView.string, Self.package)
    }

    /// A line longer than any other one appears when its block closes.
    func testWidthOfTheMark() async throws {
        let (view, _) = try await open("f({\n  a,\n}, \"" + String(repeating: "x", count: 60) + "\");\n", "a.js", size: NSSize(width: 300, height: 200))
        view.folding?.toggle(line: 0)
        view.layoutSubtreeIfNeeded()
        var end: CGFloat = 0
        CodeTextLayout.enumerateLines(of: view.textView, in: view.textView.visibleRect, index: view.codeView.lineIndex!) { l, frame, _, fragment in
            if let m = view.folding?.mark(line: l, fragment: fragment) { end = frame.minX + m.bounds.maxX }
        }
        XCTAssertGreaterThan(end, 400)
        XCTAssertLessThanOrEqual(end, view.textView.frame.width)
    }

    /// A long file: the line under the pointer keeps its place, and so does the top line with "Fold all".
    func testPlacesInALongFile() async throws {
        let text = "{\n" + (0..<9_000).map { "  \"item\($0)\": {\n    \"id\": \($0),\n    \"tags\": [\n      1\n    ]\n  },\n" }.joined() + "  \"end\": 1\n}\n"
        let (view, _) = try await open(text, "long.json", size: NSSize(width: 900, height: 700))
        let folding = try XCTUnwrap(view.folding), last = folding.index.count
        XCTAssertEqual(folding.state.folds.count, 18_001)
        for place in [0.0, 0.5, 0.97] {
            view.textView.scrollRangeToVisible(NSRange(location: folding.index.starts[Int(Double(last) * place) + 30], length: 1))
            view.layoutSubtreeIfNeeded()
            let row = try XCTUnwrap(rows(view).dropFirst(4).first { ($0.line - 2) % 6 == 0 })
            for closed in [true, false] {
                XCTAssertTrue(folding.toggle(line: row.line - 1))
                let now = rows(view)
                XCTAssertEqual(try XCTUnwrap(now.first { $0.line == row.line }).y, row.y, accuracy: 1, "line \(row.line)")
                XCTAssertEqual(now.contains { $0.line == row.line + 1 }, !closed)
                for (a, b) in zip(now, now.dropFirst()) { XCTAssertEqual(b.y - a.y, 15, accuracy: 1) }
            }
        }
        view.textView.scrollRangeToVisible(NSRange(location: folding.index.starts[last / 2], length: 1))
        view.layoutSubtreeIfNeeded()
        let top = try XCTUnwrap(rows(view).first)
        folding.toggleAll()
        let closed = try XCTUnwrap(rows(view).first)
        XCTAssertTrue(closed.line <= top.line && closed.line > top.line - 6, "\(top) \(closed)")
        XCTAssertEqual(closed.y, top.y, accuracy: 1)
        view.textView.scrollToEndOfDocument(nil)
        view.textView.scrollToEndOfDocument(nil)
        XCTAssertEqual(rows(view).last?.line, last)
        folding.toggleAll()
        XCTAssertEqual(view.textView.string, text)
    }

    /// Files over 2 MB are coloured as one scrolls and have no arrows.
    func testVeryLargeFile() async throws {
        let (view, _) = try await open(String(repeating: "func a() {\n  b()\n}\n", count: 130_000), "big.swift")
        XCTAssertEqual(view.document.colourMode, .visibleOnly)
        XCTAssertNil(view.folding)
        XCTAssertEqual(view.gutter?.hasArrows, false)
        XCTAssertTrue(view.header.accessories.isEmpty)
    }

    func testGoldenFoldedPreviews() async throws {
        let yaml = "services:\n  web:\n    image: nginx\n    ports:\n      - \"80:80\"\n\n  # Database\n  db:\n    image: postgres\nvolumes:\n  data: {}\n"
        for (name, text, lines) in [("package.json", Self.package, [3, 8]), ("compose.yml", yaml, [2])] {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let (view, _) = try await open(text, name)
                view.colourAllNow()
                for line in lines { XCTAssertEqual(view.folding?.toggle(line: line - 1), true) }
                let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 520, height: 260), appearance: NSAppearance(named: appearance)))
                if let diff = Golden.checkImage(png, golden: goldenURL("folded-\(name)-\(suffix).png"), tolerance: 0.004) { XCTFail("\(name) \(suffix): \(diff)") }
            }
        }
    }
}
