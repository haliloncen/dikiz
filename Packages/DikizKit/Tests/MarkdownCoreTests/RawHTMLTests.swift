import XCTest
@testable import MarkdownCore

/// Raw HTML in Markdown: what is kept, what is text and what never reaches the page.
final class RawHTMLTests: XCTestCase {
    private func html(_ md: String) -> String {
        var o = MarkdownOptions()
        o.language = "en"
        return MarkdownHTML.document(md, options: o).html
    }

    // MARK: Tags mentioned in prose

    private static let rawTags = ["style", "script", "title", "textarea", "iframe", "xmp", "noembed", "noframes", "plaintext"]

    func testRawTextTagsInProseKeepTheRestOfTheDocument() {
        for tag in RawHTMLTests.rawTags {
            let h = html("Use the <\(tag)> tag here.\n\n# Heading\n\nNext *paragraph* with `code`.\n\n- item\n\n| a |\n|---|\n| cell |\n")
            XCTAssertTrue(h.contains("<p>Use the &lt;\(tag)&gt; tag here.</p>"), tag)
            XCTAssertTrue(h.contains("<h1 id=\"heading\">Heading</h1>"), tag)
            XCTAssertTrue(h.contains("<p>Next <em>paragraph</em> with <code>code</code>.</p>"), tag)
            XCTAssertTrue(h.contains("<li>item</li>"), tag)
            XCTAssertTrue(h.contains("<td>cell</td>"), tag)
            XCTAssertFalse(h.contains("<\(tag)"), tag)
        }
    }

    func testRawTextTagsInHeadingsCellsItemsAndCallouts() {
        for tag in RawHTMLTests.rawTags {
            let h = html("# The <\(tag)> element\n\n| a | b |\n|---|---|\n| <\(tag)> x | y |\n\n- one <\(tag)>\n- two\n\n> [!NOTE] About <\(tag)>\n> Body </\(tag)> text.\n\nEnd.\n")
            XCTAssertTrue(h.contains("The &lt;\(tag)&gt; element</h1>"), tag)
            XCTAssertTrue(h.contains("<td>&lt;\(tag)&gt; x</td><td>y</td>"), tag)
            XCTAssertTrue(h.contains("<li>one &lt;\(tag)&gt;</li>\n<li>two</li>"), tag)
            XCTAssertTrue(h.contains("About &lt;\(tag)&gt;</div>"), tag)
            XCTAssertTrue(h.contains("Body &lt;/\(tag)&gt; text."), tag)
            XCTAssertTrue(h.contains("<p>End.</p>"), tag)
        }
        XCTAssertEqual(MarkdownHTML.document("# The <title> element\n").title, "The <title> element")
    }

    /// A line that starts with the tag opens an HTML block that CommonMark ends at the end of the file.
    func testRawTextTagsAtLineStartKeepTheRestOfTheDocument() {
        for tag in RawHTMLTests.rawTags + ["pre", "!-- note"] {
            let h = html("<\(tag)> is a tag.\n\n# Heading\n\nNext **paragraph**.\n")
            XCTAssertTrue(h.contains("is a tag."), tag)
            XCTAssertTrue(h.contains("<h1 id=\"heading\">Heading</h1>"), tag)
            XCTAssertTrue(h.contains("<strong>paragraph</strong>"), tag)
        }
        let nested = html("- <style> in a list\n- second\n\n> <script> in a quote\n\nAfter.\n")
        XCTAssertTrue(nested.contains("&lt;style&gt; in a list"))
        XCTAssertTrue(nested.contains("&lt;script&gt; in a quote"))
        XCTAssertTrue(nested.contains("<p>After.</p>"))
        XCTAssertTrue(html("```html\n<style>\n```\n\n    <script>\n").contains("<code>&lt;script&gt;"), "code is left alone")
    }

