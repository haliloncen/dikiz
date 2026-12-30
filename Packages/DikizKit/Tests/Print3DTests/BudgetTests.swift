import Core
import CoreGraphics
import Foundation
import XCTest
@testable import Print3D

/// Memory stays in proportion to a file: what a file repeats is read once, and totals over the whole
/// file are checked before anything is unpacked or copied.
final class BudgetTests: XCTestCase {
    override func setUp() { L10n.isTurkish = false }

    // MARK: glTF

    /// A GLB with one buffer of `points` unconnected corners (x = index) and `u16` indices behind them.
    private func glb(points: Int, indices: [UInt16] = [], accessors: [String], primitives: [String], nodes: Int = 1) -> Data {
        var bin = Data()
        for i in 0..<points { for v in [i, i % 3, i % 2].map(Float.init) { withUnsafeBytes(of: v) { bin.append(contentsOf: $0) } } }
        for i in indices { withUnsafeBytes(of: i.littleEndian) { bin.append(contentsOf: $0) } }
        while bin.count % 4 != 0 { bin.append(0) }
        var json = Data("""
        {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [\((0..<nodes).map(String.init).joined(separator: ","))]}],
         "nodes": [\(Array(repeating: "{\"mesh\": 0}", count: nodes).joined(separator: ","))],
         "meshes": [{"primitives": [\(primitives.joined(separator: ","))]}], "accessors": [\(accessors.joined(separator: ","))],
         "bufferViews": [{"buffer": 0, "byteLength": \(points * 12)}, {"buffer": 0, "byteOffset": \(points * 12), "byteLength": \(indices.count * 2)}],
         "buffers": [{"byteLength": \(bin.count)}]}
        """.utf8)
        while json.count % 4 != 0 { json.append(0x20) }
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        let parts: [Data] = [Data("glTF".utf8), le32(2), le32(28 + json.count + bin.count), le32(json.count), le32(0x4E4F_534A), json,
                             le32(bin.count), le32(0x004E_4942), bin]
        return Data(parts.joined())
    }

    private func positions(_ count: Int, offset: Int = 0) -> String {
        "{\"bufferView\": 0, \"byteOffset\": \(offset), \"componentType\": 5126, \"count\": \(count), \"type\": \"VEC3\"}"
    }

    private func budgets(vertices: Int = 1000, indices: Int = 1000, built: Int = 1000, placed: Int = 1000, instances: Int = 1000) -> GLTF.Budgets {
        var b = GLTF.Budgets(bufferBytes: 0)
        b.vertices = ByteBudget(vertices); b.indices = ByteBudget(indices); b.built = ByteBudget(built)
        b.placed = ByteBudget(placed); b.instances = ByteBudget(instances)
        return b
    }

    func testGLTFReadsASharedAccessorOnce() throws {
        // Two accessors with the same values, used by 40 primitives: 30 vertices are copied, not 1200.
        let prims = (0..<40).map { "{\"attributes\": {\"POSITION\": \($0 % 2)}}" }
        let data = glb(points: 30, accessors: [positions(30), positions(30)], primitives: prims)
        let m = try GLTF.parse(data, budgets: budgets(vertices: 30, indices: 30))
        XCTAssertNil(m.partialReason)
        XCTAssertEqual(m.triangleCount, 400)
        XCTAssertEqual(try GLTF.parse(data).triangleCount, 400)
        XCTAssertEqual(try GLTF.parse(data, budgets: budgets(vertices: 29, indices: 30)).partialReason, .tooLarge)
        XCTAssertEqual(try GLTF.parse(data, budgets: budgets(vertices: 30, indices: 29)).partialReason, .tooLarge)
    }

    func testGLTFStopsAtTheTotalOfAllPrimitives() throws {
        // Overlapping accessors: each starts one corner later.
        let data = glb(points: 40, accessors: (0..<10).map { positions(30, offset: $0 * 12) }, primitives: (0..<10).map { "{\"attributes\": {\"POSITION\": \($0)}}" })
        XCTAssertEqual(try GLTF.parse(data).triangleCount, 100)
        XCTAssertNil(try GLTF.parse(data, budgets: budgets(vertices: 300, indices: 30)).partialReason, "the same corner order is built once")
        for b in [budgets(vertices: 119), budgets(built: 39), budgets(placed: 39), budgets(instances: 4)] {
            let m = try GLTF.parse(data, budgets: b)
            XCTAssertEqual(m.triangleCount, 30, "three primitives fit")
            XCTAssertEqual(m.partialReason, .tooLarge)
            XCTAssertEqual(m.notes, [PartialReason.tooLarge.note])
        }
    }

