import AppKit
import Core
import RenderKit
import SceneKit
import XCTest
@testable import Print3D

/// Budgets: median of at least 5 warm runs, whole thumbnail hook including drawing.
/// Budgets are asserted in optimised builds, which is what ships:
///   swift test -c release -Xswiftc -enable-testing --filter Print3DTests.PerfTests
/// Debug runs only print the numbers (unoptimised Swift is 10-50x slower in byte loops).
final class PerfTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("print3d-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private static var optimised: Bool {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }

    private func measure(_ label: String, budget ms: Double, runs: Int = 7, file: String, data: () throws -> Data) throws {
        if !Self.optimised { throw XCTSkip("budgets are measured in release builds") }
        let url = dir.appendingPathComponent(file)
        try autoreleasepool { try data().write(to: url) }
        var times: [Double] = []
        for i in 0..<(runs + 1) { // the first run warms the file cache and Metal pipelines
            try autoreleasepool {
                let t = DispatchTime.now().uptimeNanoseconds
                let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil)
                let d = try XCTUnwrap(try Print3DThumbnails.drawing(for: input), label)
                let ctx = try XCTUnwrap(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.scaleBy(x: 2, y: 2)
                XCTAssertTrue(d.draw(ctx))
                let took = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
                if i > 0 { times.append(took) } else { print("print3d perf first \(label): \(String(format: "%.1f", took)) ms") }
            }
        }
        times.sort()
        let median = times[times.count / 2]
        print("print3d perf \(label): median \(String(format: "%.1f", median)) ms, max \(String(format: "%.1f", times.last!)) ms, budget \(Int(ms)) ms")
        XCTAssertLessThanOrEqual(median, ms, label)
    }

    func testThreeMFEmbeddedThumbnail() throws {
        try measure("3MF embedded thumbnail", budget: 80, file: "a.3mf") {
            // A large model behind the thumbnail: it must not be touched.
            FixtureFactory.zip([.init(name: "_rels/.rels", data: FixtureFactory.rels),
                                .init(name: "3D/3dmodel.model", data: Data(repeating: 0x20, count: 40 << 20), deflate: false),
                                .init(name: "Metadata/plate_1.png", data: FixtureFactory.png(512, 512, noisy: true), deflate: false)])
        }
    }

    func testThreeMFRendered500kTriangles() throws {
        try measure("3MF rendered 500k triangles", budget: 400, file: "b.3mf") { Self.threeMF(cols: 500, rows: 500) }
    }

    func testGCodeEmbeddedThumbnail() throws {
        try measure("G-code embedded thumbnail", budget: 50, file: "a.gcode") {
            let png = FixtureFactory.png(300, 300, noisy: true)
            return Data(FixtureFactory.gcodeText(thumbnails: [("thumbnail", FixtureFactory.png(48, 48), 48), ("thumbnail", png, 300)], layers: 4000).utf8)
        }
    }

    func testGCode200MBTopView() throws {
        try measure("G-code 200 MB top view", budget: 1000, runs: 5, file: "big.gcode") { Self.bigGCode(megabytes: 200) }
    }

    /// 210 mm infill lines in 60 MB of text: 3.6 s before the top view had a budget.
    func testGCodeLongInfillTopView() throws {
        try measure("G-code 60 MB long infill", budget: 1300, runs: 5, file: "long.gcode") { Self.longInfill(megabytes: 60) }
    }

    func testUpperCaseSTL50MB() throws {
        try measure("ASCII STL 50 MB in capitals", budget: 1300, runs: 5, file: "caps.stl") {
            var out = Data("SOLID X\n".utf8)
            for t in FixtureFactory.surface(600, 320) {
                out.append(Data("FACET NORMAL 0 0 1\nOUTER LOOP\n".utf8))
                for v in [t.0, t.1, t.2] { out.append(Data("VERTEX \(v.x) \(v.y) \(v.z)\n".utf8)) }
                out.append(Data("ENDLOOP\nENDFACET\n".utf8))
            }
            return out + Data("ENDSOLID X\n".utf8)
        }
    }

    /// 400,000 triangles that all fill the picture: hidden surfaces cost time too.
    func testStackedTriangles() throws {
        try measure("STL 400k stacked triangles", budget: 1000, runs: 5, file: "stack.stl") {
            FixtureFactory.stlBinary((0..<400_000).map { k in let z = Float(k) * 1e-5; return (SIMD3(0, 0, z), SIMD3(100, 0, z), SIMD3(50, 90, z)) })
        }
    }

    // MARK: Memory

    /// Budget: phys_footprint up to 150 MB for typical files and 600 MB for the worst ones, as
    /// thumbnail and as preview (parsing and first image). Every file gets a fresh process: freed memory
    /// that the allocator keeps would hide what the next file needs.
    func testMemoryStaysWithinThePlan() throws {
        if !Self.optimised { throw XCTSkip("memory is measured in release builds") }
        let typical = Limits.typicalMemoryMB, worst = Limits.worstCaseMemoryMB
        func write(_ name: String, _ data: () throws -> Data) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try autoreleasepool { try data().write(to: url) }
            return url
        }
        func check(_ label: String, _ url: URL, _ limit: Int) throws {
            // SceneKit alone takes about 430 MB, so the turning view is held to the worst-case limit only.
            let live = limit == worst && url.pathExtension != "gcode" && url.pathExtension != "ufp"
            for mode in ["thumbnail", "preview"] + (live ? ["live"] : []) {
                let child = Process(), pipe = Pipe()
                child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]) // xctest
                child.arguments = ["-XCTest", "Print3DTests.PerfTests/testOneFile", Bundle(for: Self.self).bundlePath]
                child.environment = ProcessInfo.processInfo.environment.merging(["DIKIZ_P3D_FILE": url.path, "DIKIZ_P3D_MODE": mode]) { $1 }
                child.standardOutput = pipe
                child.standardError = FileHandle.nullDevice
                try child.run()
                let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                child.waitUntilExit()
                XCTAssertEqual(child.terminationStatus, 0, "\(label) \(mode)")
                let line = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("print3d file") }, "\(label) \(mode)")
                let peak = try XCTUnwrap(line.components(separatedBy: "peak ").last?.split(separator: " ").first.flatMap { Int($0) }, String(line))
                print("print3d memory \(label): \(line.dropFirst("print3d file ".count)), limit \(limit) MB")
                XCTAssertLessThanOrEqual(peak, limit, "\(label) \(mode)")
                XCTAssertGreaterThan(peak, 5, "\(label) \(mode): not a footprint")
            }
            try FileManager.default.removeItem(at: url)
        }
        try check("STL 200k triangles", try write("s.stl") { FixtureFactory.stlBinary(FixtureFactory.surface(400, 250)) }, typical)
        try check("3MF 200k triangles", try write("s.3mf") { Self.threeMF(cols: 400, rows: 250) }, typical)
        try check("G-code 20 MB", try write("s.gcode") { Self.bigGCode(megabytes: 20) }, typical)
        try check("STL 6M triangles", try write("l.stl") { Self.largeSTL(triangles: 6_000_000) }, worst)
        try check("3MF 2M triangles", try write("l.3mf") { Self.threeMF(cols: 1000, rows: 1000) }, worst)
        try check("OBJ 3M triangles", try write("l.obj") { Self.largeOBJ(cols: 1500, rows: 1000) }, worst)
        try check("G-code 200 MB", try write("l.gcode") { Self.bigGCode(megabytes: 200) }, worst)
        try check("UFP with 200 MB G-code", try write("l.ufp") {
            FixtureFactory.zip([.init(name: "3D/model.gcode", data: Self.bigGCode(megabytes: 200))])
        }, worst)
    }

    /// One local file in a process of its own: peak footprint, time and nothing else (no names).
    ///   DIKIZ_P3D_FILE=<path> DIKIZ_P3D_MODE=thumbnail|preview|live swift test ... --filter testOneFile
    func testOneFile() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["DIKIZ_P3D_FILE"], let mode = env["DIKIZ_P3D_MODE"] else { throw XCTSkip("no DIKIZ_P3D_FILE") }
        let url = URL(fileURLWithPath: path), t = DispatchTime.now().uptimeNanoseconds
        let start = Self.footprint().now
        try autoreleasepool { try Self.show(url, preview: mode != "thumbnail", live: mode == "live") }
        let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        print("print3d file .\(url.pathExtension.lowercased()) \(size >> 20) MB \(mode): \(Int(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)) ms, start \(Int(start)) MB, peak \(Int(Self.footprint().peak)) MB")
    }

    /// What an extension does with a file up to its first image; `live` adds the first frame after a click.
    private static func show(_ url: URL, preview: Bool, live: Bool = false) throws {
        if !preview {
            let d = try XCTUnwrap(try Print3DThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 512, height: 512), scale: 2, contentType: nil)))
            XCTAssertNotNil(ThumbnailCanvas.png(of: d, scale: 1))
            return
        }
        let kind = try XCTUnwrap(Print3DKind.detect(url: url))
        let content = try Print3DPreview.load(kind: kind, url: url, deadline: Deadline(seconds: Limits.previewFirstContentBudget * 0.6))
        guard case .model(let model, _) = content, !model.isEmpty else { return }
        var request = RenderRequest(model: model, plate: model.plateCount > 1 ? 1 : nil, pixelSize: CGSize(width: 1200, height: 1000))
        request.fullBed = true
        let t = DispatchTime.now().uptimeNanoseconds
        let image = try XCTUnwrap(SoftwareRenderer().render(request))
        print("print3d still image: \(model.drawnTriangleCount) triangles in \(Int(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)) ms")
        if let keep = ProcessInfo.processInfo.environment["DIKIZ_P3D_KEEP"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: keep).appendingPathComponent("still-\(model.drawnTriangleCount).png"))
        }
        if live {
            let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
            let (scene, camera) = try XCTUnwrap(SceneBuilder.scene(request, device: device))
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = scene
            renderer.pointOfView = camera
            _ = renderer.snapshot(atTime: 0, with: request.pixelSize, antialiasingMode: .multisampling4X)
        }
    }

    /// Footprint of this process in MB, now and at its highest.
    private static func footprint() -> (now: Double, peak: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return ok == KERN_SUCCESS ? (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576) : (0, 0)
    }

    private static func height(_ x: Float, _ y: Float) -> Float { 20 + 12 * sin(x / 12) * cos(y / 15) }

    static func threeMF(cols: Int, rows: Int) -> Data {
        var xml = "<object id=\"1\" name=\"s\" type=\"model\"><mesh><vertices>\n"
        for r in 0...rows { for c in 0...cols {
            let x = Float(c) * 0.3, y = Float(r) * 0.3
            xml += "<vertex x=\"\(x)\" y=\"\(y)\" z=\"\(height(x, y))\"/>\n"
        } }
        xml += "</vertices><triangles>\n"
        for r in 0..<rows { for c in 0..<cols {
            let a = r * (cols + 1) + c, b = a + 1, d = a + cols + 1, e = d + 1
            xml += "<triangle v1=\"\(a)\" v2=\"\(b)\" v3=\"\(e)\"/>\n<triangle v1=\"\(a)\" v2=\"\(e)\" v3=\"\(d)\"/>\n"
        } }
        xml += "</triangles></mesh></object>"
        return FixtureFactory.zip([.init(name: "_rels/.rels", data: FixtureFactory.rels),
                                   .init(name: "3D/3dmodel.model", data: FixtureFactory.modelXML(objects: xml, build: "<item objectid=\"1\"/>"))])
    }

    /// Repeats a 200k-triangle surface side by side without building a list of all triangles.
    private static func largeSTL(triangles: Int) -> Data {
        let tile = FixtureFactory.surface(400, 250)
        var out = FixtureFactory.stlBinary(tile)
        out.reserveCapacity(84 + triangles * 50)
        for k in 1..<(triangles / tile.count) {
            let offset = SIMD3<Float>(Float(k % 6) * 150, Float(k / 6) * 150, 0)
            out.append(FixtureFactory.stlBinary(tile.map { ($0.0 + offset, $0.1 + offset, $0.2 + offset) }).dropFirst(84))
        }
        let n = UInt32(out.count - 84) / 50
        withUnsafeBytes(of: n.littleEndian) { out.replaceSubrange(80..<84, with: $0) }
        return out
    }

    private static func largeOBJ(cols: Int, rows: Int) -> Data {
        var out = Data()
        for r in 0...rows { for c in 0...cols { let x = Float(c) * 0.3, y = Float(r) * 0.3; out.append(Data("v \(x) \(height(x, y)) \(y)\n".utf8)) } }
        for r in 0..<rows { for c in 0..<cols { let a = r * (cols + 1) + c + 1; out.append(Data("f \(a)//1 \(a + 1)//1 \(a + cols + 2)//1 \(a + cols + 1)//1\n".utf8)) } }
        return out
    }

    static func longInfill(megabytes: Int) -> Data {
        var pair = ""
        for l in 0..<2 {
            pair += ";TYPE:Sparse infill\n"
            for k in 0..<500 {
                let a = Double(k) * 0.42, b = k % 2 == 0 ? 210.0 : 0.0
                pair += l == 0 ? String(format: "G1 X%.3f Y%.3f E0.01\nG1 X%.3f Y%.3f E8.1\n", a, 210 - b, a, b) : String(format: "G1 X%.3f Y%.3f E0.01\nG1 X%.3f Y%.3f E8.1\n", 210 - b, a, b, a)
            }
        }
        var out = Data("; generated by OrcaSlicer 2.1.1\nG90\nM83\n".utf8), layer = 0
        while out.count < megabytes << 20 {
            layer += 1
            out.append(Data(String(format: ";LAYER_CHANGE\nG1 Z%.2f F9000\n", Double(layer) * 0.2).utf8))
            out.append(Data(pair.utf8))
        }
        return out
    }

    func testSTL1_3MTriangles() throws {
        try measure("STL 1.3M triangles", budget: 500, file: "a.stl") { FixtureFactory.stlBinary(FixtureFactory.surface(1000, 650)) }
    }

    /// Dense print without thumbnails: short moves on circular walls plus zigzag infill.
    static func bigGCode(megabytes: Int) -> Data {
        var out = Data("; generated by OrcaSlicer 2.1.1\nG90\nM83\nG21\n".utf8)
        out.reserveCapacity(megabytes << 20)
        var layer = 0
        var template = [String]()
        for ring in 0..<6 {
            template.append(";TYPE:\(ring == 0 ? "Outer wall" : "Inner wall")")
            let r = 60.0 - Double(ring) * 0.45
            for k in 0...720 {
                let a = Double(k) / 720 * 2 * .pi
                template.append(String(format: "G1 X%.3f Y%.3f E%.5f", 110 + r * cos(a), 110 + r * sin(a), 0.01743))
            }
        }
        template.append(";TYPE:Sparse infill")
        for k in stride(from: -50.0, through: 50.0, by: 1.5) {
            template.append(String(format: "G1 X%.3f Y%.3f F12000", 110 + k, 80.0))
            template.append(String(format: "G1 X%.3f Y%.3f E%.5f", 110 + k, 140.0, 1.8))
        }
        let body = Data((template.joined(separator: "\n") + "\n").utf8)
        while out.count < megabytes << 20 {
            layer += 1
            out.append(Data(String(format: ";LAYER_CHANGE\nG1 Z%.2f F9000\n", Double(layer) * 0.1).utf8))
            out.append(body)
        }
        return out
    }
}
