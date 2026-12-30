import Foundation
import simd

/// Size limits that keep a preview inside the plan's memory ceiling (phys_footprint: 150 MB for
/// typical files, 600 MB for the worst ones).
public enum MeshLimits {
    /// Triangles handed to a renderer. A thumbnail has at most about a million pixels; the preview's
    /// number is what fits next to SceneKit's own 430 MB once the live view is on.
    public static let thumbnailTriangles = 1_000_000
    public static let previewTriangles = 1_500_000
    /// Triangles read from formats that need the whole mesh in memory before it can be simplified
    /// (18 to 36 bytes each). Binary STL is simplified while it is read and has its own limit.
    public static let maxTriangles = 10_000_000
    public static let maxVertices = 12_000_000
    /// Placed meshes (3MF components, glTF nodes): tiny files can repeat one mesh endlessly.
    public static let maxInstances = 200_000
}

/// Exact facts about a source mesh. The info panel shows these, also when a simplified mesh is drawn.
public struct MeshStats: Equatable, Sendable {
    public var triangles = 0
    public var bounds = Bounds3D()
    /// Sum of signed tetrahedra; its absolute value is the volume of a closed mesh.
    public var signedVolume = 0.0

    public init() {}
    public init(_ mesh: TriangleMesh) {
        mesh.forEachTriangle { a, b, c, _ in add(a, b, c) }
    }

    @inline(__always) public mutating func add(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
        triangles += 1
        bounds.add(a); bounds.add(b); bounds.add(c)
        signedVolume += Double(simd_dot(a, simd_cross(b, c))) / 6.0
    }
}

/// Reduces a mesh to at most `limit` triangles while it is being read: corners that fall into the
/// same grid cell become one vertex and triangles that collapse are dropped. The grid starts at 1024
/// cells along the longest side and is halved whenever the result grows past the limit, so memory
/// depends on the limit and not on the source. The kept vertices are original ones: flat faces stay
/// flat and edges move by at most one cell.
struct MeshSimplifier {
    let limit: Int
    private let origin: SIMD3<Float>
    private let cellsPerUnit: Float
    private var level: UInt32 = 0
    /// 16 cells per side. A mesh that still does not fit (millions of long slivers) loses triangles
    /// instead of its shape.
    private static let coarsest: UInt32 = 6
    private var cells: [UInt32] = []          // packed cell (10 bits per axis) of each vertex
    private var positions: [Float] = []
    private var indices: [UInt32] = []
    private var colours: [UInt16] = []
    private var slots: [UInt32]               // open addressing: vertex index + 1, 0 = empty
    private var mask: Int

    init(bounds: Bounds3D, limit: Int) {
        self.limit = max(limit, 1)
        origin = bounds.isEmpty ? .zero : bounds.min
        let longest = bounds.size.max()
        cellsPerUnit = longest > 0 && longest.isFinite ? 1024 / longest : 0
        slots = [UInt32](repeating: 0, count: 1 << 12)
        mask = slots.count - 1
    }

    @inline(__always) private func cell(_ p: SIMD3<Float>) -> UInt32 {
        let q = simd_uint(simd_clamp((p - origin) * cellsPerUnit, SIMD3(repeating: 0), SIMD3(repeating: 1023)))
        return (q.x >> level) | (q.y >> level) << 10 | (q.z >> level) << 20
    }

    @inline(__always) private static func hash(_ c: UInt32) -> Int {
        let h = c &* 0x9E37_79B1
        return Int(h ^ (h >> 15))
    }

    @inline(__always) mutating func add(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, colour: UInt16) {
        while colours.count >= limit {
            if level == Self.coarsest { return }
            coarsen()
        }
        let ca = cell(a), cb = cell(b), cc = cell(c)
        if ca == cb || cb == cc || ca == cc { return }
        indices.append(vertex(ca, a)); indices.append(vertex(cb, b)); indices.append(vertex(cc, c))
        colours.append(colour)
    }

    @inline(__always) private mutating func vertex(_ key: UInt32, _ p: SIMD3<Float>) -> UInt32 {
        var i = Self.hash(key) & mask
        while slots[i] != 0 {
            let v = slots[i] - 1
            if cells[Int(v)] == key { return v }
            i = (i + 1) & mask
        }
        let v = UInt32(cells.count)
        cells.append(key)
        positions.append(p.x); positions.append(p.y); positions.append(p.z)
        slots[i] = v + 1
        if cells.count * 2 > slots.count { rehash(slots.count * 2) }
        return v
    }

    private mutating func rehash(_ count: Int) {
        slots = [UInt32](repeating: 0, count: count)
        mask = count - 1
        for (v, key) in cells.enumerated() {
            var i = Self.hash(key) & mask
            while slots[i] != 0 { i = (i + 1) & mask }
            slots[i] = UInt32(v) + 1
        }
    }

