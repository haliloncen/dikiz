import AppKit
import Core
import Metal
import RenderKit
import SceneKit
import XCTest
@testable import Print3D

/// The two appex hooks, end to end: every fixture gets a preview view and the planned thumbnail.
final class Print3DTests: XCTestCase {
    private static let dir: URL = {
        let env = ProcessInfo.processInfo.environment["DIKIZ_P3D_FIXTURE_DIR"]
        let url = env.map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("print3d-fixtures-\(UUID().uuidString)")
        try? FixtureFactory.writeAll(to: url)
        return url
    }()

    /// Card text is localised: pin the language so goldens do not depend on the machine.
    override func setUp() { L10n.isTurkish = false }

    override class func tearDown() {
        if ProcessInfo.processInfo.environment["DIKIZ_P3D_FIXTURE_DIR"] == nil { try? FileManager.default.removeItem(at: dir) }
    }

    private func input(_ url: URL, side: CGFloat = 256, scale: CGFloat = 1) -> ThumbnailInput {
        ThumbnailInput(url: url, maximumSize: CGSize(width: side, height: side), scale: scale, contentType: nil)
    }

    @MainActor
    private func view(_ url: URL) async throws -> NSView {
        try await Print3DPreview.makeView(for: PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
    }

    private func golden(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name).png")
    }

    /// Share of pixels that differ from the most common colour (blank output detection).
    private func inkShare(_ png: Data) -> Double {
        guard let cg = NSBitmapImageRep(data: png)?.cgImage else { return 0 }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var counts: [UInt32: Int] = [:]
        for i in stride(from: 0, to: px.count, by: 4) {
            counts[UInt32(px[i] >> 3) << 24 | UInt32(px[i + 1] >> 3) << 16 | UInt32(px[i + 2] >> 3) << 8 | UInt32(px[i + 3] >> 3), default: 0] += 1
        }
        return 1 - Double(counts.values.max() ?? 0) / Double(max(w * h, 1))
    }

