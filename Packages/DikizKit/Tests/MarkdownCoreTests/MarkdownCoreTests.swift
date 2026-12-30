import AppKit
import Core
import RenderKit
import XCTest
@testable import MarkdownCore

/// Markdown -> HTML walker: GFM, front matter, wikilinks, callouts, math, Mermaid, sanitizing.
final class MarkdownHTMLTests: XCTestCase {
    func html(_ md: String, _ configure: (inout MarkdownOptions) -> Void = { _ in }) -> String {
        var o = MarkdownOptions()
        o.language = "en"
        configure(&o)
        return MarkdownHTML.document(md, options: o).html
    }

    func testGFMTableAlignmentAndHeadingIDs() {
        let h = html("# Hi\n\n| a | b | c |\n|:--|--:|:-:|\n| 1 | 2 | 3 |\n\n# Hi\n")
        XCTAssertTrue(h.contains("<h1 id=\"hi\">Hi</h1>"))
        XCTAssertTrue(h.contains("<h1 id=\"hi-1\">Hi</h1>"))
        XCTAssertTrue(h.contains("<table>"))
        XCTAssertTrue(h.contains("<th style=\"text-align:left\">a</th>"))
        XCTAssertTrue(h.contains("<td style=\"text-align:right\">2</td>"))
        XCTAssertTrue(h.contains("<td style=\"text-align:center\">3</td>"))
    }

    func testStrikethroughAutolinkTasksAndTightLists() {
        let h = html("~~old~~ https://example.com\n\n- [x] done\n- [ ] todo\n")
        XCTAssertTrue(h.contains("<del>old</del>"))
        XCTAssertTrue(h.contains("<a href=\"https://example.com\""))
        XCTAssertTrue(h.contains("<ul class=\"tasks\">"))
        XCTAssertTrue(h.contains("task-box checked"))
        XCTAssertTrue(h.contains("<li class=\"task\"><span class=\"task-box\""))
        XCTAssertFalse(h.contains("<p>done"), "tight list items have no <p>")
    }

    func testFootnotesNumberedWithBackrefs() {
        let h = html("A[^x] and B[^y].\n\n[^y]: Second.\n[^x]: First.\n")
        XCTAssertTrue(h.contains("<sup class=\"fn-ref\"><a href=\"#fn-1\" id=\"fnref-1-1\">1</a></sup>"))
        XCTAssertTrue(h.contains("<sup class=\"fn-ref\"><a href=\"#fn-2\" id=\"fnref-2-1\">2</a></sup>"))
        XCTAssertTrue(h.contains("<li id=\"fn-1\"><p>First. <a class=\"fn-back\" href=\"#fnref-1-1\""))
        XCTAssertTrue(h.contains("<section class=\"footnotes\">"))
    }

    func testRawHTMLIsSanitized() {
        let h = html("<script>alert(1)</script>\n\nText <kbd>K</kbd> <b onclick=\"x()\">b</b> <script>evil()</script> end <!-- hidden -->\n\n<div onclick=\"x\">block <img src=x onerror=alert(1) alt=\"pic\"></div>\n")
        XCTAssertFalse(h.contains("<script"))
        XCTAssertFalse(h.contains("alert(1)"))
        XCTAssertFalse(h.contains("evil()"), "text inside an inline <script> is dropped")
        XCTAssertFalse(h.contains("onclick"))
        XCTAssertFalse(h.contains("onerror"))
        XCTAssertFalse(h.contains("hidden"))
        XCTAssertTrue(h.contains("<kbd>K</kbd>"))
        XCTAssertTrue(h.contains("<b>b</b>"))
        XCTAssertTrue(h.contains("img-ph"), "raw <img> becomes a placeholder chip")
    }

    func testDangerousLinksDropped() {
        let h = html("[x](javascript:alert(1)) [y](JaVaScRiPt:alert(2)) [z](data:text/html,hi) [ok](#top)")
        XCTAssertFalse(h.lowercased().contains("javascript:"))
        XCTAssertFalse(h.contains("data:text/html"))
        XCTAssertTrue(h.contains("href=\"#top\""))
    }

    func testImagesBecomePlaceholdersUnlessData() {
        let h = html("![rel](img/a.png) ![remote](https://example.com/b.png) ![inline](data:image/png;base64,iVBORw0KGgo=)")
        XCTAssertTrue(h.contains("Image not available in preview: img/a.png"))
        XCTAssertTrue(h.contains("Remote image (not loaded): https://example.com/b.png"))
        XCTAssertTrue(h.contains("<img src=\"data:image/png;base64,iVBORw0KGgo=\" alt=\"inline\">"))
        XCTAssertEqual(h.components(separatedBy: "<img").count, 2)
    }

    func testWikilinks() {
        let h = html("See [[Page]], [[target|Alias]], [[Note#Part]], ![[pic.png]], ![[Other]] and `[[code]]`.")
        XCTAssertTrue(h.contains("<span class=\"wikilink\" title=\"Page\">Page</span>"))
        XCTAssertTrue(h.contains("<span class=\"wikilink\" title=\"target\">Alias</span>"))
        XCTAssertTrue(h.contains("Note › Part"))
        XCTAssertTrue(h.contains("img-ph"))
        XCTAssertTrue(h.contains("wikilink embed"))
        XCTAssertTrue(h.contains("<code>[[code]]</code>"))
        XCTAssertEqual(html("[[a\\|b]]", { $0.wikilinks = false }).contains("wikilink"), false)
    }