    func testGLTFCountsEveryNode() throws {
        let data = glb(points: 30, accessors: [positions(30)], primitives: ["{\"attributes\": {\"POSITION\": 0}}"], nodes: 10)
        XCTAssertNil(try GLTF.parse(data, budgets: budgets(vertices: 30, placed: 100, instances: 20)).partialReason)
        let some = try GLTF.parse(data, budgets: budgets(vertices: 30, placed: 99))
        XCTAssertEqual(some.triangleCount, 90)
        XCTAssertEqual(some.partialReason, .tooLarge)
    }

    func testGLTFBudgetFollowsTheSizeOfTheBuffers() {
        XCTAssertLessThan(GLTF.Budgets(bufferBytes: 1_000_000).vertices.left, 3_000_000)
        XCTAssertEqual(GLTF.Budgets(bufferBytes: 1 << 30).vertices.left, 2 * MeshLimits.maxVertices)
        XCTAssertEqual(GLTF.Budgets(bufferBytes: 1 << 30).indices.left, 6 * MeshLimits.maxTriangles)
        // Tight float positions, each used once, always fit.
        for mb in [1, 10, 100, 270] { XCTAssertGreaterThanOrEqual(GLTF.Budgets(bufferBytes: mb << 20).vertices.left, (mb << 20) / 12) }
    }

    func testMergedPartsKeepUsedVerticesOnly() throws {
        // 20 primitives with one triangle each out of the same 3000 corners.
        var accessors: [String] = [positions(3000)]
        var indices: [UInt16] = []
        for i in 0..<20 {
            accessors.append("{\"bufferView\": 1, \"byteOffset\": \(i * 6), \"componentType\": 5123, \"count\": 3, \"type\": \"SCALAR\"}")
            indices += [UInt16(i * 100 + 2), UInt16(i * 100), UInt16(i * 100 + 1)]
        }
        let data = glb(points: 3000, indices: indices, accessors: accessors, primitives: (1...20).map { "{\"attributes\": {\"POSITION\": 0}, \"indices\": \($0)}" })
        let m = try GLTF.parse(data)
        let mesh = try XCTUnwrap(m.parts.first?.mesh)
        XCTAssertEqual(mesh.triangleCount, 20)
        XCTAssertEqual(mesh.vertexCount, 60)
        var corners: [Float] = []
        mesh.forEachTriangle { a, b, c, _ in corners += [a.x, b.x, c.x] }
        XCTAssertEqual(corners, indices.map(Float.init), "same triangles in the same order")
    }

