import AppKit
import Core
import DesignKit
import RenderKit
import XCTest
@testable import EbookKit

/// Fixtures are synthetic (Fixtures/make_fixtures.py); no file comes from the real applications.
let ebookFixtures = ["sample.odt", "sample.ods", "sample.odp", "sample.odg", "encrypted.odt", "secret.odt",
                     "sample.epub", "epub2.epub", "drm.epub"]

func golden(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

private func thumbInput(_ url: URL, _ side: CGFloat = 256) -> ThumbnailInput {
    ThumbnailInput(url: url, maximumSize: CGSize(width: side, height: side), scale: 1, contentType: nil)
}

private func previewInput(_ url: URL) -> PreviewInput {
    PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: "ebook", settings: SharedSettings())
}

private func summary(_ url: URL) throws -> String {
    switch EbookPreview.format(of: url) {
    case .odf: return try OdfReader.read(url: url).summary
    case .epub: return try EpubReader.read(url: url).summary
    default: return ""
    }
}

/// All text shown in a view tree.
@MainActor private func shownText(_ v: NSView) -> String {
    var out = (v as? NSTextView)?.string ?? (v as? NSTextField)?.stringValue ?? ""
    for s in v.subviews { out += "\n" + shownText(s) }
    return out
}

/// Split so that no source line looks like a key. The key is synthetic.
private let keyLabel = "OPENSSH " + "PRIVATE KEY-----"
private let keyLines = ["-----BEGIN \(keyLabel)", "AAAAsyntheticFAKEbody0123", "-----END \(keyLabel)"]

private func odfFile(_ tmp: TempFolder, _ name: String, _ body: String, styles: String = "", extra: [(String, Data)] = []) throws -> URL {
    try tmp.file(name, TestZip.archive([
        ("content.xml", Data("<office:document-content><office:body>\(body)</office:body></office:document-content>".utf8)),
        ("styles.xml", Data("<office:document-styles><office:styles>\(styles)</office:styles></office:document-styles>".utf8))] + extra))
}

/// An EPUB with one spine document per entry of `docs` (name, body markup).
private func epubFile(_ tmp: TempFolder, _ name: String, _ docs: [(String, String)], nav: String? = nil, guide: String = "") throws -> URL {
    let items = docs.enumerated().map { "<item id='d\($0.offset)' href='\($0.element.0)' media-type='application/xhtml+xml'/>" }.joined()
        + (nav == nil ? "" : "<item id='nav' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>")
    let spine = docs.indices.map { "<itemref idref='d\($0)'/>" }.joined()
    let opf = "<package version='3.0'><metadata><dc:title>T</dc:title></metadata><manifest>\(items)</manifest><spine>\(spine)</spine><guide>\(guide)</guide></package>"
    var entries = [("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path=\"c.opf\"/></rootfiles></container>".utf8)), ("c.opf", Data(opf.utf8))]
    entries += docs.map { ($0.0, Data("<html>\($0.1)</html>".utf8)) }
    if let nav { entries.append(("nav.xhtml", Data("<html><body>\(nav)</body></html>".utf8))) }
    return try tmp.file(name, TestZip.archive(entries))
}

private let nsImage = "<draw:image xlink:href=\"Pictures/a.png\"/>"
private func frame(_ inner: String) -> String { "<draw:frame text:anchor-type=\"paragraph\">\(inner)<svg:title>ALT TITLE</svg:title><svg:desc>ALT TEXT</svg:desc></draw:frame>" }

final class OdfTests: XCTestCase {
    override class func setUp() { L10n.languageOverride = "en" }

    func testTextDocument() throws {
        let d = try OdfReader.read(url: fixture("sample.odt"))
        let text = DocBlocks.plainText(d.blocks)
        XCTAssertEqual(d.title, "Quarterly report")
        XCTAssertEqual(d.outline.map(\.text), ["Quarterly report", "Highlights"])
        XCTAssertTrue(text.contains("quarter.   Spacing kept."), "text:s repeats spaces")
        XCTAssertTrue(text.contains("ğüşıöç — “quotes” & ampersands."))
        for hidden in ["DELETED TEXT", "COMMENT MUST", "NOTE BODY", "Reviewer"] { XCTAssertFalse(text.contains(hidden), hidden) }
        XCTAssertNotNil(d.thumbnail)
        XCTAssertTrue(text.contains("Footnote here[1]."), "a footnote number must not join the text")
        XCTAssertTrue(d.facts.contains { $0.1 == "LibreOffice 24.8.4.2" })
    }

    /// Regression: `<style:style>` used to be skipped like an HTML `<style>`, losing bold/italic.
    func testAutomaticStylesGiveBoldAndItalic() throws {
        let d = try OdfReader.read(url: fixture("sample.odt"))
        let runs = d.blocks.flatMap { b -> [DocRun] in if case .paragraph(let r, _) = b { return r }; return [] }
        XCTAssertEqual(runs.filter(\.bold).map(\.text), ["twelve percent"])
        XCTAssertEqual(runs.filter(\.italic).map(\.text), ["third"])
    }