    func testCallouts() {
        let gh = html("> [!NOTE]\n> Body text.\n")
        XCTAssertTrue(gh.contains("<div class=\"callout callout-note\"><div class=\"callout-title\">"))
        XCTAssertTrue(gh.contains("Note</div>"))
        XCTAssertTrue(gh.contains("Body text."))
        XCTAssertFalse(gh.contains("[!NOTE]"))
        let folded = html("> [!warning]- Careful *now*\n> Hidden.\n")
        XCTAssertTrue(folded.contains("<details class=\"callout callout-warning\"><summary class=\"callout-title\">"))
        XCTAssertTrue(folded.contains("Careful now"))
        XCTAssertFalse(folded.contains(" open>"))
        let open = html("> [!tip]+ Title\n> Shown.\n")
        XCTAssertTrue(open.contains("callout-tip\" open>"))
        let custom = html("> [!custom-thing]\n> x\n")
        XCTAssertTrue(custom.contains("callout-note"))
        let plain = html("> just a quote\n")
        XCTAssertTrue(plain.contains("<blockquote>"))
    }

    func testMath() {
        let doc = MarkdownHTML.document("Inline $a_1 * b_2$ and $$x^2$$ costs $5 and $10. Escaped \\$3\\$. `$code$`\n\n```math\n\\frac{1}{2}\n```\n")
        XCTAssertTrue(doc.hasMath)
        XCTAssertTrue(doc.html.contains("<span class=\"math\">a_1 * b_2</span>"))
        XCTAssertTrue(doc.html.contains("<span class=\"math display\">x^2</span>"))
        XCTAssertTrue(doc.html.contains("costs $5 and $10"))
        XCTAssertTrue(doc.html.contains("<code>$code$</code>"))
        XCTAssertTrue(doc.html.contains("<div class=\"math-block\"><span class=\"math display\">\\frac{1}{2}"))
        XCTAssertFalse(doc.html.contains("<em>"), "underscores/asterisks inside math are not emphasis")
        let noMath = MarkdownHTML.document("Price $5.", options: MarkdownOptions())
        XCTAssertFalse(noMath.hasMath)
        let shell = MarkdownHTML.document("It costs $10 and `$HOME` is set, see `$PATH`.")
        XCTAssertFalse(shell.hasMath, "a dollar inside a code span never closes math")
        XCTAssertTrue(shell.html.contains("<code>$HOME</code>"))
        XCTAssertTrue(MarkdownHTML.document("GitHub form $`a_1+b`$.").html.contains("<span class=\"math\">a_1+b</span>."))
    }

    func testMathInsideFencedCodeIsUntouched() {
        let h = html("```python\nx = \"$a$\"\n```\n\n    $indented$\n")
        XCTAssertTrue(h.contains("$a$"))
        XCTAssertTrue(h.contains("$indented$"))
        XCTAssertFalse(h.contains("class=\"math"))
    }

    func testMermaidFence() {
        let doc = MarkdownHTML.document("```mermaid\ngraph TD\n  A-->B\n```\n")
        XCTAssertTrue(doc.hasMermaid)
        XCTAssertTrue(doc.html.contains("<div class=\"mermaid-block\">"))
        XCTAssertTrue(doc.html.contains("A--&gt;B"))
    }

    func testCodeIsColouredThroughTheCodeLaneAPI() {
        let h = html("```swift\nlet x = 1\n```\n")
        XCTAssertTrue(h.contains("<pre class=\"code\" data-lang=\"swift\"><code>"))
        XCTAssertTrue(h.contains("--l:#"), "tokens carry light colours")
        XCTAssertTrue(h.contains("--d:#"), "and dark colours")
        let unknown = html("```nosuchlang\nlet x = 1\n```\n")
        XCTAssertFalse(unknown.contains("--l:"))
    }

    func testCRLFAndBOM() {
        let doc = MarkdownHTML.document("\u{FEFF}---\r\ntitle: T\r\n---\r\n# H\r\n\r\ntext\r\n")
        XCTAssertEqual(doc.title, "T")
        XCTAssertTrue(doc.html.contains("<h1 id=\"h\">H</h1>"))
        XCTAssertFalse(MarkdownHTML.normalise("a\r\nb\rc").utf8.contains(13))
        XCTAssertEqual(MarkdownHTML.normalise("a\r\nb\rc"), "a\nb\nc")
    }

    func testMalformedInputsDoNotCrash() {
        let inputs = [
            "```\nunclosed fence", "---\nunclosed: frontmatter", String(repeating: ">", count: 20_000) + " deep",
            String(repeating: "- ", count: 5_000) + "x", String(repeating: "*", count: 50_000), String(repeating: "[", count: 30_000),
            String(repeating: "$", count: 30_000), String(repeating: "[[", count: 10_000), "> [!", "> [!]", "| a |\n|---|\n" + String(repeating: "| x |\n", count: 3000),
            "[^1]\n\n[^1]: " + String(repeating: "[^1]", count: 1000), "<details><summary>s</summary>\n\nx\n\n</div></details></details>",
            String(repeating: "<b>", count: 5000), "$$\n" + String(repeating: "x", count: 20_000), "\u{0}\u{1}\u{FFFF}",
        ]
        for input in inputs {
            let start = Date()
            let doc = MarkdownHTML.document(input)
            XCTAssertLessThan(Date().timeIntervalSince(start), 2, "slow for input prefix \(input.prefix(20))")
            XCTAssertFalse(doc.html.contains("<script"))
        }
    }

    func testWikilinkEdges() {
        XCTAssertTrue(html("[[[a]] [[]] [[b").contains("[<span class=\"wikilink\" title=\"a\">a</span> [[]] [[b"))
        XCTAssertFalse(html("[[" + String(repeating: "x", count: 301) + "]]").contains("wikilink"))
        XCTAssertTrue(html("[[" + String(repeating: "ş", count: 300) + "]]").contains("wikilink"))
    }