    func testPairedRawTextElementsAreDroppedWithTheirContent() {
        let h = html("a <script>evil(`x`, *y*)</script> b <style>p{color:red}</style> c\n\n<style>\nh1{color:red}\n\nh2{color:red}\n</style>\n\n# Kept\n")
        XCTAssertTrue(h.contains("<p>a <em></em> b  c</p>"))
        XCTAssertFalse(h.contains("evil"))
        XCTAssertFalse(h.contains("color:red"))
        XCTAssertFalse(h.contains("&lt;"))
        XCTAssertTrue(h.contains("<h1 id=\"kept\">Kept</h1>"))
        let comment = html("<!-- hidden\n\nstill hidden -->\n\nshown\n")
        XCTAssertFalse(comment.contains("hidden"))
        XCTAssertTrue(comment.contains("<p>shown</p>"))
    }

    func testUnclosedInlineDetailsDoesNotFoldText() {
        XCTAssertTrue(html("Use <details> to fold text.\n").contains("Use &lt;details&gt; to fold text."))
        XCTAssertTrue(html("a <details><summary>S</summary>x</details> b\n").contains("a <details><summary>S</summary>x</details> b"))
    }

    func testPlaceholdersStayInTheSentence() {
        let h = html("# Open <slug>\n\nRun `x` for <id> and Array<T>, use a <button> or an <img>, <your name>.\n")
        XCTAssertTrue(h.contains("<h1 id=\"open-slug\">Open &lt;slug&gt;</h1>"), h)
        XCTAssertTrue(h.contains("for &lt;id&gt; and Array&lt;T&gt;, use a &lt;button&gt; or an &lt;img&gt;, &lt;your name&gt;."), h)
        XCTAssertEqual(html("a <Tip>paired</Tip> <center>c</center> <Card title=\"x\"> <Icon/> b\n"), "<p>a paired c   b</p>\n", "components and layout tags are markup")
        XCTAssertEqual(ThumbBlocks.markdown("# Open <slug>\n").map(\.plainText), ["Open <slug>"])
    }

    func testThumbnailShowsTheTagAndWhatFollows() throws {
        let blocks = ThumbBlocks.markdown("Use the <style> tag.\n\n<script> starts a line.\n\n# Heading\n")
        XCTAssertEqual(blocks.map(\.plainText), ["Use the <style> tag.", "<script> starts a line.", "Heading"])
    }

    // MARK: GitHub-style layout HTML

    func testLayoutHTMLIsKept() {
        XCTAssertEqual(html("<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>\n"),
                       "<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>\n\n")
        XCTAssertEqual(html("<p>one</p><p>two</p>\n"), "<p>one</p><p>two</p>\n\n")
        XCTAssertEqual(html("<ul><li>one</li><li>two</li></ul>\n"), "<ul><li>one</li><li>two</li></ul>\n\n")
        XCTAssertEqual(html("<h1 align=\"center\" onclick=\"x()\" style=\"color:red\">T</h1>\n"), "<h1 align=\"center\">T</h1>\n\n")
        XCTAssertEqual(html("<pre>\nline1\n  line2\n</pre>\n"), "<pre>\nline1\n  line2\n</pre>\n\n")
        XCTAssertEqual(html("<td colspan=\"2\">x\n"), "x\n\n", "no cell without a table")
        XCTAssertEqual(html("<table><tr><td rowspan=2>a<td>b<tr><td>c</table>\n"),
                       "<table><tr><td rowspan=\"2\">a</td><td>b</td></tr><tr><td>c</td></tr></table>\n\n", "implied end tags")
    }