    /// Repeated rows/columns reach 1,048,576 × 16,384 cells: only real content may be expanded.
    func testSpreadsheetRepeats() throws {
        let d = try OdfReader.read(url: fixture("sample.ods"))
        let tables = d.blocks.compactMap { b -> [[String]]? in if case .table(let r, _) = b { return r }; return nil }
        XCTAssertEqual(d.outline.map(\.text), ["Budget", "Empty notes"])
        XCTAssertEqual(tables.count, 1)
        XCTAssertEqual(tables[0].count, 9, "column letters + 8 rows, trailing empties dropped")
        XCTAssertEqual(tables[0][2].prefix(3), ["2", "Paper", "12.5"])
        XCTAssertEqual(tables[0][8].prefix(2), ["8", "same"])
    }

    private func odf(_ ext: String, _ body: String, styles: String = "") throws -> OdfDocument {
        let tmp = try TempFolder()
        return try OdfReader.read(url: try odfFile(tmp, "t." + ext, body, styles: styles, extra: [("Pictures/a.png", try solidPNG(60, 40))]))
    }

    /// Regression: an image or text box inside a paragraph lost the rest of that paragraph.
    func testContentAnchoredInAParagraphKeepsItsText() throws {
        func text(_ body: String) throws -> String {
            DocBlocks.plainText(try odf("odt", "<office:text>\(body)</office:text>", styles: namedStyles).blocks).replacingOccurrences(of: " \n", with: "\n")
        }
        let picture = frame(nsImage), shown = "[image 60x40]"
        let box = frame("<draw:text-box><text:p>Figure 1: caption</text:p><text:p>second line</text:p></draw:text-box>")
        XCTAssertEqual(try text("<text:p>\(picture)After the picture.</text:p><text:p>Next.</text:p>"), "\(shown)\nAfter the picture.\nNext.")
        XCTAssertEqual(try text("<text:p>Before \(picture) after.</text:p>"), "Before\n\(shown)\nafter.")
        XCTAssertEqual(try text("<text:p>\(box)Text beside the box.</text:p>"), "Figure 1: caption\nsecond line\nText beside the box.")
        XCTAssertEqual(try text("<text:p>One \(box) two \(picture) three.</text:p>"), "One\nFigure 1: caption\nsecond line\ntwo\n\(shown)\nthree.")
        // The captioned picture that LibreOffice writes: a picture and its caption share a box.
        XCTAssertEqual(try text("<text:p>Intro \(frame("<draw:text-box><text:p>\(picture)Figure 2</text:p></draw:text-box>")) outro</text:p>"), "Intro\n\(shown)\nFigure 2\noutro")
        // Shapes with text, also without a text box.
        XCTAssertEqual(try text("<text:p>A<draw:custom-shape><text:p>in shape</text:p><draw:enhanced-geometry/></draw:custom-shape>B<draw:line><text:p/></draw:line>C</text:p>"), "A\nin shape\nB\nC")
        XCTAssertEqual(try text("<text:p>\(frame("<draw:image xlink:href=\"Pictures/missing.svm\"><office:binary-data>QUJD</office:binary-data></draw:image>"))Only text.</text:p>"), "Only text.")
    }

    /// The paragraph goes on with its own list position, heading and emphasis.
    func testAnchoredContentInListsHeadingsAndSpans() throws {
        let picture = frame(nsImage), box = frame("<draw:text-box><text:list><text:list-item><text:p>boxed</text:p></text:list-item></text:list></draw:text-box>")
        let list = try odf("odt", "<office:text><text:list text:style-name=\"Num\"><text:list-item><text:p>one \(box) more</text:p></text:list-item><text:list-item><text:p>\(picture)two</text:p></text:list-item></text:list></office:text>", styles: namedStyles)
        XCTAssertEqual(DocBlocks.plainText(list.blocks).replacingOccurrences(of: " \n", with: "\n"), "1) one\n• boxed\n  more\n[image 60x40]\n2) two")
        let heading = try odf("odt", "<office:text><text:h text:outline-level=\"2\">Chapter \(picture)One</text:h><text:p>Body</text:p></office:text>")
        XCTAssertEqual(DocBlocks.plainText(heading.blocks), "## Chapter One\n[image 60x40]\nBody", "a heading stays in one piece")
        XCTAssertEqual(heading.outline.map(\.text), ["Chapter One"])
        let span = try odf("odt", "<office:text><text:p>a <text:span text:style-name=\"Strong_20_Emphasis\">b \(box)c</text:span> d</text:p></office:text>", styles: namedStyles)
        guard case .paragraph(let runs, .body)? = span.blocks.last else { return XCTFail("no paragraph") }
        XCTAssertEqual(runs, [DocRun("c", bold: true), DocRun(" d")])
    }

    /// `+ 1` and `- 1` on these trapped; a heading level of `Int.max` asked for that much indentation.
    func testExtremeNumbersDoNotTrap() throws {
        for n in ["-9223372036854775808", "9223372036854775807", "99999999999999999999999", "x"] {
            let styles = "<text:list-style style:name=\"N\"><text:list-level-style-number text:level=\"1\" style:num-format=\"1\" text:start-value=\"\(n)\"/></text:list-style>"
            let item = "<text:list-item><text:p>a<text:s text:c=\"\(n)\"/></text:p></text:list-item>"
            let cell = "<table:table-cell table:number-columns-repeated=\"\(n)\"><text:p>v</text:p></table:table-cell>"
            let body = "<text:h text:outline-level=\"\(n)\">h</text:h><text:list text:style-name=\"N\">\(item)\(item)</text:list><table:table><table:table-row table:number-rows-repeated=\"\(n)\">\(cell)\(cell)</table:table-row></table:table>"
            let d = try odf("odt", "<office:text>\(body)</office:text>", styles: styles)
            XCTAssertLessThan(d.summary.count, 100_000, n)
            XCTAssertNotNil(try odf("ods", "<office:spreadsheet>\(body)</office:spreadsheet>", styles: styles))
        }
    }