    func testCompactedMesh() {
        let full = TriangleMesh(positions: (0..<30).map(Float.init), indices: [9, 1, 4, 4, 1, 12], colorIndex: 3)
        let small = full.compacted()
        XCTAssertEqual(small.positions, [3, 4, 5, 12, 13, 14, 27, 28, 29])
        XCTAssertEqual(small.indices, [2, 0, 1, 1, 0, 3], "a corner outside the list stays outside")
        XCTAssertEqual(small.colorIndex, 3)
        let used = TriangleMesh(positions: (0..<18).map(Float.init), indices: [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(used.compacted().positions, used.positions)
    }

    // MARK: STEP

    func testSTEPDecodesLongStrings() {
        XCTAssertEqual(STEP.decodeString("a\\X2\\00FC0130\\X0\\b \\X\\E9 \\\\"), "aüİb é \\")
        XCTAssertEqual(STEP.decodeString("\\X2\\D83DDE00zzzz0041004\\X0\\"), "😀A", "groups of four; the rest is ignored")
        XCTAssertEqual(STEP.decodeString("\\X2\\004\\X0\\-"), "-")
        XCTAssertEqual(STEP.decodeString("\\X2\\" + String(repeating: "0041", count: 60_000) + "\\X0\\"), String(repeating: "A", count: 60_000))
    }

    // MARK: 3MF

    func testThreeMFCountsTheVerticesOfAllObjects() throws {
        let object = { (id: Int) in """
            <object id="\(id)"><mesh><vertices><vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="1" z="\(id)"/></vertices>\
            <triangles><triangle v1="0" v2="1" v3="2"/></triangles></mesh></object>
            """ }
        let xml = "<model unit=\"millimeter\"><resources>\((1...4).map(object).joined())</resources><build>\((1...4).map { "<item objectid=\"\($0)\"/>" }.joined())</build></model>"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("print3d-\(UUID().uuidString).3mf")
        try FixtureFactory.zip([.init(name: "3D/3dmodel.model", data: Data(xml.utf8))]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var options = ThreeMF.Options()
        options.maxVertices = 12
        let all = try ThreeMF.load(url: url, options: options).model
        XCTAssertEqual(all.triangleCount, 4)
        XCTAssertNil(all.partialReason)
        options.maxVertices = 11
        XCTAssertEqual(try ThreeMF.load(url: url, options: options).model.partialReason, .tooLarge)
    }

    func testThreeMFTriesAFewPicturesOnly() throws {
        let pictures = (0..<200).map { FixtureFactory.ZipItem(name: "Metadata/p\($0).png", data: Data([UInt8($0)])) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("print3d-\(UUID().uuidString).3mf")
        try FixtureFactory.zip(pictures + [.init(name: "Metadata/plate_1.png", data: Data([1]))]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let names = ThreeMF.thumbnailCandidates(zip: try ThreeMF.openZip(url))
        XCTAssertEqual(names, ["Metadata/plate_1.png"] + (0..<(ThreeMF.maxThumbnailCandidates - 1)).map { "Metadata/p\($0).png" })
    }

    // MARK: DXF

    private func dxf(_ entities: String, blocks: String = "") -> Data {
        Data("0\nSECTION\n2\nBLOCKS\n\(blocks)0\nENDSEC\n0\nSECTION\n2\nENTITIES\n\(entities)0\nENDSEC\n0\nEOF\n".utf8)
    }
    private func line(_ x: Int) -> String { "0\nLINE\n8\nL\(x % 2)\n10\n\(x)\n20\n0\n11\n\(x)\n21\n5\n" }

    func testDXFStopsAtTheSegmentTotal() throws {
        let lines = dxf((0..<10).map(line).joined())
        XCTAssertNil(try DXF.parse(lines, segments: 10, entities: 10).partialReason)
        let nine = try DXF.parse(lines, segments: 9, entities: 10)
        XCTAssertEqual(nine.strokes.count, 9)
        XCTAssertEqual(nine.partialReason, .tooLarge)
        XCTAssertEqual(nine.notes, [PartialReason.tooLarge.note])
    }

    func testDXFStopsAtTheEntityTotal() throws {
        let lines = dxf((0..<10).map(line).joined())
        let seven = try DXF.parse(lines, segments: 100, entities: 7)
        XCTAssertEqual(seven.strokes.count, 7)
        XCTAssertEqual(seven.partialReason, .tooLarge)
        let block = "0\nBLOCK\n2\nB\n10\n0\n20\n0\n" + (0..<5).map(line).joined() + "0\nENDBLK\n"
        let insert = "0\nINSERT\n2\nB\n10\n100\n20\n0\n"
        XCTAssertNil(try DXF.parse(dxf(insert, blocks: block), segments: 100, entities: 6).partialReason)
        XCTAssertEqual(try DXF.parse(dxf(insert, blocks: block), segments: 100, entities: 5).partialReason, .tooLarge, "blocks count too")
    }

    func testDXFCurvesAreCutBeforeTheyAreExpanded() throws {
        // Every edge is an arc of up to 64 segments.
        let vertices = (0..<100).map { "10\n\($0)\n20\n\($0 % 2)\n42\n9\n" }.joined()
        let entity = "0\nLWPOLYLINE\n8\n0\n90\n100\n70\n0\n" + vertices
        let whole = try DXF.parse(dxf(entity))
        XCTAssertNil(whole.partialReason)
        let count = try XCTUnwrap(whole.strokes.first).points.count
        XCTAssertGreaterThan(count, 99 * 50)
        let exact = try DXF.parse(dxf(entity), segments: count - 1, entities: 1)
        XCTAssertEqual(exact.strokes.first?.points.count, count)
        XCTAssertNil(exact.partialReason)
        let cut = try DXF.parse(dxf(entity), segments: 500, entities: 1)
        XCTAssertEqual(cut.strokes.map(\.points.count), [501])
        XCTAssertEqual(Array(cut.strokes[0].points), Array(whole.strokes[0].points.prefix(501)))
        XCTAssertEqual(cut.partialReason, .tooLarge)
        let points = DXF.bulgePolyline((0..<100).map { (CGPoint(x: $0, y: $0 % 2), 9) }, closed: false, limit: 200)
        XCTAssertLessThan(points.count, 200 + 64)
    }

    func testDXFBlocksAndLabelsShareTheTotal() throws {
        let block = "0\nBLOCK\n2\nB\n10\n0\n20\n0\n" + line(1) + "0\nTEXT\n10\n0\n20\n0\n40\n1\n1\nabc\n0\nATTDEF\n10\n0\n20\n0\n40\n1\n1\nno\n0\nENDBLK\n"
        let inserts = (0..<10).map { "0\nINSERT\n2\nB\n10\n\($0 * 10)\n20\n0\n" }.joined()
        let all = try DXF.parse(dxf(inserts, blocks: block))
        XCTAssertEqual([all.strokes.count, all.labels.count], [10, 10])
        XCTAssertEqual(all.labels.map(\.position.x), (0..<10).map { CGFloat($0 * 10) })
        let some = try DXF.parse(dxf(inserts, blocks: block), segments: 25, entities: 100)     // 5 for each insert
        XCTAssertEqual([some.strokes.count, some.labels.count], [5, 5])
        XCTAssertEqual(some.partialReason, .tooLarge)
    }

    func testDXFPolylineVerticesAndLastEntity() throws {
        // Old-style polyline whose vertices are entities of their own; the file ends without ENDSEC.
        let vertex = { (x: Int, y: Int) in "0\nVERTEX\n8\n0\n10\n\(x)\n20\n\(y)\n" }
        let text = "0\nSECTION\n2\nENTITIES\n0\nPOLYLINE\n8\n0\n70\n1\n" + vertex(0, 0) + vertex(4, 0) + vertex(4, 3) + "0\nSEQEND\n" + line(7).dropLast()
        let d = try DXF.parse(Data(text.utf8))
        XCTAssertEqual(d.strokes.count, 2)
        XCTAssertEqual(Array(d.strokes[0].points), [CGPoint(x: 0, y: 0), CGPoint(x: 4, y: 0), CGPoint(x: 4, y: 3), CGPoint(x: 0, y: 0)])
        XCTAssertTrue(d.strokes[0].closed)
        XCTAssertEqual(Array(d.strokes[1].points), [CGPoint(x: 7, y: 0), CGPoint(x: 7, y: 5)])
    }

    func testDXFLongTextIsCut() throws {
        let long = String(repeating: "a", count: DXF.maxTextBytes)
        for (n, expected) in [(1, DXF.maxTextBytes), (3, DXF.maxTextBytes)] {
            let d = try DXF.parse(dxf("0\nMTEXT\n10\n0\n20\n0\n40\n1\n" + Array(repeating: "3\n\(long)\n", count: n).joined() + "1\nend\n"))
            XCTAssertEqual(d.labels.first?.text.count, expected)
        }
    }

    func testLongDrawingsAreDrawnInPieces() throws {
        func image(_ d: VectorDrawing, linePixels: CGFloat = .infinity) throws -> [UInt8] {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            d.draw(in: ctx, rect: CGRect(x: 0, y: 0, width: 64, height: 64), foreground: CGColor(gray: 0, alpha: 1), lightBackground: true, linePixels: linePixels)
            return Array(UnsafeRawBufferPointer(start: try XCTUnwrap(ctx.data), count: 64 * 256))
        }
        // A square drawn again and again, as one closed line longer than a piece; then the plain square.
        let square = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        var long = VectorDrawing(format: "T"), short = VectorDrawing(format: "T")
        long.add((0..<(VectorDrawing.batchPoints + 7)).map { square[$0 % 4] } + [square[3]], closed: true, ink: .foreground)
        short.add(square, closed: true, ink: .foreground)
        let a = try image(long), b = try image(short)
        XCTAssertTrue(b.contains { $0 == 255 })
        // Corners and pixel edges may differ by the overlap of two pieces; no side is missing.
        let covered = (0..<4096).filter { b[$0 * 4 + 3] > 128 }
        XCTAssertGreaterThan(covered.count, 100)
        XCTAssertTrue(covered.allSatisfy { a[$0 * 4 + 3] > 128 })
        XCTAssertTrue((0..<4096).allSatisfy { b[$0 * 4 + 3] > 0 || a[$0 * 4 + 3] == 0 }, "nothing is drawn elsewhere")
        // Four sides of 64 pixels: one limit is never reached, the other one after two sides.
        XCTAssertEqual(try image(short, linePixels: 257), b)
        let half = try image(short, linePixels: 100)
        XCTAssertTrue(half.contains { $0 == 255 })
        XCTAssertNotEqual(half, b)
    }

    func testOnlyVisibleLinesCount() throws {
        // Zoomed in, most of a drawing lies outside the picture and must not use up the limit.
        var d = VectorDrawing(format: "T")
        d.add([CGPoint(x: 0, y: 0), CGPoint(x: CGFloat.nan, y: 1), CGPoint(x: 1, y: CGFloat.infinity)], ink: .colour(.white))
        for i in 0..<100 { d.add([CGPoint(x: -1000, y: 1000 + i), CGPoint(x: 1000, y: 1000 + i)], ink: .foreground) }
        d.add([CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5)], ink: .foreground)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        d.draw(in: ctx, rect: CGRect(x: 0, y: 0, width: 64, height: 64), foreground: CGColor(gray: 0, alpha: 1), lightBackground: true,
               viewBox: CGRect(x: 0, y: 0, width: 10, height: 10), linePixels: 64)
        let pixels = UnsafeRawBufferPointer(start: try XCTUnwrap(ctx.data), count: 64 * 256)
        XCTAssertGreaterThan((0..<4096).filter { pixels[$0 * 4 + 3] > 0 }.count, 60)
    }

    func testHPGLCountsCirclesAndLabels() throws {
        let plot = Data(("IN;SP1;" + String(repeating: "PU10,10;CI5;", count: 10) + "PU0,0;LBabc\u{3};PD9,9;").utf8)
        let all = try HPGL.parse(plot)
        XCTAssertNil(all.partialReason)
        XCTAssertEqual([all.strokes.count, all.labels.count], [11, 1])
        let some = try HPGL.parse(plot, points: 200)       // 61 points for each circle
        XCTAssertEqual([some.strokes.count, some.labels.count], [4, 0])
        XCTAssertEqual(some.partialReason, .tooLarge)
    }

    func testHPGLCountsAStrokeWhileItGrows() throws {
        let plot = Data(("IN;SP1;PU0,0;PD10,10;" + String(repeating: "AA0,0,360;", count: 50)).utf8)      // 72 points for each arc
        XCTAssertEqual(try HPGL.parse(plot).strokes.first?.points.count, 2 + 50 * 72)
        let some = try HPGL.parse(plot, points: 200)
        XCTAssertEqual(some.strokes.map(\.points.count), [2 + 3 * 72])
        XCTAssertEqual(some.partialReason, .tooLarge)
    }

    func testStrokesKeepTheirValues() {
        var d = VectorDrawing(format: "T")
        d.add([CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)], ink: .foreground)
        d.add([CGPoint(x: 5, y: 6)], ink: .colour(.white), width: 2)
        d.add([.zero, CGPoint(x: 1, y: 0)], ink: .foreground, filled: true)       // too few corners for an area
        d.add([.zero, CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)], closed: true, ink: .foreground, filled: true)
        XCTAssertEqual(d.strokes.map { Array($0.points).count }, [2, 1, 3])
        XCTAssertEqual(d.strokes.map(\.ink), [.foreground, .colour(.white), .foreground])
        XCTAssertEqual(d.strokes.map(\.width), [0, 2, 0])
        XCTAssertEqual(d.strokes.map(\.closed), [false, false, true])
        XCTAssertEqual(d.strokes.map(\.filled), [false, false, true])
        XCTAssertEqual(d.segmentCount, 4)
    }