    func testUnbalancedUserHTMLCannotCloseOurElements() {
        let h = html("> [!NOTE]\n> </div></div></details> after\n")
        XCTAssertEqual(h.components(separatedBy: "</div>").count - 1, h.components(separatedBy: "<div").count - 1, "every div we open is closed once")
        XCTAssertEqual(h.components(separatedBy: "</div>").count - 1, 3, "title, body and wrapper; the user's end tags are dropped")
        XCTAssertFalse(h.contains("</details>"))
    }
}

final class FrontmatterTests: XCTestCase {
    func testYAMLTableWithChipsAndWikilinks() throws {
        let doc = MarkdownHTML.document(try String(contentsOf: fixture("notes.md"), encoding: .utf8))
        let fm = try XCTUnwrap(doc.frontmatter)
        XCTAssertEqual(fm.format, .yaml)
        XCTAssertEqual(fm.entries?.map(\.0), ["name", "description", "type", "scope", "created", "tags", "related"])
        XCTAssertTrue(doc.html.contains("<table class=\"frontmatter\">"))
        XCTAssertTrue(doc.html.contains("<span class=\"chip tag\">#quicklook</span>"))
        XCTAssertTrue(doc.html.contains("<span class=\"wikilink\" title=\"plan-taslağı\">plan-taslağı</span>"))
        XCTAssertEqual(doc.title, "Dikiz Markdown örneği", "no title key: first H1")
    }

    func testInvalidYAMLIsShownRaw() {
        let (fm, body) = Frontmatter.split("---\nkey: [unclosed\n---\nbody")
        XCTAssertNotNil(fm)
        XCTAssertNil(fm?.entries)
        XCTAssertEqual(body, "body")
        let h = MarkdownHTML.document("---\nkey: [unclosed\n---\nbody").html
        XCTAssertTrue(h.contains("<details class=\"frontmatter\" open>"))
    }

    func testThematicBreakIsNotFrontmatter() {
        let (fm, body) = Frontmatter.split("---\nJust text\n---\n")
        XCTAssertNil(fm)
        XCTAssertEqual(body, "---\nJust text\n---\n")
    }

    func testTOMLAndMultiMarkdown() {
        let (toml, _) = Frontmatter.split("+++\ntitle = \"T\"\ntags = [\"a\", \"b\"]\n[extra]\nx = 1\n+++\nbody")
        XCTAssertEqual(toml?.format, .toml)
        XCTAssertEqual(toml?.title, "T")
        XCTAssertEqual(toml?.value("tags"), .list([.scalar("a"), .scalar("b")]))
        let (mmd, rest) = Frontmatter.split("Title: Hello\nAuthor: Me\n\n# Body", multimarkdown: true)
        XCTAssertEqual(mmd?.format, .multimarkdown)
        XCTAssertEqual(mmd?.title, "Hello")
        XCTAssertEqual(rest, "# Body")
        XCTAssertNil(Frontmatter.split("# Not metadata\n\ntext", multimarkdown: true).0)
    }

    func testAliasBombIsBounded() {
        var yaml = "---\na: &a [x, x, x, x, x, x, x, x, x, x]\n"
        var prev = "a"
        for i in 0..<12 {
            let name = "l\(i)"
            yaml += "\(name): &\(name) [*\(prev), *\(prev), *\(prev), *\(prev), *\(prev), *\(prev), *\(prev), *\(prev), *\(prev), *\(prev)]\n"
            prev = name
        }
        yaml += "---\nbody\n"
        let start = Date()
        let doc = MarkdownHTML.document(yaml)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertLessThan(doc.html.utf8.count, 2_000_000)
    }
}

final class VariantTests: XCTestCase {
    /// Measured 2026-12-19: a .tutorial rendered as one run-on paragraph and an indented code block.
    func testDocCTutorialDirectivesBecomeMarkdown() throws {
        XCTAssertEqual(DocumentKind.detect(url: URL(fileURLWithPath: "/t/A.tutorial")), .docc)
        XCTAssertEqual(DocumentKind.detect(url: URL(fileURLWithPath: "/t/A.guide")), .docc)
        let page = DocumentRenderer.page(text: try String(contentsOf: fixture("sensors.tutorial"), encoding: .utf8), kind: .docc,
                                         fileName: "sensors.tutorial", language: "en")
        XCTAssertEqual(page.title, "Setting Up Sensors")
        XCTAssertTrue(page.html.contains("<h2 id=\"create-the-reading-model\">Create the reading model</h2>"), page.html)
        XCTAssertTrue(page.html.contains("Step 2"))
        XCTAssertTrue(page.html.contains("<p>Start with a small value type that stores one reading.</p>"))
        XCTAssertTrue(page.html.contains("<code>Reading.swift</code>"))
        XCTAssertTrue(page.html.contains("<em>A temperature sensor on a breadboard.</em>"))
        XCTAssertTrue(page.html.contains("20 min"))
        XCTAssertTrue(page.html.contains("Check your understanding"))
        XCTAssertFalse(page.html.contains("@Step"), "no directive is shown as text")
        XCTAssertFalse(page.html.contains("<pre"), "prose is not an indented code block")
        XCTAssertFalse(page.html.contains("That's right"), "justifications are answers: not shown")

        let md = MarkdownVariants.preprocessDocC("""
        @Article(title: "Guide") {
            @Metadata {
                @Available(iOS, introduced: "17.0")
            }
            Text with
              a continuation.

            ```swift
            if ok {
                go()
            }
            ```
        }
        Top level
            indented code stays
        """, language: "tr")
        // Dedented by the block's own indentation: nested lists and continuations keep their relative indent.
        XCTAssertEqual(md, "# Guide\n\nText with\n  a continuation.\n\n```swift\nif ok {\n    go()\n}\n```\nTop level\n    indented code stays")
        // A truncated or broken file: no crash, the rest is kept. An argument list that never closes is text.
        XCTAssertEqual(MarkdownVariants.preprocessDocC("@Intro(title: \"Cut"), "@Intro(title: \"Cut")
        XCTAssertEqual(MarkdownVariants.preprocessDocC("}\n}\nText"), "Text")
        let unclosed = MarkdownVariants.preprocessDocC("@Image(source: \"a.png\", alt: \"Sad :(\"\n"
            + (1...12).map { "Line \($0)." }.joined(separator: "\n") + "\n@Step {\n    Last.\n}", language: "en")
        XCTAssertTrue(unclosed.hasPrefix("@Image(source: \"a.png\", alt: \"Sad :(\"\nLine 1.\nLine 2."), unclosed)
        XCTAssertTrue(unclosed.contains("Line 12.") && unclosed.contains("### Step 1\n\nLast."), unclosed)
        // Only DocC's own names are directives: SwiftUI property wrappers in prose stay text.
        let wrappers = MarkdownVariants.preprocessDocC("""
        @Steps {
            @Step {
                @State keeps the value.
                @MainActor isolates the view (see below).

                @Code(name: "View.swift", file: "view-01.swift")
            }
            @Custom(style: wide) {
                Inside.
            }
            After.
        }
        """, language: "en")
        XCTAssertEqual(wrappers, "### Step 1\n\n@State keeps the value.\n@MainActor isolates the view (see below).\n\n`View.swift` · `view-01.swift`\n\nInside.\nAfter.")
    }