    /// Every column can be reached, and a cut is stated.
    @MainActor
    func testWideSheets() throws {
        func sheet(_ cols: Int) -> String {
            let head = (1...cols).map { "<table:table-cell><text:p>Header \($0)</text:p></table:table-cell>" }.joined()
            return "<office:spreadsheet><table:table table:name=\"Wide\"><table:table-row>\(head)</table:table-row></table:table></office:spreadsheet>"
        }
        let twenty = EbookPreview.odfView(try odf("ods", sheet(20)), fileName: "w.ods")
        XCTAssertNotNil(Offscreen.png(of: twenty, size: CGSize(width: 900, height: 700)))
        for i in 1...20 { XCTAssertTrue(shownText(twenty).contains("Header \(i)"), "column \(i)") }
        XCTAssertFalse(shownText(twenty).contains("Preview shows"))
        let panel = try XCTUnwrap((twenty as? TwoPaneView)?.main as? TextPanelView)
        XCTAssertTrue(panel.hasHorizontalScroller)
        XCTAssertGreaterThan(panel.textView.frame.width, 1.5 * panel.contentSize.width, "wider than the view, so it scrolls")
        let lm = try XCTUnwrap(panel.textView.layoutManager), tc = try XCTUnwrap(panel.textView.textContainer)
        XCTAssertGreaterThanOrEqual(panel.textView.frame.width, lm.usedRect(for: tc).width, "the last column is inside the document view")
        let forty = EbookPreview.odfView(try odf("ods", sheet(40)), fileName: "w.ods")
        XCTAssertTrue(shownText(forty).contains("Header 26"))
        XCTAssertFalse(shownText(forty).contains("Header 27"))
        XCTAssertTrue(shownText(forty).contains("Preview shows the first 26 columns."))
        // Repeated empty cells up to the last column are not content.
        let padded = sheet(3).replacingOccurrences(of: "</table:table-row>", with: "<table:table-cell table:number-columns-repeated=\"16381\"/></table:table-row>")
        XCTAssertFalse(shownText(EbookPreview.odfView(try odf("ods", padded), fileName: "w.ods")).contains("Preview shows"))
        // A table in a text document is fitted to the page; what does not fit is stated.
        let inText = sheet(20).replacingOccurrences(of: "office:spreadsheet", with: "office:text")
        XCTAssertTrue(shownText(EbookPreview.odfView(try odf("odt", inText), fileName: "w.odt")).contains("Preview shows the first"))
    }

    private func table(_ name: String, rows: Int, cols: Int = 3, close: Bool = true) -> String {
        let row = "<table:table-row>" + String(repeating: "<table:table-cell><text:p>v</text:p></table:table-cell>", count: cols) + "</table:table-row>"
        return "<table:table table:name=\"\(name)\">" + String(repeating: row, count: rows) + (close ? "</table:table>" : "")
    }

    private let namedStyles = """
    <style:style style:name="Strong_20_Emphasis" style:family="text"><style:text-properties fo:font-weight="bold"/></style:style>
    <style:style style:name="Warning" style:family="text" style:parent-style-name="Strong_20_Emphasis"><style:text-properties fo:font-style="italic"/></style:style>
    <style:style style:name="Sup" style:family="text"><style:text-properties style:text-position="super 58%"/></style:style>
    <style:style style:name="A" style:parent-style-name="B"/><style:style style:name="B" style:parent-style-name="A"/>
    <text:list-style style:name="Num"><text:list-level-style-number text:level="1" style:num-format="1" style:num-suffix=")"/>
    <text:list-level-style-number text:level="2" style:num-format="a" style:num-suffix="."/></text:list-style>
    <text:list-style style:name="Dots"><text:list-level-style-bullet text:level="1" text:bullet-char="•"/></text:list-style>
    """

    /// Word processors keep emphasis in named styles (styles.xml) with parents; a parent cycle must end.
    func testNamedStylesAndInheritance() throws {
        let d = try odf("odt", "<office:text><text:p>a <text:span text:style-name=\"Strong_20_Emphasis\">b</text:span> <text:span text:style-name=\"Warning\">c</text:span><text:span text:style-name=\"Sup\">2</text:span></text:p><text:p text:style-name=\"A\">cycle</text:p></office:text>", styles: namedStyles)
        guard case .paragraph(let runs, _)? = d.blocks.first else { return XCTFail("no paragraph") }
        XCTAssertEqual(runs, [DocRun("a "), DocRun("b", bold: true), DocRun(" "), DocRun("c", bold: true, italic: true), DocRun("2", raised: 1)])
        XCTAssertTrue(DocBlocks.plainText(d.blocks).contains("cycle"))
    }

    func testListNumbering() throws {
        func item(_ s: String) -> String { "<text:list-item><text:p>\(s)</text:p></text:list-item>" }
        let nested = "<text:list-item><text:p>two</text:p><text:list>\(item("x"))\(item("y"))</text:list></text:list-item>"
        let d = try odf("odt", "<office:text><text:list text:style-name=\"Num\">\(item("one"))\(nested)\(item("three"))</text:list><text:list text:style-name=\"Dots\">\(item("dot"))</text:list></office:text>", styles: namedStyles)
        XCTAssertEqual(DocBlocks.plainText(d.blocks), "1) one\n2) two\n  a. x\n  b. y\n3) three\n• dot")
    }