    // MARK: Binary G-code

    private func bgcode(_ blocks: [(type: Int, params: [Int], data: Data)]) -> Data {
        var out = Data("GCDE".utf8)
        func le(_ v: Int, _ bytes: Int) { for k in 0..<bytes { out.append(UInt8((v >> (8 * k)) & 0xFF)) } }
        le(1, 4); le(0, 2)
        for b in blocks {
            let packed = Data([0x78, 0x9C]) + Inflate.deflate(b.data) + Data([0, 0, 0, 0])
            le(b.type, 2); le(1, 2); le(b.data.count, 4); le(packed.count, 4)
            for p in b.params { le(p, 2) }
            out.append(packed)
        }
        return out
    }

    func testBGCodeKeepsTheLargestThumbnailsThatFit() throws {
        func picture(_ side: Int, _ bytes: Int) -> (type: Int, params: [Int], data: Data) { (5, [2, side, side], Data(repeating: UInt8(side), count: bytes)) }
        let data = bgcode([picture(16, 100), picture(220, 1000), picture(64, 400), picture(200, 5000)])
        let all = try BGCode.parse(data)
        XCTAssertEqual(all.thumbnails.map(\.width), [16, 220, 64, 200], "file order")
        XCTAssertEqual(all.thumbnails.map(\.data.count), [100, 1000, 400, 5000])
        XCTAssertEqual(all.metadata.thumbnails, all.thumbnails)
        let some = try BGCode.parse(data, metadataBytes: 0, thumbnailBytes: 1400)
        XCTAssertEqual(some.thumbnails.map(\.width), [220, 64], "a picture that does not fit is left out, smaller ones follow")
        let many = try BGCode.parse(bgcode((1...40).map { picture($0, 10) }))
        XCTAssertEqual(many.thumbnails.map(\.width), Array(25...40))
    }