    func testLinksAndImagesInRawHTML() {
        let h = html("<p align=\"center\">\n  <a href=\"https://example.com/?a=1&amp;b=2\"><img src=\"logo.png\" alt=\"Logo\"></a>\n  <img src=\"img/shot.png\">\n</p>\n\nText <a href=\"docs/x.md\" target=\"_blank\">link</a> <a href=\"javascript:alert(1)\">bad</a> <a href=\"data:text/html,x\">data</a>\n")
        XCTAssertTrue(h.contains("<p align=\"center\">"))
        XCTAssertTrue(h.contains("<a href=\"https://example.com/?a=1&amp;b=2\"><span class=\"img-ph\""))
        XCTAssertTrue(h.contains("Logo</span></a>"))
        XCTAssertTrue(h.contains("shot.png</span>"), "an image without alt text shows its file name")
        XCTAssertTrue(h.contains("<a href=\"docs/x.md\">link</a>"))
        XCTAssertTrue(h.contains("<a>bad</a>"))
        XCTAssertTrue(h.contains("<a>data</a>"))
        XCTAssertFalse(h.contains("<img"))
    }

    func testTagsBalanceAcrossBlocks() {
        XCTAssertEqual(html("<table>\n<tr><td>\n\n**x**\n\n</td><td>\n\n- y\n\n</td></tr>\n</table>\n\nafter\n"),
                       "<table>\n<tr><td>\n\n<p><strong>x</strong></p>\n</td><td>\n\n<ul>\n<li>y</li>\n</ul>\n</td></tr>\n</table>\n\n<p>after</p>\n")
        XCTAssertEqual(html("<details>\n<summary>S</summary>\n\n**bold**\n\n</details>\n\nafter\n"),
                       "<details>\n<summary>S</summary>\n\n<p><strong>bold</strong></p>\n</details>\n\n<p>after</p>\n")
        XCTAssertEqual(html("<p align=\"center\">\n\ntext\n\n</p>\n"), "<p align=\"center\">\n\n</p><p>text</p>\n\n\n", "our <p> ends theirs, as in a browser")
    }

    /// Whatever the user opens or closes, our own elements keep their structure.
    func testUserHTMLCannotLeaveItsContainer() {
        let quote = html("> <div>\n>\n> inside\n\noutside </div> x\n")
        XCTAssertEqual(quote, "<blockquote>\n<div>\n\n<p>inside</p>\n</div></blockquote>\n<p>outside  x</p>\n")
        let item = html("- <table><tr><td>\n\n  x\n- second </td></table></li></ul> y\n")
        XCTAssertTrue(item.contains("</td></tr></table></li>\n<li><p>second  y</p>"), item)
        let cell = html("| a | b |\n|---|---|\n| <td> </td></tr></table> | <ul><li>x</ul> |\n")
        XCTAssertTrue(cell.contains("<td> </td><td><ul><li>x</li></ul></td>"), cell)
        let callout = html("> [!NOTE]\n> </div></div></details></blockquote> after\n\n</main></div></body></html>\n\nend\n")
        XCTAssertEqual(callout.components(separatedBy: "</div>").count, callout.components(separatedBy: "<div").count)
        XCTAssertFalse(callout.contains("</main>"))
        XCTAssertFalse(callout.contains("</body>"))
        for piece in [quote, item, cell, callout] { XCTAssertTrue(isBalanced(piece), piece) }
    }