    /// ODF 1.3 part 3, 6.1.2: source line breaks and indentation are not text; `text:s` is.
    func testWhiteSpaceAndCodeLines() throws {
        let code = ["<text:p text:style-name=\"Preformatted_20_Text\">\n  <text:span>def f():</text:span>\n</text:p>",
                    "<text:p text:style-name=\"Preformatted_20_Text\">\n<text:s text:c=\"4\"/>return  1\n</text:p>"].joined()
        let d = try odf("odt", "<office:text><text:p>\n   Hello\n   big  world\n</text:p>\(code)</office:text>")
        XCTAssertEqual(d.blocks.count, 2, "code lines share one block")
        XCTAssertEqual(DocBlocks.plainText(d.blocks).replacingOccurrences(of: " +\n", with: "\n", options: .regularExpression).trimmingCharacters(in: .whitespaces),
                       "Hello big world\n    def f():\n        return 1")
    }

    /// Many tiny spans and code lines must not cost quadratic time.
    func testManySmallPiecesStayLinear() throws {
        let t = DispatchTime.now().uptimeNanoseconds
        _ = try odf("odt", "<office:text><text:p>" + String(repeating: "<text:span>a</text:span>", count: 20_000) + "</text:p></office:text>")
        _ = try odf("odt", "<office:text>" + String(repeating: "<text:p text:style-name=\"Preformatted_20_Text\">a</text:p>", count: 20_000) + "</office:text>")
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9, 1)
    }

    /// Rows past the limit are skipped, the next sheet is still read, and the cut is stated.
    func testLongSheetIsCutWithANotice() throws {
        let d = try odf("ods", "<office:spreadsheet>" + table("A", rows: 1000) + table("B", rows: 2) + "</office:spreadsheet>")
        XCTAssertEqual(d.outline.map(\.text), ["A", "B"])
        let tables = d.blocks.compactMap { b -> Int? in if case .table(let r, _) = b { return r.count }; return nil }
        XCTAssertEqual(tables, [OdfReader.maxSheetRows + 1, 3])
        XCTAssertEqual(d.blocks.filter { $0 == .notice("Preview shows the first 200 rows.") }.count, 1)
        // The same rule for a table inside a text document.
        let t = try odf("odt", "<office:text>" + table("T", rows: 300) + "<text:p>After</text:p></office:text>")
        XCTAssertTrue(t.blocks.contains(.notice("Preview shows the first 200 rows.")))
        XCTAssertTrue(DocBlocks.plainText(t.blocks).contains("After"))
    }

    func testManySheetsStayInsideTheCellBudget() throws {
        let d = try odf("ods", "<office:spreadsheet>" + (0..<60).map { table("S\($0)", rows: 200, cols: 26) }.joined() + "</office:spreadsheet>")
        XCTAssertEqual(d.outline.count, 60, "every sheet is listed")
        let cells = d.blocks.reduce(0) { n, b in if case .table(let r, _) = b { return n + r.reduce(0) { $0 + $1.count } }; return n }
        XCTAssertLessThan(cells, 2 * OdfReader.cellBudget)
        XCTAssertEqual(d.blocks.last, .notice("More sheets are in the document."))
    }

    /// Without the end tag the skip must not search the rest of the file once per row.
    func testMissingTableEndStaysLinear() throws {
        let t = DispatchTime.now().uptimeNanoseconds
        _ = try odf("ods", "<office:spreadsheet>" + table("A", rows: 12_000, cols: 1, close: false))
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9, 1)
    }

    func testPresentationAndDrawing() throws {
        let p = try OdfReader.read(url: fixture("sample.odp"))
        XCTAssertEqual(p.outline.map(\.text), ["Launch plan", "Budget"])
        XCTAssertFalse(p.summary.contains("SPEAKER NOTES"))
        XCTAssertTrue(try OdfReader.read(url: fixture("sample.odg")).summary.contains("Shape label"))
    }

    @MainActor
    func testEncryptedAndSecretDocumentsShowNoBody() async throws {
        let e = try OdfReader.read(url: fixture("encrypted.odt"))
        XCTAssertTrue(e.encrypted)
        XCTAssertTrue(e.blocks.isEmpty)
        XCTAssertFalse(e.notices.isEmpty)
        let view = try await EbookPreview.makeView(for: previewInput(fixture("secret.odt")))
        XCTAssertFalse(shownText(view).contains("syntheticFAKE"))
        XCTAssertTrue(shownText(view).contains("Secret key material"))
        XCTAssertNil(try EbookThumbnails.drawing(for: thumbInput(fixture("secret.odt"))))
        XCTAssertNil(try EbookThumbnails.drawing(for: thumbInput(fixture("encrypted.odt"))))
        // A key far into the text, in a table, or on a page that also has an embedded picture.
        let tmp = try TempFolder()
        let key = keyLines.map { "<text:p>\($0)</text:p>" }.joined()
        let filler = (0..<600).map { "<text:p>Step \($0): restart the service and check the dashboard.</text:p>" }.joined()
        let rows = keyLines.map { "<table:table-row><table:table-cell><text:p>\($0)</text:p></table:table-cell></table:table-row>" }.joined()
        let picture = [("Thumbnails/thumbnail.png", try solidPNG(180, 256))]
        for (name, body) in [("late.odt", filler + key), ("picture.odt", key), ("table.ods", "<table:table table:name=\"S\">\(rows)</table:table>")] {
            let u = try odfFile(tmp, name, body, extra: picture)
            let view = try await EbookPreview.makeView(for: previewInput(u))
            XCTAssertFalse(shownText(view).contains("syntheticFAKE"), name)
            XCTAssertTrue(shownText(view).contains("Secret key material"), name)
            XCTAssertNil(try OdfReader.read(url: u).thumbnail, name)
            XCTAssertNil(try EbookThumbnails.drawing(for: thumbInput(u)), name)
        }
        XCTAssertNotNil(try EbookThumbnails.drawing(for: thumbInput(try odfFile(tmp, "clean.odt", filler, extra: picture))))
    }
}