    func testEveryFixtureHasAThumbnail() throws {
        for (name, _) in FixtureFactory.all() {
            let url = Self.dir.appendingPathComponent(name)
            let d = try XCTUnwrap(try Print3DThumbnails.drawing(for: input(url)), name)
            XCTAssertLessThanOrEqual(max(d.contextSize.width, d.contextSize.height), 256, name)
            XCTAssertFalse((d.badge ?? "").isEmpty, name)
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 1), name)
            XCTAssertGreaterThan(inkShare(png), 0.02, "\(name) looks blank")
        }
    }

    /// Goldens for what this module draws itself (embedded images are the files' own pixels).
    func testRenderedThumbnailGoldens() throws {
        for name in ["basic.3mf", "bambu-nothumb.3mf", "binary.stl", "materials.obj", "vertexcolor.obj", "ascii.ply", "cube.glb",
                     "plain.gcode", "heatshrink.bgcode", "bracket.step", "plate.dxf", "plot.plt"] {
            let d = try XCTUnwrap(try Print3DThumbnails.drawing(for: input(Self.dir.appendingPathComponent(name))), name)
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 1), name)
            if let diff = Golden.checkImage(png, golden: golden(name)) { XCTFail("\(name): \(diff)") }
        }
    }

    @MainActor
    func testEveryFixtureHasAPreview() async throws {
        for (name, _) in FixtureFactory.all() {
            let v = try await view(Self.dir.appendingPathComponent(name))
            XCTAssertFalse(v is CardView, "\(name) fell back to the message card")
            for size in [CGSize(width: 900, height: 600), CGSize(width: 420, height: 520)] {
                let png = try XCTUnwrap(Offscreen.png(of: v, size: size), name)
                // Line drawings and text cards cover few pixels; their look is pinned by the preview goldens.
                let sparse = ["bracket.step", "plate.dxf", "plot.plt", "encoded.plt", "plain.gcode"].contains(name)
                XCTAssertGreaterThan(inkShare(png), sparse ? 0.008 : 0.03, "\(name) preview looks blank at \(size)")
            }
        }
    }

    @MainActor
    func testPreviewGoldens() async throws {
        for name in ["bambu-nothumb.3mf", "orca-png.gcode", "bracket.step", "plate.dxf", "plot.plt"] {
            let v = try await view(Self.dir.appendingPathComponent(name))
            let png = try XCTUnwrap(Offscreen.png(of: v, size: CGSize(width: 720, height: 480)), name)
            if let diff = Golden.checkImage(png, golden: golden("preview-" + name)) { XCTFail("\(name): \(diff)") }
        }
    }

    /// The plate pull-down and the layer slider float in one cluster at the bottom of their canvas; the
    /// fitted picture keeps clear of it, and narrow previews hide it.
    @MainActor
    func testControlsFloatInACluster() async throws {
        func parts(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + parts($0) } }
        let made = try await view(Self.dir.appendingPathComponent("bambu.3mf"))
        let model = try XCTUnwrap(made as? SplitPreviewView)
        let content = try XCTUnwrap(model.content as? ModelPreviewContent)
        content.frame = NSRect(x: 0, y: 0, width: 600, height: 480)
        content.layoutSubtreeIfNeeded()
        let plates = try XCTUnwrap(content.plates)
        XCTAssertEqual(plates.shownTitle, "Plate 1 of 2")
        XCTAssertEqual(plates.items.first, "All plates")
        var reported: Int?? = .none
        content.onPlateChange = { reported = .some($0) }
        plates.choose(2)
        XCTAssertEqual(content.canvas.plate, 2)
        XCTAssertEqual(reported, .some(2))
        plates.choose(0)
        XCTAssertNil(content.canvas.plate)
        XCTAssertEqual(plates.shownTitle, "All plates")
        XCTAssertEqual(content.canvas.bottomInset, 56)
        content.frame = NSRect(x: 0, y: 0, width: 240, height: 300)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(content.canvas.bottomInset, 0, "hidden in a narrow preview: the model uses all of it")
        XCTAssertTrue(parts(content).compactMap { $0 as? FloatingCluster }.allSatisfy { $0.presentation == .hidden })

        let sliced = try await view(Self.dir.appendingPathComponent("orca-png.gcode"))
        let gcode = try XCTUnwrap(sliced as? SplitPreviewView)
        let canvas = try XCTUnwrap(gcode.content as? ToolpathCanvas)
        canvas.frame = NSRect(x: 0, y: 0, width: 600, height: 480)
        canvas.layoutSubtreeIfNeeded()
        let slider = try XCTUnwrap(parts(canvas).compactMap { $0 as? ClusterSlider }.first)
        let label = try XCTUnwrap(parts(canvas).compactMap { $0 as? ClusterLabel }.first)
        XCTAssertEqual(label.stringValue, "Layer 10 / 10 · Z 2 mm")
        slider.change(to: 3)
        XCTAssertEqual(canvas.layerLimit, 3)
        XCTAssertTrue(label.stringValue.hasPrefix("Layer 3 / 10 · Z "), label.stringValue)
        XCTAssertEqual(slider.slider.accessibilityValueDescription(), "Layer 3 of 10")
        L10n.isTurkish = true
        defer { L10n.isTurkish = false }
        XCTAssertEqual(String(format: L10n.t("Plate %d of %d"), 2, 4), "Plaka 2 / 4")
    }

    /// The panel describes the selected plate, not the whole project.
    @MainActor
    func testPanelFollowsTheSelectedPlate() throws {
        guard case .model(let model, _) = try Print3DPreview.load(kind: .threeMF, url: Self.dir.appendingPathComponent("bambu.3mf"), deadline: .none) else { return XCTFail("model") }
        XCTAssertEqual(model.modelSection(plate: 1).rows.first?.1, "40 × 40 × 8 mm")
        XCTAssertEqual(model.modelSection(plate: 2).rows.first?.1, "10 × 10 × 40 mm")
        // Plate 2 sits at x = 400: one 256 mm bed plus the gap of a fifth to the right.
        XCTAssertEqual(SceneBuilder.bedOffset(model: model, plate: 2, bed: try XCTUnwrap(model.bed)).x, 307.2, accuracy: 0.01)
    }

    /// Out of time: the result is marked and the canvas says so, it never passes for a complete model.
    @MainActor
    func testPartialModelsSaySo() throws {
        let late = Deadline(seconds: 0)
        let timeNote = "Time budget reached; showing a partial result."
        let cols = 160
        var tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
        for i in 0..<(cols * cols) { let x = Float(i % cols), y = Float(i / cols); tris.append((SIMD3(x, y, 0), SIMD3(x + 1, y, 0), SIMD3(x, y + 1, 1))) }
        var obj = ""
        for t in tris { for v in [t.0, t.1, t.2] { obj += "v \(v.x) \(v.y) \(v.z)\n" }; obj += "f -3 -2 -1\n" }
        let m = try OBJ.parse(Data(obj.utf8), deadline: late)
        XCTAssertEqual(m.partialReason, .timeBudget)
        XCTAssertLessThan(m.triangleCount, tris.count)
        XCTAssertGreaterThan(m.triangleCount, 0)
        XCTAssertTrue(labels(in: ModelCanvas(model: m, plate: nil)).contains(timeNote))

        // 3MF: no part is placed any more, the embedded image and the facts still are there.
        var opts = ThreeMF.Options()
        opts.deadline = late
        let doc = try ThreeMF.load(url: Self.dir.appendingPathComponent("bambu.3mf"), options: opts)
        XCTAssertEqual(doc.model.partialReason, .timeBudget)
        XCTAssertEqual(doc.model.triangleCount, 0)
        XCTAssertEqual(doc.model.notes.filter { $0 == timeNote }.count, 1)
        XCTAssertEqual(doc.model.embeddedImages.count, 1)

        // A cut-off file has its own sentence, on the canvas too.
        let cut = try STL.parse(FixtureFactory.stlBinary().prefix(84 + 50 * 5 + 20))
        XCTAssertTrue(labels(in: ModelCanvas(model: cut, plate: nil)).contains("The file is incomplete; showing what could be read."))
    }

    /// Nothing to draw: the canvas names the file's own format.
    @MainActor
    func testEmptyModelsNameTheirFormat() throws {
        let gltf = Data(#"{"asset": {"version": "2.0"}, "nodes": [{"name": "Camera"}], "scenes": [{"nodes": [0]}]}"#.utf8)
        for (name, data, format) in [("empty.gltf", gltf, "glTF"), ("points.ply", FixtureFactory.plyPoints(), "PLY")] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let kind = try XCTUnwrap(Print3DKind.detect(url: url))
            let content = try Print3DPreview.load(kind: kind, url: url, deadline: .none)
            let split = try XCTUnwrap(Print3DPreview.build(content, url: url) as? SplitPreviewView)
            let shown = fields(in: split)
            XCTAssertTrue(shown.contains { $0.stringValue == format && $0.font?.pointSize == 48 }, "\(name): \(shown.map(\.stringValue))")
            XCTAssertFalse(shown.contains { $0.stringValue == "3MF" }, name)
        }
    }

    /// The still image comes from the CPU, the live view from SceneKit: switching must not be visible.
    @MainActor
    func testStillImageMatchesTheLiveView() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no Metal device") }
        for (name, kind, dark) in [("bambu-nothumb.3mf", Print3DKind.threeMF, false), ("materials.obj", .obj, true), ("vertexcolor.obj", .obj, false), ("cube.glb", .gltf, false)] {
            let model = try kind.loadModel(url: Self.dir.appendingPathComponent(name), deadline: .none)
            let size = CGSize(width: 480, height: 360)
            var request = RenderRequest(model: model, plate: model.plateCount > 1 ? 1 : nil, pixelSize: size)
            request.transparent = false
            request.background = dark ? RGBA(0.13, 0.13, 0.13) : RGBA(0.97, 0.97, 0.97)
            request.fullBed = true
            request.dark = dark
            let still = try XCTUnwrap(SoftwareRenderer().render(request))
            let (scene, camera) = try XCTUnwrap(SceneBuilder.scene(request, device: device))
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = scene
            renderer.pointOfView = camera
            renderer.autoenablesDefaultLighting = false
            var rect = CGRect(origin: .zero, size: size)
            let live = try XCTUnwrap(renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X).cgImage(forProposedRect: &rect, context: nil, hints: nil))
            if let keep = ProcessInfo.processInfo.environment["DIKIZ_P3D_KEEP"] {
                for (which, image) in [("still", still), ("live", live)] {
                    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: keep).appendingPathComponent("\(name)-\(which).png"))
                }
            }
            let a = pixels(still), b = pixels(live)
            XCTAssertEqual(a.count, b.count, name)
            let difference = zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count) / 255
            XCTAssertLessThan(difference, 0.005, "\(name): mean difference")
        }
    }

    /// Off-centre cameras: geometry that reaches behind the camera is cut, not dropped or smeared.
    func testCPURendererClipsAtTheNearPlane() throws {
        let model = try STL.parse(FixtureFactory.stlBinary())
        var camera = OrbitCamera.fitting(model: model, plate: nil, aspect: 1)
        camera.distance = 0.5 // inside the box
        let cg = try XCTUnwrap(SoftwareRenderer().render(RenderRequest(model: model, camera: camera, pixelSize: CGSize(width: 64, height: 64))))
        let px = pixels(cg)
        XCTAssertEqual(stride(from: 3, to: px.count, by: 4).filter { px[$0] == 255 }.count, 64 * 64, "inside a closed box every ray hits a wall")
    }

    private func pixels(_ cg: CGImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        px.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        return px
    }

    /// A long feature list must not push the values out of the panel (seen with real G-code).
    @MainActor
    func testPanelKeepsValuesInsideItsWidth() {
        let long = (1...14).map { "Feature number \($0)" }.joined(separator: ", ")
        let panel = InfoPanel(title: String(repeating: "very-long-file-name-", count: 8) + ".gcode", subtitle: nil,
                              sections: [InfoSection("Print", [("Slicer", "OrcaSlicer"), ("A rather long key name", "value")]), InfoSection("Features", [(long, "")])],
                              notes: [long])
        for width in [300.0, 200.0] {
            panel.frame = NSRect(x: 0, y: 0, width: width, height: 600)
            panel.layoutSubtreeIfNeeded()
            for f in fields(in: panel) {
                XCTAssertLessThanOrEqual(f.convert(f.bounds, to: panel).maxX, width + 1, "«\(f.stringValue.prefix(24))» at width \(width)")
            }
        }
    }

    @MainActor
    func testDraggingOrbitsAndDoubleClickResets() throws {
        let canvas = ModelCanvas(model: try STL.parse(FixtureFactory.stlBinary()), plate: nil)
        canvas.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        canvas.layoutSubtreeIfNeeded()
        let home = canvas.currentCamera(size: CGSize(width: 400, height: 300))
        func event(_ type: CGEventType, dx: Int64 = 0, clicks: Int64 = 1) throws -> NSEvent {
            let e = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 50, y: 50), mouseButton: .left))
            e.setIntegerValueField(.mouseEventDeltaX, value: dx)
            e.setIntegerValueField(.mouseEventClickState, value: clicks)
            return try XCTUnwrap(NSEvent(cgEvent: e))
        }
        canvas.mouseDown(with: try event(.leftMouseDown))
        XCTAssertTrue(canvas.isInteractive, "the first click switches to the live view")
        canvas.mouseDragged(with: try event(.leftMouseDragged, dx: 40))
        XCTAssertNotEqual(canvas.currentCamera(size: CGSize(width: 1, height: 1)).azimuth, home.azimuth)
        canvas.mouseDown(with: try event(.leftMouseDown, clicks: 2))
        XCTAssertEqual(canvas.currentCamera(size: CGSize(width: 1, height: 1)), home)
    }

    @MainActor
    private func fields(in view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { fields(in: $0) } }
    @MainActor
    private func labels(in view: NSView) -> [String] { fields(in: view).map(\.stringValue) }

    @MainActor
    func testBrokenAndForeignFilesGetACardAndNoThumbnail() async throws {
        for (name, body) in [("bad.3mf", "not a zip"), ("bad.stl", "hello"), ("bad.glb", "glTF"), ("bad.bgcode", "GCDE"), ("bad.step", "x"), ("empty.obj", ""), ("what.bin", "x")] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
            try Data(body.utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertNil(try Print3DThumbnails.drawing(for: input(url)), name)
            let v = try await view(url)
            XCTAssertNotNil(Offscreen.png(of: v, size: CGSize(width: 320, height: 200)), name)
            XCTAssertTrue(v is CardView, name)
            // Sentences for people: no parser jargon, no raw Swift errors.
            let text = labels(in: v).joined(separator: " ")
            XCTAssertNil(text.range(of: "not recognized|corrupt:|truncated:|no geometry:|unsupported:|Error", options: .regularExpression), "\(name): \(text)")
        }
        XCTAssertNil(try Print3DThumbnails.drawing(for: input(URL(fileURLWithPath: "/dev/null"))))
    }

    /// `.plt` text that is not HP-GL goes through SecretSniff before it is shown.
    func testForeignPltTextIsShownButNeverSecrets() throws {
        let dir = FileManager.default.temporaryDirectory
        let gnuplot = dir.appendingPathComponent("\(UUID().uuidString).plt"), key = dir.appendingPathComponent("\(UUID().uuidString).plt")
        defer { try? FileManager.default.removeItem(at: gnuplot); try? FileManager.default.removeItem(at: key) }
        try Data("set terminal png\nplot 'data.txt' using 1:2\n".utf8).write(to: gnuplot)
        // Synthetic, not a key.
        let body = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
        try Data("-----BEGIN FAKE PRIVATE KEY-----\n\(body)\n".utf8).write(to: key)
        guard case .text(let t, _) = try Print3DPreview.load(kind: .hpgl, url: gnuplot, deadline: .none) else { return XCTFail("expected text") }
        XCTAssertTrue(t.contains("plot 'data.txt'"))
        guard case .message(let title, let message, let cardKind) = try Print3DPreview.load(kind: .hpgl, url: key, deadline: .none) else { return XCTFail("expected the secret card") }
        XCTAssertFalse((title + message).contains("MIIfake"))
        XCTAssertEqual(cardKind, .withheld)
        XCTAssertNil(try Print3DThumbnails.drawing(for: input(key)))
    }

    func testSoftwareRendererDrawsWithoutMetal() throws {
        let model = try STL.parse(FixtureFactory.stlBinary())
        let cg = try XCTUnwrap(SoftwareRenderer().render(RenderRequest(model: model, pixelSize: CGSize(width: 128, height: 128))))
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(inkShare(png), 0.1)
    }

    /// Every string the sources pass to `L10n.t` has a Turkish entry, and every entry is used.
    func testTurkishTranslationsCoverTheirKeys() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Print3D")
        let literal = try NSRegularExpression(pattern: #"L10n\.t\("((?:[^"\\]|\\.)*)"\)"#), anyCall = try NSRegularExpression(pattern: #"L10n\.t\("#)
        var keys = Set(Blend.idNames.values), calls = 0, literals = 0
        for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8), all = NSRange(text.startIndex..., in: text)
            calls += anyCall.numberOfMatches(in: text, range: all)
            for m in literal.matches(in: text, range: all) {
                literals += 1
                keys.insert(String(text[try XCTUnwrap(Range(m.range(at: 1), in: text))]))
            }
        }
        XCTAssertGreaterThan(literals, 100, "the scan found the sources")
        XCTAssertEqual(calls - literals, 1, "only the Blender table passes a variable; add new ones to this test")
        let turkish = L10n.table.table("tr"), english = L10n.table.table("en")
        XCTAssertEqual(keys.filter { turkish[$0] == nil }.sorted(), [])
        XCTAssertEqual(turkish.keys.filter { !keys.contains($0) }.sorted(), [])
        XCTAssertEqual(Set(english.keys), Set(turkish.keys), "en.strings and tr.strings list the same keys")
        for (k, v) in turkish { XCTAssertFalse(k.isEmpty || v.isEmpty, k) }
    }
}
