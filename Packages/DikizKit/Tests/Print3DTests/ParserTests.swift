import class ContainerCore.ZipArchive
import Core
import CoreGraphics
import ImageIO
import XCTest
@testable import Print3D


/// Parser behaviour on synthetic files: values, not just "does not crash".
final class ParserTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        L10n.isTurkish = false // notes are compared as text
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("print3d-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func write(_ name: String, _ data: Data) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func row(_ sections: [InfoSection], _ key: String) -> String? {
        sections.flatMap(\.rows).first { $0.0 == L10n.t(key) }?.1
    }

    private func assertSize(_ b: Bounds3D, _ x: Float, _ y: Float, _ z: Float, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(b.size.x, x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(b.size.y, y, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(b.size.z, z, accuracy: 0.001, file: file, line: line)
    }

    // MARK: 3MF

    func testThreeMFCore() throws {
        for (name, zip64) in [("a.3mf", false), ("b.3mf", true)] {
            let url = try write(name, FixtureFactory.threeMFBasic(zip64: zip64))
            let doc = try ThreeMF.load(url: url)
            XCTAssertEqual(doc.model.triangleCount, 24)
            XCTAssertEqual(doc.model.upAxis, .z)
            assertSize(doc.model.bounds(), 38, 30, 25)
            XCTAssertEqual(doc.model.volume(), 20 * 30 * 10 + 8 * 8 * 25, accuracy: 1)
            let used = Set(doc.model.parts.flatMap { p in p.mesh.triangleColors.isEmpty ? [p.mesh.colorIndex] : p.mesh.triangleColors }.map { doc.model.palette[Int($0)].hexString })
            XCTAssertEqual(used, ["#FF3030", "#30A040", "#F4F4F0"])
            XCTAssertTrue(doc.model.sections.flatMap(\.rows).contains { $0.1.contains("Test <Box>") }, "title is unescaped")
            XCTAssertNil(try ThreeMF.embeddedThumbnail(url: url))
        }
    }

    /// Plate names show in the plate pull-down: file text, masked like every text viewer.
    func testThreeMFPlateNamesAreMasked() throws {
        let url = try write("plates.3mf", FixtureFactory.threeMFBambu(plateName: "see https://u:FAKEplateURL0001@x.example.invalid"))
        let names = try ThreeMF.load(url: url).model.plateNames
        XCTAssertFalse(names.joined().contains("FAKEplateURL0001"), names.joined())
        XCTAssertTrue(names.first?.hasPrefix("see https://u:") == true, names.joined())
    }

    /// Review 2026-12-19 (build 5): plate names were masked, but the same panel showed the 3MF title,
    /// designer and object names as written. Every info row is masked in one place (`InfoSection`).
    func testThreeMFInfoRowsAreMasked() throws {
        let token = "ghp_" + "FAKEthreemfToken0123456789abcdefAB"
        let objects = FixtureFactory.meshObject(id: 1, box: FixtureFactory.box(10, 10, 10), name: "key \(token)")
            + FixtureFactory.meshObject(id: 2, box: FixtureFactory.box(5, 5, 5), name: "see https://u:FAKEobjURL0001@x.example.invalid")
        let build = "<item objectid=\"1\" transform=\"1 0 0 0 1 0 0 0 1 100 100 0\"/><item objectid=\"2\" transform=\"1 0 0 0 1 0 0 0 1 130 100 0\"/>"
        let metadata = "<metadata name=\"Title\">upload https://u:FAKEtitleURL01@x.example.invalid</metadata><metadata name=\"Designer\">api_token = FAKEdesigner01</metadata>"
        let model = FixtureFactory.modelXML(objects: objects, build: build, metadata: metadata)
        let url = try write("meta.3mf", FixtureFactory.zip([.init(name: "[Content_Types].xml", data: Data("<Types/>".utf8)), .init(name: "_rels/.rels", data: FixtureFactory.rels),
                                                           .init(name: "3D/3dmodel.model", data: model)]))
        let sections = try ThreeMF.load(url: url).model.sections
        let shown = sections.flatMap(\.rows).map { "\($0.0) \($0.1)" }.joined(separator: "\n")
        for secret in ["FAKEthreemfToken", "FAKEobjURL0001", "FAKEtitleURL01", "FAKEdesigner01"] { XCTAssertFalse(shown.contains(secret), "\(secret) in\n\(shown)") }
        XCTAssertTrue(row(sections, "Title")?.hasPrefix("upload https://u:") == true, shown)
        XCTAssertTrue(shown.contains("see https://u:"), "object names stay readable:\n\(shown)")
        XCTAssertEqual(InfoSection("S", [("Layer height", "0.2 mm")]).rows.first?.1, "0.2 mm", "plain rows are unchanged")

        // A .plt that is no HP-GL shows its text, masked like every text viewer.
        let plt = try write("plot.plt", Data("set terminal png\nset output 'https://u:FAKEpltURL0001@x.example.invalid/p.png'\nplot 'data.txt' # \(token)\n".utf8))
        guard case .text(let text, _) = try Print3DPreview.plainText(url: plt) else { return XCTFail("not shown as text") }
        XCTAssertTrue(text.contains("set terminal png"), text)
        for secret in ["FAKEpltURL0001", "FAKEthreemfToken"] { XCTAssertFalse(text.contains(secret), "\(secret) in\n\(text)") }
    }

    func testThreeMFBambuProject() throws {
        let url = try write("bambu.3mf", FixtureFactory.threeMFBambu())
        let model = try ThreeMF.load(url: url).model
        XCTAssertEqual(model.plateCount, 2)
        XCTAssertEqual(model.plateNames.first, "Front")
        XCTAssertEqual(model.triangleCount, 24, "the modifier part must not be drawn")
        assertSize(model.bounds(plate: 1), 40, 40, 8)
        assertSize(model.bounds(plate: 2), 10, 10, 40)
        let colour = { (plate: Int) -> String? in
            model.parts(onPlate: plate).first.map { model.palette[Int($0.mesh.triangleColors.first ?? $0.mesh.colorIndex)].hexString }
        }
        XCTAssertEqual(colour(1), "#1E88E5")
        XCTAssertEqual(colour(2), "#FDD835")
        XCTAssertEqual(model.bed?.bounds.max.x, 256)
        let thumb = try XCTUnwrap(ThreeMF.embeddedThumbnail(url: url))
        XCTAssertEqual([thumb.width, thumb.height], [256, 256])
    }

    func testSlicedThreeMFExposesGCode() throws {
        let url = try write("sliced.gcode.3mf", FixtureFactory.threeMFBambu(gcode: true))
        XCTAssertEqual(try ThreeMF.load(url: url).gcodeEntries, ["Metadata/plate_1.gcode"])
    }

    func testThreeMFRejectsOtherZips() throws {
        let url = try write("x.3mf", FixtureFactory.zip([.init(name: "hello.txt", data: Data("hi".utf8))]))
        XCTAssertThrowsError(try ThreeMF.load(url: url))
        XCTAssertThrowsError(try ThreeMF.load(url: write("y.3mf", Data("not a zip".utf8))))
    }

    /// Component cycles must end instead of recursing forever.
    func testThreeMFComponentCycle() throws {
        let objects = """
        <object id="1" type="model"><components><component objectid="2"/></components></object>
        <object id="2" type="model"><components><component objectid="1"/><component objectid="1"/></components></object>
        """
        let model = FixtureFactory.modelXML(objects: objects, build: "<item objectid=\"1\"/>")
        let url = try write("cycle.3mf", FixtureFactory.zip([.init(name: "_rels/.rels", data: FixtureFactory.rels), .init(name: "3D/3dmodel.model", data: model)]))
        let t = Date()
        _ = try? ThreeMF.load(url: url)
        XCTAssertLessThan(Date().timeIntervalSince(t), 1)
    }

    /// External entities and DTDs are never resolved (data, not instructions).
    func testThreeMFIgnoresExternalEntities() throws {
        let secret = try write("outside.txt", Data("OUTSIDE-CONTENT".utf8))
        var xml = String(decoding: FixtureFactory.modelXML(objects: FixtureFactory.meshObject(id: 1, box: FixtureFactory.box(1, 1, 1), name: "n"),
                                                          build: "<item objectid=\"1\"/>", metadata: "<metadata name=\"Title\">&xxe;</metadata>"), as: UTF8.self)
        xml = xml.replacingOccurrences(of: "<!-- synthetic fixture -->", with: "<!DOCTYPE model [<!ENTITY xxe SYSTEM \"\(secret.absoluteString)\">]>")
        let url = try write("xxe.3mf", FixtureFactory.zip([.init(name: "_rels/.rels", data: FixtureFactory.rels), .init(name: "3D/3dmodel.model", data: Data(xml.utf8))]))
        let doc = try ThreeMF.load(url: url)
        XCTAssertEqual(doc.model.triangleCount, 12)
        XCTAssertFalse(doc.model.sections.flatMap(\.rows).contains { $0.1.contains("OUTSIDE-CONTENT") })
    }

    // MARK: Meshes

    func testSTL() throws {
        for data in [FixtureFactory.stlASCII(), FixtureFactory.stlBinary(), FixtureFactory.stlBinary(header: "solid but binary")] {
            let m = try STL.parse(data)
            XCTAssertEqual(m.triangleCount, 12)
            assertSize(m.bounds(), 10, 20, 5)
            XCTAssertEqual(m.volume(), 1000, accuracy: 0.1)
        }
        XCTAssertThrowsError(try STL.parse(Data("hello world".utf8)))
    }

    func testTruncatedBinarySTLKeepsWhatIsThere() throws {
        let m = try STL.parse(FixtureFactory.stlBinary().prefix(84 + 50 * 5 + 20))
        XCTAssertEqual(m.triangleCount, 5)
        XCTAssertEqual(m.partialReason, .incompleteFile)
        XCTAssertEqual(m.notes, ["The file is incomplete; showing what could be read."])
    }

    /// Upper-case keywords used to cost one search to the end of the file per byte, and a later
    /// lower-case "v" skipped every facet before it.
    func testASCIISTLKeywordsInAnyCase() throws {
        let m = try STL.parse(FixtureFactory.stlUpperCase())
        XCTAssertEqual(m.triangleCount, 12)
        assertSize(m.bounds(), 10, 20, 5)
        let facet = "FACET NORMAL 0 0 1\nOUTER LOOP\nVERTEX 0 0 0\nVERTEX 1 0 0\nVeRtEx 0 1 0\nENDLOOP\nENDFACET\n"
        let many = Data(("SOLID X\n" + String(repeating: facet, count: 20_000) + "endsolid v\n").utf8)
        let t = Date()
        XCTAssertEqual(try STL.parse(many).triangleCount, 20_000)
        XCTAssertLessThan(Date().timeIntervalSince(t), 2)
    }

    /// The deadline counts bytes: text without a single vertex must end too.
    func testASCIISTLDeadlineWithoutVertices() {
        var reason: PartialReason?
        let junk = Data(("SOLID X\n" + String(repeating: "VERTE VERTE VERTE\n", count: 200_000)).utf8)
        XCTAssertTrue(STL.parseASCII(junk, deadline: Deadline(seconds: 0), partial: &reason).isEmpty)
        XCTAssertEqual(reason, .timeBudget)
    }

    /// Above the drawing limit the mesh is simplified; what the panel says stays exact.
    func testLargeModelsAreSimplifiedWithExactNumbers() throws {
        let tris = FixtureFactory.surface(150, 100)
        let full = try STL.parse(FixtureFactory.stlBinary(tris)), small = try STL.parse(FixtureFactory.stlBinary(tris), drawn: 3000)
        XCTAssertFalse(full.isSimplified)
        XCTAssertEqual(full.drawnTriangleCount, 30_000)
        XCTAssertTrue(small.isSimplified)
        XCTAssertGreaterThan(small.drawnTriangleCount, 500)
        XCTAssertLessThanOrEqual(small.drawnTriangleCount, 3000)
        XCTAssertEqual(small.triangleCount, 30_000)
        XCTAssertEqual(small.bounds(), full.bounds())
        XCTAssertEqual(small.volume(), full.volume())
        XCTAssertEqual(small.modelSection().rows.map(\.1), full.modelSection().rows.map(\.1))
        XCTAssertEqual(small.panelNotes.count, 1)
        XCTAssertNil(small.partialReason)
        // The shape survives: the drawn mesh fills the same box (cells are a thousandth of it at first).
        var drawn = Bounds3D()
        small.parts[0].mesh.forEachTriangle { a, b, c, _ in drawn.add(a); drawn.add(b); drawn.add(c) }
        XCTAssertEqual(drawn.size.x, full.bounds().size.x, accuracy: 6)
        XCTAssertEqual(drawn.size.z, full.bounds().size.z, accuracy: 3)
    }

    /// A 3MF that places one mesh many times: the limit covers all instances together.
    func testPartsShareTheDrawingLimit() {
        XCTAssertEqual(PartBuilder.shares([100, 5000, 10], limit: 2000), [100, 1890, 10])
        let b = FixtureFactory.box(5, 5, 5)
        let mesh = TriangleMesh(positions: b.verts.flatMap { [$0.0, $0.1, $0.2] }, indices: b.tris.flatMap { [UInt32($0.0), UInt32($0.1), UInt32($0.2)] })
        let sources = [PartSource(name: "a", plate: nil, instances: (0..<50).map { MeshInstance(mesh: mesh, transform: Transform3D(m: [1, 0, 0, 0, 1, 0, 0, 0, 1, Float($0) * 10, 0, 0])) }),
                       PartSource(name: "b", plate: 2, instances: [MeshInstance(mesh: mesh, transform: .identity)])]
        let parts = PartBuilder.build(sources, limit: 300)
        XCTAssertEqual(parts.map(\.stats.triangles), [600, 12])
        XCTAssertEqual(parts[1].mesh.triangleCount, 12, "small parts keep every triangle")
        XCTAssertLessThanOrEqual(parts[0].mesh.triangleCount, 288)
        XCTAssertEqual(parts[0].stats.bounds.size.x, 495, accuracy: 0.01)
        XCTAssertEqual(parts[0].stats.signedVolume, 50 * 125, accuracy: 1)
    }

    func testOBJ() throws {
        let m = try OBJ.parse(FixtureFactory.obj())
        XCTAssertEqual(m.triangleCount, 12)
        XCTAssertEqual(m.upAxis, .y)
        XCTAssertEqual(m.modelSection().rows.first?.1, "2 × 2 × 2", "OBJ has no unit")
        assertSize(m.bounds(), 2, 2, 2)
        XCTAssertEqual(Set(m.parts.flatMap { $0.mesh.triangleColors.isEmpty ? [$0.mesh.colorIndex] : $0.mesh.triangleColors }).count, 2, "two materials, two colours")
        XCTAssertEqual(try OBJ.parse(FixtureFactory.objVertexColours()).triangleCount, 4)
        XCTAssertThrowsError(try OBJ.parse(Data("just text\n".utf8)))
    }

    func testPLY() throws {
        XCTAssertEqual(try PLY.parse(FixtureFactory.plyASCII()).triangleCount, 4)
        for big in [false, true] {
            let m = try PLY.parse(FixtureFactory.plyBinary(bigEndian: big))
            XCTAssertEqual(m.triangleCount, 2)
            assertSize(m.bounds(), 3, 3, 1)
        }
    }

    /// More than 32 properties per vertex used to trap.
    func testPLYWithManyProperties() throws {
        let m = try PLY.parse(FixtureFactory.plyWide())
        XCTAssertEqual(m.triangleCount, 4)
        assertSize(m.bounds(), 7, 5, 3)
        XCTAssertThrowsError(try PLY.parse(FixtureFactory.plyWide(extra: 2000)))
    }

    func testPLYPointCloudHasFactsButNoSurface() throws {
        let m = try PLY.parse(FixtureFactory.plyPoints())
        XCTAssertTrue(m.isEmpty)
        XCTAssertEqual(row(m.sections, "Points"), "3")
        XCTAssertEqual(row(m.sections, "Size"), "4 × 2 × 1")
        XCTAssertEqual(m.notes, ["Point clouds have no surface to draw."])
    }

    func testGLTF() throws {
        for data in [FixtureFactory.glb(), FixtureFactory.gltfDataURI()] {
            let m = try GLTF.parse(data)
            XCTAssertEqual(m.triangleCount, 13)
            XCTAssertEqual(m.upAxis, .y)
            XCTAssertEqual(m.modelSection().rows.first?.1.hasSuffix(" m"), true, "glTF is in metres")
            // Cube 2x3x4 rotated 90 degrees about Y: x and z extents swap.
            let cube = try XCTUnwrap(m.parts.max { $0.mesh.triangleCount < $1.mesh.triangleCount })
            var b = Bounds3D()
            cube.mesh.forEachTriangle { a, c, d, _ in b.add(a); b.add(c); b.add(d) }
            assertSize(b, 4, 3, 2)
            XCTAssertEqual(b.min.x, 10, accuracy: 0.001)
            // COLOR_0 of the other mesh: red on a primitive without a material.
            let tri = try XCTUnwrap(m.parts.first { $0.name == "Tri" })
            XCTAssertEqual(tri.mesh.triangleColors.map { m.palette[Int($0)].hexString }, ["#FF0000"])
        }
    }

    /// Small files that would unfold into gigabytes.
    func testStructuresAreBounded() throws {
        XCTAssertThrowsError(try GLTF.parse(Data(("{\"asset\":{},\"extras\":[" + String(repeating: "[],", count: 4_100_000) + "0]}").utf8)))
        let items = String(repeating: "<item objectid=\"1\"/>", count: MeshLimits.maxInstances + 10)
        let xml = FixtureFactory.modelXML(objects: FixtureFactory.meshObject(id: 1, box: FixtureFactory.box(1, 1, 1), name: "n"), build: items)
        let url = try write("items.3mf", FixtureFactory.zip([.init(name: "_rels/.rels", data: FixtureFactory.rels), .init(name: "3D/3dmodel.model", data: xml)]))
        XCTAssertEqual(try ThreeMF.load(url: url).model.partialReason, .tooLarge)
        let face = "v 0 0 0\nv 1 0 0\nv 0 1 0\nf" + String(repeating: " 1 2 3", count: 200_000) + "\n"
        XCTAssertLessThanOrEqual(try OBJ.parse(Data(face.utf8)).triangleCount, 65_536)
    }

    /// pmndrs.glb: the only material has a baked baseColorTexture and a white factor; it was drawn in
    /// the neutral model colour. Each triangle now takes the texture colour under its UVs.
    func testGLTFBaseColourTextureColoursTriangles() throws {
        // 2×1 PNG: left texel red, right texel blue.
        var rgba: [UInt8] = [255, 0, 0, 255, 0, 0, 255, 255]
        let png = NSMutableData()
        try rgba.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 8,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
        }
        // Two separate triangles; the first maps into the left texel, the second into the right one.
        let positions: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0, 2, 0, 0, 3, 0, 0, 2, 1, 0]
        let uvs: [Float] = [0.1, 0.5, 0.4, 0.5, 0.25, 0.2, 0.6, 0.5, 0.9, 0.5, 0.75, 0.8]
        var bin = Data()
        for f in positions + uvs { var x = f.bitPattern.littleEndian; withUnsafeBytes(of: &x) { bin.append(contentsOf: $0) } }
        func json(_ wrap: Int) -> Data {
            Data("""
            {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],
             "meshes":[{"primitives":[{"attributes":{"POSITION":0,"TEXCOORD_0":1},"material":0}]}],
             "materials":[{"pbrMetallicRoughness":{"baseColorFactor":[1,1,1,1],"baseColorTexture":{"index":0}}}],
             "textures":[{"source":0,"sampler":0}],"samplers":[{"wrapS":\(wrap),"wrapT":\(wrap)}],
             "images":[{"uri":"data:image/png;base64,\((png as Data).base64EncodedString())"}],
             "buffers":[{"byteLength":\(bin.count),"uri":"data:application/octet-stream;base64,\(bin.base64EncodedString())"}],
             "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":72},{"buffer":0,"byteOffset":72,"byteLength":48}],
             "accessors":[{"bufferView":0,"componentType":5126,"count":6,"type":"VEC3","min":[0,0,0],"max":[3,1,0]},
                          {"bufferView":1,"componentType":5126,"count":6,"type":"VEC2"}]}
            """.utf8)
        }
        let m = try GLTF.parse(json(10497))
        let colours = m.parts.flatMap { $0.mesh.triangleColors.map { m.palette[Int($0)].hexString } }
        XCTAssertEqual(colours, ["#FF0000", "#0000FF"])
        XCTAssertTrue(m.notes.isEmpty, "\(m.notes)")
        XCTAssertEqual(GLTFTexture.wrap(1.25, 10497, 4), 1)
        XCTAssertEqual(GLTFTexture.wrap(-0.25, 10497, 4), 3)
        XCTAssertEqual(GLTFTexture.wrap(1.25, 33071, 4), 3)
        XCTAssertEqual(GLTFTexture.wrap(1.25, 33648, 4), 3)
        XCTAssertEqual(GLTFTexture.wrap(.nan, 10497, 4), 0)
        XCTAssertNil(GLTFTexture(data: Data("not an image".utf8)))
    }

    func testGLTFExternalBufferIsReportedNotRead() throws {
        let json = FixtureFactory.gltfJSON(bufferURI: "file:///etc/hosts").json
        let m = try? GLTF.parse(json)
        XCTAssertEqual(m?.triangleCount ?? 0, 0)
        if let m { XCTAssertFalse(m.notes.isEmpty, "the missing sibling is explained") }
    }

    // MARK: G-code

    func testGCodeMetadataAndThumbnails() throws {
        let text = FixtureFactory.gcodeText(thumbnails: [("thumbnail", FixtureFactory.png(220, 220), 220), ("thumbnail_QOI", FixtureFactory.qoi(64, 64), 64),
                                                         ("thumbnail_JPG", FixtureFactory.jpeg(96, 96), 96)])
        let meta = try GCode.metadata(url: write("a.gcode", Data(text.utf8)))
        XCTAssertEqual(meta.thumbnails.map(\.format), [.png, .qoi, .jpeg])
        XCTAssertEqual(GCode.bestThumbnail(meta.thumbnails)?.width, 220)
        for t in meta.thumbnails {
            let cg = try XCTUnwrap(t.cgImage(), t.format.rawValue)
            XCTAssertEqual(cg.width, t.width)
        }
        XCTAssertEqual(meta.printSeconds, 22 * 60 + 50)
        XCTAssertEqual(meta.filamentGrams, 3.75)
        XCTAssertEqual(meta.filamentMM, 1254.2)
        XCTAssertEqual(meta.layerCount, 10)
        XCTAssertEqual(meta.printer, "Fixture K1")
        XCTAssertEqual(meta.filamentTypes, ["PLA"])
        XCTAssertEqual(meta.filamentColours.map(\.hexString), ["#1E88E5"])
        XCTAssertEqual(meta.bed?.bounds.max.x, 220)
        XCTAssertEqual(meta.slicer?.contains("OrcaSlicer"), true)
    }

    func testToolpath() throws {
        for relative in [true, false] {
            let tp = ToolpathParser.parse(Data(FixtureFactory.gcodeText(relativeE: relative).utf8), minStep: 0.1)
            XCTAssertEqual(tp.layerCount, 10, "relativeE=\(relative)")
            XCTAssertEqual(tp.maxZ, 2.0, accuracy: 0.001)
            XCTAssertEqual(tp.minX, 100, accuracy: 0.01)
            XCTAssertEqual(tp.maxX, 140, accuracy: 0.01)
            XCTAssertEqual(tp.features.count, 3)
            XCTAssertFalse(tp.partial)
            XCTAssertEqual(tp.xy.count, tp.kinds.count * 2)
        }
    }

    func testToolpathArcPassesThroughItsFarPoint() {
        // G2 from (0,0) to (0,10) around (0,5): clockwise, so it bulges to x = -5.
        let tp = ToolpathParser.parse(Data("G90\nM83\nG1 X0 Y0 Z0.2\nG2 X0 Y10 I0 J5 E1\n".utf8), minStep: 0.05)
        XCTAssertEqual(tp.minX, -5, accuracy: 0.1)
        XCTAssertEqual(tp.maxX, 0, accuracy: 0.1)
        let ccw = ToolpathParser.parse(Data("G90\nM83\nG1 X0 Y0 Z0.2\nG3 X0 Y10 I0 J5 E1\n".utf8), minStep: 0.05)
        XCTAssertEqual(ccw.maxX, 5, accuracy: 0.1)
    }

    /// Bambu/Orca z-hops switch to G91 and back with G90 while E stays relative (M83).
    func testG90DoesNotUndoRelativeExtrusion() {
        let g = "G90\nM83\nG1 X0 Y0 Z0.2\nG1 X10 Y0 E0.5\nG91\nG1 Z0.4\nG90\nG1 Z0.2\nG1 X10 Y10 E0.3\nG1 X0 Y10 E0.3\nG1 X0 Y0 E0.3\n"
        let tp = ToolpathParser.parse(Data(g.utf8), minStep: 0.1)
        XCTAssertEqual(tp.extrusionMoves, 4)
        // G91 alone also makes E relative.
        let rel = ToolpathParser.parse(Data("M82\nG92 E5\nG91\nG1 X5 E1\nG1 X5 E1\n".utf8), minStep: 0.1)
        XCTAssertEqual(rel.extrusionMoves, 2)
    }

    func testHostileCoordinatesAreIgnored() throws {
        for line in ["G2 X1 Y1 I1e30 J1e30 E9", "G1 X1e38 Y-1e38 E9", "G2 X1e39 Y0 I1 J1 E9", "G1 X5 Y5 Z1e39 E9", "G3 X0 Y0 I-9999 J0 E9"] {
            let tp = ToolpathParser.parse(Data("G90\nM83\nG1 X0 Y0 Z0.2\nG1 X10 Y10 E1\n\(line)\nG1 X0 Y10 E1\n".utf8), minStep: 0.1)
            XCTAssertTrue(tp.minX.isFinite && tp.maxX.isFinite && tp.maxZ.isFinite, line)
            XCTAssertNotNil(ToolpathRaster.render(tp, width: 64, height: 64), line)
        }
    }

    func testBGCode() throws {
        for (compression, meatpack) in [(0, false), (1, false), (2, true), (3, true)] as [(UInt16, Bool)] {
            let data = FixtureFactory.bgcode(compression: compression, meatpack: meatpack)
            let doc = try BGCode.parse(data)
            XCTAssertEqual(doc.thumbnails.first?.width, 160)
            XCTAssertEqual(doc.metadata.printer, "MK4")
            XCTAssertEqual(doc.metadata.filamentTypes, ["PETG"])
            XCTAssertEqual(doc.metadata.printSeconds, 3723)
            let tp = try XCTUnwrap(BGCode.toolpath(doc, data: data, minStep: 0.1, deadline: .none))
            XCTAssertFalse(tp.partial)
            XCTAssertEqual(tp.layerCount, 4, "compression \(compression) meatpack \(meatpack)")
            XCTAssertEqual(tp.maxX, 140, accuracy: 0.01)
        }
    }

    func testHeatshrinkAndMeatPackRoundTrip() throws {
        let text = FixtureFactory.gcodeText(layers: 3)
        for (w, l) in [(11, 4), (12, 4)] {
            let enc = Heatshrink.encode(Data(text.utf8), windowBits: w, lookaheadBits: l)
            XCTAssertLessThan(enc.count, text.utf8.count)
            XCTAssertEqual(try Heatshrink.decode(enc, windowBits: w, lookaheadBits: l, maxOutput: text.utf8.count), Data(text.utf8))
        }
    }

    /// Stream encoded by hand from the format description (window 11, lookahead 4), so the decoder is
    /// not only checked against this module's own encoder.
    func testHeatshrinkHandEncodedStream() throws {
        // literals 'a','b' (1 + 8 bits each), then backref index-1 = 1 (11 bits), count-1 = 3 (4 bits)
        var bits = ""
        for c in "ab".utf8 { let b = String(c, radix: 2); bits += "1" + String(repeating: "0", count: 8 - b.count) + b }
        bits += "0" + "00000000001" + "0011"
        while bits.count % 8 != 0 { bits += "0" }
        var d = Data()
        var rest = Substring(bits)
        while !rest.isEmpty { d.append(UInt8(rest.prefix(8), radix: 2)!); rest = rest.dropFirst(8) }
        XCTAssertEqual(String(decoding: try Heatshrink.decode(d, windowBits: 11, lookaheadBits: 4, maxOutput: 6), as: UTF8.self), "ababab")
    }

    func testUFP() throws {
        let package = try UFP.read(url: write("p.ufp", FixtureFactory.ufp()))
        XCTAssertEqual(package.image?.width, 96)
        let (meta, tp) = try GCode.readPackaged(package.zip, entry: try XCTUnwrap(package.gcode), minStep: 0.1, deadline: .none)
        XCTAssertEqual(tp.layerCount, 3)
        XCTAssertFalse(tp.partial)
        XCTAssertEqual(meta.filamentGrams, 3.75, "metadata at the end of the stream")
    }

    /// Zip entries are read through a window: with tiny windows every tag and every line is cut
    /// somewhere, and the result must be the same.
    func testWindowedReadingGivesTheSameResult() throws {
        let size = ZipEntryStream.windowSize
        defer { ZipEntryStream.windowSize = size }
        let model = try write("w.3mf", FixtureFactory.threeMFBasic()), project = try write("p.3mf", FixtureFactory.threeMFBambu()), ufp = try write("w.ufp", FixtureFactory.ufp())
        func read() throws -> [String] {
            let a = try ThreeMF.load(url: model).model, b = try ThreeMF.load(url: project).model
            let package = try UFP.read(url: ufp)
            var (meta, tp) = try GCode.readPackaged(package.zip, entry: try XCTUnwrap(package.gcode), minStep: 0.1, deadline: .none)
            let values = meta.values.sorted { $0.key < $1.key } // a dictionary prints in any order
            meta.values = [:]
            var out = ["\(meta)", "\(values)", "\(tp.xy)", "\(tp.layerStarts)", "\(tp.lines)"]
            for m in [a, b] {
                out += ["\(m.sections)", "\(m.palette)", "\(m.partial)"]
                for p in m.parts { out += ["\(p.mesh.positions)", "\(p.mesh.indices)"] }
            }
            return out
        }
        let whole = try read()
        for small in [1, 7, 64, 1000] {
            ZipEntryStream.windowSize = small
            XCTAssertEqual(try read(), whole, "window \(small)")
        }
    }

    /// A 3MF whose model part is cut off or damaged shows what came before it, and says so.
    func testDamagedThreeMFPartIsPartial() throws {
        var xml = "", tris = ""
        for k in 0..<20_000 { xml += "<vertex x=\"\(k % 100)\" y=\"\(k / 100)\" z=\"\((k * 7) % 13)\"/>"; if k > 100 { tris += "<triangle v1=\"\(k)\" v2=\"\(k - 1)\" v3=\"\(k - 100)\"/>" } }
        let model = FixtureFactory.modelXML(objects: "<object id=\"1\" type=\"model\"><mesh><vertices>\(xml)</vertices><triangles>\(tris)</triangles></mesh></object>", build: "<item objectid=\"1\"/>")
        var file = FixtureFactory.zip([.init(name: "_rels/.rels", data: FixtureFactory.rels), .init(name: "3D/3dmodel.model", data: model)])
        let entry = try XCTUnwrap(ZipArchive(url: try write("whole.3mf", file)).entry(named: "3D/3dmodel.model"))
        XCTAssertNil(try ThreeMF.load(url: write("whole.3mf", file)).model.partialReason)
        let middle = Int(entry.localHeaderOffset) + 60 + Int(entry.compressedSize) * 3 / 4
        for k in 0..<64 { file[middle + k] = 0xFF }
        let m = try ThreeMF.load(url: write("cut.3mf", file)).model
        XCTAssertEqual(m.partialReason, .incompleteFile)
        XCTAssertGreaterThan(m.triangleCount, 100)
        XCTAssertLessThan(m.triangleCount, 19_899)
    }

    // MARK: Layers

    func testLayersComeFromCommentsOrRealRises() {
        func layers(_ body: String, height: Double? = nil) -> Toolpath { ToolpathParser.parse(Data(("G90\nM83\n" + body).utf8), minStep: 0.05, layerHeight: height) }
        // Spiral vase: Z rises with every move, 20 moves per turn of 0.2 mm.
        func spiral(_ marker: (Int) -> String) -> String {
            var out = ""
            for k in 0..<200 {
                if k % 20 == 0 { out += marker(k / 20) }
                let angle = Double(k) / 20 * 2 * Double.pi, z = 0.2 + Double(k) * 0.01
                out += String(format: "G1 X%.3f Y%.3f Z%.3f E0.1\n", 50 + 20 * cos(angle), 50 + 20 * sin(angle), z)
            }
            return out
        }
        for marker in [{ _ in ";LAYER_CHANGE\n;Z:0.2\n" }, { ";LAYER:\($0)\n" }, { "; CHANGE_LAYER\n; layer num/total_layer_count: \($0 + 1)/10\n" }, { "; layer \($0 + 1), Z = 0.2\n" }] as [(Int) -> String] {
            XCTAssertEqual(layers(spiral(marker)).layerCount, 10, marker(3))
        }
        let spiralled = layers(spiral { _ in "" }, height: 0.2)
        XCTAssertLessThanOrEqual(spiralled.layerCount, 21)
        XCTAssertEqual(spiralled.maxZ, 2.19, accuracy: 0.001)
        // Plain layers without comments, down to 0.05 mm; a second object starts again at the bottom.
        let thin = (1...6).map { "G1 Z\(Double($0) * 0.05)\nG1 X0 Y0\nG1 X10 Y0 E1\nG1 X10 Y10 E1\n" }.joined()
        XCTAssertEqual(layers(thin).layerCount, 6)
        XCTAssertEqual(layers(thin + thin).layerCount, 12)
        // The purge line before the first marker is not a layer.
        let purge = "G1 Z0.3\nG1 X0 Y0\nG1 X100 Y0 E5\n;LAYER_CHANGE\nG1 Z0.2\nG1 X10 Y10\nG1 X20 Y10 E1\n;LAYER_CHANGE\nG1 Z0.4\nG1 X10 Y10 E1\n"
        XCTAssertEqual(layers(purge).layerZ, [0.2, 0.4])
    }

    // MARK: Top view

    /// 210 mm infill lines: hundreds of millions of pixel steps in a file of a few megabytes.
    private func longInfill(layers: Int) -> Toolpath {
        var tp = Toolpath()
        for l in 0..<layers {
            tp.layerStarts.append(tp.kinds.count); tp.layerZ.append(Float(l + 1) * 0.2)
            for k in 0..<200 {
                let a = Float(k) * 1.05, flip = k % 2 == 0
                let line: [(Float, Float)] = l % 2 == 0 ? [(a, flip ? 0 : 210), (a, flip ? 210 : 0)] : [(flip ? 0 : 210, a), (flip ? 210 : 0, a)]
                for (i, p) in line.enumerated() { tp.xy += [p.0, p.1]; tp.kinds.append(i == 0 ? 0 : 1) }
            }
        }
        (tp.minX, tp.minY, tp.maxX, tp.maxY, tp.maxZ) = (0, 0, 210, 210, Float(layers) * 0.2)
        return tp
    }

    func testTopViewStaysInItsBudget() throws {
        let tp = longInfill(layers: 40)
        let all = try XCTUnwrap(ToolpathRaster.render(tp, width: 200, height: 200))
        XCTAssertTrue(all.complete)
        let thinned = try XCTUnwrap(ToolpathRaster.render(tp, width: 200, height: 200, maxSteps: 300_000))
        XCTAssertFalse(thinned.complete, "1.4 million steps do not fit")
        // Only hidden layers were left out.
        XCTAssertEqual(all.image.dataProvider?.data as Data?, thinned.image.dataProvider?.data as Data?)
        let t = Date()
        let late = try XCTUnwrap(ToolpathRaster.render(longInfill(layers: 400), width: 1500, height: 1500, maxSteps: .max, deadline: Deadline(seconds: 0)))
        XCTAssertFalse(late.complete)
        XCTAssertLessThan(Date().timeIntervalSince(t), 1.5)
    }

    /// Later moves cover earlier ones, higher layers cover lower ones.
    func testTopViewPaintsInPrintOrder() throws {
        var tp = Toolpath()
        tp.xy = [0, 5, 10, 5, 0, 5, 10, 5, 5, 0, 5, 10]
        tp.kinds = [0, 2, 0, 3, 0, 4]
        tp.layerStarts = [0, 4]; tp.layerZ = [1, 1]
        tp.features = ["Outer wall", "Support", "Gap"] // kinds 2, 3, 4
        (tp.minX, tp.minY, tp.maxX, tp.maxY, tp.maxZ) = (0, 0, 10, 10, 1)
        func pixel(_ x: Int, _ y: Int, _ limit: Int?) throws -> [UInt8] {
            let data = try XCTUnwrap(try XCTUnwrap(ToolpathRaster.render(tp, width: 41, height: 41, layerLimit: limit)).image.dataProvider?.data as Data?)
            return Array(data[((y * 41 + x) * 4)..<((y * 41 + x) * 4 + 4)])
        }
        let support = FeatureColours.colour(for: "Support"), gap = FeatureColours.colour(for: "Gap")
        XCTAssertEqual(try pixel(10, 20, nil), [UInt8(support.r * 255), UInt8(support.g * 255), UInt8(support.b * 255), 255])
        XCTAssertEqual(try pixel(20, 20, nil), [UInt8(gap.r * 255), UInt8(gap.g * 255), UInt8(gap.b * 255), 255])
        XCTAssertEqual(try pixel(20, 20, 1), [UInt8(support.r * 255), UInt8(support.g * 255), UInt8(support.b * 255), 255])
        XCTAssertEqual(try pixel(20, 8, 1), [0, 0, 0, 0])
    }

    // MARK: CAD

    func testSTEP() throws {
        let s = try STEP.summary(FixtureFactory.step())
        XCTAssertEqual(s.fileName, "fixture bracket")
        XCTAssertEqual(s.applicationProtocol?.contains("AP214"), true)
        XCTAssertEqual(s.products, ["Wall bracket ç"])
        XCTAssertEqual(s.faces, 2)
        XCTAssertEqual(s.solids, 1)
        XCTAssertEqual(s.units?.lowercased().contains("m"), true)
        XCTAssertThrowsError(try STEP.summary(Data("ISO-9999".utf8)))
    }

    /// Nested lists are parsed recursively: 200,000 of them used to overflow the 512 KB stack of a
    /// background thread.
    func testSTEPDeepNestingEnds() async throws {
        let deep = String(repeating: "(", count: 200_000)
        let header = String(decoding: FixtureFactory.step(), as: UTF8.self).replacingOccurrences(of: "FILE_DESCRIPTION((", with: "FILE_DESCRIPTION(" + deep)
        let products = try await Task.detached { try STEP.summary(Data(header.utf8)).products }.value
        XCTAssertEqual(products, ["Wall bracket ç"])
        let nested = await Task.detached { (STEP.parameters(deep + String(repeating: ")", count: 200_000)), STEP.parameters("((1,(2,'a')),$)")) }.value
        XCTAssertNil(nested.0)
        XCTAssertEqual(nested.1?.count, 2)
    }

    func testEmbeddedCADPreviews() throws {
        let new = try SolidWorks.read(url: write("part.sldprt", FixtureFactory.solidworks()))
        XCTAssertEqual(new.image?.cgImage()?.width, 320)
        let old = try SolidWorks.read(url: write("old.sldasm", FixtureFactory.solidworksOLE()))
        XCTAssertEqual(old.image?.cgImage()?.width, 64)
        let fc = try FreeCAD.read(url: write("h.FCStd", FixtureFactory.freecad()))
        XCTAssertEqual(fc.image?.cgImage()?.width, 256)
        XCTAssertTrue(fc.sections.flatMap(\.rows).contains { $0.0.contains("Housing & lid") || $0.1.contains("Housing & lid") })
    }

    /// Every FAT entry points back at the directory: the reader must stop after one lap.
    func testCompoundFileChainCycleEnds() throws {
        var d = FixtureFactory.solidworksOLE()
        let fatSector = Int(d[76]) | Int(d[77]) << 8
        for k in 0..<128 { for b in 0..<4 { d[(fatSector + 1) * 512 + k * 4 + b] = b == 0 ? UInt8(k % 4) : 0 } }
        let t = Date()
        _ = try? SolidWorks.read(d, ext: "sldprt")
        XCTAssertLessThan(Date().timeIntervalSince(t), 0.2)
    }

    /// Version 4 compound files: 4096-byte sectors, so the header fills the first 4096 bytes.
    func testCompoundFileWithLargeSectors() throws {
        let png = FixtureFactory.png(48, 48, noisy: true)
        let cfb = try CFB(FixtureFactory.cfb(streams: [("PreviewPNG", png)], sectorSize: 4096))
        XCTAssertEqual(cfb.stream(named: "PreviewPNG"), png)
    }

    func testBlend() throws {
        for (name, data) in [("a.blend", FixtureFactory.blend()), ("b.blend", FixtureFactory.blend(style: 5)), ("c.blend1", FixtureFactory.blend(gzip: true))] {
            let p = try Blend.read(url: write(name, data))
            let cg = try XCTUnwrap(p.image?.cgImage(), name)
            XCTAssertEqual([cg.width, cg.height], [128, 128], name)
        }
        // A zstd header with garbage behind it is refused, not shown as an empty scene.
        XCTAssertThrowsError(try Blend.read(url: write("z.blend", Data([0x28, 0xB5, 0x2F, 0xFD]) + Data(count: 200))))
    }

    /// Blender writes many frames plus a skippable seek table; all frames belong to one stream.
    func testZstdBlend() throws {
        let p = try Blend.read(url: write("a.blend", FixtureFactory.blend(zstd: true)))
        XCTAssertEqual(p.image?.cgImage()?.width, 128)
        XCTAssertTrue(p.sections.flatMap(\.rows).contains { $0.1 == "zstd" })
        XCTAssertTrue(p.sections.flatMap(\.rows).contains { $0.0 == "Camera" }, "\(p.sections)")
        let body = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        let (out, complete) = try Zstd.decode(Zstd.encode(body) + Zstd.encode(body), maxOutput: 1 << 20)
        XCTAssertTrue(complete)
        XCTAssertEqual(out, body + body)
        let (cut, all) = try Zstd.decode(Zstd.encode(body), maxOutput: 1000)
        XCTAssertFalse(all)
        XCTAssertEqual(cut, body.prefix(1000))
    }

    // MARK: 2D

    func testDXF() throws {
        let d = try DXF.parse(FixtureFactory.dxf())
        // Layer off (r=500) and frozen (r=700) circles must not extend the drawing.
        XCTAssertEqual(d.bounds.width, 100, accuracy: 2)
        XCTAssertEqual(d.bounds.height, 60, accuracy: 2)
        let texts = d.labels.map(\.text)
        XCTAssertTrue(texts.contains("Plate 100x60 ⌀4"), "\(texts)")
        XCTAssertTrue(texts.contains { $0.contains("Line one") }, "\(texts)")
        // Pieces in file order with their spaces; the embedded object changes nothing.
        let long = try XCTUnwrap(d.labels.first { $0.text.hasPrefix("First") })
        XCTAssertEqual(long.text, "First piece, second piece and the end")
        XCTAssertEqual([long.position.x, long.position.y, long.height, long.rotation], [12, 53, 2, 0])
        XCTAssertThrowsError(try DXF.parse(Data("random text\nthat is not dxf\n".utf8)))
    }

    private func dxfEntities(_ entities: String, codepage: String? = nil) -> Data {
        Data((codepage.map { "  0\nSECTION\n  2\nHEADER\n  9\n$DWGCODEPAGE\n  3\n\($0)\n  0\nENDSEC\n" } ?? "").utf8) + Data("  0\nSECTION\n  2\nENTITIES\n\(entities)  0\nENDSEC\n  0\nEOF\n".utf8)
    }

    func testDXFCodePages() throws {
        func text(_ bytes: [UInt8], _ codepage: String?) throws -> String? {
            let frame = dxfEntities("  0\nTEXT\n 10\n0\n 20\n0\n 40\n1\n  1\n@@\n", codepage: codepage)
            let at = try XCTUnwrap(frame.range(of: Data("@@".utf8)))
            var d = frame
            d.replaceSubrange(at, with: bytes)
            return try DXF.parse(d).labels.first?.text
        }
        let turkish = "Çelik ağı şase kılıf"
        XCTAssertEqual(try text([UInt8](try XCTUnwrap(turkish.data(using: .windowsCP1254))), "ANSI_1254"), turkish)
        XCTAssertEqual(try text(Array(turkish.utf8), "ANSI_1254"), turkish, "UTF-8 wins")
        XCTAssertEqual(try text([UInt8](try XCTUnwrap("Деталь".data(using: .windowsCP1251))), "ansi_1251"), "Деталь")
        XCTAssertEqual(try text([0x83, 0x65, 0x83, 0x58, 0x83, 0x67], "ANSI_932"), "テスト")
        XCTAssertEqual(try text([0xE9], nil), "é")
        XCTAssertEqual(try text([0xE9], "ANSI_99999"), "é")
    }

    func testDXFTextAlignment() throws {
        func label(_ groups: String) throws -> VectorDrawing.Label {
            try XCTUnwrap(try DXF.parse(dxfEntities("  0\nTEXT\n 10\n10\n 20\n20\n 11\n30\n 21\n20\n 40\n4\n  1\nAbc\n" + groups)).labels.first)
        }
        func check(_ groups: String, _ x: CGFloat, _ y: CGFloat, _ align: Int, line: UInt = #line) throws {
            let l = try label(groups)
            XCTAssertEqual([l.position.x, l.position.y, CGFloat(l.alignment)], [x, y, CGFloat(align)], groups, line: line)
        }
        try check("", 10, 20, 0)
        try check(" 72\n1\n", 30, 20, 1)
        try check(" 72\n2\n", 30, 20, 2)
        try check(" 72\n4\n", 30, 18, 1) // middle
        try check(" 72\n1\n 73\n3\n", 30, 16, 1) // top centre
        try check(" 72\n5\n", 10, 20, 0) // fit between both points
        XCTAssertEqual(try label(" 72\n3\n 50\n77\n").rotation, 0, "aligned: direction comes from the points")
    }

    func testHPGLEncodedPolyline() throws {
        // By hand from the HP-GL/2 description: 100 → 200 → digits 8 and 3 → 'G' (63 + 8), 194 (191 + 3).
        func steps(_ bytes: [UInt8]) -> [CGPoint] {
            bytes.withUnsafeBufferPointer { p in
                var d = HPGL.EncodedPolyline(p), out: [CGPoint] = []
                while let s = d.next() { if case .move(let q, _, _) = s { out.append(q) } }
                return out
            }
        }
        XCTAssertEqual(steps([71, 194, 191, 194, 193]), [CGPoint(x: 100, y: 0), CGPoint(x: -1, y: 1)])
        XCTAssertEqual(steps([62, 195, 71, 194, 71, 194]), [CGPoint(x: 25, y: 25)], "two binary digits behind the point")
        XCTAssertEqual(steps([71]), [], "ends inside a number")
        for sevenBit in [false, true] {
            let data = FixtureFactory.hpglEncoded(sevenBit: sevenBit)
            XCTAssertTrue(HPGL.sniff(data))
            let d = try HPGL.parse(data)
            XCTAssertEqual(d.bounds, CGRect(x: 0, y: 0, width: 4000, height: 2000))
            XCTAssertEqual(d.strokes.map(\.points.count), [5, 4])
            XCTAssertEqual(row(d.sections, "Pens"), "1, 2")
        }
    }

    func testHPGL() throws {
        let d = try HPGL.parse(FixtureFactory.hpgl())
        // The drawing stays in plotter units (40 per mm); the panel shows millimetres.
        XCTAssertEqual(d.bounds.width, 4000, accuracy: 1)
        XCTAssertEqual(d.bounds.height, 2000, accuracy: 1)
        XCTAssertTrue(d.sections.flatMap(\.rows).contains { $0.1.contains("100") && $0.1.contains("50") && $0.1.contains("mm") }, "\(d.sections)")
        XCTAssertEqual(d.labels.map(\.text), ["Fixture"])
        XCTAssertTrue(HPGL.sniff(FixtureFactory.hpgl()))
        XCTAssertFalse(HPGL.sniff(Data("set terminal png\nplot 'data.txt' using 1:2\n".utf8)))
    }

    /// Found by the long fuzz run: numbers beyond Int.max must not trap anywhere.
    func testHugeNumbersDoNotTrap() throws {
        _ = try HPGL.parse(Data("IN;SP1e30;PU0,0;PD100,0;AA50,50,1e30;CI1e30;SP-99999999999999999999;PD1,1;".utf8))
        let dxf = String(decoding: FixtureFactory.dxf(), as: UTF8.self)
        for (from, to) in [("6.283185307", "1e30"), ("0.414213562", "1e300"), ("  4\n 11", "1e30\n 11")] {
            _ = try? DXF.parse(Data(dxf.replacingOccurrences(of: from, with: to).utf8))
        }
        let ply = String(decoding: FixtureFactory.plyASCII(), as: UTF8.self)
        _ = try? PLY.parse(Data(ply.replacingOccurrences(of: "3 0 2 1", with: "1e30 0 2 1").utf8))
        _ = try? PLY.parse(Data(ply.replacingOccurrences(of: "3 0 2 1", with: "3 1e30 2 1").utf8))
        for (from, to) in [("\"byteOffset\": 96", "\"byteOffset\": 9223372036854775807"), ("\"count\": 36", "\"count\": 49999999"),
                           ("\"byteLength\": 96}", "\"byteLength\": 96, \"byteStride\": 9223372036854775807}")] {
            _ = try? GLTF.parse(Data(String(decoding: FixtureFactory.gltfDataURI(), as: UTF8.self).replacingOccurrences(of: from, with: to).utf8))
        }
        XCTAssertNil(ProjectSettings().filamentColour(extruder: Int.min))
        XCTAssertFalse(Format.duration(seconds: 1e300).isEmpty)
        let huge = "; thumbnail begin 9999999999999x9999999999999 4\n; AAAA\n; thumbnail end\n"
        XCTAssertNil(GCode.bestThumbnail(GCode.thumbnails(in: Data(huge.utf8))))
        // Layers below the bed: shading stays in range.
        let below = ToolpathParser.parse(Data("M83\nG1 X0 Y0 Z-900\nG1 X10 Y10 E1\nG1 Z0.2\nG1 X0 Y0 E1\n".utf8))
        XCTAssertNotNil(ToolpathRaster.render(below, width: 32, height: 32))
        XCTAssertEqual(RGBA(.nan, 7, -3).hexString, "#00FF00")
    }

    // MARK: Helpers

    func testXMLUnescape() {
        XCTAssertEqual(XMLScanner.unescape("a &lt;b&gt; &amp;amp; &#65;&#x42; &foo;"), "a <b> &amp; AB &foo;")
        XCTAssertEqual(XMLScanner.unescape("& && &amp &#xD800; &#0; &quot;ü&apos; &"), "& && &amp &#xD800; &#0; \"ü' &")
        let many = String(repeating: "&", count: 400_000)
        let t = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(XMLScanner.unescape(many).utf8.count, 400_000)
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6, 100, "ms")
    }

    /// Values for the panel are cut before any work is spent on them, between characters.
    func testXMLValuesAreBounded() throws {
        let value = String(repeating: "ü", count: 100_000)
        let xml = FixtureFactory.modelXML(objects: FixtureFactory.meshObject(id: 1, box: FixtureFactory.box(1, 1, 1), name: value), build: "<item objectid=\"1\"/>", metadata: "<metadata name=\"Title\">\(value)</metadata>")
        let url = try write("long.3mf", FixtureFactory.zip([.init(name: "_rels/.rels", data: FixtureFactory.rels), .init(name: "3D/3dmodel.model", data: xml)]))
        let name = try XCTUnwrap(try ThreeMF.load(url: url).model.parts.first?.name)
        XCTAssertEqual(name, String(value.prefix(XMLScanner.maxValueBytes / 2)))
    }

    func testDurations() {
        XCTAssertEqual(Format.parseDuration("1d 2h 3m 4s"), 93784)
        XCTAssertEqual(Format.parseDuration("22m 50s"), 1370)
    }

    func testQOIRoundTrip() throws {
        let px = FixtureFactory.rgba(33, 17)
        let cg = try XCTUnwrap(QOI.decode(QOI.encode(rgba: px, width: 33, height: 17)))
        XCTAssertEqual([cg.width, cg.height], [33, 17])
        var out = [UInt8](repeating: 0, count: px.count)
        out.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: 33, height: 17, bitsPerComponent: 8, bytesPerRow: 33 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(cg, in: CGRect(x: 0, y: 0, width: 33, height: 17))
        }
        XCTAssertEqual(out, px)
    }
}
