import AppKit
import Compression
import Core
import RenderKit
import XCTest
@testable import DiagramKit

/// Golden files live next to this source (the bundle copy is read-only).
func golden(_ name: String, file: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

/// Optional visual dump for humans: DIKIZ_DIAGRAM_DUMP=<dir> swift test --filter DiagramKitTests
func dump(_ png: Data?, _ name: String) {
    guard let dir = ProcessInfo.processInfo.environment["DIKIZ_DIAGRAM_DUMP"], let png else { return }
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
}

func thumbnailPNG(_ name: String, size: CGFloat = 256) throws -> Data? {
    let input = ThumbnailInput(url: fixture(name), maximumSize: CGSize(width: size, height: size), scale: 1, contentType: nil)
    guard let d = try DiagramThumbnails.drawing(for: input) else { return nil }
    return ThumbnailCanvas.png(of: d, scale: 1)
}

func median(_ xs: [Double]) -> Double { let s = xs.sorted(); return s[s.count / 2] }

/// Runs `body` once (warm-up) and then `runs` times; returns the median in milliseconds.
func measureMedian(runs: Int = 7, _ body: () throws -> Void) rethrows -> Double {
    try body()
    var times: [Double] = []
    for _ in 0..<runs {
        let t = Date()
        try body()
        times.append(Date().timeIntervalSince(t) * 1000)
    }
    return median(times)
}

final class DiagramParserTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    func testDetectsFormatsByExtensionAndContent() throws {
        XCTAssertEqual(DiagramFormat.detect(url: fixture("flow.drawio")), .drawio)
        XCTAssertEqual(DiagramFormat.detect(url: fixture("sketch.excalidraw")), .excalidraw)
        XCTAssertEqual(DiagramFormat.detect(url: fixture("pipeline.gv")), .graphviz)
        XCTAssertEqual(DiagramFormat.detect(url: fixture("badge.svgz")), .svgz)
        XCTAssertEqual(DiagramFormat.detect(url: fixture("pulse.lottie")), .lottie)
        XCTAssertEqual(DiagramFormat.detect(url: fixture("hero.riv")), .rive)
        // Content sniffing (.json Lottie, unknown names).
        XCTAssertEqual(DiagramFormat.detect(url: fixture("pulse.json")), .lottie)
        XCTAssertEqual(DiagramFormat.sniff(try Data(contentsOf: fixture("sketch.excalidraw"))), .excalidraw)
        XCTAssertEqual(DiagramFormat.sniff(try Data(contentsOf: fixture("flow.drawio"))), .drawio)
        XCTAssertEqual(DiagramFormat.sniff(try Data(contentsOf: fixture("badge.svg"))), .svg)
        XCTAssertEqual(DiagramFormat.sniff(try Data(contentsOf: fixture("records.gv"))), .graphviz)
        XCTAssertEqual(DiagramFormat.sniff(try Data(contentsOf: fixture("hero.riv"))), .rive)
        XCTAssertNil(DiagramFormat.sniff(Data("{\"a\": 1}".utf8)))
        XCTAssertNil(DiagramFormat.sniff(Data([0xD0, 0xCF, 0x11, 0xE0]))) // Word .dot (OLE)
    }

    func testColours() {
        XCTAssertEqual(RGBA.parse("#fff"), RGBA(1, 1, 1))
        XCTAssertEqual(RGBA.parse("#FF000080")?.description, "#ff000080")
        XCTAssertEqual(RGBA.parse("rgb(0, 128, 255)")?.description, "#0080ff")
        XCTAssertEqual(RGBA.parse("rgba(0,0,0,0.5)")?.a, 0.5)
        XCTAssertEqual(RGBA.parse("lightblue")?.description, "#add8e6")
        XCTAssertEqual(RGBA.parse("Grey40")?.description, "#666666")
        XCTAssertEqual(RGBA.parse("0.000 1.000 1.000")?.description, "#ff0000")
        XCTAssertEqual(RGBA.parse("red:blue")?.description, "#ff0000")
        XCTAssertNil(RGBA.parse("none"))
        XCTAssertNil(RGBA.parse("transparent"))
        XCTAssertNil(RGBA.parse("#12"))
        XCTAssertNil(RGBA.parse("notacolour"))
        XCTAssertEqual(DOTLayout.color("green")?.description, "#00ff00") // X11 green, not CSS
    }

    func testInflateAndGzip() throws {
        let text = Data(String(repeating: "dikiz diagram ", count: 2000).utf8)
        let deflated = try XCTUnwrap(compress(text))
        XCTAssertEqual(try Inflate.raw(deflated, maxOutput: 1 << 20), text)
        XCTAssertThrowsError(try Inflate.raw(deflated, maxOutput: 1000)) { XCTAssertEqual($0 as? Inflate.InflateError, .tooLarge) }
        XCTAssertThrowsError(try Inflate.raw(deflated.prefix(deflated.count / 2), maxOutput: 1 << 20))
        XCTAssertThrowsError(try Inflate.raw(Data([0xff, 0xff, 0xff, 0xff]), maxOutput: 1 << 20))
        let svgz = try Data(contentsOf: fixture("badge.svgz"))
        XCTAssertEqual(try Inflate.gunzip(svgz, maxOutput: 1 << 20), try Data(contentsOf: fixture("badge.svg")))
        XCTAssertThrowsError(try Inflate.gunzip(Data("plain".utf8), maxOutput: 100))
    }

    func compress(_ data: Data) -> Data? {
        var out = Data(count: data.count + 1024)
        let n = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, data.count + 1024,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n > 0 ? out.prefix(n) : nil
    }

    // MARK: SVG

    func testSVGDecodingAndSize() throws {
        let svg = try SVGSupport.load(fixture("badge.svg"))
        XCTAssertEqual(SVGSupport.intrinsicSize(of: svg), CGSize(width: 120, height: 80))
        XCTAssertEqual(try SVGSupport.load(fixture("badge.svgz")), svg)
        XCTAssertEqual(SVGSupport.intrinsicSize(of: try SVGSupport.load(fixture("viewbox-only.svg"))), CGSize(width: 200, height: 100))
        XCTAssertEqual(SVGSupport.intrinsicSize(of: Data("<svg width=\"2in\" height=\"10mm\"/>".utf8))?.width, 192)
        XCTAssertNil(SVGSupport.intrinsicSize(of: Data("<svg width=\"50%\"/>".utf8)))
        XCTAssertThrowsError(try SVGSupport.decode(Data("hello".utf8))) { XCTAssertEqual($0 as? SVGSupport.SVGError, .notSVG) }
        XCTAssertThrowsError(try SVGSupport.decode(Data("<svgfoo></svgfoo>".utf8)))
        var broken = try Data(contentsOf: fixture("badge.svgz"))
        broken = broken.prefix(20)
        XCTAssertThrowsError(try SVGSupport.decode(broken)) { XCTAssertEqual($0 as? SVGSupport.SVGError, .badGzip) }
        XCTAssertNotNil(SVGSupport.image(from: svg))
    }

    func testSVGPreviewHTMLIsAnImageWithoutScripts() throws {
        let svg = try SVGSupport.load(fixture("scripted.svg"))
        let html = SVGSupport.html(for: svg)
        // The SVG is only ever an <img> (SVG-as-image never runs scripts or loads resources),
        // and the page's own CSP has no script-src.
        XCTAssertTrue(html.contains("<img alt=\"\" src=\"data:image/svg+xml;base64,"))
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("script-src"))
        XCTAssertNil(Golden.checkText(SVGSupport.html(for: Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1\" height=\"1\"/>".utf8)),
                                      golden: golden("svg-page.html.txt")))
    }

    // MARK: draw.io

    func testDrawIOPagesAndShapes() throws {
        let pages = try DrawIO.pages(from: try Data(contentsOf: fixture("flow.drawio")))
        XCTAssertEqual(pages.map(\.name), ["Flow", "Second"])
        let scene = pages[0].scene
        XCTAssertEqual(scene.elementCount, 14) // 10 vertices + 4 edges
        XCTAssertEqual(scene.notes, ["1 shape drawn approximately"]) // the one form (CLDR), no longer "1 shapes"
        let texts = scene.items.compactMap { if case .text(let t) = $0 { return t.text } else { return nil } }
        XCTAssertTrue(texts.contains("Read file\n(bytes)"))
        XCTAssertTrue(texts.contains("Türkçe not: ğüşıöç"))
        XCTAssertTrue(texts.contains("Wrapped"))
        XCTAssertTrue(texts.contains("yes"))
        // Child of the swimlane is positioned relative to it (420+40, 40+60).
        let scene2 = SceneDump.text(scene)
        XCTAssertTrue(scene2.contains("shape rect 460,100 120x50"), scene2)
        XCTAssertNil(Golden.checkText(scene2, golden: golden("flow-page1.scene.txt")))
        XCTAssertEqual(pages[1].scene.elementCount, 3)
    }

    func testDrawIOCompressedPageEqualsInline() throws {
        let packed = try DrawIO.pages(from: try Data(contentsOf: fixture("compressed.drawio")))
        let inline = try DrawIO.pages(from: try Data(contentsOf: fixture("flow.drawio")))
        XCTAssertEqual(packed.map(\.name), ["Packed"])
        XCTAssertEqual(SceneDump.text(packed[0].scene), SceneDump.text(inline[0].scene))
        let bare = try DrawIO.pages(from: try Data(contentsOf: fixture("bare-model.drawio")))
        XCTAssertEqual(bare.count, 1)
        XCTAssertEqual(SceneDump.text(bare[0].scene), SceneDump.text(inline[1].scene))
    }

    func testDrawIORejectsEntitiesAndJunk() {
        let bomb = """
        <?xml version="1.0"?><!DOCTYPE m [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;">]>
        <mxfile><diagram name="x">&b;</diagram></mxfile>
        """
        XCTAssertThrowsError(try DrawIO.pages(from: Data(bomb.utf8)))
        let external = "<?xml version=\"1.0\"?><!DOCTYPE m SYSTEM \"file:///etc/hosts\"><mxfile><diagram name=\"x\"/></mxfile>"
        XCTAssertNoThrow(try DrawIO.pages(from: Data(external.utf8))) // DTD is never fetched
        XCTAssertThrowsError(try DrawIO.pages(from: Data("<html/>".utf8)))
        XCTAssertThrowsError(try DrawIO.pages(from: Data("<mxfile><diagram>!!!notbase64</diagram></mxfile>".utf8)))
        XCTAssertThrowsError(try DrawIO.pages(from: Data("<mxfile></mxfile>".utf8)))
    }

    // MARK: Excalidraw

    func testExcalidrawElements() throws {
        let scene = try Excalidraw.scene(from: try Data(contentsOf: fixture("sketch.excalidraw")))
        XCTAssertEqual(scene.elementCount, 11) // the deleted rectangle is skipped
        let dumped = SceneDump.text(scene)
        XCTAssertTrue(dumped.contains("image 500,180 80x80 2x2"), dumped)
        XCTAssertTrue(dumped.contains("\"Parse JSON\""))
        XCTAssertTrue(dumped.contains("\"Frame A\""))
        XCTAssertFalse(dumped.contains("900,900"))
        XCTAssertNil(Golden.checkText(dumped, golden: golden("sketch.scene.txt")))
        XCTAssertThrowsError(try Excalidraw.scene(from: Data("{\"type\":\"other\",\"elements\":[]}".utf8)))
        XCTAssertThrowsError(try Excalidraw.scene(from: Data("[1,2".utf8)))
        XCTAssertTrue(try Excalidraw.scene(from: Data("{\"type\":\"excalidraw\",\"elements\":[]}".utf8)).isEmpty)
    }

    // MARK: Graphviz

    func testDOTParser() throws {
        let g = try DOTParser.parse(String(contentsOf: fixture("pipeline.gv"), encoding: .utf8))
        XCTAssertTrue(g.directed)
        XCTAssertEqual(g.name, "pipeline")
        XCTAssertEqual(g.nodes.map(\.id), ["read", "decode", "tokens", "layout", "scene", "png", "start", "Türkçe düğüm"])
        XCTAssertEqual(g.edges.count, 9)
        XCTAssertEqual(g.clusters.map(\.name), ["cluster_parse", "cluster_draw"])
        XCTAssertEqual(g.clusters[0].attrs["label"], "Parse")
        XCTAssertEqual(g.nodes[0].cluster, 0)
        XCTAssertEqual(g.nodes[0].attrs["shape"], "cylinder")
        XCTAssertEqual(g.nodes[0].attrs["fillcolor"], "#eef4ff") // node default applied
        XCTAssertEqual(g.rankGroups.first?.kind, "same")
        XCTAssertEqual(g.attrs["label"], "Dikiz pipeline")

        let r = try DOTParser.parse(String(contentsOf: fixture("records.gv"), encoding: .utf8))
        XCTAssertFalse(r.directed)
        XCTAssertEqual(r.attrs["rankdir"], "LR")
        XCTAssertTrue(r.nodes.first { $0.id == "e" }?.attrs["label"]?.hasPrefix(DOTParser.htmlPrefix) == true)
        func record(_ s: String) -> RecordField { RecordField.parse(s, stacked: false, nodeName: "n", graphName: "g") }
        XCTAssertEqual(record("<f0> left|<f1> mid|<f2> right").cells.map(\.text), ["left", "mid", "right"])
        XCTAssertFalse(record("<f0> left|<f1> mid|<f2> right").stacked)
        XCTAssertEqual(record("{a|b|c}").cells.map(\.stacked), [true])
        let nested = record("{Animal|+ name\\l+ age\\l|{x\\|y|\\{z\\}}}").cells[0]
        XCTAssertEqual(nested.cells.map(\.text), ["Animal", "+ name\n+ age", ""])
        XCTAssertEqual(nested.cells.map(\.align), [.center, .left, .center])
        XCTAssertEqual(nested.cells[2].cells.map(\.text), ["x|y", "{z}"])
        XCTAssertEqual(record("{a|{b").cells[0].cells[1].cells.map(\.text), ["b"]) // unbalanced
        XCTAssertEqual(record("}a|b}").cells.map(\.text), ["a", "b"])

        // Chains, subgraph operands, strict, comments, keywords in any case.
        let s = try DOTParser.parse("strict DiGraph { /* c */ a -> b -> c; a -> b; {x y} -> z\n# 34 \"cpp.h\"\n }")
        XCTAssertEqual(s.edges.count, 4)
        XCTAssertThrowsError(try DOTParser.parse("digraph { a -> }")) { e in
            guard case DOTParser.DOTError.syntax(_, let line)? = e as? DOTParser.DOTError else { return XCTFail("\(e)") }
            XCTAssertEqual(line, 1)
        }
        XCTAssertThrowsError(try DOTParser.parse("hello")) { XCTAssertEqual($0 as? DOTParser.DOTError, .notDOT) }
        XCTAssertThrowsError(try DOTParser.parse("digraph { a [label=\"open }"))
        XCTAssertEqual(DOTLayout.labelText("a\\nb\\l", nodeName: "n", graphName: "g").0, "a\nb")
        XCTAssertEqual(DOTLayout.labelText("\\N!", nodeName: "n", graphName: "g").0, "n!")
    }

    func testDOTLayoutDirections() throws {
        func centres(_ dot: String) throws -> [String: CGPoint] {
            let g = try DOTParser.parse(dot)
            let scene = try DOTLayout.layout(g).scene
            var out: [String: CGPoint] = [:]
            for item in scene.items { if case .text(let t) = item { out[t.text] = CGPoint(x: t.frame.midX, y: t.frame.midY) } }
            return out
        }
        let tb = try centres("digraph { a -> b -> c }")
        XCTAssertLessThan(tb["a"]!.y, tb["b"]!.y)
        XCTAssertLessThan(tb["b"]!.y, tb["c"]!.y)
        let lr = try centres("digraph { rankdir=LR; a -> b -> c }")
        XCTAssertLessThan(lr["a"]!.x, lr["b"]!.x)
        let bt = try centres("digraph { rankdir=BT; a -> b }")
        XCTAssertGreaterThan(bt["a"]!.y, bt["b"]!.y)
        // Cycles and self loops lay out.
        let cyc = try centres("digraph { a -> b -> c -> a; c -> c }")
        XCTAssertEqual(cyc.count, 3)
        // Same rank.
        let same = try centres("digraph { a -> b; a -> c -> d; { rank=same; b; d } }")
        XCTAssertEqual(same["b"]!.y, same["d"]!.y, accuracy: 0.5)
        // Siblings do not overlap.
        let fan = try centres("digraph { r -> a; r -> b; r -> c; r -> d }")
        let xs = ["a", "b", "c", "d"].map { fan[$0]!.x }.sorted()
        for i in 1..<xs.count { XCTAssertGreaterThan(xs[i] - xs[i - 1], 40) }
    }

    func testDOTLayoutGoldens() throws {
        for name in ["pipeline", "records", "classes"] {
            let text = try String(contentsOf: fixture("\(name).gv"), encoding: .utf8)
            let scene = try XCTUnwrap(Graphviz.render(text, deadline: nil).scene)
            XCTAssertNil(Golden.checkText(SceneDump.text(scene), golden: golden("\(name).scene.txt")))
        }
    }

    func testDOTTooLargeFallsBack() throws {
        var dot = "digraph {"
        for i in 0..<(DOTLayout.maxLayoutNodes + 10) { dot += " n\(i);" }
        dot += "}"
        let outcome = try Graphviz.render(dot, deadline: nil)
        XCTAssertNil(outcome.scene)
        XCTAssertNotNil(outcome.note)
    }

    // MARK: Lottie and Rive

    func testLottieJSONAndDotLottie() throws {
        let json = try LottieSupport.load(fixture("pulse.json"))
        XCTAssertEqual(json.animation.size, CGSize(width: 200, height: 200))
        XCTAssertEqual(json.animation.framerate, 30)
        let dot = try LottieSupport.load(fixture("pulse.lottie"))
        XCTAssertEqual(dot.animation.endFrame, 60)
        XCTAssertEqual(dot.animationCount, 1)
        XCTAssertTrue(LottieSupport.looksLikeLottie(try Data(contentsOf: fixture("pulse.json"))))
        XCTAssertFalse(LottieSupport.looksLikeLottie(try Data(contentsOf: fixture("sketch.excalidraw"))))
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("notlottie-\(UUID().uuidString).json")
        try Data("{\"v\":1}".utf8).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        XCTAssertThrowsError(try LottieSupport.load(tmp)) { XCTAssertEqual($0 as? LottieSupport.LottieError, .notLottie) }
    }

    func testRiveHeaderAndObjects() throws {
        let rive = try RiveFile.parse(try Data(contentsOf: fixture("hero.riv")))
        XCTAssertEqual(rive.major, 7)
        XCTAssertEqual(rive.fileID, 4242)
        XCTAssertEqual(rive.artboards, [RiveFile.Artboard(name: "Main", width: 500, height: 400)])
        XCTAssertEqual(rive.animations, 1)
        XCTAssertEqual(rive.stateMachines, 1)
        XCTAssertTrue(rive.complete)
        XCTAssertThrowsError(try RiveFile.parse(Data("RIV".utf8)))
        XCTAssertThrowsError(try RiveFile.parse(Data("NOPE1234".utf8)))
        // As written by the Rive editor: no table of contents, so only the base properties are known.
        func name(_ s: String) -> [UInt8] { [4, UInt8(s.utf8.count)] + Array(s.utf8) }
        func float(_ key: UInt8, _ v: Float) -> [UInt8] { [key] + withUnsafeBytes(of: v.bitPattern.littleEndian) { Array($0) } }
        let editor = Data(Array("RIVE".utf8) + [7, 0, 9, 0, 23, 0, 1] + name("Truck") + float(7, 1920) + float(8, 1080) + float(9, -2000) + float(10, 125) + [0]
            + [2] + name("root") + [5, 0] + float(13, 4) + [0, 20, 41, 1, 0, 31, 0])
        let real = try RiveFile.parse(editor)
        XCTAssertEqual(real.artboards, [RiveFile.Artboard(name: "Truck", width: 1920, height: 1080)])
        XCTAssertFalse(real.complete)
        let truncated = try RiveFile.parse(try Data(contentsOf: fixture("hero.riv")).prefix(40))
        XCTAssertFalse(truncated.complete)
    }
}