    func testBGCodeMetadataHasATotal() throws {
        let filler = String(repeating: "x", count: 5000)
        let data = bgcode([(3, [0], Data("printer_model=MK4\r\n\nno value\nnozzle_diameter=0.4".utf8)), (2, [0], Data("notes=\(filler)\n".utf8)), (4, [0], Data("filament_type=PETG\n".utf8))])
        let all = try BGCode.parse(data)
        XCTAssertEqual([all.metadata.printer, all.metadata.nozzle, all.metadata.filamentTypes.first], ["MK4", "0.4", "PETG"])
        XCTAssertEqual(all.metadata.values["notes"]?.count, 5000)
        let some = try BGCode.parse(data, metadataBytes: 100, thumbnailBytes: 0)
        XCTAssertEqual([some.metadata.printer, some.metadata.filamentTypes.first], ["MK4", "PETG"], "blocks that fit are read")
        XCTAssertNil(some.metadata.values["notes"])
        XCTAssertEqual(some.blocks.count, 3)
    }

    func testBGCodeSkipsOversizedGCodeBlocks() throws {
        let moves = Data("G90\nM83\nG1 X0 Y0 Z0.2\nG1 X10 Y0 E1\nG1 X10 Y10 E1\n".utf8)
        let data = bgcode([(1, [0], moves), (1, [0], Data("G1 X0 Y10 E1\n".utf8))])
        var doc = try BGCode.parse(data)
        XCTAssertEqual(BGCode.toolpath(doc, data: data, minStep: 0.1, deadline: .none)?.extrusionMoves, 3)
        doc.blocks[1].uncompressedSize = BGCode.maxGCodeBlock + 1
        let some = try XCTUnwrap(BGCode.toolpath(doc, data: data, minStep: 0.1, deadline: .none))
        XCTAssertEqual(some.extrusionMoves, 2)
        XCTAssertTrue(some.partial)
    }
}