    func testMDXImportsAndJSXBecomeCode() throws {
        let page = DocumentRenderer.page(text: try String(contentsOf: fixture("sample.mdx"), encoding: .utf8), kind: .mdx, fileName: "sample.mdx", language: "en")
        XCTAssertTrue(page.html.contains("data-lang=\"jsx\""))
        XCTAssertTrue(page.html.contains("Chart"))
        XCTAssertFalse(page.html.contains("a comment"))
        XCTAssertTrue(page.html.contains("<h1 id=\"mdx-document\">MDX document</h1>"))
    }

    func testQuartoChunksAndCallouts() throws {
        let page = DocumentRenderer.page(text: try String(contentsOf: fixture("sample.qmd"), encoding: .utf8), kind: .rmarkdown, fileName: "sample.qmd", language: "en")
        XCTAssertTrue(page.html.contains("data-lang=\"python\""))
        XCTAssertTrue(page.html.contains("data-lang=\"r\""))
        XCTAssertTrue(page.html.contains("callout callout-tip"))
        XCTAssertTrue(page.html.contains("İpucu"))
        XCTAssertEqual(page.title, "Quarto rapor")
    }

    func testMermaidFileSniffing() throws {
        XCTAssertEqual(MarkdownVariants.mermaidType(try String(contentsOf: fixture("flow.mmd"), encoding: .utf8)), "flowchart")
        XCTAssertNil(MarkdownVariants.mermaidType(try String(contentsOf: fixture("multi.mmd"), encoding: .utf8)))
        XCTAssertEqual(MarkdownVariants.mermaidType("---\ntitle: x\n---\nsequenceDiagram\n A->>B: hi"), "sequenceDiagram")
        let mmd = try DocumentRenderer.page(for: fixture("multi.mmd"), language: "en")
        XCTAssertFalse(mmd.needsMermaid)
        XCTAssertTrue(mmd.html.contains("<table class=\"frontmatter\">"))
        let flow = try DocumentRenderer.page(for: fixture("flow.mmd"), language: "en")
        XCTAssertTrue(flow.needsMermaid)
        XCTAssertTrue(flow.html.contains("mermaid-block"))
    }
}

final class NotebookTests: XCTestCase {
    func testParsesCellsOutputsAndImages() throws {
        let nb = try Notebook.parse(Data(contentsOf: fixture("notebook.ipynb")))
        XCTAssertEqual(nb.cells.count, 7)
        XCTAssertEqual(nb.language, "python")
        XCTAssertEqual(nb.title, "Sentetik defter")
        XCTAssertEqual(nb.firstImage?.mime, "image/png")
        let (body, math, _) = nb.html(language: "en")
        XCTAssertTrue(math)
        XCTAssertTrue(body.contains("In [1]:"))
        XCTAssertTrue(body.contains("merhaba 3.14159"))
        XCTAssertTrue(body.contains("<img src=\"data:image/png;base64,"))
        XCTAssertTrue(body.contains("alt=\"nokta\""), "cell attachment resolved")
        XCTAssertTrue(body.contains("<table><thead>"))
        XCTAssertFalse(body.contains("onclick"))
        XCTAssertFalse(body.contains("<script"))
        XCTAssertFalse(body.contains("color:red"), "scoped <style> dropped")
        XCTAssertTrue(body.contains("ansi-fg1"))
        XCTAssertTrue(body.contains("<span class=\"math display\">\\frac{x}{2}</span>"))
        XCTAssertTrue(body.contains("raw cell text"))
    }

    func testScriptOnlyHTMLOutputFallsBack() {
        func body(_ data: String) -> String {
            let nb = "{\"nbformat\":4,\"metadata\":{},\"cells\":[{\"cell_type\":\"code\",\"source\":\"fig\",\"outputs\":[{\"output_type\":\"execute_result\",\"data\":{\(data)}}]}]}"
            return DocumentRenderer.page(data: Data(nb.utf8), kind: .notebook, fileName: "a.ipynb", language: "en").html
        }
        let plot = "\"text/html\":\"<div id='x' class='plotly'> </div><script>Plotly.newPlot()</script>\""
        XCTAssertTrue(body(plot + ",\"text/plain\":\"Figure(3 traces)\"").contains("<pre>Figure(3 traces)</pre>"))
        XCTAssertTrue(body(plot).contains("Interactive widget (not shown)"))
        XCTAssertTrue(body("\"text/html\":\"<b>x</b>\",\"text/plain\":\"plain\"").contains("<b>x</b>"))
        XCTAssertTrue(body("\"text/html\":\"<img src='data:image/png;base64,AA=='>\",\"text/plain\":\"plain\"").contains("<img src=\"data:image/png"))
    }