final class EpubTests: XCTestCase {
    override class func setUp() { L10n.languageOverride = "en" }

    func testEpub3() throws {
        let b = try EpubReader.read(url: fixture("sample.epub"))
        XCTAssertEqual(b.title, "The Synthetic Voyage")
        XCTAssertEqual(b.authors, ["Ada Example", "Bo Sample"])
        XCTAssertEqual(b.toc.map(\.text), ["Chapter One: Departure", "The harbour", "Chapter Two"], "nav toc, not landmarks or NCX")
        XCTAssertEqual([b.cover?.width, b.cover?.height], [60, 90])
        XCTAssertFalse(b.drm, "font obfuscation is not DRM")
        let text = DocBlocks.plainText(b.chapter)
        XCTAssertTrue(text.contains("Chapter One: Departure"), "the first real chapter, not the cover or title page")
        XCTAssertTrue(text.contains("5€ &unknownentity; ☺ ☃"))
    }

    /// Nothing scripted, hidden or remote may reach the reader.
    func testChapterSafety() throws {
        let b = try EpubReader.read(url: fixture("sample.epub"))
        let text = DocBlocks.plainText(b.chapter)
        for s in ["SCRIPT RAN", "color: red", "HIDDEN DIV", "HIDDEN STYLE", "FOOTNOTE ASIDE"] { XCTAssertFalse(text.contains(s), s) }
        let images = b.chapter.filter { if case .image = $0 { return true }; return false }
        XCTAssertEqual(images.count, 1, "only the package's own figure")
        XCTAssertTrue(b.chapter.contains { if case .imagePlaceholder = $0 { return true }; return false }, "the remote image is a placeholder")
        let s = DocRenderer.attributed(b.chapter)
        s.enumerateAttribute(.link, in: NSRange(location: 0, length: s.length)) { v, _, _ in XCTAssertNil(v, "links are text, not clickable") }
    }

    func testEpub2WithNCXAndUTF16() throws {
        let b = try EpubReader.read(url: fixture("epub2.epub"))
        XCTAssertEqual(b.toc.map(\.text), ["Birinci Bölüm", "Alt başlık"])
        XCTAssertEqual(b.cover?.width, 40)
        XCTAssertTrue(DocBlocks.plainText(b.chapter).contains("çğıöşü harfleri"))
    }

    /// Regression: a book whose only document is also its `guide` cover opened empty.
    func testSingleDocumentNamedAsCoverIsStillShown() throws {
        XCTAssertFalse(try EpubReader.read(url: fixture("epub2.epub")).chapter.isEmpty)
    }

    func testDRM() throws {
        let b = try EpubReader.read(url: fixture("drm.epub"))
        XCTAssertTrue(b.drm)
        XCTAssertEqual(b.title, "Locked")
        XCTAssertTrue(b.chapter.isEmpty)
        XCTAssertFalse(b.notices.isEmpty)
    }

    /// Paths that leave the package, and a container that points at itself, must not resolve.
    func testHostilePaths() throws {
        let tmp = try TempFolder()
        let container = "<container><rootfiles><rootfile full-path=\"../../etc/hosts\"/></rootfiles></container>"
        let a = try tmp.file("a.epub", TestZip.archive([("META-INF/container.xml", Data(container.utf8))]))
        XCTAssertTrue((try? EpubReader.read(url: a))?.chapter.isEmpty ?? true)
        let opf = "<package><metadata/><manifest><item id='c' href='../../../../etc/hosts' media-type='application/xhtml+xml'/></manifest><spine><itemref idref='c'/></spine></package>"
        let ok = "<container><rootfiles><rootfile full-path=\"content.opf\"/></rootfiles></container>"
        let b = try tmp.file("b.epub", TestZip.archive([("META-INF/container.xml", Data(ok.utf8)), ("content.opf", Data(opf.utf8))]))
        XCTAssertTrue(try EpubReader.read(url: b).chapter.isEmpty)
    }