    /// Doubles the cell size and merges what was kept so far, in place.
    private mutating func coarsen() {
        level += 1
        for i in slots.indices { slots[i] = 0 }
        var map = [UInt32](repeating: 0, count: cells.count)
        var kept = 0
        for v in 0..<cells.count {
            let c = cells[v]
            let key = ((c & 0x3FF) >> 1) | (((c >> 10) & 0x3FF) >> 1) << 10 | (((c >> 20) & 0x3FF) >> 1) << 20
            var i = Self.hash(key) & mask
            while slots[i] != 0 && cells[Int(slots[i] - 1)] != key { i = (i + 1) & mask }
            if slots[i] == 0 {
                cells[kept] = key
                for k in 0..<3 { positions[kept * 3 + k] = positions[v * 3 + k] }
                kept += 1
                slots[i] = UInt32(kept)
            }
            map[v] = slots[i] - 1
        }
        cells.removeLast(cells.count - kept)
        positions.removeLast(positions.count - kept * 3)
        var t = 0
        for s in 0..<colours.count {
            let a = map[Int(indices[s * 3])], b = map[Int(indices[s * 3 + 1])], c = map[Int(indices[s * 3 + 2])]
            if a == b || b == c || a == c { continue }
            indices[t * 3] = a; indices[t * 3 + 1] = b; indices[t * 3 + 2] = c
            colours[t] = colours[s]
            t += 1
        }
        indices.removeLast(indices.count - t * 3)
        colours.removeLast(colours.count - t)
    }

    func mesh() -> TriangleMesh {
        var m = TriangleMesh(positions: positions, indices: indices)
        if let first = colours.first {
            m.colorIndex = first
            if colours.contains(where: { $0 != first }) { m.triangleColors = colours }
        }
        return m
    }
}

extension TriangleMesh {
    /// The same shape with at most `limit` triangles; unchanged when it already fits.
    func simplified(limit: Int, stats: MeshStats) -> TriangleMesh {
        guard triangleCount > limit else { return self }
        var s = MeshSimplifier(bounds: stats.bounds, limit: limit)
        forEachTriangle { a, b, c, colour in s.add(a, b, c, colour: colour) }
        return s.mesh()
    }
}

extension TriangleMesh {
    /// The same triangles without unused vertices when there are more vertices than corners. Meshes
    /// can share one large vertex list; merging would copy all of it for each of them.
    func compacted() -> TriangleMesh {
        guard !indices.isEmpty, vertexCount > indices.count else { return self }
        let used = Array(Set(indices)).sorted().filter { Int($0) < vertexCount }
        var place: [UInt32: UInt32] = [:]
        place.reserveCapacity(used.count)
        var out = self
        out.positions = []
        out.positions.reserveCapacity(used.count * 3)
        for (i, v) in used.enumerated() {
            place[v] = UInt32(i)
            out.positions.append(contentsOf: positions[(Int(v) * 3)..<(Int(v) * 3 + 3)])
        }
        out.indices = indices.map { place[$0] ?? UInt32(used.count) }     // outside stays outside
        return out
    }
}

/// A mesh placed in the world. Meshes are shared (copy on write), not copied per instance.
struct MeshInstance {
    var mesh: TriangleMesh
    var transform: Transform3D
}

/// One part before its instances are merged.
struct PartSource {
    var name: String
    var plate: Int?
    var instances: [MeshInstance]
    var triangleCount: Int { instances.reduce(0) { $0 + $1.mesh.triangleCount } }
}

enum PartBuilder {
    /// Merges the instances of every part. Above `limit` triangles in total the larger parts are
    /// simplified; parts below an equal share of the limit keep every triangle.
    static func build(_ sources: [PartSource], limit: Int) -> [MeshPart] {
        let counts = sources.map(\.triangleCount)
        let shares = counts.reduce(0, +) <= limit ? counts : Self.shares(counts, limit: limit)
        return zip(sources, zip(counts, shares)).compactMap { source, sizes in
            let (count, share) = sizes
            guard count > 0 else { return nil }
            if count <= share {
                var merged = TriangleMesh()
                for i in source.instances {
                    var m = i.mesh.compacted()
                    m.transform(i.transform)
                    merged.append(m)
                }
                return merged.isEmpty ? nil : MeshPart(name: source.name, mesh: merged, plate: source.plate)
            }
            var stats = MeshStats()
            for i in source.instances {
                let t = i.transform.columns
                i.mesh.forEachTriangle { a, b, c, _ in stats.add(t.apply(a), t.apply(b), t.apply(c)) }
            }
            var s = MeshSimplifier(bounds: stats.bounds, limit: share)
            for i in source.instances {
                let t = i.transform.columns
                i.mesh.forEachTriangle { a, b, c, colour in s.add(t.apply(a), t.apply(b), t.apply(c), colour: colour) }
            }
            return MeshPart(name: source.name, mesh: s.mesh(), plate: source.plate, stats: stats)
        }
    }

    /// Splits the limit: small parts get all they need, the rest is shared equally by the large ones.
    static func shares(_ counts: [Int], limit: Int) -> [Int] {
        var out = counts
        var left = limit
        var parts = counts.count
        for i in counts.indices.sorted(by: { counts[$0] < counts[$1] }) {
            out[i] = min(counts[i], max(left / max(parts, 1), 12))
            left = max(left - out[i], 0)
            parts -= 1
        }
        return out
    }
}
