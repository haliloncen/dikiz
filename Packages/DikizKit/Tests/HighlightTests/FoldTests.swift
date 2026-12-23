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

    /// Tags whose attributes stand on the next lines, inside an element of the same name.
    func testTagsOverSeveralLines() {
        let cell = "function Cell({ c }) {\n  return (\n    <span className=\"item\">\n      {c.id ? (\n        <b>{c.id}</b>\n      ) : (\n        <span\n          className=\"empty\"\n        >\n          x\n        </span>\n      )}\n      <Tip>y</Tip>\n    </span>\n  );\n}"
        for language in ["tsx", "javascript"] {
            XCTAssertEqual(headers(language, cell), [1, 2, 3, 4, 6, 7], language)
            check(language, cell, close: 1, shows: ["1 function Cell({ c }) { … }"])
            check(language, cell, close: 3, shows: ["1 function Cell({ c }) {", "2   return (", "3     <span className=\"item\"> … </span>", "15   );", "16 }"])
            check(language, cell, close: 4, 7, shows: ["1 function Cell({ c }) {", "2   return (", "3     <span className=\"item\">", "4       {c.id ? ( …", "6       ) : (", "7         <span … </span>", "12       )}",
                                                      "13       <Tip>y</Tip>", "14     </span>", "15   );", "16 }"])
        }
        // An attribute that holds a tag, arrows in attributes, tags after text and far to the right.
        check("tsx", "a = (\n  <Route element={<Page />} on={() => x > 1}>\n    <i>1</i>\n  </Route>\n);", close: 2, shows: ["1 a = (", "2   <Route element={<Page />} on={() => x > 1}> … </Route>", "5 );"])
        check("tsx", "a = (\n  <p>\n    b · <p>\n      c\n    </p>\n  </p>\n);", close: 2, shows: ["1 a = (", "2   <p> … </p>", "7 );"])
        let far = String(repeating: " ", count: 40)
        check("tsx", "a = (\n  <p>\n\(far)<p>\n\(far)  c\n\(far)</p>\n  </p>\n);", close: 2, shows: ["1 a = (", "2   <p> … </p>", "7 );"])
        check("tsx", "a = (\n  <p>\n    1) one (%\n    {b}\n  </p>\n);", close: 1, shows: ["1 a = ( … );"])
        check("tsx", "a = (\n\(far)<p>\n\(far)  <b\n\(far)    c\n\(far)  >d</b>\n\(far)</p>\n);", close: 2, shows: ["1 a = (", "2 \(far)<p> … </p>", "7 );"])
        // Comparisons and generics are no tags.
        check("tsx", "function f<T>(a: Map<string, T>) {\n  const b = useState<string>();\n  for (let i = 0; i<n; i++) { if (i<m && m>i) g(); }\n  return b;\n}\nx();", close: 1, shows: ["1 function f<T>(a: Map<string, T>) { … }", "6 x();"])
    }

    func testTagsWithoutAnEnd() {
        check("xml", "<a>\n  <b\n    c=\"1\"\n    d=\"2\"/>\n  <e\n    f=\"1\"/>\n</a>", close: 2, shows: ["1 <a>", "2   <b … />", "5   <e", "6     f=\"1\"/>", "7 </a>"])
        check("html", "<p>\n  <input\n    a=\"1\"\n    b=\"2\">\n  c\n</p>", close: 2, shows: ["1 <p>", "2   <input … >", "5   c", "6 </p>"])
        check("tsx", "a = (\n  <>\n    <Item\n      b={1}\n      c={() => 2}\n    />\n  </>\n);", close: 3, shows: ["1 a = (", "2   <>", "3     <Item … />", "7   </>", "8 );"])
        check("tsx", "a = (\n  <>\n    <b/>\n  </>\n);", close: 2, shows: ["1 a = (", "2   <> … </>", "5 );"])
    }

    // MARK: Text that is no code

    /// Lines inside a string that begin with something else than plain text.
    func testLinesInsideStrings() {
        check("shell", "usage() {\n  cat <<EOF\nUsage: a\n$HOME {\nEOF\n  exit 1\n}\nusage", close: 1, shows: ["1 usage() { … }", "8 usage"])
        XCTAssertEqual(headers("shell", "usage() {\n  cat <<EOF\nUsage: a\n  b\nEOF\n  exit 1\n}\n"), [1, 2])
        let agent = "class Agent:\n    def prompt(self):\n        text = f\"\"\"\n{self.rules}\n\\t a\n\"\"\"\n        return text\n\n    def b(self):\n        pass\nx = 1"
        check("python", agent, close: 2, shows: ["1 class Agent:", "2     def prompt(self): …", "8 ", "9     def b(self):", "10         pass", "11 x = 1"])
        XCTAssertEqual(headers("python", agent), [1, 2, 3, 9])
    }

    /// Ruby's and PHP's grammars do not know here-documents: an apostrophe in one is no quote.
    func testHeredocs() {
        let formula = "class Foo < Formula\n  def caveats\n    <<~EOS\n      Don't forget {\n  end\n    EOS\n  end\n\n  test do\n    a\n  end\nend\nx = [\n  1,\n  2\n]"
        XCTAssertEqual(headers("ruby", formula), [1, 2, 3, 9, 13])
        check("ruby", formula, close: 2, 9, shows: ["1 class Foo < Formula", "2   def caveats … end", "8 ", "9   test do … end", "12 end", "13 x = [", "14   1,", "15   2", "16 ]"])
        check("ruby", "f(<<-A, <<-'B')\n  don't\n  A\n  can't\n  B\ndef g\n  1\nend", close: 6, shows: ["1 f(<<-A, <<-'B')", "2   don't", "3   A", "4   can't", "5   B", "6 def g … end"])
        // No here-documents.
        check("ruby", "class << self\n  def a\n    b <<c\n    d << E\n  end\nend", close: 2, shows: ["1 class << self", "2   def a … end", "6 end"])
        check("php", "<?php\nfunction a() {\n  return b(<<<HTML\n    Don't {\n    HTML);\n}\nfunction c() {\n  d();\n}", close: 2, 7, shows: ["1 <?php", "2 function a() { … }", "7 function c() { … }"])
        check("perl", "sub a {\n  print <<\"END\";\nDon't {\nEND\n}\nsub b {\n  1;\n}", close: 1, 6, shows: ["1 sub a { … }", "6 sub b { … }"])
    }

    /// The page around PHP code is text.
    func testPHPPages() {
        check("php", "<h1>What's new {</h1>\n<?php\nfunction a() {\n  return '<?xml version=\"1.0\"?>';\n}\n?>\n<p>Don't</p>\n<?php if ($a) { ?>\n  <b>it's</b>\n<?php } ?>\n", close: 3, 8,
              shows: ["1 <h1>What's new {</h1>", "2 <?php", "3 function a() { … }", "6 ?>", "7 <p>Don't</p>", "8 <?php if ($a) { ?> … } ?>"])
        check("php", "function a() {\n  b();\n}", close: 1, shows: ["1 function a() { … }"])
    }

    /// Both branches of `#if` may open the same block.
    func testPreprocessorBranches() {
        let text = "namespace a {\n#ifdef X\nvoid g() {\n#else\nvoid g(int) {\n#endif\n  b();\n}\nint z() {\n  return 1;\n}\n}  // a"
        check("cpp", text, close: 9, shows: ["1 namespace a {", "2 #ifdef X", "3 void g() {", "4 #else", "5 void g(int) {", "6 #endif", "7   b();", "8 }", "9 int z() { … }", "12 }  // a"])
        check("cpp", text, close: 1, shows: ["1 namespace a { … }  // a"])
        check("c", "#ifdef __cplusplus\nextern \"C\" {\n#endif\nint a(void);\n#ifdef __cplusplus\n}\n#endif\n", close: 2, shows: ["1 #ifdef __cplusplus", "2 extern \"C\" { … }", "7 #endif"])
    }

    func testTemplateEnds() {
        let text = "{{- if .a }}\n  a: 1\n{{- range .b }}\n    c: 1\n{{- end }}\n    ports:\n      - 1\n{{- end }}\n"
        check("yaml", text, close: 3, shows: ["1 {{- if .a }}", "2   a: 1", "3 {{- range .b }} … {{- end }}", "6     ports:", "7       - 1", "8 {{- end }}"])
        XCTAssertEqual(headers("yaml", text), [1, 3, 6])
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

    /// Several pieces, as with the Command key or a column: all are copied, and all stay selected.
    func testCopyOfSeveralSelections() async throws {
        let (view, _) = try await open(Self.package, "package.json")
        let board = NSPasteboard(name: NSPasteboard.Name("dikiz-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        func selected() -> [String] { view.textView.selectedRanges.map { (view.textView.string as NSString).substring(with: $0.rangeValue) } }
        let text = view.textView.string as NSString, scripts = text.range(of: "\"scripts\"").location
        view.textView.selectedRanges = [NSValue(range: text.range(of: "\"name\"")), NSValue(range: NSRange(location: scripts, length: text.range(of: "\"files\"").upperBound - scripts))]
        view.folding?.toggleAll()
        XCTAssertEqual(selected(), ["\"name\"", "\"scripts\": {\n  \"files\""])
        XCTAssertTrue(view.textView.writeSelection(to: board, types: view.textView.writablePasteboardTypes))
        XCTAssertEqual(board.string(forType: .string), "\"name\"\n\"scripts\": {\n    \"build\": \"tsc\",\n    \"note\": \"a { b\"\n  },\n  \"files\"")
        view.folding?.toggleAll()
        XCTAssertEqual(selected().first, "\"name\"")
        XCTAssertEqual(selected().count, 2)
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
        // Its matches are places in this text: the bar goes away when a block closes.
        XCTAssertTrue(view.scrollView.isFindBarVisible)
        view.folding?.toggleAll()
        XCTAssertFalse(view.scrollView.isFindBarVisible)
        XCTAssertFalse(view.textView.string.contains("tsc"))
    }

    /// Long lines that were broken up for display are still one line for the blocks, also without line numbers.
    func testBrokenUpLines() async throws {
        let long = "Here is the config: { \\\"a\\\": [ " + String(repeating: "1, ", count: 2_500) + "] } and that is all."
        let (chat, _) = try await open("{\"messages\": [{\"role\": \"user\", \"content\": \"\(long)\"}], \"id\": 1}\n{\"messages\": [], \"id\": 2}\n", "chat.jsonl")
        let folding = try XCTUnwrap(chat.folding), text = folding.index
        let first = try XCTUnwrap(folding.state.folds.first), tail = try XCTUnwrap(first.tail)
        XCTAssertEqual((chat.textView.string as NSString).substring(with: tail).first, "}")
        XCTAssertEqual((chat.textView.string as NSString).character(at: text.starts[first.hidden.upperBound - 1]), 0x7D, "the record ends with its own brace")
        // A minified script behind a long licence comment, pretty-printed.
        let head = "/*\n" + String(repeating: " * licence\n", count: 12) + " */\n"
        let body = (0..<300).map { "function f\($0)(a){var b=a+1;return b*\($0)}" }.joined()
        let (script, _) = try await open(head + body + "\n", "lib.min.js")
        XCTAssertGreaterThan(try XCTUnwrap(script.folding).state.folds.count, 300)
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

    /// Lines of very different lengths in a text that is not edited in place: TextKit only estimates their places. After every
    /// jump and every change there are lines on the screen, one below the other, and the clicked one is where it was.
    func testPlacesBetweenLongLines() async throws {
        let words = String(repeating: "lorem ipsum dolor sit amet ", count: 90)
        let text = "{\n" + (0..<700).map { i in
            "  \"m\(i)\": {\n    \"id\": \(i),\n    \"by\": {\n      \"name\": \"x\"\n    },\n    \"text\": \"\(words.prefix(i * 7_919 % 2_400))\"\n  },\n"
        }.joined() + "  \"end\": 1\n}\n"
        let (view, _) = try await open(text, "long.json", size: NSSize(width: 860, height: 560))
        let folding = try XCTUnwrap(view.folding), storage = view.textView.textStorage
        XCTAssertGreaterThan(text.utf8.count, 512 * 1_024)
        for step in 0..<24 {
            let share = CGFloat(step * 37 % 100) / 100
            view.scrollView.contentView.scroll(to: NSPoint(x: 0, y: (view.textView.frame.height - 500) * share))
            view.scrollView.reflectScrolledClipView(view.scrollView.contentView)
            turn()
            let before = rows(view), row = before.first { $0.y > 0 && folding.state.fold(onLine: $0.line - 1) != nil }
            XCTAssertFalse(before.isEmpty, "step \(step): nothing on the screen")
            if step % 4 == 3 { view.foldButton?.performClick(nil) } else if let row { XCTAssertTrue(folding.toggle(line: row.line - 1)) }
            turn()
            let now = rows(view)
            XCTAssertFalse(now.isEmpty, "step \(step): nothing on the screen after the change")
            for (a, b) in zip(now, now.dropFirst()) { XCTAssertEqual(b.y - a.y, 15, accuracy: 1, "step \(step), line \(b.line)") }
            let clip = view.scrollView.contentView.bounds
            if step % 4 != 3, let row, clip.minY > 1, clip.maxY < view.textView.frame.height - 1 {
                XCTAssertEqual(try XCTUnwrap(now.first { $0.line == row.line }, "step \(step)").y, row.y, accuracy: 1.5, "step \(step), line \(row.line)")
            }
            // With another storage TextKit can search for the visible part for ever.
            XCTAssertTrue(view.textView.textStorage === storage)
        }
    }

    private static func items(_ count: Int) -> String {
        "{\n" + (0..<count).map { "  \"item\($0)\": {\n    \"id\": \($0),\n    \"tags\": [\n      1\n    ]\n  },\n" }.joined() + "  \"end\": 1\n}\n"
    }

    /// Lets AppKit lay out and draw what is due.
    private func turn() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }

    /// Fold all, scroll in the overview, unfold all: the line at the top stays there. In a short file the text is edited in place.
    func testPlacesInAShortFile() async throws {
        for count in [300, 900, 1_500] { // 18, 56 and 95 KB
            let (view, _) = try await open(Self.items(count), "short.json", size: NSSize(width: 900, height: 500))
            let folding = try XCTUnwrap(view.folding)
            for item in [count / 5, count / 2, count * 4 / 5] {
                view.foldButton?.performClick(nil)
                turn()
                XCTAssertTrue(folding.hasClosed)
                view.scrollView.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(item) * 15 + 4))
                view.scrollView.reflectScrolledClipView(view.scrollView.contentView)
                turn()
                let closed = try XCTUnwrap(rows(view).first)
                XCTAssertGreaterThan(closed.line, 100)
                view.foldButton?.performClick(nil)
                turn()
                let open = try XCTUnwrap(rows(view).first)
                XCTAssertEqual(open.line, closed.line, "\(count) items, unfold all")
                XCTAssertEqual(open.y, closed.y, accuracy: 1)
                view.foldButton?.performClick(nil)
                XCTAssertEqual(try XCTUnwrap(rows(view).first).line, closed.line, "\(count) items, fold all")
                view.foldButton?.performClick(nil)
            }
        }
    }

    /// The blocks of a longer file are found after it is on the screen, and one may have scrolled by then.
    func testScrollingBeforeTheBlocksAreFound() async throws {
        let url = try write(Self.items(20_000), "long.json", in: tempDirectory())
        guard case let .code(prepared) = try CodePreview.load(url: url, catalogEntryID: nil, maskEnvValues: true, mode: .adaptive, fontSize: 12) else { return XCTFail() }
        XCTAssertNil(prepared.folds)
        for share in [0.02, 0.4, 0.9] {
            let view = CodePreviewView(prepared: prepared, showLineNumbers: true)
            view.frame = NSRect(x: 0, y: 0, width: 900, height: 500)
            view.layoutSubtreeIfNeeded()
            view.scrollView.contentView.scroll(to: NSPoint(x: 0, y: view.textView.frame.height * share))
            view.scrollView.reflectScrolledClipView(view.scrollView.contentView)
            view.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
            XCTAssertNil(view.folding)
            let before = try XCTUnwrap(rows(view).first)
            await view.waitForFolds()
            view.layoutSubtreeIfNeeded()
            turn()
            XCTAssertNotNil(view.folding)
            let after = try XCTUnwrap(rows(view).first)
            // Not hundreds of lines away; the colours, which arrive meanwhile, can move the text by a part of a line.
            XCTAssertEqual(Double(after.line), Double(before.line), accuracy: 1)
        }
    }

    /// The caret stays at its text, so Shift-click selects from there.
    func testCaret() async throws {
        let (view, _) = try await open(Self.items(9_000), "long.json")
        let folding = try XCTUnwrap(view.folding), text = view.textView.string as NSString
        view.textView.setSelectedRange(NSRange(location: text.range(of: "\"item20\"").location, length: 0))
        folding.toggleAll()
        XCTAssertEqual(view.textView.selectedRange(), NSRange(location: (view.textView.string as NSString).range(of: "\"item20\"").location, length: 0))
        folding.toggleAll()
        view.textView.setSelectedRange(NSRange(location: text.length, length: 0))
        folding.toggleAll()
        XCTAssertEqual(view.textView.selectedRange(), NSRange(location: (view.textView.string as NSString).length, length: 0))
    }

    /// Nobody but the gutter keeps the arrows VoiceOver asked for, and it must find them where they are.
    func testVoiceOverKeepsItsArrows() async throws {
        let (view, window) = try await open(Self.package, "package.json")
        let gutter = try XCTUnwrap(view.gutter)
        weak var second = (gutter.accessibilityChildren() as? [NSAccessibilityElement])?[1]
        XCTAssertNotNil(second)
        XCTAssertTrue((gutter.accessibilityChildren() as? [NSAccessibilityElement])?[1] === second)
        func isOnItsLine(_ line: Int) throws -> Bool {
            let element = try XCTUnwrap(second), y = try arrow(view, line: line)
            return element.accessibilityFrame().contains(window.convertPoint(toScreen: gutter.convert(y, to: nil)))
        }
        XCTAssertTrue(try isOnItsLine(3))
        XCTAssertTrue(try XCTUnwrap(second).accessibilityPerformPress())
        XCTAssertEqual(second?.accessibilityValue() as? Int, 0)
        window.setContentSize(NSSize(width: 700, height: 300))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(try isOnItsLine(3))
    }

    func testGutterKeepsItsTooltip() async throws {
        let (view, _) = try await open(Self.package, "package.json")
        let gutter = try XCTUnwrap(view.gutter)
        gutter.updateTrackingAreas()
        gutter.updateTrackingAreas()
        XCTAssertEqual(gutter.trackingAreas.filter { $0.owner === gutter }.count, 1)
        XCTAssertEqual(gutter.trackingAreas.filter { $0.owner !== gutter }.count, 1, "the tooltip's own")
    }

    /// Beside "Show values" in Finder's narrow column: the whole button or none.
    func testFoldAllInANarrowPane() async throws {
        let (view, window) = try await open("[Interface]\nPrivateKey = ZmFrZWZha2VmYWtlZmFrZWZha2VmYWtlZmFrZWZha2U=\nAddress = 10.0.0.2/32\n", "wg0.conf")
        let button = try XCTUnwrap(view.foldButton), full = button.frame.width
        XCTAssertGreaterThan(full, 40)
        for width in [CGFloat(200), 240, 280, 320, 360, 420, 700] {
            window.setContentSize(NSSize(width: width, height: 300))
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(button.frame.width == full && button.alphaValue == 1 || button.frame.width == 0 && button.alphaValue == 0, "\(width): \(button.frame.width)")
            XCTAssertGreaterThan(try XCTUnwrap(view.header.accessories.last).frame.width, 20)
        }
        XCTAssertEqual(button.frame.width, full)
        // The same button afterwards: the keyboard may be on it.
        button.performClick(nil)
        XCTAssertTrue(view.foldButton === button && button.window != nil)
        XCTAssertEqual(button.title, "Unfold all")
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(button.frame.width, button.intrinsicContentSize.width, accuracy: 1)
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