    /// 200,000 nested elements must not overflow the stack or run long.
    func testDeepNesting() {
        var h = HTMLBlocks(package: nil, basePath: "a.xhtml")
        let t = DispatchTime.now().uptimeNanoseconds
        h.convert(Array((String(repeating: "<div><ul><li>", count: 70_000) + "x").utf8))
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9, 1)
        XCTAssertLessThan(h.blocks.count, 10)
    }

    private let front = "<p>COPYRIGHT PAGE. \(String(repeating: "All rights reserved, no part may be reproduced. ", count: 15))</p>"
    private let chapter = "<h1>Chapter 1</h1><p>\(String(repeating: "Real chapter text begins here. ", count: 30))</p>"

    private func firstText(_ u: URL) throws -> String { DocBlocks.plainText(try EpubReader.read(url: u).chapter) }

    /// Front matter comes first in the spine and is long enough to pass for a chapter.
    func testFirstChapterIsNotTheCopyrightPage() throws {
        let tmp = try TempFolder()
        let title = ("t.xhtml", "<body><h1>Title</h1></body>"), copyright = ("b.xhtml", "<body>\(front)</body>"), one = ("c.xhtml", "<body>\(chapter)</body>")
        let landmarks = "<nav epub:type=\"toc\"><ol><li><a href=\"b.xhtml\">Copyright</a></li></ol></nav><nav epub:type=\"landmarks\"><ol><li><a epub:type=\"toc\" href=\"nav.xhtml\">C</a></li><li><a epub:type=\"bodymatter\" href=\"c.xhtml#s\">Start</a></li></ol></nav>"
        let books: [(String, URL)] = [
            ("EPUB 3 landmarks", try epubFile(tmp, "a.epub", [title, copyright, one], nav: landmarks)),
            ("EPUB 2 guide", try epubFile(tmp, "b.epub", [title, copyright, one], guide: "<reference type='text' href='c.xhtml'/>")),
            ("epub:type", try epubFile(tmp, "c.epub", [title, copyright, ("c.xhtml", "<body epub:type=\"bodymatter\"><section epub:type=\"chapter\">\(chapter)</section></body>")])),
            ("marked front matter only", try epubFile(tmp, "d.epub", [title, ("b.xhtml", "<body epub:type=\"frontmatter\"><section epub:type=\"copyright-page\">\(front)</section></body>"), one])),
            ("ARIA role", try epubFile(tmp, "e.epub", [title, ("b.xhtml", "<body><section role=\"doc-dedication\">\(front)</section></body>"), one])),
            ("file name", try epubFile(tmp, "f.epub", [title, ("Text/copyright.xhtml", "<body>\(front)</body>"), one])),
        ]
        for (label, u) in books { XCTAssertTrue(try firstText(u).hasPrefix("# Chapter 1\nReal chapter"), label) }
        // A part title page is followed by its first chapter.
        let part = try epubFile(tmp, "g.epub", [copyright, ("p.xhtml", "<body epub:type=\"part\"><h1>Part One</h1></body>"), one])
        XCTAssertTrue(try firstText(part).hasPrefix("# Part One\n# Chapter 1\nReal chapter"))
        // A start that is not in the book is ignored; a book of front matter alone is still shown.
        XCTAssertTrue(try firstText(try epubFile(tmp, "h.epub", [title, one], guide: "<reference type='text' href='gone.xhtml'/>")).contains("Real chapter"))
        XCTAssertTrue(try firstText(try epubFile(tmp, "i.epub", [("b.xhtml", "<body epub:type=\"frontmatter\">\(front)</body>")])).contains("COPYRIGHT PAGE"))
    }

    /// An unzipped EPUB (org.idpf.epub-folder) reads like the zip.
    @MainActor
    func testDirectoryEpub() async throws {
        let tmp = try TempFolder()
        let dir = tmp.url.appendingPathComponent("folder.epub")
        for (n, d) in try XCTUnwrap(TestZip.entries(of: fixture("sample.epub"))) {
            let f = dir.appendingPathComponent(n)
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: f)
        }
        XCTAssertEqual(try summary(dir), try summary(fixture("sample.epub")))
        let view = try await EbookPreview.makeView(for: previewInput(dir))
        XCTAssertTrue(shownText(view).contains("The Synthetic Voyage"))
    }

    @MainActor
    func testSecretsInBooks() async throws {
        let tmp = try TempFolder()
        let cover = ("cover.png", try solidPNG(60, 90))
        // White space collapses in XHTML, so the key arrives on one line.
        let book = try epubFile(tmp, "k.epub", [("c.xhtml", "<body>\(chapter)<p>\(keyLines.joined(separator: "\n"))</p><img src=\"cover.png\"/></body>")])
        for u in [book] {
            let text = shownText(try await EbookPreview.makeView(for: previewInput(u)))
            XCTAssertFalse(text.contains("syntheticFAKE"), u.lastPathComponent)
            XCTAssertTrue(text.contains("Secret key material"), u.lastPathComponent)
            XCTAssertNil(try EbookThumbnails.drawing(for: thumbInput(u)))
        }
    }

    func testOrderedListStartDoesNotTrap() throws {
        for n in ["9223372036854775807", "-9223372036854775808", "99999999999999999999999", "nan"] {
            var h = HTMLBlocks(package: nil, basePath: "a.xhtml")
            h.convert(Array("<ol start=\"\(n)\"><li>a</li><li>b</li></ol>".utf8))
            XCTAssertEqual(h.blocks.count, 2, n)
        }
        var h = HTMLBlocks(package: nil, basePath: "a.xhtml")
        h.convert(Array("<ol start=\"7\"><li>a</li><li>b</li></ol>".utf8))
        XCTAssertEqual(DocBlocks.plainText(h.blocks), "7. a\n8. b")
    }

    func testOpenElements() {
        var e = OpenElements()
        ["form", "p", "b", "p"].forEach { e.open($0) }
        e.close("q"); e.close("b")
        XCTAssertFalse(e.isEmpty)
        e.close("b"); e.close("p")
        XCTAssertTrue(e.isOnly("form"))
        e.close("form"); e.close("form")
        XCTAssertTrue(e.isEmpty)
    }

    func testLongTableIsCutWithANotice() {
        var h = HTMLBlocks(package: nil, basePath: "a.xhtml")
        h.convert(Array(("<table>" + String(repeating: "<tr><td>x</td><td>y</td></tr>", count: 1000) + "</table><p>After</p>").utf8))
        XCTAssertEqual(h.blocks.count, 3)
        guard case .table(let rows, _)? = h.blocks.first else { return XCTFail("no table") }
        XCTAssertEqual(rows.count, 200)
        XCTAssertEqual(h.blocks[1], .notice("Preview shows the first 200 rows."))
        XCTAssertEqual(h.blocks[2], .paragraph([DocRun("After")], .body))
    }

    @MainActor
    func testDamagedFilesGiveACard() async throws {
        let tmp = try TempFolder()
        for ext in ["odt", "ods", "odp", "odg", "epub"] {
            for (i, data) in [Data(), Data("x".utf8), Data([0x50, 0x4B, 3, 4]), TestZip.archive([]), TestZip.archive([("content.xml", Data("<a".utf8))])].enumerated() {
                let u = try tmp.file("bad\(i).\(ext)", data)
                let view = try await EbookPreview.makeView(for: previewInput(u))
                XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 320, height: 200)), "\(ext) case \(i)")
                _ = try EbookThumbnails.drawing(for: thumbInput(u))
            }
        }
    }
}

