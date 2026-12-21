import CoreGraphics
import Foundation
import simd

/// CPU renderer for every still image (thumbnails and the first view of a preview). The first frame
/// of any GPU renderer costs 250 MB (bare Metal) to 430 MB (SceneKit) of footprint in the extension
/// process, whatever the model; this one needs a few megabytes and a few milliseconds.
///
/// Flat shading with the lights of `SceneBuilder.scene`, 2×2 samples per pixel, z-buffer. The image is
/// split into horizontal bands that are drawn in parallel, each with its own small sample buffer.
public final class SoftwareRenderer: MeshRenderer {
    public init() {}

    private static let samples = 2
    /// Samples drawn per image, hidden ones included (a few tenths of a second on all cores). Normal
    /// models need a twentieth of it. Thousands of screen-filling triangles on top of each other get a
    /// smaller image instead of a long wait.
    static let maxFill = 1e9
    /// Triangles handled as one unit: skipped as a whole when none of them touches a band.
    private static let batchSize = 1 << 15

    private struct Batch { var part: Int; var first: Int; var count: Int; var flat: Int }
    /// Screen position: x and y in samples, z = 1 / distance (linear on screen, larger = nearer).
    private typealias Vertex = SIMD3<Float>
    private struct Shape { var a, b, c: Vertex; var colour: UInt32 }