    func testNbformat3AndGarbage() throws {
        let v3 = """
        {"nbformat": 3, "metadata": {}, "worksheets": [{"cells": [
          {"cell_type": "heading", "level": 2, "source": "Old"},
          {"cell_type": "code", "input": "print(1)", "prompt_number": 1, "outputs": [{"output_type": "stream", "stream": "stdout", "text": "1"}]}
        ]}]}
        """
        let nb = try Notebook.parse(Data(v3.utf8))
        XCTAssertEqual(nb.cells.count, 2)
        XCTAssertEqual(nb.title, "Old")
        XCTAssertThrowsError(try Notebook.parse(Data("not json".utf8)))
        XCTAssertThrowsError(try Notebook.parse(Data("{\"a\": 1}".utf8)))
        let page = DocumentRenderer.page(data: Data("{broken".utf8), kind: .notebook, fileName: "x.ipynb", language: "en")
        XCTAssertTrue(page.html.contains("{broken"), "invalid notebooks fall back to text")
    }
}

final class MHTMLTests: XCTestCase {
    func testParsesPartsAndInlinesResources() throws {
        let archive = try XCTUnwrap(MHTMLArchive.parse(Data(contentsOf: fixture("page.mhtml"))))
        XCTAssertEqual(archive.parts.count, 6)
        XCTAssertEqual(archive.root?.contentType, "text/html")
        XCTAssertEqual(archive.subject, "Sentetik Web Arşivi")
        XCTAssertTrue(archive.root?.text.contains("İlk paragraf") == true, "quoted-printable UTF-8 decoded")
        let (html, title) = archive.renderPage(language: "en")
        XCTAssertEqual(title, "Sentetik Web Arşivi")
        XCTAssertTrue(html.contains("font-family:Georgia"), "linked stylesheet inlined")
        XCTAssertTrue(html.contains("background:url(&quot;data:image/png;base64,"), "url() in a style attribute inlined")
        XCTAssertFalse(html.contains("missing.png"), "unresolvable url() in the stylesheet is removed")
        XCTAssertTrue(html.contains("<img src=\"data:image/png;base64,"), "img src inlined")
        XCTAssertGreaterThanOrEqual(html.components(separatedBy: "<img src=\"data:image/png").count - 1, 2, "cid: image inlined")
        XCTAssertFalse(html.lowercased().contains("<script"))
        XCTAssertFalse(html.contains("onload"))
        XCTAssertFalse(html.contains("<iframe"))
        XCTAssertFalse(html.contains("evil.example"))
        XCTAssertFalse(html.contains("javascript:"))
        XCTAssertTrue(html.contains("href=\"https://example.com/next\""))
        XCTAssertTrue(html.contains("script-src 'none'"))
        XCTAssertTrue(html.contains("Web archive"))
        XCTAssertTrue(archive.firstText().contains("İlk paragraf"))
    }

    /// `chromium.mhtml` is a real `Page.captureSnapshot` of a synthetic page: Chromium moves each
    /// inline <style> to a part that only has `Content-Location: cid:css-…`.
    func testChromiumSnapshotKeepsItsInlineStyles() throws {
        let archive = try XCTUnwrap(MHTMLArchive.parse(Data(contentsOf: fixture("chromium.mhtml"))))
        let (html, title) = archive.renderPage(language: "en")
        XCTAssertEqual(title, "Chromium capture")
        XCTAssertTrue(html.contains(".hero { background: rgb(0, 51, 102)"), "inline <style> found through Content-Location")
        XCTAssertTrue(html.contains("stroke='rgba(0, 0, 0, 0.5)'"), "a quoted url() with parentheses survives")
        XCTAssertTrue(html.contains(".after { color: red;"))
        XCTAssertTrue(html.contains("<html class=\"dark-ready\" lang=\"en\" data-theme=\"plain\">") || html.contains("<html class=\"dark-ready\" data-theme=\"plain\" lang=\"en\">"))
        XCTAssertTrue(html.contains("<body class=\"home\" style=\"margin:40px\">"))
        XCTAssertTrue(html.contains("<button class=\"after\" type=\"button\">Press me</button>"))
    }