final class EbookFuzzTests: XCTestCase {
    func testFuzzEveryFixture() throws {
        for (i, name) in ebookFixtures.enumerated() {
            let r = try fuzzFixture(fixture(name), seed: UInt64(i + 101)) { u in
                _ = try? summary(u)
                _ = try? EbookThumbnails.drawing(for: thumbInput(u, 64))
            }
            XCTAssertGreaterThanOrEqual(r.cases, 200)
            XCTAssertLessThan(r.slowest, 1, name)
            print("FUZZ \(name): \(r.cases) cases, slowest \(String(format: "%.1f", r.slowest * 1000)) ms")
        }
    }
}

/// Files of a few KB (as zips) that once hung the extension or used gigabytes. Everything the
/// appex does is inside the limits: reading, building the view, first layout and drawing.
final class EbookBombTests: XCTestCase {
    override class func setUp() { L10n.languageOverride = "en" }

    @MainActor
    private func check(_ label: String, _ u: URL, thumbnail: Bool = false) throws {
        let p = try bounded("\(label) preview") {
            let view = u.pathExtension == "epub" ? EbookPreview.epubView(try EpubReader.read(url: u), fileName: u.lastPathComponent)
                : EbookPreview.odfView(try OdfReader.read(url: u), fileName: u.lastPathComponent)
            XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 900, height: 700)))
        }
        XCTAssertLessThan(p.seconds, Limits.previewFirstContentBudget, label)
        XCTAssertLessThan(p.megabytes, Double(Limits.worstCaseMemoryMB), label)
        guard thumbnail else { return }
        let t = try bounded("\(label) thumbnail") { _ = try EbookThumbnails.drawing(for: thumbInput(u)) }
        XCTAssertLessThan(t.seconds, Limits.thumbnailBudget, label)
        XCTAssertLessThan(t.megabytes, Double(Limits.worstCaseMemoryMB), label)
    }

    private func times(_ s: String, _ n: Int) -> String { String(repeating: s, count: n) }

    @MainActor
    func testEpubBombs() throws {
        let tmp = try TempFolder()
        func epub(_ body: String) throws -> URL { try epubFile(tmp, "b.epub", [("c.xhtml", "<body>\(body)</body>")]) }
        try check("unmatched end tags", try epub("<form>" + times("<p>", 200_000) + times("</q>", 200_000) + "</form>"))
        try check("nested lists", try epub(times("<ul><li>x", 40_000)))
        try check("30,000-row table", try epub("<table>" + times("<tr>" + times("<td>cell value 123</td>", 8) + "</tr>", 30_000) + "</table>"))
        try check("rules and broken pictures", try epub(times("<hr/><img src='c.xhtml'/>", 200_000)))
        try check("styled blanks", try epub(times("<b>&nbsp;</b><i>&nbsp;</i>", 40_000)))
        try check("one long text node", try epub("<p>" + times("word ", 3_000_000) + "</p>"))
        try check("one long table cell", try epub("<table><tr><td>" + times("word ", 3_000_000) + "</td></tr></table>"))
    }

    @MainActor
    func testOdfBombs() throws {
        let tmp = try TempFolder()
        func odf(_ ext: String, _ body: String) throws -> URL { try odfFile(tmp, "b." + ext, body) }
        try check("nested lists", try odf("odt", times("<text:list><text:list-item><text:p>x</text:p>", 60_000)), thumbnail: true)
        try check("nested boxes", try odf("odt", times("<text:p>a<draw:text-box>", 100_000)), thumbnail: true)
        try check("boxes in a heading", try odf("odt", times("<text:h>a<draw:text-box><text:p>b</text:p></draw:text-box>c</text:h>", 40_000)), thumbnail: true)
        try check("one long text node", try odf("odt", "<text:p>" + times("word ", 3_000_000) + "</text:p>"), thumbnail: true)
        try check("empty slides", try odf("odp", times("<draw:page/>", 300_000)), thumbnail: true)
        let sparse = "<table:table table:name=\"S\"><table:table-row table:number-rows-repeated=\"199\"/><table:table-row><table:table-cell><text:p>x</text:p></table:table-cell></table:table-row></table:table>"
        try check("sparse sheets", try odf("ods", times(sparse, 20_000)), thumbnail: true)
        let wide = "<table:table table:name=\"S\"><table:table-row table:number-rows-repeated=\"200\"><table:table-cell table:number-columns-repeated=\"26\"><text:p>" + times("long ", 1_000_000) + "</text:p></table:table-cell></table:table-row></table:table>"
        try check("repeated long cells", try odf("ods", times(wide, 4)), thumbnail: true)
    }
}