    func testRandomTagSoupStaysBalanced() {
        let pieces = ["<div>", "</div>", "<table>", "<tr>", "<td>", "</td>", "</table>", "<p>", "</p>", "<li>", "<ul>", "</ul>", "<details>", "</details>",
                      "<summary>", "<pre>", "</pre>", "<h2>", "</h2>", "<a href=\"x\">", "</a>", "<b>", "</b>", "<script>", "</script>", "<style>", "</title>",
                      "text", "**bold**", "\n\n", "\n", "\n\n> ", "\n- ", "\n\n| a | b |\n|---|---|\n| ", " | ", "$x^2$", "`code`", "[[link]]", "<br>", "<!--", "-->"]
        var rng = SeededRNG(state: 7)
        for round in 0..<400 {
            let md = (0..<Int.random(in: 2...40, using: &rng)).map { _ in pieces.randomElement(using: &rng)! }.joined()
            let h = html(md)
            XCTAssertTrue(isBalanced(h), "round \(round): \(md.debugDescription) -> \(h)")
            XCTAssertNil(h.range(of: "<(script|style|title|iframe)", options: .regularExpression), "round \(round)")
            XCTAssertNil(h.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{E000}\u{E001}")), "round \(round)")
        }
    }

    /// Block-level elements must nest; inline formatting may overlap (browsers repair that).
    private func isBalanced(_ html: String) -> Bool {
        let checked: Set<String> = ["div", "table", "thead", "tbody", "tr", "td", "th", "ul", "ol", "li", "details", "summary", "blockquote", "pre", "p", "h1", "h2", "section"]
        var stack: [String] = []
        let regex = try! NSRegularExpression(pattern: "<(/?)([a-z0-9]+)[^>]*>")
        let ns = html as NSString
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 2))
            guard checked.contains(name) else { continue }
            if m.range(at: 1).length == 0 { stack.append(name) } else if stack.popLast() != name { return false }
        }
        return stack.isEmpty
    }
}

/// Dollars that are math and dollars that are not.
final class InlineMathTests: XCTestCase {
    private func math(_ md: String) -> [String] {
        let (text, store) = MathStore.protect(md)
        XCTAssertEqual(store.restore(text), md, "the source can always be put back")
        return store.items.map(\.tex)
    }

    func testPricesVariablesAndTemplatesAreText() {
        let samples = [
            "**$3.99** (hesap para birimi US$)", "${HOST}:${PORT}", "`x` ${HOST}:$", "db.$lookup+$unwind", "çalıştır $(date +%s), md-cdn kuralı).\n- **T-06 $x",
            "Set $HOME/$USER and ${foo}-${bar} or US$100/CA$x.", "Set $HOME/$ now", "$600/ay). Fiyat JS ile gösteriliyor; statik çekimde \"$\"",
            "${min}–${max}", "\"${word}\" is a Mermaid keyword and cannot be a node id at the$", "$n/$total", "$e/$", "$g idMap'i, dryRun'da çöpe gidecek id'ler, toplu$",
            "$'dan ~120K$", "$(TOKEN) would expand to the literal VAULT: string and http $", "$MONGO_INITDB_ROOT_PASSWORD'ün yerelde değil konteynerde açı$",
            "between $10-$20", "from $5 to 10$", "$10/mo$", "$5–10$", "costs $5 US$ or 6", "\"$0\" \"$@\"", "kill $$ and echo $$", "$A$1:$B$2", "a$b$", "5$x$",
            "[buy for $5](https://example.com/a$) now", "$5 (10$", "`$a` and $b`$`", "$<b>x</b>$",
        ]
        for s in samples { XCTAssertEqual(math(s), [], s) }
        let listing = MarkdownHTML.document("**$3.99** (hesap para birimi US$)\n")
        XCTAssertTrue(listing.html.contains("<strong>$3.99</strong> (hesap para birimi US$)"))
        XCTAssertFalse(listing.hasMath)
        XCTAssertFalse(ThumbBlocks.markdown("Set $HOME/$USER now").contains { $0.plainText.contains("\u{E000}") })
        guard case .paragraph(let runs)? = ThumbBlocks.markdown("**$3.99** (hesap para birimi US$)").first else { return XCTFail("no paragraph") }
        XCTAssertEqual(runs, [ThumbBlock.Run("$3.99", .bold), ThumbBlock.Run(" (hesap para birimi US$)")])
    }