    func testCSSRewriter() {
        let parts = [MHTMLArchive.Part(headers: ["content-type": "image/png", "content-location": "https://e.com/a b.png"], body: Data([1])),
                     MHTMLArchive.Part(headers: ["content-type": "text/css", "content-location": "https://e.com/x.css"], body: Data("i{color:red}".utf8))]
        let archive = MHTMLArchive(headers: [:], parts: parts, rootIndex: nil)
        func css(_ s: String) -> String { var budget = 1_000; return archive.rewriteCSS(s, base: "https://e.com/", budget: &budget) }
        XCTAssertEqual(css("a{background:url(\"data:image/svg+xml,<svg fill='rgb(1, 2, 3)'/>\") no-repeat}b{color:red}"),
                       "a{background:url(\"data:image/svg+xml,<svg fill='rgb(1, 2, 3)'/>\") no-repeat}b{color:red}")
        XCTAssertEqual(css("a{background:URL( 'https://e.com/a b.png' )}"), "a{background:url(\"data:image/png;base64,AQ==\")}")
        XCTAssertEqual(css("a{background:url(https://x.com/t.png)}b{}"), "a{background:none}b{}")
        XCTAssertEqual(css("@import url(\"x.css\") screen;b{}"), "i{color:red}b{}")
        XCTAssertEqual(css("@import 'missing.css';b{content:\"url(x)\"}/* url(y) */"), "b{content:\"url(x)\"}/* url(y) */")
        XCTAssertEqual(css("a{background:url(\"data:image/png,\\\"}</style>x\")}"), "a{background:url(\"data:image/png,%22}</style>x\")}", "escaped quotes cannot end the string")
        XCTAssertEqual(css("a{background:url(\"data:text/html,x\")}"), "a{background:none}")
        XCTAssertEqual(css("a{background:url(x"), "a{background:none")
        // Imports that import each other stop at the budget instead of multiplying.
        let bomb = (0..<3).map { i in
            MHTMLArchive.Part(headers: ["content-type": "text/css", "content-location": "https://e.com/\(i).css"],
                              body: Data((String(repeating: "@import '\(i + 1).css';", count: 300) + String(repeating: "a{}", count: 10_000)).utf8))
        }
        var budget = 2_000_000
        XCTAssertLessThan(MHTMLArchive(headers: [:], parts: bomb, rootIndex: nil).rewriteCSS("@import '0.css';", base: "https://e.com/", budget: &budget).utf8.count, 2_100_000)
    }

    func testMalformedArchives() {
        XCTAssertNil(MHTMLArchive.parse(Data()))
        XCTAssertNil(MHTMLArchive.parse(Data("no headers here".utf8)))
        let single = MHTMLArchive.parse(Data("Content-Type: text/html\r\n\r\n<p>x</p>".utf8))
        XCTAssertEqual(single?.parts.count, 1)
        let noEnd = MHTMLArchive.parse(Data("Content-Type: multipart/related; boundary=\"b\"\r\n\r\n--b\r\nContent-Type: text/html\r\n\r\n<p>cut".utf8))
        XCTAssertEqual(noEnd?.root?.text, "<p>cut")
        XCTAssertEqual(MHTMLArchive.decodeEncodedWords("=?utf-8?B?w4dvaw==?= ok"), "Çok ok")
        XCTAssertEqual(String(decoding: MHTMLArchive.decodeQuotedPrintable(Array("a=3Db=\r\nc".utf8)), as: UTF8.self), "a=bc")
    }
}

final class ManPageTests: XCTestCase {
    func testManMacros() throws {
        let text = try String(contentsOf: fixture("ls-like.1"), encoding: .utf8)
        XCTAssertTrue(ManPage.isRoff(text))
        let man = ManPage.render(text)
        XCTAssertEqual(man.title, "DIKIZ")
        XCTAssertEqual(man.section, "1")
        XCTAssertEqual(man.nameLine, "dikiz - preview files in Quick Look")
        XCTAssertEqual(man.synopsis.first, "dikiz [-v] [-o file] path...")
        XCTAssertTrue(man.html.contains("<h2>DESCRIPTION</h2>"))
        XCTAssertTrue(man.html.contains("<h3>Options</h3>"))
        XCTAssertTrue(man.html.contains("<dt><b>-v</b></dt>"))
        XCTAssertTrue(man.html.contains("<i>preview</i>"))
        XCTAssertTrue(man.html.contains("“text”"))
        XCTAssertTrue(man.html.contains("<dt>•</dt><dd>A bullet item.</dd>\n<dd>\n<pre>indented  literal\n  block\n</pre>\n</dd>\n</dl>"), ".RS continues the list item")
        XCTAssertTrue(man.html.contains("<b>qlmanage</b>(1),"))
    }

    /// The text of a condition is a line of its own; one line holds a limited number of them.
    func testManConditionsOnOneLine() {
        func html(_ line: String) -> String { ManPage.render(".TH A 1\n.SH NAME\n\(line)\nlast\n").html }
        XCTAssertTrue(html(".if n first").contains("first"))
        XCTAssertFalse(html(".if t first").contains("first"))
        XCTAssertTrue(html(".if n .if !t .B first").contains("<b>first</b>"))
        XCTAssertFalse(html(".if n .ie t first").contains("first"))
        XCTAssertTrue(html(".ie t first\n.el .if n second").contains("second"))
        for count in [32, 33, 20_000] {
            let page = html(String(repeating: ".if n ", count: count) + "first")
            XCTAssertEqual(page.contains("first"), count <= 32, "\(count)")
            XCTAssertTrue(page.contains("last"), "\(count)")
        }
    }

    func testMdocMacros() throws {
        let man = ManPage.render(try String(contentsOf: fixture("tool.8"), encoding: .utf8))
        XCTAssertEqual(man.title, "DIKIZD")
        XCTAssertEqual(man.section, "8")
        XCTAssertEqual(man.manual, "System Manager’s Manual")
        XCTAssertEqual(man.nameLine, "dikizd — thumbnail helper daemon")
        XCTAssertEqual(man.synopsis.first, "dikizd [-dv] [-c config] directory ...")
        XCTAssertTrue(man.html.contains("<dt><b>-d</b></dt>"))
        XCTAssertTrue(man.html.contains("<b>syslog</b>(3)."))
        XCTAssertTrue(man.html.contains("<ul>"))
        XCTAssertTrue(man.html.contains("“quotes”."))
        XCTAssertTrue(man.html.contains("<i>/etc/dikiz.conf</i>"))
    }