final class EbookGoldenTests: XCTestCase {
    override class func setUp() { L10n.languageOverride = "en" }

    func testSummaries() throws {
        // secret.odt has no text golden: its raw text is (fake) key material.
        for name in ebookFixtures where name != "secret.odt" { XCTAssertNil(Golden.checkText(try summary(fixture(name)) + "\n", golden: golden(name + ".txt")), name) }
    }

    func testThumbnails() throws {
        for name in ebookFixtures where !["encrypted.odt", "secret.odt", "drm.epub"].contains(name) {
            let d = try XCTUnwrap(EbookThumbnails.drawing(for: thumbInput(fixture(name), 128)), name)
            XCTAssertLessThanOrEqual(max(d.contextSize.width, d.contextSize.height), 128)
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 1), name)
            XCTAssertNil(Golden.checkImage(png, golden: golden(name + ".thumb.png")), name)
        }
    }

    @MainActor
    func testPreviews() async throws {
        for name in ebookFixtures {
            let view = try await EbookPreview.makeView(for: previewInput(fixture(name)))
            let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 720, height: 450)), name)
            XCTAssertNil(Golden.checkImage(png, golden: golden(name + ".preview.png")), name)
        }
    }
}

final class EbookPerfTests: XCTestCase {
    /// Read plus first layout and draw, against the preview budget (first content ≤ 150 ms warm).
    @MainActor
    private func measure(_ label: String, _ make: () throws -> NSView) rethrows {
        let t = try medianMS { _ = Offscreen.png(of: try make(), size: CGSize(width: 900, height: 600)) }
        print(String(format: "PERF %@: %.1f ms", label, t))
        XCTAssertLessThanOrEqual(t, 150, label)
    }

    private let sentence = "The ship left the harbour at dawn, quietly, with no fanfare &amp; few words. "

    @MainActor
    func testEpubFirstChapter() throws {
        let tmp = try TempFolder()
        let body = (0..<2500).map { "<p>\($0) <em>\(sentence)</em>\(sentence)\(sentence)</p>" }.joined()
        let opf = "<package><metadata><dc:title>Long</dc:title></metadata><manifest><item id='c' href='c.xhtml' media-type='application/xhtml+xml'/></manifest><spine><itemref idref='c'/></spine></package>"
        let u = try tmp.file("long.epub", TestZip.archive([
            ("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path=\"c.opf\"/></rootfiles></container>".utf8)),
            ("c.opf", Data(opf.utf8)), ("c.xhtml", Data("<html><body><h1>Long</h1>\(body)</body></html>".utf8))]))
        XCTAssertGreaterThan(DocBlocks.textLength(try EpubReader.read(url: u).chapter), 10_000)
        try measure("epub preview (600 KB chapter)") { EbookPreview.epubView(try EpubReader.read(url: u), fileName: "long.epub") }
    }

    @MainActor
    func testOdtAndOds() throws {
        let tmp = try TempFolder()
        let paras = (0..<6000).map { "<text:p text:style-name=\"P1\">\($0) \(sentence)</text:p>" }.joined()
        let odt = try tmp.file("long.odt", TestZip.archive([("content.xml", Data("<office:document-content><office:body><office:text>\(paras)</office:text></office:body></office:document-content>".utf8))]))
        XCTAssertGreaterThan(DocBlocks.textLength(try OdfReader.read(url: odt).blocks), 10_000)
        try measure("odt preview (700 KB content.xml)") { EbookPreview.odfView(try OdfReader.read(url: odt), fileName: "long.odt") }
        let rows = (0..<5000).map { r in "<table:table-row>" + (0..<20).map { "<table:table-cell><text:p>\(r * $0)</text:p></table:table-cell>" }.joined() + "</table:table-row>" }.joined()
        let ods = try tmp.file("big.ods", TestZip.archive([("content.xml", Data("<office:document-content><office:body><office:spreadsheet><table:table table:name=\"S\">\(rows)</table:table></office:spreadsheet></office:body></office:document-content>".utf8))]))
        try measure("ods preview (5000 x 20 cells)") { EbookPreview.odfView(try OdfReader.read(url: ods), fileName: "big.ods") }
    }

    func testThumbnails() throws {
        for name in ["sample.odt", "sample.odg", "sample.epub"] {
            let t = try medianMS {
                let d = try XCTUnwrap(EbookThumbnails.drawing(for: thumbInput(fixture(name), 256)))
                _ = ThumbnailCanvas.png(of: d, scale: 2)
            }
            print(String(format: "PERF thumbnail %@: %.1f ms", name, t))
            XCTAssertLessThanOrEqual(t, 80, name)
        }
    }
}
