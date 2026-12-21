import AppKit
import Core
import RenderKit
import XCTest
@testable import DesignKit

/// Fixtures are synthetic (Fixtures/make_fixtures.py); no file comes from the real applications.
let designFixtures = ["sample.sketch", "sample.kra", "sample.ora", "sample.procreate", "sample.aseprite", "indexed.ase", "swatches.ase",
                      "sample.xmind", "legacy.xmind", "sample.xd", "sample.indd", "sample.idml", "sample.graffle", "zipped.graffle"]

func golden(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

private func read(_ name: String) -> DesignDocument {
    let u = fixture(name)
    return DesignReader.document(url: u, format: DesignFormat.from(url: u)!)
}

private func thumbInput(_ url: URL, _ side: CGFloat = 256) -> ThumbnailInput {
    ThumbnailInput(url: url, maximumSize: CGSize(width: side, height: side), scale: 1, contentType: nil)
}

/// Split so that no source line looks like a key.
private let keyLabel = "OPENSSH " + "PRIVATE KEY-----"

private func xmpPacket(title: String? = nil, width: String = "210", page: Data? = nil) -> String {
    let t = title.map { "<dc:title><rdf:Alt><rdf:li>\($0)</rdf:li></rdf:Alt></dc:title>" } ?? ""
    let p = page.map { "<xmp:PageInfo><rdf:Seq><rdf:li><xmpGImg:image>\($0.base64EncodedString())</xmpGImg:image></rdf:li></rdf:Seq></xmp:PageInfo>" } ?? ""
    return "<x:xmpmeta><rdf:RDF><rdf:Description><xmpTPg:MaxPageSize stDim:w=\"\(width)\" stDim:h=\"297\" stDim:unit=\"Millimeters\"/><xmpTPg:NPages>2</xmpTPg:NPages>\(t)\(p)</rdf:Description></rdf:RDF></x:xmpmeta>"
}

/// All text shown in a view tree.
@MainActor private func shownText(_ v: NSView) -> String {
    var out = (v as? NSTextView)?.string ?? (v as? NSTextField)?.stringValue ?? (v as? CheckerImageView)?.caption ?? ""
    for s in v.subviews { out += "\n" + shownText(s) }
    return out
}

final class DesignFormatTests: XCTestCase {
    override class func setUp() { L10n.languageOverride = "en" }

    func testLayersOfKritaAndOpenRaster() {
        let kra = read("sample.kra")
        XCTAssertEqual(kra.title, "Sunset study")
        XCTAssertEqual(kra.sections.first?.items.map(\.text), ["Ink", "Colors", "Flat", "Shadow & light", "Background"])
        XCTAssertEqual(kra.image?.width, 96)
        XCTAssertTrue(kra.facts.contains { $0.1 == "96 × 64 px" }, "canvas size comes from maindoc.xml")
        XCTAssertEqual(read("sample.ora").sections.first?.items.map(\.text), ["Lines", "Paint", "Base colour", "Paper"])
    }

    func testProcreateKeyedArchive() {
        let d = read("sample.procreate")
        XCTAssertEqual(d.title, "Portrait study")
        XCTAssertEqual(d.sections.first?.items.map(\.text), ["Line art", "Sketch layer"])
        XCTAssertNotNil(d.image)
    }

    func testAsepriteComposite() throws {
        let f = try AsepriteFile(bytes: [UInt8](Data(contentsOf: fixture("sample.aseprite"))))
        XCTAssertEqual([f.width, f.height, f.depth, f.frameCount, f.totalDurationMS], [16, 16, 32, 2, 220])
        XCTAssertEqual(f.layers.map(\.name), ["Background", "Face", "Eyes", "Hidden"])
        XCTAssertEqual(f.tags.map(\.name), ["idle"])
        let px = try XCTUnwrap(f.firstFrame)
        func at(_ x: Int, _ y: Int) -> [UInt8] { Array(px[((y * 16 + x) * 4)..<((y * 16 + x) * 4 + 4)]) }
        XCTAssertEqual(at(0, 0), [40, 120, 200, 255], "the hidden red layer must not be drawn")
        XCTAssertEqual(at(4, 6), [255, 255, 255, 255], "eyes cel at its offset")
        XCTAssertEqual(at(6, 6), [88, 120, 200, 255], "transparent cel pixels keep the background")
    }

    func testAsepriteIndexedTransparency() throws {
        let f = try AsepriteFile(bytes: [UInt8](Data(contentsOf: fixture("indexed.ase"))))
        let px = try XCTUnwrap(f.firstFrame)
        XCTAssertEqual(px[3], 0, "index 0 is the transparent index")
        XCTAssertEqual(Array(px[4..<8]), [230, 80, 40, 255])
        XCTAssertEqual(Array(px[8..<12]), [40, 160, 90, 255])
    }

    func testAsepriteRejectsHugeCanvasAndTruncation() throws {
        let bytes = [UInt8](try Data(contentsOf: fixture("sample.aseprite")))
        var huge = bytes
        huge.replaceSubrange(8..<12, with: [0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertNil((try? AsepriteFile(bytes: huge))?.firstFrameImage)
        for n in stride(from: 0, to: bytes.count, by: 7) { _ = try? AsepriteFile(bytes: Array(bytes[0..<n])) }
    }

    /// `.ase` is shared by Aseprite and Adobe swatches: content decides, not the extension.
    func testSwatchesShareTheAseExtension() throws {
        let s = try SwatchFile(bytes: [UInt8](Data(contentsOf: fixture("swatches.ase"))))
        XCTAssertEqual(s.swatches.map(\.name), ["Ocean", "Sand", "Print red", "Mid grey", "Lab green"])
        XCTAssertEqual(s.groups, ["Brand"])
        XCTAssertEqual(read("swatches.ase").kind, "Adobe swatches")
        XCTAssertEqual(read("indexed.ase").kind, "Aseprite sprite")
    }

    func testInDesignUsesTheDocumentPacketNotAPlacedImage() throws {
        let d = read("sample.indd")
        XCTAssertEqual(d.title, "Spring brochure")
        XCTAssertEqual(d.pages.count, 2)
        XCTAssertFalse(d.summary.contains("Photoshop"), "a placed image's XMP must not win")
        XCTAssertTrue(d.summary.contains("210 × 297 mm"))
    }

    func testIDMLTextAndCounts() {
        let d = read("sample.idml")
        XCTAssertTrue(DocBlocks.plainText(d.body).contains("Fresh designs for the season & more."))
        XCTAssertNil(d.image)
    }

    func testXMindOutlines() {
        XCTAssertEqual(read("sample.xmind").sections.first?.items.map(\.text), ["Dikiz", "Previews", "Design", "Ebook", "Thumbnails"])
        let legacy = read("legacy.xmind")
        XCTAssertEqual(legacy.sections.first?.title, "Legacy sheet")
        XCTAssertEqual(legacy.sections.first?.items.map(\.text), ["Central idea", "Branch one", "Leaf", "Branch two"])
    }

    func testGraffleGzipAndZip() {
        XCTAssertTrue(read("sample.graffle").summary.contains("Overview"))
        XCTAssertNotNil(read("sample.graffle").image)
        XCTAssertEqual(read("zipped.graffle").image?.width, 90)
    }

    /// A folder package (older Sketch/OmniGraffle/IDML saves) reads like the zip.
    func testDirectoryPackage() throws {
        let tmp = try TempFolder()
        let pkg = tmp.url.appendingPathComponent("folder.graffle")
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        for (n, d) in try XCTUnwrap(TestZip.entries(of: fixture("zipped.graffle"))) { try d.write(to: pkg.appendingPathComponent(n)) }
        XCTAssertEqual(DesignReader.document(url: pkg, format: .graffle).image?.width, 90)
    }

    private func idml(_ tmp: TempFolder, _ name: String, _ story: String, preview: Data? = nil) throws -> URL {
        var entries = [("designmap.xml", Data("<Document><idPkg:Story src=\"Stories/a.xml\"/></Document>".utf8)), ("Stories/a.xml", Data(story.utf8))]
        if let preview { entries.append(("META-INF/metadata.xml", Data(xmpPacket(page: preview).utf8))) }
        return try tmp.file(name, TestZip.archive(entries))
    }

    /// Key material in document text is masked, wherever it is in the text. The key is
    /// synthetic.
    func testSecretTextIsMasked() throws {
        let key = "<Content>-----BEGIN \(keyLabel)</Content><Br/><Content>AAAAsyntheticFAKE</Content><Br/><Content>-----END \(keyLabel)</Content>"
        let filler = (0..<900).map { "<Content>Step \($0): restart the service and check it.</Content><Br/>" }.joined()
        let tmp = try TempFolder()
        for (name, story, preview) in [("k.idml", key, nil), ("late.idml", filler + key, nil), ("picture.idml", key, try solidPNG(60, 80))] as [(String, String, Data?)] {
            let u = try idml(tmp, name, "<Story>\(story)</Story>", preview: preview)
            let d = DesignReader.document(url: u, format: .idml)
            XCTAssertFalse(d.summary.contains("syntheticFAKE"), name)
            XCTAssertTrue(d.summary.contains("Secret key material"), name)
            XCTAssertNil(d.image, "\(name): the page picture shows the same text")
            XCTAssertNil(DesignReader.idmlText(url: u), name)
            XCTAssertNil(try DesignThumbnails.drawing(for: thumbInput(u)), name)
        }
        let clean = try idml(tmp, "clean.idml", "<Story>\(filler)</Story>", preview: try solidPNG(60, 80))
        XCTAssertNotNil(DesignReader.document(url: clean, format: .idml).image)
        XCTAssertNotNil(try DesignThumbnails.drawing(for: thumbInput(clean)))
    }

    /// The root topic is also the panel title, and the embedded picture shows every topic, listed
    /// or not.
    @MainActor
    func testSecretMindMapShowsNothing() async throws {
        let key = "-----BEGIN \(keyLabel)\nAAAAsyntheticFAKEbody0123\n-----END \(keyLabel)"
        func topic(_ s: String, _ children: [[String: Any]] = []) -> [String: Any] { ["title": s, "children": ["attached": children]] }
        let tmp = try TempFolder()
        for (name, root) in [("root", topic(key)), ("unlisted", topic("Runbook", (0..<600).map { topic("Step \($0)") } + [topic(key)]))] {
            let json = try JSONSerialization.data(withJSONObject: [["title": "S", "rootTopic": root]])
            let u = try tmp.file(name + ".xmind", TestZip.archive([("content.json", json), ("Thumbnails/thumbnail.png", try solidPNG(300, 200))]))
            let d = DesignReader.document(url: u, format: .xmind)
            XCTAssertEqual(d.title, name)
            XCTAssertNil(d.image)
            XCTAssertNil(d.imageCaption)
            XCTAssertEqual(d.notices, ["Secret key material: content is not shown."])
            let input = PreviewInput(url: u, contentType: nil, catalogEntryID: nil, catalogFamily: "design", settings: SharedSettings())
            let text = shownText(try await DesignPreview.makeView(for: input))
            XCTAssertFalse(text.contains("syntheticFAKE") || text.contains("BEGIN"), name)
            XCTAssertNil(try DesignThumbnails.drawing(for: thumbInput(u)), name)
        }
        XCTAssertNotNil(try DesignThumbnails.drawing(for: thumbInput(fixture("sample.xmind"))))
    }

    /// `Int(Double)` traps on NaN, infinity and huge values: such numbers are left out.
    func testExtremeNumbersDoNotTrap() throws {
        let tmp = try TempFolder()
        func procreate(_ root: [String: Any]) throws -> DesignDocument {
            let plist: [String: Any] = ["$objects": ["$null"], "$top": ["root": root]]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            return DesignReader.document(url: try tmp.file("n.procreate", TestZip.archive([("Document.archive", data)])), format: .procreate)
        }
        XCTAssertTrue(try procreate(["size": "{2048, 1536}", "SilicaDocumentArchiveDPIKey": 264.0, "strokeCount": 12.0]).summary.contains("264 dpi"))
        let key = "SilicaDocumentArchiveDPIKey"
        let bad: [[String: Any]] = [["size": "{99999999999999999999999, 1}"], ["size": "{1, -99999999999999999999999}"], [key: 1e300], [key: Double.infinity],
                                    ["strokeCount": Double.nan], ["strokeCount": -1e300]]
        for root in bad {
            let facts = try procreate(root).facts.map(\.0)
            XCTAssertFalse(facts.contains { ["Canvas", "Resolution", "Strokes"].contains($0) }, "\(root)")
        }
        for res in ["1e300", "nan", "inf", "-1e300"] {
            let u = try tmp.file("n.kra", TestZip.archive([("maindoc.xml", Data("<DOC><IMAGE width=\"10\" height=\"10\" x-res=\"\(res)\"/></DOC>".utf8))]))
            XCTAssertFalse(DesignReader.document(url: u, format: .krita).summary.contains("ppi"), res)
        }
        for w in ["1e300", "nan", "-inf", "99999999999999999999999"] {
            let u = try tmp.file("n.indd", Data(AdobeFormats.inddGUID) + Data(xmpPacket(width: w).utf8))
            let d = DesignReader.document(url: u, format: .indesign)
            XCTAssertTrue(d.facts.contains { $0.0 == "Pages" })
            XCTAssertFalse(d.facts.contains { $0.0 == "Page size" }, w)
        }
        XCTAssertEqual([210.0, 595.3, 1e300, .nan].map { Fmt.number($0) }, ["210", "595.3", nil, nil])
    }

    private let placed = { (i: Int) in
        Data("<x:xmpmeta><rdf:Description><dc:title><rdf:Alt><rdf:li>PLACED \(i)</rdf:li></rdf:Alt></dc:title><xmp:CreatorTool>Photoshop</xmp:CreatorTool></rdf:Description></x:xmpmeta>\n".utf8)
    }

    /// Any number of placed images may come first, some with a page count of their own.
    func testInDesignFindsItsPacketAfterManyPlacedImages() throws {
        let tmp = try TempFolder()
        let guid = Data(AdobeFormats.inddGUID)
        let many = (0..<40).map(placed).reduce(Data(), +)
        let illustrator = Data("<x:xmpmeta><dc:format>application/pdf</dc:format><dc:title><rdf:li>PLACED DRAWING</rdf:li></dc:title><xmpTPg:NPages>1</xmpTPg:NPages></x:xmpmeta>".utf8)
        let open = Data("<x:xmpmeta> a damaged packet without an end ".utf8)
        let own = Data(xmpPacket(title: "Real document", page: try solidPNG(60, 80)).utf8)
        let u = try tmp.file("many.indd", guid + many + illustrator + open + own)
        let d = DesignReader.document(url: u, format: .indesign)
        XCTAssertEqual(d.title, "Real document")
        XCTAssertNotNil(d.image)
        XCTAssertFalse(d.summary.contains("PLACED") || d.summary.contains("Photoshop"))
        XCTAssertNotNil(try DesignThumbnails.drawing(for: thumbInput(u)))
        // Only placed images: the document itself says nothing, and they must not speak for it.
        let only = try tmp.file("only.indd", guid + many + illustrator)
        let o = DesignReader.document(url: only, format: .indesign)
        XCTAssertEqual(o.title, "only")
        XCTAssertEqual(o.facts.map(\.0), ["Size"])
        XCTAssertEqual(o.notices, ["No embedded preview in this file."])
        XCTAssertNil(try DesignThumbnails.drawing(for: thumbInput(only)))
    }

    /// A few KB can claim a picture that takes seconds to decode: the next candidate is used.
    func testImagesWithTooManyPixelsArePassedOver() throws {
        let tmp = try TempFolder()
        let huge = try solidPNG(20_000, 15_000) // 300 megapixels in about 40 KB
        XCTAssertLessThan(huge.count, 200_000)
        let both = try tmp.file("both.kra", TestZip.archive([("preview.png", huge), ("mergedimage.png", try solidPNG(90, 60))]))
        let alone = try tmp.file("alone.kra", TestZip.archive([("preview.png", huge)]))
        let r = try bounded("thumbnail next to a 300-megapixel PNG") {
            XCTAssertEqual(DesignReader.thumbnail(url: both, format: .krita, maxPixel: 256)?.image.width, 90)
            XCTAssertNil(try DesignThumbnails.drawing(for: thumbInput(alone)))
        }
        XCTAssertLessThan(r.seconds, 0.5)
        let wide = try tmp.file("wide.kra", TestZip.archive([("mergedimage.png", try solidPNG(30_000, 20_000)), ("preview.png", try solidPNG(64, 48))]))
        XCTAssertEqual(DesignReader.document(url: wide, format: .krita).image?.width, 64)
    }

    func testDamagedFilesGiveANoticeNotACrash() throws {
        let tmp = try TempFolder()
        for f in DesignFormat.allCases {
            for (i, data) in [Data(), Data("x".utf8), Data(repeating: 0xFF, count: 4096), Data([0x50, 0x4B, 3, 4]), Data([0x1F, 0x8B, 8])].enumerated() {
                let u = try tmp.file("bad-\(f.rawValue)-\(i).bin", data)
                let d = DesignReader.document(url: u, format: f)
                XCTAssertNil(d.image, f.rawValue)
                XCTAssertFalse(d.notices.isEmpty, "\(f.rawValue) case \(i) should explain itself")
                XCTAssertNil(DesignReader.thumbnail(url: u, format: f, maxPixel: 64))
            }
        }
    }

    /// Formatting follows the interface language, never the Mac's region.
    func testLanguageDecidesFormatting() {
        XCTAssertEqual([241, 1000, 1_950, 1_500_000, 999_960, 2_300_000_000].map { Fmt.bytes($0) }, ["241 bytes", "1 KB", "2 KB", "1.5 MB", "1.0 MB", "2.3 GB"])
        XCTAssertEqual(Fmt.duration(ms: 1500), "1.5 s")
        let section = [InfoText.Section(title: "Slides", items: [InfoText.Item("x")])]
        XCTAssertTrue(InfoText.build(title: "", kind: "", facts: [], sections: section, notices: []).string.contains("SLIDES"))
        L10n.languageOverride = "tr"
        defer { L10n.languageOverride = "en" }
        XCTAssertEqual(read("sample.kra").kind, "Krita belgesi")
        XCTAssertEqual(Fmt.bytes(241), "241 bayt")
        XCTAssertEqual(Fmt.bytes(1_500_000), "1,5 MB")
    }
}

final class DesignFuzzTests: XCTestCase {
    func testFuzzEveryFixture() throws {
        for (i, name) in designFixtures.enumerated() {
            let format = DesignFormat.from(url: fixture(name))!
            let r = try fuzzFixture(fixture(name), seed: UInt64(i + 1)) { u in
                _ = DesignReader.document(url: u, format: format).summary
                _ = try? DesignThumbnails.drawing(for: thumbInput(u, 64))
            }
            XCTAssertGreaterThanOrEqual(r.cases, 200)
            XCTAssertLessThan(r.slowest, 1, name)
            print("FUZZ \(name): \(r.cases) cases, slowest \(String(format: "%.1f", r.slowest * 1000)) ms")
        }
    }
}

final class DesignGoldenTests: XCTestCase {
    override class func setUp() { L10n.languageOverride = "en" }

    func testSummaries() {
        for name in designFixtures { XCTAssertNil(Golden.checkText(read(name).summary + "\n", golden: golden(name + ".txt")), name) }
    }

    func testThumbnails() throws {
        for name in designFixtures {
            let drawing = try DesignThumbnails.drawing(for: thumbInput(fixture(name), 128))
            if name == "legacy.xmind" { XCTAssertNil(drawing, "no embedded image: the system icon stays"); continue }
            let d = try XCTUnwrap(drawing, name)
            XCTAssertLessThanOrEqual(max(d.contextSize.width, d.contextSize.height), 128)
            XCTAssertEqual(d.badge, (name as NSString).pathExtension.uppercased())
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 1), name)
            XCTAssertNil(Golden.checkImage(png, golden: golden(name + ".thumb.png")), name)
        }
    }

    @MainActor
    func testPreviews() async throws {
        for name in designFixtures {
            let input = PreviewInput(url: fixture(name), contentType: nil, catalogEntryID: nil, catalogFamily: "design", settings: SharedSettings())
            let view = try await DesignPreview.makeView(for: input)
            let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 720, height: 450)), name)
            XCTAssertNil(Golden.checkImage(png, golden: golden(name + ".preview.png")), name)
        }
    }

    @MainActor
    func testDarkAndNarrowLayoutsRender() async throws {
        let input = PreviewInput(url: fixture("sample.kra"), contentType: nil, catalogEntryID: nil, catalogFamily: "design", settings: SharedSettings())
        let view = try await DesignPreview.makeView(for: input)
        XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 300, height: 420), appearance: NSAppearance(named: .darkAqua)))
        XCTAssertTrue((view as? TwoPaneView)?.isStacked ?? false)
    }

    /// Regression: a long document must open at its first line, not its last.
    @MainActor
    func testLongTextOpensAtTheTop() {
        let s = NSAttributedString(string: (0..<200).map { "Line \($0)\n" }.joined(), attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let v = TextPanelView(attributed: s)
        _ = Offscreen.png(of: v, size: CGSize(width: 300, height: 200))
        XCTAssertEqual(v.documentView?.frame.origin.y, 0)
        XCTAssertEqual(v.contentView.bounds.origin.y, 0)
        XCTAssertGreaterThan(v.documentView?.frame.height ?? 0, 2000)
    }

    /// Long documents are laid out in steps; the end state must equal a full layout.
    @MainActor
    func testLongTextLayoutFinishesInSteps() throws {
        let s = NSAttributedString(string: (0..<3000).map { "Paragraph \($0) with some words\n" }.joined(), attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let v = TextPanelView(attributed: s)
        v.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        v.layoutSubtreeIfNeeded()
        XCTAssertLessThan(v.laidOutCharacters, s.length, "the first pass covers only the visible part")
        let estimate = v.textView.frame.height
        let end = Date().addingTimeInterval(10)
        while v.laidOutCharacters < s.length && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(v.laidOutCharacters, s.length)
        let lm = try XCTUnwrap(v.textView.layoutManager), tc = try XCTUnwrap(v.textView.textContainer)
        lm.ensureLayout(for: tc)
        XCTAssertEqual(v.textView.frame.height, ceil(lm.usedRect(for: tc).height + 28), accuracy: 1)
        XCTAssertEqual(estimate, v.textView.frame.height, accuracy: v.textView.frame.height * 0.2)
        XCTAssertEqual(v.contentView.bounds.origin.y, 0)
    }
}

final class DesignPerfTests: XCTestCase {
    /// 200 MB of binary data with placed-image packets before the document's own.
    func testLargeInDesignFile() throws {
        let tmp = try TempFolder()
        let u = try tmp.file("large.indd", Data(AdobeFormats.inddGUID))
        var rng = SeededRandom(11)
        var noise = Data(count: 4 * 1024 * 1024)
        noise.withUnsafeMutableBytes { raw in for i in stride(from: 0, to: raw.count, by: 8) { raw.storeBytes(of: rng.next(), toByteOffset: i, as: UInt64.self) } }
        let h = try FileHandle(forWritingTo: u)
        try h.seekToEnd()
        for i in 0..<50 {
            try h.write(contentsOf: noise)
            if i % 4 == 0 { try h.write(contentsOf: Data("<x:xmpmeta><xmp:CreatorTool>Photoshop</xmp:CreatorTool></x:xmpmeta>".utf8)) }
        }
        try h.write(contentsOf: Data(xmpPacket(title: "Large", page: try solidPNG(200, 280)).utf8))
        try h.close()
        let thumbnail = try medianMS(runs: 3) { XCTAssertNotNil(try DesignThumbnails.drawing(for: thumbInput(u))) }
        let preview = medianMS(runs: 3) { XCTAssertEqual(DesignReader.document(url: u, format: .indesign).title, "Large") }
        print(String(format: "PERF indesign (200 MB, 13 placed packets): thumbnail %.0f ms, preview read %.0f ms", thumbnail, preview))
        XCTAssertLessThanOrEqual(thumbnail, 1000 * Limits.thumbnailBudget / 2)
        XCTAssertLessThanOrEqual(preview, 1000 * Limits.previewFirstContentBudget / 2)
    }

    /// A noisy image (photo-like, hard to compress) so decoding costs what a real preview costs.
    private func noisyPNG(_ w: Int, _ h: Int) throws -> Data {
        var rng = SeededRandom(7)
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) {
            let r = rng.next()
            px[i * 4] = UInt8((i % w) * 200 / w) &+ UInt8(r & 15)
            px[i * 4 + 1] = UInt8((i / w) * 200 / h) &+ UInt8((r >> 8) & 15)
            px[i * 4 + 2] = UInt8((r >> 16) & 63)
        }
        let img = try XCTUnwrap(ImageDecode.rgbaImage(px, width: w, height: h))
        return try XCTUnwrap(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
    }

    /// Budget: embedded thumbnail ≤ 80 ms warm (the 3MF embedded thumbnail budget).
    func testEmbeddedThumbnailBudget() throws {
        let tmp = try TempFolder()
        let u = try tmp.file("big.kra", TestZip.archive([("mimetype", Data("application/x-krita".utf8)), ("preview.png", try noisyPNG(256, 256)),
                                                         ("mergedimage.png", try noisyPNG(3000, 2000))]))
        let t = try medianMS {
            let d = try XCTUnwrap(DesignThumbnails.drawing(for: thumbInput(u, 256)))
            _ = ThumbnailCanvas.png(of: d, scale: 2)
        }
        print(String(format: "PERF embedded thumbnail (krita, 256 px preview.png): %.1f ms", t))
        XCTAssertLessThanOrEqual(t, 80)
    }

    /// Preview first content for a 6-megapixel merged image: read plus the first draw, because
    /// ImageIO decodes lazily and a read-only number would hide the real cost. Core.Limits has no row
    /// for it, so the hard limit is the 5 s preview budget and the number is reported.
    @MainActor
    func testLargeMergedImagePreview() throws {
        let tmp = try TempFolder()
        let u = try tmp.file("big.kra", TestZip.archive([("mergedimage.png", try noisyPNG(3000, 2000))]))
        var doc = DesignReader.document(url: u, format: .krita)
        XCTAssertEqual(doc.image?.width, 3000)
        let read = medianMS(runs: 5) { doc = DesignReader.document(url: u, format: .krita) }
        let draw = medianMS(runs: 5) {
            _ = Offscreen.png(of: DesignPreview.view(for: DesignReader.document(url: u, format: .krita)), size: CGSize(width: 900, height: 560))
        } - read
        print(String(format: "PERF preview (krita, 3000x2000 merged image): read+decode %.1f ms off-main, layout+first draw+PNG %.1f ms", read, draw))
        XCTAssertLessThanOrEqual(read + draw, 5000)
    }

    func testAsepriteDecode() throws {
        var rng = SeededRandom(3)
        let cels = (0..<8).map { _ in (0..<(512 * 512 * 4)).map { _ in UInt8(truncatingIfNeeded: rng.next()) } }
        let bytes = asepriteFile(512, 512, layers: 8, cels: cels.enumerated().map { ($0.offset, 512, 512, false, $0.element) })
        XCTAssertNotNil(try AsepriteFile(bytes: bytes).firstFrameImage)
        let t = try medianMS { _ = try AsepriteFile(bytes: bytes).firstFrameImage }
        print(String(format: "PERF aseprite decode (512x512, 8 RGBA layers): %.1f ms", t))
        XCTAssertLessThanOrEqual(t, 2000, "thumbnail hard budget")
    }

    /// 400 cels of 2048 × 2048 compress to a few KB each but would need 6.7 GB at once. They must
    /// be inflated one by one and stop at the cel budget, inside the 2 s thumbnail limit.
    func testAsepriteCelBombIsBounded() throws {
        let side = 2048
        let zeros = Data(count: side * side * 4)
        let z = [0x78, 0x9C] + [UInt8](try (zeros as NSData).compressed(using: .zlib) as Data) + [0, 0, 0, 0]
        let bytes = asepriteFile(side, side, layers: 1, cels: (0..<400).map { _ in (0, side, side, true, z) })
        var f: AsepriteFile?
        let r = try bounded("aseprite cel bomb (\(bytes.count / 1024) KB file)") { f = try AsepriteFile(bytes: bytes) }
        XCTAssertTrue(f?.celsSkippedForBudget ?? false)
        XCTAssertLessThan(r.seconds, 2)
        XCTAssertLessThan(r.megabytes, 600)
    }
}

/// One-frame RGBA .aseprite file; cels are (layer, width, height, compressed, bytes).
private func asepriteFile(_ w: Int, _ h: Int, layers: Int, cels: [(Int, Int, Int, Bool, [UInt8])]) -> [UInt8] {
    func le16(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255)] }
    func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16(v >> 16) }
    func chunk(_ t: Int, _ d: [UInt8]) -> [UInt8] { le32(d.count + 6) + le16(t) + d }
    var chunks: [[UInt8]] = (0..<layers).map { i in
        chunk(0x2004, le16(1) + le16(0) + le16(0) + le16(0) + le16(0) + le16(0) + [200, 0, 0, 0] + le16(2) + Array("L\(i % 10)".utf8))
    }
    for (layer, cw, ch, compressed, px) in cels {
        let head: [UInt8] = le16(layer) + le16(0) + le16(0) + [255] + le16(compressed ? 2 : 0) + le16(0) + [0, 0, 0, 0, 0]
        chunks.append(chunk(0x2005, head + le16(cw) + le16(ch) + px))
    }
    let body = chunks.flatMap { $0 }
    let frame = le32(body.count + 16) + le16(0xF1FA) + le16(chunks.count) + le16(100) + [0, 0] + le32(chunks.count) + body
    var head = le32(frame.count + 128) + le16(0xA5E0) + le16(1) + le16(w) + le16(h) + le16(32) + le32(1)
    head += [UInt8](repeating: 0, count: 128 - head.count)
    return head + frame
}