    func testBibliographyEntries() {
        let man = ManPage.render(".Dd x\n.Dt A 1\n.Sh SEE ALSO\n.Xr b 1\n.Rs\n.%T \"UNIX Style\"\n.%A Rob Pike\n.%A Brian W. Kernighan\n.%D 1983\n.Re\n.Pp\nend\n.Rs\n.%A Solo\n.%J Journal\n.Sh BUGS\nnone\n")
        XCTAssertTrue(man.html.contains("<p>Rob Pike and Brian W. Kernighan, <i>UNIX Style</i>, 1983.</p>"), man.html)
        XCTAssertTrue(man.html.contains("Solo, <i>Journal</i>."), "an unclosed .Rs ends with its section")
        XCTAssertTrue(man.html.contains("<h2>BUGS</h2>"))
    }

    func testNonRoffFallsBackToText() throws {
        let text = try String(contentsOf: fixture("rotated.1"), encoding: .utf8)
        XCTAssertFalse(ManPage.isRoff(text))
        let page = DocumentRenderer.page(text: text, kind: .man, fileName: "rotated.1", language: "en")
        XCTAssertTrue(page.html.contains("synthetic log line one"))
        XCTAssertTrue(page.html.contains("Not a roff manual page"))
        XCTAssertNil(MarkdownThumbnails.textBlocks(text, kind: .man), "thumbnail declines (TextThumbnail draws text)")
    }

    func testWindowsLineEndingsLongHeadersAndRedirects() {
        let header = String(repeating: ".\\\" licence line\r\n", count: 90)
        let crlf = header + ".Dd Oct 6, 2011\r\n.Dt TOOL 8\r\n.Os\r\n.Sh NAME\r\n.Nm tool\r\n.Nd a tool\r\n"
        XCTAssertTrue(ManPage.isRoff(crlf))
        XCTAssertEqual(ManPage.render(crlf).nameLine, "tool — a tool")
        XCTAssertFalse(ManPage.isRoff("line one\r\nline two\r\n"))
        let redirect = ManPage.render(".so man1/builtin.1\n")
        XCTAssertEqual(redirect.nameLine, "→ man1/builtin.1")
        XCTAssertTrue(redirect.html.contains("man1/builtin.1"))
    }

    /// gensprep.8 (ICU): `\fB` inside a quoted `.BR` argument made the rest of the page bold.
    func testFontChangesInsideFontMacrosDoNotLeak() {
        let src = ".TH tool 8\n.SH SYNOPSIS\n.B tool\n[\n.BR \"\\-h\\fP, \\fB\\-?\\fP, \\fB\\-\\-help\"\n]\n.SH DESCRIPTION\n.B tool\nreads files.\n.SH OPTIONS\n.TP\n.BI \"\\-s\\fP, \\fB\\-\\-sourcedir\" \" source\"\nSet the source.\n"
        let html = ManPage.render(src).html
        XCTAssertTrue(html.contains("<b>tool</b>\n[\n<b>-h</b>, <b>-?</b>, <b>--help</b>\n]"), html)
        XCTAssertTrue(html.contains("<p><b>tool</b>\nreads files.</p>"), "DESCRIPTION is roman again: \(html)")
        XCTAssertTrue(html.contains("<dt><b>-s</b>, <b>--sourcedir</b><i> source</i></dt><dd>Set the source.</dd>"), html)
        XCTAssertEqual(html.components(separatedBy: "<b>").count, html.components(separatedBy: "</b>").count, "balanced tags")
    }

    /// png.5 (libpng): `.BR "libpng"(3), " zlib"(3)` alternates fonts per quoted argument, as mandoc does.
    func testClosingQuoteEndsMacroArgument() {
        XCTAssertEqual(ManPage.arguments("\"libpng\"(3), \" zlib\"(3), \" \" and"), ["libpng", "(3),", " zlib", "(3),", " ", "and"])
        XCTAssertEqual(ManPage.arguments("\"a \"\"b\"\" c\" d \"\""), ["a \"b\" c", "d", ""])
        let html = ManPage.render(".TH PNG 5\n.SH \"SEE ALSO\"\n.BR \"libpng\"(3), \" zlib\"(3), \" deflate\"(5), \" \" and \" zlib\"(5)\n").html
        XCTAssertTrue(html.contains("<h2>SEE ALSO</h2>"), html)
        XCTAssertTrue(html.contains("<b>libpng</b>(3),<b> zlib</b>(3),<b> deflate</b>(5),<b> </b>and<b> zlib</b>(5)"), html)
    }

    func testConditionalsAndDefinitionsAreNotExecuted() {
        let man = ManPage.render(".de XX\n.SH HIDDEN\n..\n.TH T 1\n.ie n .SH NROFF\n.el .SH TROFF\n.if t \\{\\\n.SH NEVER\n.\\}\n.so /etc/passwd\nbody \\*(lqq\\*(rq \\[u00E7] \\N'65'\n")
        XCTAssertFalse(man.html.contains("HIDDEN"))
        XCTAssertTrue(man.html.contains("NROFF"))
        XCTAssertFalse(man.html.contains("TROFF"))
        XCTAssertFalse(man.html.contains("NEVER"))
        XCTAssertFalse(man.html.contains("passwd"))
        XCTAssertTrue(man.html.contains("“q” ç A"))
    }
}

final class FeedTests: XCTestCase {
    func testRSS() throws {
        let feed = FeedDocument.parse(try Data(contentsOf: fixture("feed.rss")))
        XCTAssertEqual(feed.kind, .rss)
        XCTAssertEqual(feed.title, "Dikiz Test Akışı")
        XCTAssertEqual(feed.items.count, 2)
        XCTAssertEqual(feed.items[0].author, "Yazar Bir")
        XCTAssertEqual(feed.items[0].summary, "HTML özet metni.")
        XCTAssertEqual(feed.items[1].title, "İkinci yazı & dahası")
        let html = feed.bodyHTML(language: "en")
        XCTAssertTrue(html.contains("2 items"))
        XCTAssertFalse(html.contains("<script"))
    }

