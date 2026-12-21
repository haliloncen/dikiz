import AppKit
import Core
import RenderKit
import WebKit
import XCTest
@testable import DiagramKit

/// Every input that once crashed, hung or went blank, through both ways a file is shown.
final class DiagramRobustnessTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        L10n.forcedLanguage = "en"
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("diagramrobust-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        L10n.forcedLanguage = nil
        try? FileManager.default.removeItem(at: dir)
    }

    struct Shown { let view: NSView; let thumbnail: Data?; let thumbnailSeconds: Double; let previewSeconds: Double }

    /// Writes the file, draws its thumbnail and its preview, and checks the budgets.
    @MainActor
    @discardableResult
    func show(_ name: String, _ data: Data, thumbnailBudget: Double = 1, previewBudget: Double = 1, line: UInt = #line) async throws -> Shown {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        var start = Date()
        let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 1, contentType: nil)
        let png = (try? DiagramThumbnails.drawing(for: input)).flatMap { ThumbnailCanvas.png(of: $0) }
        let thumbnail = Date().timeIntervalSince(start)
        start = Date()
        let view = try await DiagramPreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
        XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 600, height: 400)), name, line: line)
        let preview = Date().timeIntervalSince(start)
        XCTAssertLessThan(thumbnail, thumbnailBudget, "thumbnail \(name)", line: line)
        XCTAssertLessThan(preview, previewBudget, "preview \(name)", line: line)
        return Shown(view: view, thumbnail: png, thumbnailSeconds: thumbnail, previewSeconds: preview)
    }

    @MainActor
    func show(_ name: String, _ text: String, line: UInt = #line) async throws -> Shown { try await show(name, Data(text.utf8), line: line) }

    static func drawio(_ cells: String) -> String {
        "<mxfile><diagram name=\"t\"><mxGraphModel><root><mxCell id=\"0\"/><mxCell id=\"1\" parent=\"0\"/>\(cells)</root></mxGraphModel></diagram></mxfile>"
    }

    // MARK: Numbers

    @MainActor
    func testExtremeNumbersInDrawIO() async throws {
        for style in ["fontStyle=1e30", "fontStyle=-1e30", "fontSize=1e308", "strokeWidth=1e308;fillStyle=hatch", "fontSize=nan", "arcSize=1e30;rounded=1",
                      "rotation=1e308", "startSize=1e30;swimlane", "dashed=1;dashPattern=1e-320 1e-320"] {
            let shown = try await show("style.drawio", Self.drawio(
                "<mxCell id=\"a\" value=\"A\" style=\"\(style)\" vertex=\"1\" parent=\"1\"><mxGeometry width=\"80\" height=\"40\" as=\"geometry\"/></mxCell>"))
            XCTAssertTrue(shown.view is DiagramDocumentView, style)
            XCTAssertNotNil(shown.thumbnail, style)
        }
        for number in ["1e30", "1e308", "-1e308", "NaN", "inf", "99999999999999999999"] {
            _ = try await show("geometry.drawio", Self.drawio(
                "<mxCell id=\"a\" value=\"A\" vertex=\"1\" parent=\"1\"><mxGeometry x=\"\(number)\" y=\"5\" width=\"\(number)\" height=\"40\" as=\"geometry\"/></mxCell>"))
        }
    }

    @MainActor
    func testExtremeNumbersInExcalidraw() async throws {
        func file(_ extra: String) -> String {
            "{\"type\":\"excalidraw\",\"elements\":[{\"id\":\"r\",\"type\":\"rectangle\",\"x\":0,\"y\":0,\"width\":100,\"height\":60,\"fillStyle\":\"hachure\",\"backgroundColor\":\"#a5d8ff\",\"strokeColor\":\"#1e1e1e\",\(extra)},"
                + "{\"id\":\"t\",\"type\":\"text\",\"x\":0,\"y\":80,\"width\":100,\"height\":25,\"text\":\"hi\",\"fontSize\":20,\"fontFamily\":1e30}]}"
        }
        for extra in ["\"fontFamily\":1e30", "\"roundness\":{\"type\":1e30}", "\"strokeWidth\":1e308", "\"strokeWidth\":-1", "\"angle\":1e308",
                      "\"opacity\":1e308", "\"roundness\":{\"type\":3,\"value\":1e308}"] {
            let shown = try await show("numbers.excalidraw", file(extra))
            XCTAssertTrue(shown.view is DiagramDocumentView, extra)
            XCTAssertNotNil(shown.thumbnail, extra)
        }
    }

    @MainActor
    func testExtremeNumbersInGraphviz() async throws {
        for n in ["1e30", "99999999999999999999", "9000000000000000000", "-5", "nan"] {
            let shown = try await show("minlen.gv", "digraph { a -> b [minlen=\"\(n)\", label=\"x\"]; b -> c }")
            XCTAssertTrue(shown.view is DiagramDocumentView, n)
        }
        for attribute in ["fontsize", "penwidth", "width", "height", "peripheries", "sides"] {
            _ = try await show("node.gv", "digraph { nodesep=1e30; ranksep=1e30; a [\(attribute)=1e30, label=\"x\"]; a -> b [arrowsize=1e30, \(attribute)=1e30] }")
        }
    }

    /// The fuzz files hold one of every animated thing; these are the numbers that trapped.
    @MainActor
    func testExtremeNumbersInLottie() async throws {
        let json = DiagramFuzzTests.numericLottie
        for (from, to) in [("\"op\":40,\"w\"", "\"op\":1e300,\"w\""), ("\"sr\":1,", "\"sr\":0,"), ("\"s\":[5]", "\"s\":[-5]"), ("\"s\":[5]", "\"s\":[1e30]"),
                           ("\"pt\":{\"a\":0,\"k\":6}", "\"pt\":{\"a\":0,\"k\":-3}"), ("\"g\":{\"p\":2", "\"g\":{\"p\":-1"), ("\"g\":{\"p\":2", "\"g\":{\"p\":900000000"),
                           ("\"k\":[0,1,0,0,1,0,0,1]", "\"k\":[0,1,0,0,1,0,0]"), ("\"fr\":30", "\"fr\":0"),
                           ("\"parent\":3,", "\"parent\":1,")] {
            XCTAssertTrue(json.contains(from), from)
            let shown = try await show("numbers.json", json.replacingOccurrences(of: from, with: to))
            XCTAssertTrue(shown.view is DiagramDocumentView, to)
        }
        // Nothing sensible to show: say so instead of crashing.
        for (from, to) in [("\"pt\":{\"a\":0,\"k\":6}", "\"pt\":{\"a\":1,\"k\":[]}"), ("\"refId\":\"c\",\"sr\"", "\"refId\":\"d\",\"sr\""),
                           ("\"w\":100,\"h\":100,\"nm\"", "\"w\":1e300,\"h\":100,\"nm\"")] {
            XCTAssertTrue(json.contains(from), from)
            _ = try await show("broken.json", json.replacingOccurrences(of: from, with: to))
        }
        // A gradient this large would need a bitmap of gigabytes.
        let size = "\"s\":{\"a\":0,\"k\":[60,40]}"
        XCTAssertTrue(json.contains(size))
        let huge = try await show("huge.json", json.replacingOccurrences(of: size, with: "\"s\":{\"a\":0,\"k\":[1e30,50000]}"))
        XCTAssertNil(huge.thumbnail)
        XCTAssertTrue(huge.view is BannerView)
        let loop = json.replacingOccurrences(of: "{\"ddd\":0,\"ind\":1,\"ty\":4,\"nm\":\"in\"", with: "{\"ddd\":0,\"ind\":9,\"ty\":0,\"nm\":\"again\",\"refId\":\"c\",\"sr\":1,\"w\":9,\"h\":9,\"ip\":0,\"op\":40,\"st\":0,\"ks\":{\"p\":{\"a\":0,\"k\":[0,0]}}},{\"ddd\":0,\"ind\":1,\"ty\":4,\"nm\":\"in\"")
        XCTAssertNotEqual(loop, json)
        let shown = try await show("loop.json", loop)
        XCTAssertNil(shown.thumbnail)
        XCTAssertTrue(shown.view is BannerView) // the reason and the source
    }

    /// Ten copies of ten copies: either drawn in time or refused, never a hang.
    @MainActor
    func testNestedPrecompositions() async throws {
        func layer(_ extra: String) -> String {
            "{\"ddd\":0,\"sr\":1,\"ao\":0,\"ip\":0,\"op\":40,\"st\":0,\"bm\":0,\"ks\":{\"o\":{\"a\":0,\"k\":100},\"r\":{\"a\":0,\"k\":0},\"p\":{\"a\":0,\"k\":[0,0,0]},\"a\":{\"a\":0,\"k\":[0,0,0]},\"s\":{\"a\":0,\"k\":[100,100,100]}},\(extra)}"
        }
        let solid = layer("\"ind\":1,\"ty\":1,\"nm\":\"s\",\"sw\":90,\"sh\":90,\"sc\":\"#00aa00\"")
        for levels in 2...6 {
            var assets = ["{\"id\":\"c0\",\"layers\":[\(solid)]}"]
            for k in 1...levels {
                let copies = (0..<10).map { layer("\"ind\":\($0 + 1),\"ty\":0,\"nm\":\"c\",\"refId\":\"c\(k - 1)\",\"w\":100,\"h\":100") }
                assets.append("{\"id\":\"c\(k)\",\"layers\":[\(copies.joined(separator: ","))]}")
            }
            let root = layer("\"ind\":1,\"ty\":0,\"nm\":\"r\",\"refId\":\"c\(levels)\",\"w\":100,\"h\":100")
            let shown = try await show("nested.json", Data("{\"v\":\"5.7.4\",\"fr\":30,\"ip\":0,\"op\":40,\"w\":100,\"h\":100,\"assets\":[\(assets.joined(separator: ","))],\"layers\":[\(root)]}".utf8),
                                       thumbnailBudget: Limits.thumbnailBudget, previewBudget: Limits.previewFirstContentBudget)
            print("DIAGRAM-PERF lottie_nested levels=\(levels) thumbnail_ms=\(Int(shown.thumbnailSeconds * 1000)) preview_ms=\(Int(shown.previewSeconds * 1000)) \(type(of: shown.view))")
            XCTAssertEqual(shown.thumbnail == nil, shown.view is BannerView)
        }
    }

    @MainActor
    func testExtremeNumbersInRive() async throws {
        let full = try Data(contentsOf: fixture("hero.riv"))
        let width = withUnsafeBytes(of: Float(500).bitPattern.littleEndian) { Data($0) }
        for value in [Float(3e38), .infinity, .nan, -1] {
            var d = full
            d.replaceSubrange(try XCTUnwrap(d.range(of: width)), with: withUnsafeBytes(of: value.bitPattern.littleEndian) { Data($0) })
            let shown = try await show("big.riv", d)
            XCTAssertTrue(shown.view is CardView)
            XCTAssertNotNil(shown.thumbnail, "\(value): the facts card still draws")
        }
    }

    // MARK: Structure

    @MainActor
    func testDrawIOParentLoops() async throws {
        let edge = "<mxCell id=\"e\" edge=\"1\" parent=\"1\" source=\"a\" target=\"b\"><mxGeometry relative=\"1\" as=\"geometry\"/></mxCell>"
        func relative(_ id: String, _ parent: String) -> String {
            "<mxCell id=\"\(id)\" value=\"\(id)\" vertex=\"1\" parent=\"\(parent)\"><mxGeometry x=\"0.5\" y=\"0.5\" width=\"10\" height=\"10\" relative=\"1\" as=\"geometry\"/></mxCell>"
        }
        let box = "<mxCell id=\"b\" value=\"b\" vertex=\"1\" parent=\"1\"><mxGeometry x=\"200\" width=\"80\" height=\"40\" as=\"geometry\"/></mxCell>"
        _ = try await show("self.drawio", Self.drawio(relative("a", "a") + box + edge))
        _ = try await show("pair.drawio", Self.drawio(relative("a", "c") + relative("c", "a") + box + edge))
        // A chain far deeper than any drawing.
        _ = try await show("deep.drawio", Self.drawio((0..<5000).map { relative("n\($0)", $0 == 0 ? "1" : "n\($0 - 1)") }.joined() + relative("a", "n4999") + box + edge))
    }

    @MainActor
    func testLongLabels() async throws {
        let escaped = String(repeating: "&amp;lt;", count: 200_000)
        let label = try await show("label.drawio", Self.drawio(
            "<mxCell id=\"a\" value=\"\(escaped)\" style=\"html=1;whiteSpace=wrap;\" vertex=\"1\" parent=\"1\"><mxGeometry width=\"200\" height=\"60\" as=\"geometry\"/></mxCell>"))
        XCTAssertTrue(label.view is DiagramDocumentView)
        let start = Date()
        let cut = HTMLText.plain(String(repeating: "&lt;", count: 200_000))
        XCTAssertTrue(cut.hasPrefix("<<<<") && cut.hasSuffix("…") && cut.count <= HTMLText.maxLabel + 1)
        XCTAssertLessThanOrEqual(HTMLText.plain(String(repeating: "<", count: 200_000)).count, HTMLText.maxLabel + 1)
        XCTAssertLessThanOrEqual(HTMLText.plain(String(repeating: "<b", count: 200_000)).count, HTMLText.maxLabel + 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertEqual(HTMLText.plain("a < b &amp;&amp; c &lt;d&gt; <b>bold</b><br/>next"), "a < b && c <d> bold\nnext")
        _ = try await show("long.gv", "digraph { a [label=\"\(String(repeating: "word ", count: 100_000))\"]; r [shape=record, label=\"\(String(repeating: "{a|", count: 20_000))\"] }")
        _ = try await show("strict.gv", "strict digraph { \((0..<15_000).map { "a -> b\($0 % 40);" }.joined(separator: " ")) }")
    }

    // MARK: Lottie recognition

    func testLottieKeysAfterTheFirst64KB() throws {
        let image = "{\"id\":\"i\",\"w\":8,\"h\":8,\"u\":\"\",\"e\":1,\"p\":\"data:image/png;base64,\(String(repeating: "A", count: 100_000))\"}"
        let layers = "[{\"ddd\":0,\"ind\":1,\"ty\":4,\"nm\":\"s\",\"sr\":1,\"ks\":{\"o\":{\"a\":0,\"k\":100}},\"shapes\":[],\"ip\":0,\"op\":30,\"st\":0}]"
        // Sorted keys put "assets" first; some exporters write the layers before the header.
        let sorted = "{\"assets\":[\(image)],\"ddd\":0,\"fr\":30,\"h\":100,\"ip\":0,\"layers\":\(layers),\"op\":30,\"v\":\"5.7.4\",\"w\":100}"
        let many = "[" + Array(repeating: String(layers.dropFirst().dropLast()), count: 900).joined(separator: ",") + "]"
        let layersFirst = "{\"layers\":\(many),\"v\":\"5.5.2\",\"fr\":30,\"ip\":0,\"op\":30,\"w\":100,\"h\":100,\"assets\":[]}"
        for (name, text) in [("sorted.json", sorted), ("layers.json", layersFirst)] {
            let url = dir.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            XCTAssertGreaterThan(text.utf8.count, LottieSupport.sniffBytes)
            XCTAssertEqual(DiagramFormat.detect(url: url), .lottie, name)
            XCTAssertEqual(try LottieSupport.load(url).animation.size, CGSize(width: 100, height: 100), name)
        }
        // Other JSON of any size is left alone.
        let filler = String(repeating: "{\"id\":1,\"name\":\"x\"},", count: 6000) + "{}"
        for text in ["{\"layers\":[\(filler)],\"width\":10,\"height\":10,\"tilesets\":[]}", "{\"assets\":[\(filler)],\"version\":3}", "{\"assets\":[\(filler)]}",
                     "{\"v\":1,\"fr\":2,\"op\":3}", "{\"data\":{\"v\":\"5\",\"fr\":30,\"ip\":0,\"op\":10,\"w\":1,\"h\":1,\"layers\":[]}}", "[1,2]", ""] {
            XCTAssertFalse(LottieSupport.looksLikeLottie(Data(text.utf8)), String(text.prefix(60)))
        }
    }

    // MARK: SVG

    /// Ten copies per level: eight levels of `<use>` in 3 KB stand for 100 million shapes.
    static func nestedUse(_ levels: Int) -> Data {
        var s = "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"200\" height=\"200\"><defs><rect id=\"l0\" width=\"9\" height=\"9\" fill=\"red\"/>"
        for k in 1...levels {
            s += "<g id=\"l\(k)\">" + (0..<10).map { "<use \($0 % 2 == 0 ? "xlink:href" : "href")=\"#l\(k - 1)\" x=\"\($0)\" y=\"\(k)\"/>" }.joined() + "</g>"
        }
        return Data((s + "</defs><use xlink:href=\"#l\(levels)\"/></svg>").utf8)
    }

    static func paths(_ count: Int) -> Data {
        var rng = SeededGenerator(seed: 7)
        func n() -> Int { Int.random(in: 0...1000, using: &rng) }
        var s = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1000\" height=\"1000\">"
        for _ in 0..<count {
            s += "<path fill=\"#\(100_000 + n())\" stroke=\"#000\" d=\"M\(n()) \(n())" + (0..<8).map { _ in "C\(n()).5 \(n()).25 \(n()).5 \(n()).125 \(n()).5 \(n()).75" }.joined() + "\"/>"
        }
        return Data((s + "</svg>").utf8)
    }

    func testSVGCost() throws {
        func facts(_ s: String) -> SVGInspector.Facts { SVGInspector.inspect(Data(s.utf8)) }
        func svg(_ body: String) -> String { "<svg xmlns=\"http://www.w3.org/2000/svg\">\(body)</svg>" }
        let badge = SVGInspector.inspect(try Data(contentsOf: fixture("badge.svg")))
        XCTAssertTrue(badge.wellFormed && badge.rootIsSVG && badge.complete && !badge.extreme)
        XCTAssertLessThan(badge.cost, 100)
        var last = 0
        for levels in 1...7 {
            let cost = SVGInspector.inspect(Self.nestedUse(levels)).cost
            if levels > 3 { XCTAssertGreaterThan(cost, last * 9, "level \(levels)") }
            last = cost
        }
        XCTAssertEqual(SVGInspector.inspect(Self.nestedUse(30)).cost, SVGInspector.maxCost)
        // Circular and dangling references are not drawn, so they cost nothing.
        XCTAssertLessThan(facts(svg("<g id=\"a\"><use href=\"#b\"/></g><g id=\"b\"><use href=\"#a\"/></g><use href=\"#nowhere\"/>")).cost, 100)
        // Entities that expand to markup escape the estimate.
        XCTAssertEqual(facts("<!DOCTYPE svg [<!ENTITY a \"<g/>\"><!ENTITY b \"&a;&a;\">]>" + svg("&b;")).cost, SVGInspector.maxCost)
        XCTAssertLessThan(facts("<!DOCTYPE svg [<!ENTITY ns \"http://ns.adobe.com/x/1.0/\">]>" + svg("<g/>")).cost, 100)
        XCTAssertTrue(facts(svg("<path d=\"M0 0L1e30 5\"/>")).extreme)
        XCTAssertTrue(facts(svg("<rect width=\"2147483648\" height=\"1\"/>")).extreme)
        XCTAssertFalse(facts(svg("<path d=\"M-4.440892098500626e-16 1.2e-05L4500000.123456789012 5\"/><g id=\"path1234567890\"/>")).extreme)
        let broken = facts("<svg xmlns=\"http://www.w3.org/2000/svg\">\n<rect>\n</svg>")
        XCTAssertFalse(broken.wellFormed)
        XCTAssertEqual(broken.errorLine, 3)
        XCTAssertTrue(broken.rootIsSVG)
    }

    @MainActor
    func testHeavySVGsDoNotHang() async throws {
        // Reading 14 MB takes a moment; drawing it would take 15 s and cannot be stopped.
        for (name, data) in [("use8.svg", Self.nestedUse(8)), ("use6.svg", Self.nestedUse(6)), ("paths.svg", Self.paths(60_000))] {
            let shown = try await show(name, data, thumbnailBudget: Limits.thumbnailBudget, previewBudget: Limits.previewFirstContentBudget)
            XCTAssertNil(shown.thumbnail, name)
            let banner = try XCTUnwrap(shown.view as? BannerView, name)
            XCTAssertTrue(banner.message.contains("too complex"), banner.message)
            print("DIAGRAM-PERF heavy_svg \(name) bytes=\(data.count) thumbnail_ms=\(Int(shown.thumbnailSeconds * 1000)) preview_ms=\(Int(shown.previewSeconds * 1000))")
        }
    }

    /// Between light and hopeless: "Rendering…" at once, CoreSVG's picture when it is done.
    @MainActor
    func testSlowSVGArrivesLate() async throws {
        let data = Self.paths(6000)
        let facts = SVGInspector.inspect(data)
        XCTAssertGreaterThan(facts.cost, SVGSupport.maxWebCost)
        XCTAssertLessThan(facts.cost, SVGSupport.maxNativeCost)
        let shown = try await show("slow.svg", data, thumbnailBudget: Limits.thumbnailBudget, previewBudget: Limits.previewFirstContentBudget)
        let view = try XCTUnwrap(shown.view as? SVGPreviewView)
        let start = Date()
        while !view.hasNative && view.fallback == nil && Date().timeIntervalSince(start) < SVGSupport.renderTimeout + 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(view.hasNative)
        XCTAssertNil(view.web)
        XCTAssertNil(view.fallback)
        print("DIAGRAM-PERF slow_svg first_content_ms=\(Int(shown.previewSeconds * 1000)) picture_after_ms=\(Int(Date().timeIntervalSince(start) * 1000))")
    }

    @MainActor
    func testBrokenSVGs() async throws {
        // Nothing can be drawn: the reason and the source, not WebKit's broken-image icon.
        let nothing = try await show("nothing.svg", "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">\n<rect width=\"5\" <<</svg>")
        XCTAssertNil(nothing.thumbnail)
        let message = try XCTUnwrap(nothing.view as? BannerView).message
        XCTAssertTrue(message.contains("line 2"), message)
        // Compressed files show their text too.
        let packed = try await show("broken.svgz", try Self.gzip(Data("<svg xmlns=\"http://www.w3.org/2000/svg\">\n<a <<</svg>".utf8)))
        let source = try XCTUnwrap((packed.view as? BannerView)?.content as? MonospacedTextView)
        XCTAssertTrue(source.textView.string.contains("<a <<"))
    }

    /// WebKit refuses what it cannot parse or finish; the view then shows what is left.
    @MainActor
    func testWebKitFailureFallsBack() async throws {
        func run(_ svg: String, native: Bool, timeout: TimeInterval = 20) async throws -> SVGPreviewView {
            let view = SVGPreviewView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
            view.onFailure = { error in CardView(title: "\(error)", subtitle: "") }
            if native { view.show(.fast(NSImage(size: NSSize(width: 10, height: 10)), try XCTUnwrap(Self.pixel()))) } else { view.showPlaceholder("wait") }
            await view.startWebKit(html: SVGSupport.html(for: Data(svg.utf8)), timeout: timeout)
            let start = Date()
            while !view.webFinished && !view.webFailed && Date().timeIntervalSince(start) < 25 { try await Task.sleep(nanoseconds: 20_000_000) }
            return view
        }
        let good = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"><rect width=\"5\" height=\"5\"/></svg>"
        let bad = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"><rect width=\"5\"></svg>"
        let shown = try await run(good, native: false)
        XCTAssertTrue(shown.webFinished)
        XCTAssertNil(shown.fallback)
        let replaced = try await run(bad, native: false)
        XCTAssertTrue(replaced.webFailed)
        XCTAssertNil(replaced.web)
        XCTAssertTrue(replaced.fallback is CardView)
        let kept = try await run(bad, native: true)
        XCTAssertTrue(kept.webFailed && kept.hasNative)
        XCTAssertNil(kept.fallback)
        // A web process that ends later gives the native picture back.
        let crashed = try await run(good, native: true)
        crashed.webViewWebContentProcessDidTerminate(try XCTUnwrap(crashed.web))
        XCTAssertNil(crashed.web)
        XCTAssertTrue(crashed.hasNative)
        let late = try await run(good, native: false, timeout: 0)
        XCTAssertTrue(late.webFailed || late.webFinished)
        XCTAssertEqual(late.fallback == nil, late.webFinished)
    }

    @MainActor
    func testUnusualSVGHeaders() async throws {
        let rect = "width=\"100\" height=\"50\"><X:rect width=\"100\" height=\"50\" fill=\"#2b8a3e\"/></X:svg>"
        let prefixed = "<?xml version=\"1.0\"?><!-- <svg> in a comment --><X:svg xmlns:X=\"http://www.w3.org/2000/svg\" " + rect
        let plain = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"50\"><rect width=\"100\" height=\"50\" fill=\"#2b8a3e\"/></svg>"
        let declared = "<?xml version=\"1.0\" encoding=\"UTF-16\"?>" + plain
        let doctype = "<!DOCTYPE svg PUBLIC \"-//W3C//DTD SVG 1.1//EN\" \"x.dtd\" [ <!ENTITY ns \"http://example.invalid/\"> ]>\n" + plain
        let files: [(String, Data)] = [
            ("prefix.svg", Data(prefixed.utf8)), ("doctype.svg", Data(doctype.utf8)),
            ("utf16le.svg", Data([0xff, 0xfe]) + declared.data(using: .utf16LittleEndian)!), ("utf16be.svg", Data([0xfe, 0xff]) + declared.data(using: .utf16BigEndian)!),
            ("utf16-nobom.svg", declared.data(using: .utf16LittleEndian)!), ("bom.svg", Data([0xef, 0xbb, 0xbf]) + Data(plain.utf8)),
        ]
        for (name, data) in files {
            XCTAssertEqual(SVGSupport.intrinsicSize(of: try SVGSupport.decode(data)), CGSize(width: 100, height: 50), name)
            let shown = try await show(name, data)
            XCTAssertTrue(shown.view is SVGPreviewView, name)
            let png = try XCTUnwrap(shown.thumbnail, name)
            var rgb = [0, 0, 0, 0]
            try XCTUnwrap(NSBitmapImageRep(data: png), name).getPixel(&rgb, atX: 128, y: 64)
            XCTAssertEqual(Double(rgb[0]), 0x2b, accuracy: 4, name)
            XCTAssertEqual(Double(rgb[1]), 0x8a, accuracy: 4, name)
        }
        for box in ["0 0 inf 10", "0 0 nan nan", "0 0 1e308 1e-320", "0 0 -5 5"] {
            let size = SVGSupport.intrinsicSize(of: Data("<svg width=\"20\" viewBox=\"\(box)\"/>".utf8))
            XCTAssertTrue(size.map { $0.width.isFinite && $0.height.isFinite && $0.height > 0 } ?? true, box)
        }
        XCTAssertThrowsError(try SVGSupport.decode(Data("<html><body>no</body></html>".utf8))) { XCTAssertEqual($0 as? SVGSupport.SVGError, .notSVG) }
    }

    /// An image inside a diagram gets the same limits as a file of its own.
    func testEmbeddedImagesAreLimited() throws {
        let start = Date()
        XCTAssertNil(ImageDecoding.cgImage(from: Self.nestedUse(8), maxPixel: 256))
        XCTAssertNotNil(ImageDecoding.cgImage(from: try Data(contentsOf: fixture("badge.svg")), maxPixel: 256))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testFoldedSource() {
        XCTAssertEqual(SourceText.folded("a\nb\n"), "a\nb\n")
        let long = SourceText.folded("x\n" + String(repeating: "é", count: 5000) + "\ny")
        XCTAssertEqual(long.split(separator: "\n").map(\.count), [1, 2000, 2000, 1000, 1])
    }

    // MARK: Helpers

    static func pixel() -> CGImage? {
        CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }

    /// Stored (uncompressed) gzip, enough for the reader.
    static func gzip(_ d: Data) throws -> Data {
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff])
        let n = UInt16(d.count)
        out += [1, UInt8(n & 0xff), UInt8(n >> 8), UInt8(~n & 0xff), UInt8(~n >> 8)]
        out += d
        var crc: UInt32 = 0xffff_ffff
        for b in d { crc ^= UInt32(b); for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1 } }
        for v in [~crc, UInt32(d.count)] { out += withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        return out
    }
}