    /// The image can be smaller than requested (see `maxFill`); callers scale it into their rectangle.
    public func render(_ request: RenderRequest) -> CGImage? {
        guard request.pixelSize.width >= 1, request.pixelSize.height >= 1 else { return nil }
        let width = Int(min(request.pixelSize.width, 4096)), height = Int(min(request.pixelSize.height, 4096))
        let view = View(request, width: width * Self.samples, height: height * Self.samples)
        let up = request.model.upAxis
        let meshes = request.model.parts(onPlate: request.plate).map(\.mesh).filter { !$0.isEmpty }
        let palette = request.model.palette.map { SceneBuilder.linear(SceneBuilder.displayColour($0)) }.map { SIMD3($0.r, $0.g, $0.b) }
        let fallback = SceneBuilder.linear(.model)
        let shapes = Self.grid(request, view)

        let bandPixels = max(16, (height + 127) / 128)
        let bands = (height + bandPixels - 1) / bandPixels
        let bandSamples = Float(bandPixels * Self.samples)

        // Which bands does each triangle touch?
        var batches: [Batch] = []
        var total = 0
        for (p, mesh) in meshes.enumerated() {
            let n = mesh.triangleCount
            for first in stride(from: 0, to: n, by: Self.batchSize) {
                batches.append(Batch(part: p, first: first, count: min(Self.batchSize, n - first), flat: total + first))
            }
            total += n
        }
        let ranges = UnsafeMutablePointer<SIMD2<UInt8>>.allocate(capacity: max(total, 1))
        defer { ranges.deallocate() }
        let batchRanges = UnsafeMutablePointer<SIMD2<UInt8>>.allocate(capacity: max(batches.count, 1))
        defer { batchRanges.deallocate() }
        let batchFill = UnsafeMutablePointer<Double>.allocate(capacity: max(batches.count, 1))
        defer { batchFill.deallocate() }
        let screenRows = Float(height * Self.samples)
        DispatchQueue.concurrentPerform(iterations: batches.count) { i in
            let batch = batches[i]
            var whole = SIMD2<UInt8>(255, 0)
            var fill: Float = 0 // in rows; an upper bound through the widest row
            meshes[batch.part].withCorners { corner in
                for t in 0..<batch.count {
                    var range = SIMD2<UInt8>(255, 0) // empty
                    if let (a, b, c) = corner(batch.first + t) {
                        let (y, share) = view.rows(SceneBuilder.toScene(a, up), SceneBuilder.toScene(b, up), SceneBuilder.toScene(c, up))
                        if y.y >= 0 && y.x < screenRows {
                            fill += (min(y.y, screenRows) - max(y.x, 0)) * share
                            range = SIMD2(UInt8(max(y.x, 0) / bandSamples), UInt8(min(y.y / bandSamples, Float(bands - 1))))
                            whole = SIMD2(min(whole.x, range.x), max(whole.y, range.y))
                        }
                    }
                    ranges[batch.flat + t] = range
                }
            }
            batchRanges[i] = whole
            batchFill[i] = Double(fill) * Double(width * Self.samples)
        }
        let fill = (0..<batches.count).reduce(0) { $0 + batchFill[$1] }
        if fill > Self.maxFill && max(width, height) > 64 {
            var smaller = request
            let factor = max((Self.maxFill / fill).squareRoot() * 0.9, 64 / Double(max(width, height)))
            smaller.pixelSize = CGSize(width: max((Double(width) * factor).rounded(.down), 1), height: max((Double(height) * factor).rounded(.down), 1))
            return render(smaller)
        }

        let background = request.transparent ? 0 : Self.pack(request.background)
        func draw(_ band: Int, into pixels: UnsafeMutablePointer<UInt8>) {
            let firstRow = band * bandPixels, rows = min(bandPixels, height - firstRow)
            let target = Target(width: width * Self.samples, firstRow: firstRow * Self.samples, rows: rows * Self.samples)
            defer { target.deallocate() }
            for s in shapes { target.fill(s.a, s.b, s.c) { s.colour } }
            let key = UInt8(band)
            for (i, batch) in batches.enumerated() where batchRanges[i].x <= key && batchRanges[i].y >= key {
                let mesh = meshes[batch.part]
                let colours = mesh.triangleColors.count == mesh.triangleCount ? mesh.triangleColors : []
                mesh.withCorners { corner in
                    for t in 0..<batch.count {
                        let range = ranges[batch.flat + t]
                        guard range.x <= key, range.y >= key, let (p, q, r) = corner(batch.first + t) else { continue }
                        let a = SceneBuilder.toScene(p, up), b = SceneBuilder.toScene(q, up), c = SceneBuilder.toScene(r, up)
                        view.project(a, b, c) { va, vb, vc in
                            target.fill(va, vb, vc) {
                                let index = Int(colours.isEmpty ? mesh.colorIndex : colours[batch.first + t])
                                return view.shade(a, b, c, index < palette.count ? palette[index] : SIMD3(fallback.r, fallback.g, fallback.b))
                            }
                        }
                    }
                }
            }
            target.resolve(into: pixels + firstRow * width * 4, width: width, background: background)
        }
        let pixels = [UInt8](unsafeUninitializedCapacity: width * height * 4) { buffer, count in
            let base = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: bands) { draw($0, into: base) }
            count = width * height * 4
        }
        return ImageDecoding.makeImage(premultipliedRGBA: pixels, width: width, height: height)
    }

    /// Bed plate and grid lines as screen triangles.
    private static func grid(_ request: RenderRequest, _ view: View) -> [Shape] {
        guard let grid = BedGrid(model: request.model, plate: request.plate, fullBed: request.fullBed) else { return [] }
        var out: [Shape] = []
        let plate = pack(BedGrid.plateColour(dark: request.dark)), line = pack(BedGrid.lineColour(dark: request.dark))
        let corners = [SIMD3(grid.minX, grid.plateY, grid.minZ), SIMD3(grid.maxX, grid.plateY, grid.minZ),
                       SIMD3(grid.maxX, grid.plateY, grid.maxZ), SIMD3(grid.minX, grid.plateY, grid.maxZ)]
        for k in [(0, 1, 2), (0, 2, 3)] {
            view.project(corners[k.0], corners[k.1], corners[k.2]) { out.append(Shape(a: $0, b: $1, c: $2, colour: plate)) }
        }
        for (from, to) in grid.lines {
            guard let (a, b) = view.project(from, to) else { continue }
            // One pixel wide: half a pixel to each side.
            let d = SIMD2(b.x - a.x, b.y - a.y), length = simd_length(d)
            guard length > 0, length.isFinite else { continue }
            let side = SIMD3(-d.y, d.x, 0) / length * Float(samples) / 2
            out.append(Shape(a: a - side, b: a + side, c: b + side, colour: line))
            out.append(Shape(a: a - side, b: b + side, c: b - side, colour: line))
        }
        return out
    }

    /// sRGB colour as 0xAABBGGRR.
    private static func pack(_ c: RGBA) -> UInt32 {
        func byte(_ v: Float) -> UInt32 { UInt32((v * 255).rounded()) }
        return byte(c.r) | byte(c.g) << 8 | byte(c.b) << 16 | 0xFF00_0000
    }

    // MARK: - Camera and light

    private struct View {
        let eye, right, up, forward: SIMD3<Float>
        let focal, halfWidth, halfHeight, near: Float
        let key, fill, keyHalf, fillHalf: SIMD3<Float>

        init(_ request: RenderRequest, width: Int, height: Int) {
            let cam = request.camera
            eye = cam.position
            forward = simd_normalize(cam.target - eye)
            right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            up = simd_cross(right, forward)
            halfWidth = Float(width) / 2
            halfHeight = Float(height) / 2
            focal = halfHeight / tan(cam.fieldOfView * .pi / 360)
            near = SceneBuilder.zNear(cam, SceneBuilder.Reach(request))
            // The key light moves with the camera, the fill light stands in the room.
            let k = -SceneBuilder.keyDirection
            key = right * k.x + up * k.y - forward * k.z
            fill = -SceneBuilder.fillDirection
            keyHalf = simd_normalize(key - forward)
            fillHalf = simd_normalize(fill - forward)
        }

        /// Position in camera axes: right, up, distance in front of the camera.
        @inline(__always) func local(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let d = p - eye
            return SIMD3(simd_dot(d, right), simd_dot(d, up), simd_dot(d, forward))
        }

        @inline(__always) func screen(_ v: SIMD3<Float>) -> Vertex {
            let w = 1 / v.z
            return Vertex(halfWidth + v.x * focal * w, halfHeight - v.y * focal * w, w)
        }

        /// First and last sample row of a triangle (everything when it reaches behind the near plane)
        /// and half the share of the screen width it spans, for the fill estimate.
        @inline(__always) func rows(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> (SIMD2<Float>, Float) {
            let a = local(a), b = local(b), c = local(c)
            let nothing = SIMD2<Float>(0, -1)
            if !(min(a.z, b.z, c.z) >= near) { return max(a.z, b.z, c.z) >= near ? (SIMD2(0, halfHeight * 2), 0.5) : (nothing, 0) }
            let p = screen(a), q = screen(b), r = screen(c)
            let low = min(p.y, q.y, r.y) - 1, high = max(p.y, q.y, r.y) + 1
            let left = max(min(p.x, q.x, r.x), 0), right = min(max(p.x, q.x, r.x), halfWidth * 2)
            return low.isFinite && high.isFinite ? (SIMD2(low, high), max(right - left, 0) / (halfWidth * 4)) : (nothing, 0)
        }

        /// Projects a triangle, cut at the near plane (one or two triangles, or none).
        @inline(__always) func project(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ body: (Vertex, Vertex, Vertex) -> Void) {
            let a = local(a), b = local(b), c = local(c)
            if min(a.z, b.z, c.z) >= near { body(screen(a), screen(b), screen(c)); return }
            let corners = [a, b, c]
            var cut: [SIMD3<Float>] = []
            for i in 0..<3 {
                let p = corners[i], q = corners[(i + 1) % 3]
                if p.z >= near { cut.append(p) }
                if (p.z >= near) != (q.z >= near) { cut.append(p + (q - p) * ((near - p.z) / (q.z - p.z))) }
            }
            if cut.count >= 3 { body(screen(cut[0]), screen(cut[1]), screen(cut[2])) }
            if cut.count == 4 { body(screen(cut[0]), screen(cut[2]), screen(cut[3])) }
        }

        /// Projects a line, cut at the near plane.
        func project(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> (Vertex, Vertex)? {
            var p = local(a), q = local(b)
            if p.z < near && q.z < near { return nil }
            if p.z < near { p += (q - p) * ((near - p.z) / (q.z - p.z)) }
            if q.z < near { q += (p - q) * ((near - q.z) / (p.z - q.z)) }
            return (screen(p), screen(q))
        }

        /// Colour of a face: ambient, key and fill light with a weak highlight, as in `SceneBuilder.scene`.
        @inline(__always) func shade(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ albedo: SIMD3<Float>) -> UInt32 {
            var n = simd_cross(b - a, c - a)
            let length = simd_length(n)
            n = length > 0 && length.isFinite ? n / length : -forward
            if simd_dot(n, eye - a) < 0 { n = -n } // both sides are visible
            let diffuse = SceneBuilder.ambientLight + SceneBuilder.keyLight * max(0, simd_dot(n, key)) + SceneBuilder.fillLight * max(0, simd_dot(n, fill))
            @inline(__always) func highlight(_ h: SIMD3<Float>) -> Float { // exponent 32 = SceneKit's shininess 0.25
                var x = max(0, simd_dot(n, h))
                x *= x; x *= x; x *= x; x *= x; x *= x
                return x
            }
            let specular = SceneBuilder.specular * (SceneBuilder.keyLight * highlight(keyHalf) + SceneBuilder.fillLight * highlight(fillHalf))
            let colour = albedo * diffuse + specular
            return UInt32(Transfer.encode(colour.x)) | UInt32(Transfer.encode(colour.y)) << 8 | UInt32(Transfer.encode(colour.z)) << 16 | 0xFF00_0000
        }
    }

    /// Linear ↔ sRGB through tables.
    private enum Transfer {
        static let encoded: [UInt8] = (0...4095).map { i in
            let v = Float(i) / 4095
            return UInt8(((v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) * 255).rounded())
        }
        static let decoded: [Float] = (0...255).map { i in SceneBuilder.linear(RGBA(Float(i) / 255, 0, 0)).r }
        @inline(__always) static func encode(_ v: Float) -> UInt8 { encoded[Int(min(max(v, 0), 1) * 4095 + 0.5)] }
    }

    // MARK: - Samples of one band

    private struct Target {
        let width, firstRow, rows: Int
        let depth: UnsafeMutablePointer<Float>
        let colour: UnsafeMutablePointer<UInt32>

        init(width: Int, firstRow: Int, rows: Int) {
            self.width = width; self.firstRow = firstRow; self.rows = rows
            depth = .allocate(capacity: width * rows)
            depth.initialize(repeating: 0, count: width * rows)
            colour = .allocate(capacity: width * rows)
            colour.initialize(repeating: 0, count: width * rows)
        }

        func deallocate() { depth.deallocate(); colour.deallocate() }

        /// Draws a triangle row by row. The covered span is widened by a fraction of a sample, so
        /// neighbours with a common edge never leave a gap; the z-buffer sorts out the overlap.
        @inline(__always) func fill(_ a: Vertex, _ b: Vertex, _ c: Vertex, _ shade: () -> UInt32) {
            let low = max(min(a.y, b.y, c.y), Float(firstRow)), high = min(max(a.y, b.y, c.y), Float(firstRow + rows))
            guard low <= high else { return }
            let area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
            guard abs(area) > 1e-9, area.isFinite else { return }
            let dx = ((b.z - a.z) * (c.y - a.y) - (c.z - a.z) * (b.y - a.y)) / area
            let dy = ((c.z - a.z) * (b.x - a.x) - (b.z - a.z) * (c.x - a.x)) / area
            let nearest = max(a.z, b.z, c.z), farthest = min(a.z, b.z, c.z)
            let edges = (Edge(a, b), Edge(b, c), Edge(c, a))
            let slack: Float = 0.002
            let first = max(firstRow, Int((low - 0.5).rounded(.up))), last = min(firstRow + rows - 1, Int((high - 0.5).rounded(.down)))
            guard first <= last else { return }
            var value: UInt32 = 0
            for row in first...last {
                let y = Float(row) + 0.5
                var left = Float.greatestFiniteMagnitude, right = -Float.greatestFiniteMagnitude
                edges.0.widen(y, &left, &right); edges.1.widen(y, &left, &right); edges.2.widen(y, &left, &right)
                guard left <= right else { continue }
                let x0 = Int(min(max((left - 0.5 - slack).rounded(.up), 0), Float(width))), x1 = Int(min(max((right - 0.5 + slack).rounded(.down), -1), Float(width - 1)))
                guard x0 <= x1 else { continue }
                var z = a.z + (Float(x0) + 0.5 - a.x) * dx + (y - a.y) * dy
                var i = (row - firstRow) * width + x0
                let end = i + (x1 - x0)
                while i <= end {
                    let d = min(max(z, farthest), nearest)
                    if d > depth[i] {
                        if value == 0 { value = shade() }
                        depth[i] = d
                        colour[i] = value
                    }
                    z += dx
                    i += 1
                }
            }
        }

        /// One side of a triangle; where a row crosses it, the covered span ends.
        private struct Edge {
            let top, bottom, x, y, slope: Float
            @inline(__always) init(_ p: Vertex, _ q: Vertex) {
                let (u, v) = p.y <= q.y ? (p, q) : (q, p)
                top = u.y; bottom = v.y; x = u.x; y = u.y
                slope = v.y > u.y ? (v.x - u.x) / (v.y - u.y) : 0
            }
            @inline(__always) func widen(_ row: Float, _ left: inout Float, _ right: inout Float) {
                guard row >= top, row <= bottom else { return }
                let at = x + (row - y) * slope
                if at < left { left = at }
                if at > right { right = at }
            }
        }

        /// Averages the samples of each pixel in linear light; alpha is the covered share.
        func resolve(into out: UnsafeMutablePointer<UInt8>, width pixels: Int, background: UInt32) {
            var o = out
            let decoded = Transfer.decoded
            for row in stride(from: 0, to: rows, by: 2) {
                let upper = colour + row * width, lower = upper + width
                for x in 0..<pixels {
                    let s = (upper[x * 2], upper[x * 2 + 1], lower[x * 2], lower[x * 2 + 1])
                    var pixel = s.0 == 0 ? background : s.0
                    if s.0 != s.1 || s.0 != s.2 || s.0 != s.3 {
                        var sum = SIMD3<Float>(repeating: 0), covered: Float = 0
                        @inline(__always) func add(_ sample: UInt32) {
                            let v = sample == 0 ? background : sample
                            guard v != 0 else { return }
                            sum += SIMD3(decoded[Int(v & 0xFF)], decoded[Int((v >> 8) & 0xFF)], decoded[Int((v >> 16) & 0xFF)])
                            covered += 1
                        }
                        add(s.0); add(s.1); add(s.2); add(s.3)
                        let alpha = covered / 4
                        func byte(_ v: Float) -> UInt32 { UInt32((Float(Transfer.encode(v / covered)) * alpha).rounded()) }
                        pixel = byte(sum.x) | byte(sum.y) << 8 | byte(sum.z) << 16 | UInt32((alpha * 255).rounded()) << 24
                    }
                    o[0] = UInt8(pixel & 0xFF); o[1] = UInt8((pixel >> 8) & 0xFF); o[2] = UInt8((pixel >> 16) & 0xFF); o[3] = UInt8(pixel >> 24)
                    o += 4
                }
            }
        }
    }
}