    func testRealMathIsKept() {
        let samples = [
            "x", "n", "1", "2n", "O(n)", "O(n \\log n)", "a + b", "n-1", "x < y", "a_1 * b_2", "f(x) = x^2", "\\alpha", "e^{i\\pi} + 1 = 0", "[0, 1)", "{n \\choose k}",
            "\\frac{1}{2}", "x \\text{ if the value is set}", "P(A \\mid B)", "\\{1, 2\\}", "3 + 4", "|x|", "x_{i,j}", "F = ma", "p < 0.05", "10^{-3}", "\\mathcal{N}(0, 1)", "\\$5",
            "\\hat{y}", "R^2", "\\beta_0 + \\beta_1 x", "n \\times m", "y \\sim x", "H_0: \\mu = 0", "f: A \\to B", "(x, y)", "100\\%", "5\\,\\text{km}",
            "f'(x)", "dx", "ABC", "\\Delta t", "\\sigma_{error}", "MSE = \\frac{1}{n}\\sum (y - \\hat y)^2", "y = mx + b", "x \\in \\mathbb{R}",
            "i = 1, \\ldots, n", "\\text{precision} = \\frac{TP}{TP + FP}", "TP + FP", "dx / dt", "a \\le b", "\\Pr[X = 1]", "a < b > c", "\\sin x \\cos y",
        ]
        for tex in samples { XCTAssertEqual(math("Let $\(tex)$, then"), [tex], tex) }
        XCTAssertEqual(math("the $n$th item, $i$-th row, ($x$), *$y$*, 函数$f(x)$的值"), ["n", "i", "x", "y", "f(x)"])
        XCTAssertEqual(math("costs $5, where $x = 5$ and $$y^2$$"), ["x = 5", "y^2"])
        XCTAssertEqual(math("wraps $a +\nb$ here"), ["a +\nb"])
    }

    func testMathInRawHTMLTitlesAndCode() {
        let doc = MarkdownHTML.document("""
        <details><summary>Cost $a_1$</summary>
        $$x < y$$ and <code>$b_1$</code>
        </details>

        Inline <kbd>$k_1$</kbd> <b>$m_1$</b> [t](u "with $c_1$") ![](v "title $d_1$") <a href="?q=$e_1$">l</a>
        """)
        XCTAssertTrue(doc.hasMath)
        XCTAssertTrue(doc.html.contains("<summary>Cost <span class=\"math\">a_1</span></summary>"))
        XCTAssertTrue(doc.html.contains("<span class=\"math display\">x &lt; y</span>"))
        XCTAssertTrue(doc.html.contains("<code>$b_1$</code>"))
        XCTAssertTrue(doc.html.contains("<kbd>$k_1$</kbd>"))
        XCTAssertTrue(doc.html.contains("<b><span class=\"math\">m_1</span></b>"))
        XCTAssertTrue(doc.html.contains("title=\"with $c_1$\""))
        XCTAssertTrue(doc.html.contains("title $d_1$"))
        XCTAssertTrue(doc.html.contains("href=\"?q=$e_1$\""))
        XCTAssertNil(doc.html.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{E000}\u{E001}")))
        XCTAssertFalse(MarkdownHTML.document("icon \u{E000}0\u{E001} and $x^2$").html.contains("\u{E000}"), "marks typed by the user cannot pose as math")
    }
}

/// Text built to make a careless scanner quadratic. Each case must finish in a second (debug build).
/// CPU time of this thread is measured, so other work on the machine does not change the result.
final class LinearTimeTests: XCTestCase {
    private func cpuSeconds(_ body: () -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
    }

    private func check(_ name: String, kind: DocumentKind = .markdown, _ text: String, limit: Double = 1, file: StaticString = #filePath, line: UInt = #line) {
        let page = cpuSeconds { _ = DocumentRenderer.page(text: text, kind: kind, fileName: "x", language: "en") }
        // Thumbnails read at most 64 KB.
        let head = String(decoding: text.utf8.prefix(64 * 1024), as: UTF8.self)
        let thumb = cpuSeconds { _ = MarkdownThumbnails.textBlocks(head, kind: kind) }
        print(String(format: "PERF stress %@ (%d KB): page %.0f ms, thumbnail blocks %.0f ms", name, text.utf8.count / 1024, page * 1000, thumb * 1000))
        XCTAssertLessThan(page, limit, "page: \(name)", file: file, line: line)
        XCTAssertLessThan(thumb, 0.5, "thumbnail: \(name)", file: file, line: line)
    }