    func testAtomAndOPML() throws {
        let atom = FeedDocument.parse(try Data(contentsOf: fixture("feed.atom")))
        XCTAssertEqual(atom.kind, .atom)
        XCTAssertEqual(atom.items.first?.link, "https://example.org/e1")
        XCTAssertEqual(atom.items.first?.author, "Author A")
        let opml = FeedDocument.parse(try Data(contentsOf: fixture("subs.opml")))
        XCTAssertEqual(opml.kind, .opml)
        XCTAssertEqual(opml.title, "Abonelikler")
        XCTAssertEqual(opml.outlineCount, 4)
        XCTAssertEqual(opml.outlines.first?.children.count, 2)
        XCTAssertTrue(opml.bodyHTML(language: "en").contains("https://example.com/feed.xml"))
    }

    func testForeignNamespacesDoNotReplaceItemFields() throws {
        let feed = FeedDocument.parse(try Data(contentsOf: fixture("media.rss")))
        XCTAssertEqual(feed.title, "Synthetic media feed")
        let item = try XCTUnwrap(feed.items.first)
        XCTAssertEqual(item.title, "A & B")
        XCTAssertEqual(item.summary, "First paragraph. Second.")
        XCTAssertEqual(item.author, "Writer")
        XCTAssertEqual(item.link, "https://example.com/1")
        XCTAssertEqual(item.date, "Sat, 19 Dec 2026 05:00:00 +0300")
        XCTAssertEqual(feed.items.count, 2)
        XCTAssertEqual(feed.items.last?.title, "Media title only stays out")
    }

    func testAtomXHTMLTextAndSource() throws {
        let feed = FeedDocument.parse(try Data(contentsOf: fixture("xhtml.atom")))
        XCTAssertEqual(feed.kind, .atom)
        XCTAssertEqual(feed.title, "Prefixed feed")
        let entry = try XCTUnwrap(feed.items.first)
        XCTAssertEqual(entry.title, "Hello bold world")
        XCTAssertEqual(entry.summary, "Para one with 1 < 2. Two")
        XCTAssertEqual(entry.author, "Entry Author")
        XCTAssertEqual(entry.link, "https://example.org/e1")
    }

    func testTruncatedFeedKeepsParsedItemsAndEntitiesAreNotExpanded() throws {
        let full = try Data(contentsOf: fixture("feed.rss"))
        let cut = FeedDocument.parse(full.prefix(full.count - 120))
        XCTAssertEqual(cut.items.count, 1)
        XCTAssertNotNil(cut.parseError)
        let xxe = "<?xml version=\"1.0\"?><!DOCTYPE r [<!ENTITY x SYSTEM \"file:///etc/passwd\">]><rss><channel><title>&x;</title></channel></rss>"
        let doc = FeedDocument.parse(Data(xxe.utf8))
        XCTAssertFalse(doc.title.contains("root"))
    }
}

final class SanitizerTests: XCTestCase {
    func testPolicies() {
        let policy = HTMLSanitizer.Policy(allowedTags: nil, allowedAttributes: nil)
        let out = HTMLSanitizer.sanitize("<a href=\"jav&#x61;script:alert(1)\" onclick=x>a</a><p style=x>p<div>unclosed<svg><script>x</script></svg><style>b{}</style><iframe src=x>i</iframe>", policy: policy)
        XCTAssertEqual(out, "<a>a</a><p>p<div>unclosed<svg></svg></div></p>")
        let nb = HTMLSanitizer.sanitize("<table border=1><tr><td colspan=\"2\" class=\"c\">x</td></tr></table></table><img src=\"https://x\"><img src=\"data:image/png;base64,AA==\">", policy: HTMLSanitizer.notebookPolicy())
        XCTAssertEqual(nb, "<table><tr><td colspan=\"2\">x</td></tr></table><img><img src=\"data:image/png;base64,AA==\">")
        var css = HTMLSanitizer.Policy(allowedTags: nil, allowedAttributes: nil)
        css.rewriteCSS = { $0 }
        XCTAssertEqual(HTMLSanitizer.sanitize("<style>a{}</style ><style>x</style><script>y</script>", policy: css), "<style>a{}</style><style>x</style>")
        XCTAssertEqual(HTMLSanitizer.sanitize("<style></style><img src=x></style>", policy: css), "<style></style><img>")
        XCTAssertTrue(HTMLSanitizer.escapeStyleContent("a</style><script>").contains("<\\/style>"))
        XCTAssertEqual(HTMLSanitizer.decodeEntities("&lt;&#65;&#x42;&colon;&bogus;"), "<AB:&bogus;")
    }

    func testStringsAreLocalised() {
        for key in MDStrings.Key.allCases {
            XCTAssertTrue(MDStrings.table.has(key.rawValue), "en \(key)")
            let tr = MDStrings.table.table("tr")
            XCTAssertTrue(tr[key.rawValue] != nil || tr[key.rawValue + "##other"] != nil, "tr \(key)")
        }
        XCTAssertEqual(MDStrings.format(.feedItems, 1, language: "en"), "1 item")
        XCTAssertEqual(MDStrings.format(.feedItems, 2, language: "en"), "2 items")
        XCTAssertEqual(MDStrings.format(.truncated, "2 MB", "9 MB", language: "tr"), "9 MB dosyanın ilk 2 MB bölümü gösteriliyor.")
    }

    func testANSI() {
        XCTAssertEqual(HTMLText.ansiToHTML("\u{1B}[0;31mred\u{1B}[0m <x>"), "<span class=\"ansi-fg1\">red</span> &lt;x&gt;")
        XCTAssertEqual(HTMLText.stripANSI("\u{1B}[1mbold\u{1B}[0m\u{1B}]0;title\u{07}x"), "boldx")
    }
}