final class DiagramRenderTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    func testThumbnailGoldens() throws {
        for name in ["flow.drawio", "compressed.drawio", "lanes.drawio", "sketch.excalidraw", "pipeline.gv", "records.gv", "classes.gv",
                     "badge.svg", "badge.svgz", "viewbox-only.svg", "pulse.json", "pulse.lottie", "labels.json"] {
            let png = try XCTUnwrap(try thumbnailPNG(name), name)
            dump(png, "thumb-\(name).png")
            XCTAssertNil(Golden.checkImage(png, golden: golden("thumb-\(name).png")), name)
        }
        // No Rive runtime: a facts card (2026-12-19; before, the decline left Finder blank).
        let rive = try XCTUnwrap(try thumbnailPNG("hero.riv"))
        dump(rive, "thumb-hero.riv.png")
        XCTAssertNil(Golden.checkImage(rive, golden: golden("thumb-hero.riv.png")))
        XCTAssertEqual(DiagramThumbnails.riveFacts(try RiveFile.parse(try Data(contentsOf: fixture("hero.riv")))),
                       ["500 × 400", "Animations: 1", "State machines: 1", "Rive 7.0"])
        let notRive = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-\(UUID().uuidString).riv")
        try Data("NOPE1234".utf8).write(to: notRive)
        defer { try? FileManager.default.removeItem(at: notRive) }
        let declined = try? DiagramThumbnails.drawing(for: ThumbnailInput(url: notRive, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil))
        XCTAssertNil(declined ?? nil, "not a Rive file: no card")
    }

    func testThumbnailDeclinesSecretsAndJunk() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diagramsecret-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let secret = dir.appendingPathComponent("leak.gv")
        // Synthetic, not a key.
        try Data("digraph { a -> b }\n// -----BEGIN FAKE PRIVATE KEY-----\n// MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n".utf8).write(to: secret)
        let input = ThumbnailInput(url: secret, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil)
        XCTAssertNil(try DiagramThumbnails.drawing(for: input))
        let junk = dir.appendingPathComponent("junk.drawio")
        try Data("not xml at all".utf8).write(to: junk)
        XCTAssertThrowsError(try DiagramThumbnails.drawing(for: ThumbnailInput(url: junk, maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil)))
    }

    @MainActor
    func testSceneViewGoldens() throws {
        let pages = try DrawIO.pages(from: try Data(contentsOf: fixture("flow.drawio")))
        let view = SceneView(scene: pages[0].scene)
        let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 800, height: 500)))
        dump(png, "view-flow.png")
        XCTAssertNil(Golden.checkImage(png, golden: golden("view-flow.png")))
        let ex = SceneView(scene: try Excalidraw.scene(from: try Data(contentsOf: fixture("sketch.excalidraw"))))
        let png2 = try XCTUnwrap(Offscreen.png(of: ex, size: CGSize(width: 800, height: 500)))
        dump(png2, "view-sketch.png")
        XCTAssertNil(Golden.checkImage(png2, golden: golden("view-sketch.png")))
    }

    @MainActor
    func testPreviewFactoryRendersEveryFixture() async throws {
        for name in ["flow.drawio", "compressed.drawio", "lanes.drawio", "sketch.excalidraw", "pipeline.gv", "records.gv", "classes.gv",
                     "badge.svg", "badge.svgz", "pulse.json", "pulse.lottie", "labels.json", "hero.riv"] {
            let input = PreviewInput(url: fixture(name), contentType: nil, catalogEntryID: nil, catalogFamily: "diagram", settings: SharedSettings())
            let view = try await DiagramPreview.makeView(for: input)
            let png = Offscreen.png(of: view, size: CGSize(width: 900, height: 600))
            XCTAssertNotNil(png, name)
            dump(png, "preview-\(name).png")
            if name.hasSuffix(".drawio") || name.hasSuffix(".gv") || name.hasSuffix(".excalidraw") || name.hasSuffix("lottie") || name.hasSuffix(".json") {
                XCTAssertTrue(view is DiagramDocumentView, name)
            }
        }
        // Multi-page draw.io: switching tabs builds the second page.
        let made = try await DiagramPreview.makeView(for: PreviewInput(url: fixture("flow.drawio"), contentType: nil,
            catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
        let doc = try XCTUnwrap(made as? DiagramDocumentView)
        doc.select(1)
        XCTAssertEqual(doc.selectedIndex, 1)
        XCTAssertTrue(doc.contentView is SceneCanvas)
    }

    /// The header and the floating page switcher (painted offscreen), light and dark; the Lottie play button.
    @MainActor
    func testDocumentChromeGoldens() async throws {
        for (name, appearances) in [("flow.drawio", [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)]), ("pulse.json", [("light", .aqua)])] {
            for (suffix, appearance) in appearances {
                let view = try await DiagramPreview.makeView(for: PreviewInput(url: fixture(name), contentType: nil, catalogEntryID: nil,
                                                                               catalogFamily: "diagram", settings: SharedSettings()))
                let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 900, height: 600), appearance: NSAppearance(named: appearance)))
                dump(png, "doc-\(name)-\(suffix).png")
                XCTAssertNil(Golden.checkImage(png, golden: golden("doc-\(name)-\(suffix).png")), "\(name) \(suffix)")
            }
        }
    }

    /// Up to four pages get a button each (the pull-down only in narrow previews, and made only there), more
    /// get the pull-down; both switch the page. Views of one file (Diagram, Source) switch in a segment rail
    /// in the header: no cluster floats over a source text that scrolls.
    @MainActor
    func testPageSwitcherInTheCluster() throws {
        func doc(_ n: Int, pages: Bool = true) -> DiagramDocumentView {
            let tabs = (0..<n).map { i in DiagramDocumentView.Tab(title: "Tab \(i + 1)") { NSView() } }
            let d = DiagramDocumentView(title: "T", info: "i", tabs: tabs, pages: pages)
            d.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
            d.layoutSubtreeIfNeeded()
            return d
        }
        func parts(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + parts($0) } }
        XCTAssertTrue(parts(doc(1)).allSatisfy { !($0 is FloatingCluster) }, "one page: no switcher")

        let three = doc(3)
        let buttons = parts(three).compactMap { $0 as? ClusterButton }
        XCTAssertEqual(buttons.map(\.title), ["Tab 1", "Tab 2", "Tab 3"])
        XCTAssertEqual(buttons.map(\.isSelected), [true, false, false])
        buttons[2].performClick(nil)
        XCTAssertEqual(three.selectedIndex, 2)
        XCTAssertEqual(buttons.map(\.isSelected), [false, false, true])
        XCTAssertNil(three.pullDown, "the pull-down is for narrow previews: a wide one does not make it")
        XCTAssertTrue(parts(three).compactMap { $0 as? ClusterPullDown }.isEmpty)
        three.frame = NSRect(x: 0, y: 0, width: 360, height: 600)
        three.layoutSubtreeIfNeeded()
        let narrow = try XCTUnwrap(three.pullDown)
        XCTAssertTrue(parts(three).contains { $0 === narrow })
        XCTAssertFalse(narrow.isHidden)
        XCTAssertTrue(buttons.allSatisfy(\.isHidden))
        XCTAssertEqual(narrow.selection, 2)
        XCTAssertEqual(narrow.shownTitle, "3 / 3")
        narrow.choose(0)
        XCTAssertEqual(three.selectedIndex, 0)
        three.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        three.layoutSubtreeIfNeeded()
        XCTAssertTrue(narrow.isHidden)
        XCTAssertEqual(buttons.map(\.isSelected), [true, false, false])

        let seven = doc(7)
        let pull = try XCTUnwrap(parts(seven).compactMap { $0 as? ClusterPullDown }.first)
        XCTAssertTrue(parts(seven).compactMap { $0 as? ClusterButton }.isEmpty)
        XCTAssertEqual(pull.shownTitle, "Page 1 of 7")
        pull.choose(4)
        XCTAssertEqual(seven.selectedIndex, 4)
        L10n.forcedLanguage = "tr"
        XCTAssertEqual(doc(7).subviews.compactMap { parts($0).compactMap { $0 as? ClusterPullDown }.first }.first?.shownTitle, "Sayfa 1 / 7")
        L10n.forcedLanguage = "en"

        let views = doc(2, pages: false)
        XCTAssertNil(views.cluster, "views of one file: no floating cluster")
        XCTAssertTrue(parts(views).allSatisfy { !($0 is FloatingCluster) })
        let rail = try XCTUnwrap(views.rail)
        XCTAssertTrue(views.header.accessories.contains { $0 === rail }, "the rail sits in the header")
        XCTAssertEqual(rail.titles, ["Tab 1", "Tab 2"])
        rail.choose(1)
        XCTAssertEqual(views.selectedIndex, 1)
        XCTAssertEqual(rail.selection, 1)
    }

    /// A drawing with pages is fitted above the cluster. Graphviz (Diagram and Source views) has no cluster:
    /// its switch is in the header, the drawing uses the whole stage and the source keeps no inset.
    @MainActor
    func testVisibleTabKeepsClearOfTheCluster() async throws {
        let pages = try await DiagramPreview.makeView(for: PreviewInput(url: fixture("flow.drawio"), contentType: nil, catalogEntryID: nil,
                                                                        catalogFamily: nil, settings: SharedSettings()))
        let drawing = try XCTUnwrap(pages as? DiagramDocumentView)
        drawing.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        drawing.layoutSubtreeIfNeeded()
        XCTAssertNotNil(drawing.cluster)
        XCTAssertEqual((drawing.contentView as? SceneCanvas)?.sceneView.bottomInset, FloatingCluster.canvasInset(for: drawing.contentView!.bounds.size))
        XCTAssertEqual(FloatingCluster.canvasInset(for: drawing.contentView!.bounds.size), 56)

        let made = try await DiagramPreview.makeView(for: PreviewInput(url: fixture("pipeline.gv"), contentType: nil, catalogEntryID: nil,
                                                                       catalogFamily: nil, settings: SharedSettings()))
        let doc = try XCTUnwrap(made as? DiagramDocumentView)
        doc.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        doc.layoutSubtreeIfNeeded()
        XCTAssertNil(doc.cluster)
        XCTAssertNotNil(doc.rail)
        XCTAssertEqual((doc.contentView as? SceneCanvas)?.sceneView.bottomInset, 0)
        doc.select(1)
        doc.layoutSubtreeIfNeeded()
        let source = try XCTUnwrap(doc.contentView as? NSScrollView)
        XCTAssertEqual(source.contentInsets.bottom, 0)
        func parts(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + parts($0) } }
        XCTAssertTrue(parts(doc).allSatisfy { !($0 is FloatingCluster) }, "no glass over the scrolling source")
    }

    /// The WebKit layer really loads and looks like the native (CoreSVG) render.
    @MainActor
    func testSVGWebKitLayerMatchesNative() async throws {
        let size = CGSize(width: 480, height: 320)
        for name in ["badge.svg", "badge.svgz", "scripted.svg", "styled.svg", "viewbox-only.svg"] {
            let made = try await SVGSupport.makeView(url: fixture(name)) { CardView(title: "\($0)", subtitle: "") }
            let view = try XCTUnwrap(made as? SVGPreviewView)
            view.frame = CGRect(origin: .zero, size: size)
            let native = try XCTUnwrap(Offscreen.png(of: view, size: size))
            let t = Date()
            while !view.webFinished && Date().timeIntervalSince(t) < 20 { try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertTrue(view.webFinished, name)
            let web = try XCTUnwrap(view.web)
            let shot = try await web.takeSnapshot(configuration: nil)
            let webPNG = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(shot.tiffRepresentation))?.representation(using: .png, properties: [:]))
            dump(native, "svg-native-\(name).png")
            dump(webPNG, "svg-webkit-\(name).png")
            // Same colour in the middle of the picture (the checkerboard differs outside it).
            let a = try XCTUnwrap(NSBitmapImageRep(data: native)), b = try XCTUnwrap(NSBitmapImageRep(data: webPNG))
            for (fx, fy) in [(0.5, 0.5), (0.35, 0.5), (0.6, 0.3)] {
                let ca = try XCTUnwrap(a.colorAt(x: Int(fx * Double(a.pixelsWide)), y: Int(fy * Double(a.pixelsHigh)))?.usingColorSpace(.sRGB))
                let cb = try XCTUnwrap(b.colorAt(x: Int(fx * Double(b.pixelsWide)), y: Int(fy * Double(b.pixelsHigh)))?.usingColorSpace(.sRGB))
                XCTAssertEqual(ca.redComponent, cb.redComponent, accuracy: 0.12, "\(name) \(fx),\(fy)")
                XCTAssertEqual(ca.greenComponent, cb.greenComponent, accuracy: 0.12, "\(name) \(fx),\(fy)")
                XCTAssertEqual(ca.blueComponent, cb.blueComponent, accuracy: 0.12, "\(name) \(fx),\(fy)")
            }
        }
    }

    @MainActor
    func testPreviewShowsSourceWhenParsingFails() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diagrambad-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bad = dir.appendingPathComponent("bad.gv")
        try Data("digraph { a -> ".utf8).write(to: bad)
        let view = try await DiagramPreview.makeView(for: PreviewInput(url: bad, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
        XCTAssertTrue(view is BannerView)
        let unknown = dir.appendingPathComponent("x.unknownext")
        try Data([0, 1, 2, 3]).write(to: unknown)
        let card = try await DiagramPreview.makeView(for: PreviewInput(url: unknown, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
        XCTAssertTrue(card is CardView)
        let secret = dir.appendingPathComponent("leak.svg")
        // Synthetic, not a key.
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><!-- -----BEGIN FAKE PRIVATE KEY-----\nMIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n--></svg>".utf8).write(to: secret)
        let secretCard = try await DiagramPreview.makeView(for: PreviewInput(url: secret, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
        XCTAssertTrue(secretCard is CardView)
    }

    func testTurkishStrings() {
        L10n.forcedLanguage = "tr"
        XCTAssertEqual(L10n.f("%d pages", 3), "3 sayfa")
        XCTAssertEqual(L10n.t("Source"), "Kaynak")
        L10n.forcedLanguage = "en"
        XCTAssertEqual(L10n.f("%d pages", 3), "3 pages")
        // Every Turkish entry has a key used in code (no stale keys): spot check the format specifiers match.
        let turkish = L10n.table.table("tr")
        XCTAssertFalse(turkish.isEmpty)
        for (key, en) in L10n.table.table("en") {
            let tr = turkish[key] ?? ""
            XCTAssertFalse(tr.isEmpty, key)
            XCTAssertEqual(en.components(separatedBy: "%").count, tr.components(separatedBy: "%").count, en)
        }
    }
}

final class DiagramPerfTests: XCTestCase {
    /// Synthetic large draw.io page (rows of boxes and edges).
    static func bigDrawIO(_ count: Int) -> Data {
        var s = "<mxfile><diagram name=\"big\"><mxGraphModel><root><mxCell id=\"0\"/><mxCell id=\"1\" parent=\"0\"/>"
        for i in 0..<count {
            s += "<mxCell id=\"v\(i)\" value=\"Box \(i)\" style=\"rounded=1;whiteSpace=wrap;html=1;fillColor=#dae8fc;\" vertex=\"1\" parent=\"1\"><mxGeometry x=\"\((i % 40) * 150)\" y=\"\((i / 40) * 100)\" width=\"120\" height=\"60\" as=\"geometry\"/></mxCell>"
            if i > 0 { s += "<mxCell id=\"e\(i)\" edge=\"1\" parent=\"1\" source=\"v\(i - 1)\" target=\"v\(i)\" style=\"edgeStyle=orthogonalEdgeStyle;\"><mxGeometry relative=\"1\" as=\"geometry\"/></mxCell>" }
        }
        return Data((s + "</root></mxGraphModel></diagram></mxfile>").utf8)
    }

    func testThumbnailPerformance() throws {
        var report: [String] = []
        for name in ["flow.drawio", "sketch.excalidraw", "pipeline.gv", "badge.svg", "badge.svgz", "pulse.lottie"] {
            let ms = try measureMedian { _ = try thumbnailPNG(name) }
            report.append("\(name)=\(Int(ms.rounded()))ms")
            XCTAssertLessThan(ms, Limits.thumbnailBudget * 1000, name)
        }
        print("DIAGRAM-PERF thumbnails_warm_median " + report.joined(separator: " "))
    }

    /// Factory call plus first paint (offscreen), median of 7 warm runs.
    @MainActor
    func testPreviewFirstContentPerformance() async throws {
        var report: [String] = []
        for name in ["flow.drawio", "sketch.excalidraw", "pipeline.gv", "badge.svg", "badge.svgz", "pulse.lottie", "hero.riv"] {
            var times: [Double] = []
            for run in 0..<8 {
                let t = Date()
                let view = try await DiagramPreview.makeView(for: PreviewInput(url: fixture(name), contentType: nil, catalogEntryID: nil,
                                                                               catalogFamily: "diagram", settings: SharedSettings()))
                XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 900, height: 600)))
                if run > 0 { times.append(Date().timeIntervalSince(t) * 1000) }
            }
            report.append("\(name)=\(Int(median(times).rounded()))ms")
            XCTAssertLessThan(median(times), Limits.previewFirstContentBudget * 1000, name)
        }
        print("DIAGRAM-PERF preview_first_content_warm_median " + report.joined(separator: " "))
    }

    func testLargeDiagramsStayInBudget() throws {
        let big = Self.bigDrawIO(2000)
        let drawMs = try measureMedian(runs: 5) {
            let pages = try DrawIO.pages(from: big)
            let d = DiagramThumbnails.sceneDrawing(pages[0].scene, maximumSize: CGSize(width: 256, height: 256), badge: nil)
            _ = ThumbnailCanvas.png(of: d)
        }
        var dot = "digraph {"
        for i in 0..<400 { dot += " n\(i) -> n\((i * 7 + 3) % 400); n\(i) -> n\((i + 1) % 400);" }
        dot += "}"
        let dotMs = try measureMedian(runs: 5) { _ = try Graphviz.render(dot, deadline: Date().addingTimeInterval(Limits.thumbnailBudget * 0.6)) }
        print("DIAGRAM-PERF drawio_2000_shapes_thumbnail_ms=\(Int(drawMs)) dot_400_nodes_800_edges_layout_ms=\(Int(dotMs))")
        XCTAssertLessThan(drawMs, Limits.thumbnailBudget * 1000)
        XCTAssertLessThan(dotMs, Limits.thumbnailBudget * 1000)
    }
}