    private func repeated(_ s: String, bytes: Int) -> String { String(repeating: s, count: bytes / s.utf8.count) }

    func testRepeatedDelimiters() {
        check("[[a ", repeated("[[a ", bytes: 1 << 19) + "]]")
        check("[[ with far ]]", repeated("[[", bytes: 1 << 17) + repeated("a", bytes: 1 << 17) + "]]")
        check("$a ", repeated("$a ", bytes: 1 << 19))
        check("$$a ", repeated("$$a ", bytes: 1 << 19))
        check("$ with escapes", repeated("$\\$", bytes: 1 << 19))
        check("$x^2$", repeated("$x^2$ ", bytes: 1 << 18))
        check("growing backtick runs", (1..<1480).map { String(repeating: "`", count: $0) + " a" }.joined(separator: " ") + " $x")
        check("`$a", repeated("`$a ", bytes: 1 << 19))
        check("<style>", repeated("a <style> ", bytes: 1 << 18))
        check("<style> lines", repeated("<style>\n", bytes: 1 << 18))
        check("<style> in one HTML block", "<div>\n" + repeated("<style>\n", bytes: 1 << 18))
        check("<!-- lines", repeated("<!-- a\n\n", bytes: 1 << 18))
    }

    func testUnclosedFrontMatter() {
        check("--- and short lines", "---\n" + repeated("a\n", bytes: 1 << 16))
        check("--- and prose", "---\n\n" + repeated("Lorem ipsum dolor sit amet, consectetur adipiscing elit sed do.\n", bytes: 1 << 16))
        check("+++ and short lines", "+++\n" + repeated("a\n", bytes: 1 << 18))
        check("MultiMarkdown continuation lines", kind: .mermaidFile, "Title: x\n" + repeated(" a\n", bytes: 1 << 18))
        // The thumbnail budget for ordinary text (50 ms) holds without a closing fence too.
        let prose = "---\n\n" + repeated("Lorem ipsum dolor sit amet, consectetur adipiscing elit sed do.\n", bytes: 1 << 16)
        XCTAssertLessThan(cpuSeconds { XCTAssertNil(Frontmatter.split(prose).0) }, 0.025, "split alone")
    }

    func testNestedContainersAndTags() {
        check("nested fenced divs", kind: .rmarkdown, repeated("::: a\n", bytes: 1 << 18))
        check("nested quotes", repeated("> ", bytes: 1 << 16) + "a")
        check("nested <div>", repeated("<div>", bytes: 1 << 18))
        check("nested <table>", repeated("<table><tr><td>", bytes: 1 << 18))
        check("<a without end", repeated("<a ", bytes: 1 << 19))
        check("raw table", "<table>" + repeated("<tr><td>a<td>b", bytes: 1 << 18) + "</table>")
    }

    func testFrontMatterStillSplits() {
        let long = "---\n" + (0..<2_000).map { "k\($0): v\n" }.joined() + "---\nbody"
        XCTAssertEqual(Frontmatter.split(long).1, "body")
        XCTAssertEqual(Frontmatter.split(long).0?.entries?.count, 2_000)
        XCTAssertNil(Frontmatter.split("---\n" + String(repeating: "a: b\n", count: 20_000) + "---\nbody").0, "over 64 KB")
        XCTAssertEqual(Frontmatter.split("\u{FEFF}--- \na: b\n...\nbody").1, "body")
        XCTAssertEqual(Frontmatter.split("---\na: b\n---").1, "")
        XCTAssertNil(Frontmatter.split("----\na: b\n----\n").0)
    }
}
