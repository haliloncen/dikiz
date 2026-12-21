import CoreGraphics
import Foundation
import SecretSniff
import simd

/// sRGB colour with straight alpha, 0...1.
public struct RGBA: Equatable, Hashable, Sendable {
    public var r: Float, g: Float, b: Float, a: Float
    /// Components are clamped to 0...1 (NaN becomes 0), so conversions to bytes cannot overflow.
    public init(_ r: Float, _ g: Float, _ b: Float, _ a: Float = 1) {
        func unit(_ v: Float) -> Float { v > 0 ? min(v, 1) : 0 }
        self.r = unit(r); self.g = unit(g); self.b = unit(b); self.a = unit(a)
    }

    /// Default model colour (neutral print-plastic grey-blue).
    public static let model = RGBA(0.62, 0.68, 0.76)
    public static let white = RGBA(1, 1, 1)
    public static let black = RGBA(0, 0, 0)

    /// `#RGB`, `#RRGGBB`, `#RRGGBBAA` (3MF/Bambu/glTF style), with or without '#'.
    public static func hex(_ s: String) -> RGBA? {
        var h = s.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.allSatisfy(\.isHexDigit) else { return nil }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        if h.count == 6 {
            return RGBA(Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
        }
        return RGBA(Float((v >> 24) & 0xFF) / 255, Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    public var cgColor: CGColor { CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
}

/// Indexed triangle mesh in millimetres (or the file's own unit, see `Model3D.unit`).
/// `indices` empty = triangle soup (every 3 positions form a triangle, as in STL).
public struct TriangleMesh: Sendable {
    /// xyz triplets.
    public var positions: [Float] = []
    /// 3 indices per triangle; empty = soup.
    public var indices: [UInt32] = []
    /// Optional per-triangle palette index (into `Model3D.palette`); empty = `colorIndex` for all.
    public var triangleColors: [UInt16] = []
    /// Palette index for triangles without their own colour.
    public var colorIndex: UInt16 = 0

    public init() {}
    public init(positions: [Float], indices: [UInt32] = [], colorIndex: UInt16 = 0) {
        self.positions = positions; self.indices = indices; self.colorIndex = colorIndex
    }

    public var vertexCount: Int { positions.count / 3 }
    public var triangleCount: Int { indices.isEmpty ? positions.count / 9 : indices.count / 3 }
    public var isEmpty: Bool { triangleCount == 0 }

    /// Calls `body(a, b, c, colour)` for every valid triangle (bad indices are skipped).
    @inline(__always)
    public func forEachTriangle(_ body: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt16) -> Void) {
        positions.withUnsafeBufferPointer { p in
            let vc = p.count / 3
            let hasColors = triangleColors.count == triangleCount
            if indices.isEmpty {
                for t in 0..<(p.count / 9) {
                    let o = t * 9
                    body(SIMD3(p[o], p[o + 1], p[o + 2]), SIMD3(p[o + 3], p[o + 4], p[o + 5]), SIMD3(p[o + 6], p[o + 7], p[o + 8]),
                         hasColors ? triangleColors[t] : colorIndex)
                }
            } else {
                indices.withUnsafeBufferPointer { ix in
                    for t in 0..<(ix.count / 3) {
                        let a = Int(ix[t * 3]), b = Int(ix[t * 3 + 1]), c = Int(ix[t * 3 + 2])
                        guard a < vc, b < vc, c < vc else { continue }
                        body(SIMD3(p[a * 3], p[a * 3 + 1], p[a * 3 + 2]), SIMD3(p[b * 3], p[b * 3 + 1], p[b * 3 + 2]),
                             SIMD3(p[c * 3], p[c * 3 + 1], p[c * 3 + 2]), hasColors ? triangleColors[t] : colorIndex)
                    }
                }
            }
        }
    }

    /// Random access to triangles for loops that run in parallel.
    struct Corners {
        let positions: UnsafePointer<Float>
        let indices: UnsafePointer<UInt32>?
        let vertexCount: Int

        /// Corners of triangle `t`; nil when it points outside the vertex list.
        @inline(__always) func callAsFunction(_ t: Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)? {
            var a = t * 3, b = t * 3 + 1, c = t * 3 + 2
            if let ix = indices { (a, b, c) = (Int(ix[a]), Int(ix[b]), Int(ix[c])) }
            guard a < vertexCount, b < vertexCount, c < vertexCount else { return nil }
            return (vertex(a), vertex(b), vertex(c))
        }
        @inline(__always) private func vertex(_ v: Int) -> SIMD3<Float> { SIMD3(positions[v * 3], positions[v * 3 + 1], positions[v * 3 + 2]) }
    }

    func withCorners(_ body: (Corners) -> Void) {
        positions.withUnsafeBufferPointer { p in
            indices.withUnsafeBufferPointer { ix in
                guard let base = p.baseAddress else { return }
                body(Corners(positions: base, indices: indices.isEmpty ? nil : ix.baseAddress, vertexCount: p.count / 3))
            }
        }
    }

    /// Applies an affine transform (3MF row-vector convention: p' = p * M + t).
    public mutating func transform(_ m: Transform3D) {
        guard !m.isIdentity else { return }
        let m = m.columns
        positions.withUnsafeMutableBufferPointer { p in
            var i = 0
            while i + 2 < p.count {
                let v = m.apply(SIMD3(p[i], p[i + 1], p[i + 2]))
                p[i] = v.x; p[i + 1] = v.y; p[i + 2] = v.z
                i += 3
            }
        }
    }

    /// Appends another mesh (indices re-based).
    public mutating func append(_ other: TriangleMesh) {
        if other.isEmpty { return }
        // Normalise both to the same representation.
        if indices.isEmpty && !other.indices.isEmpty && !positions.isEmpty { makeIndexed() }
        var o = other
        if !indices.isEmpty || positions.isEmpty { if o.indices.isEmpty { o.makeIndexed() } } else { o.makeSoup() }
        let myTris = triangleCount
        let base = UInt32(vertexCount)
        let myColorsNeeded = !triangleColors.isEmpty || !o.triangleColors.isEmpty || o.colorIndex != colorIndex
        if myColorsNeeded && triangleColors.count != myTris {
            triangleColors = [UInt16](repeating: colorIndex, count: myTris)
        }
        positions.append(contentsOf: o.positions)
        if !o.indices.isEmpty {
            indices.reserveCapacity(indices.count + o.indices.count)
            for i in o.indices { indices.append(i &+ base) }
        }
        if myColorsNeeded {
            if o.triangleColors.count == o.triangleCount { triangleColors.append(contentsOf: o.triangleColors) }
            else { triangleColors.append(contentsOf: [UInt16](repeating: o.colorIndex, count: o.triangleCount)) }
        }
    }

    mutating func makeIndexed() {
        guard indices.isEmpty else { return }
        indices = (0..<UInt32(positions.count / 3)).map { $0 }
    }

    mutating func makeSoup() {
        guard !indices.isEmpty else { return }
        var soup: [Float] = []
        soup.reserveCapacity(indices.count * 3)
        var colors: [UInt16] = []
        let hasColors = triangleColors.count == triangleCount
        var t = 0
        forEachTriangle { a, b, c, col in
            soup.append(contentsOf: [a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z])
            if hasColors { colors.append(col) }
            t += 1
        }
        positions = soup
        indices = []
        triangleColors = hasColors ? colors : []
    }
}

/// 4x3 affine transform in 3MF's row-vector layout ("m00 m01 m02 m10 m11 m12 m20 m21 m22 m30 m31 m32").
public struct Transform3D: Equatable, Sendable {
    public var m: [Float] // 12 values

    public static let identity = Transform3D(m: [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
    public init(m: [Float]) { self.m = m.count == 12 ? m : Transform3D.identity.m }

    public var isIdentity: Bool { m == Transform3D.identity.m }

    /// The same transform as four vectors, for loops over millions of points.
    struct Columns {
        var x, y, z, t: SIMD3<Float>
        @inline(__always) func apply(_ p: SIMD3<Float>) -> SIMD3<Float> { x * p.x + y * p.y + z * p.z + t }
    }
    var columns: Columns {
        Columns(x: SIMD3(m[0], m[1], m[2]), y: SIMD3(m[3], m[4], m[5]), z: SIMD3(m[6], m[7], m[8]), t: SIMD3(m[9], m[10], m[11]))
    }

    /// self then other (p * self * other).
    public func then(_ o: Transform3D) -> Transform3D {
        let a = m, b = o.m
        func r(_ i: Int, _ j: Int) -> Float { a[i * 3 + 0] * b[0 * 3 + j] + a[i * 3 + 1] * b[1 * 3 + j] + a[i * 3 + 2] * b[2 * 3 + j] }
        var out = [Float](repeating: 0, count: 12)
        for i in 0..<3 { for j in 0..<3 { out[i * 3 + j] = r(i, j) } }
        for j in 0..<3 { out[9 + j] = a[9] * b[j] + a[10] * b[3 + j] + a[11] * b[6 + j] + b[9 + j] }
        return Transform3D(m: out)
    }

    /// Column-major 4x4 (glTF) to row-vector 4x3.
    public static func fromColumnMajor4x4(_ c: [Float]) -> Transform3D {
        guard c.count == 16 else { return .identity }
        // glTF: p' = M * p (column vectors). Row-vector form: p' = p * M^T.
        return Transform3D(m: [c[0], c[1], c[2], c[4], c[5], c[6], c[8], c[9], c[10], c[12], c[13], c[14]])
    }

    /// Translation, rotation quaternion (x, y, z, w) and scale (glTF TRS).
    public static func trs(t: [Float]?, r: [Float]?, s: [Float]?) -> Transform3D {
        let tr = (t?.count == 3) ? t! : [0, 0, 0]
        let sc = (s?.count == 3) ? s! : [1, 1, 1]
        let q = (r?.count == 4) ? simd_quatf(ix: r![0], iy: r![1], iz: r![2], r: r![3]) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let rot = simd_float3x3(q.normalized) // column-major
        // M = T * R * S (column vectors) → row-vector rows = columns of R*S
        var m = [Float](repeating: 0, count: 12)
        for col in 0..<3 {
            let c = rot[col] * sc[col]
            m[col * 3 + 0] = c.x; m[col * 3 + 1] = c.y; m[col * 3 + 2] = c.z
        }
        m[9] = tr[0]; m[10] = tr[1]; m[11] = tr[2]
        return Transform3D(m: m)
    }
}

/// Axis-aligned bounds.
public struct Bounds3D: Equatable, Sendable {
    public var min = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
    public var max = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
    public init() {}
    public init(min: SIMD3<Float>, max: SIMD3<Float>) { self.min = min; self.max = max }
    public var isEmpty: Bool { min.x > max.x }
    public var size: SIMD3<Float> { isEmpty ? .zero : max - min }
    public var center: SIMD3<Float> { isEmpty ? .zero : (min + max) * 0.5 }
    public var radius: Float { isEmpty ? 0 : simd_length(size) * 0.5 }
    @inline(__always) public mutating func add(_ p: SIMD3<Float>) {
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { return }
        min = simd_min(min, p); max = simd_max(max, p)
    }
    public mutating func add(_ b: Bounds3D) { if !b.isEmpty { add(b.min); add(b.max) } }
}

/// Which axis points up in the file's coordinates.
public enum UpAxis: String, Sendable { case z, y }

/// A printer bed outline (mm), from slicer settings.
public struct Bed: Equatable, Sendable {
    public var polygon: [SIMD2<Float>]
    public var name: String?
    public var bounds: (min: SIMD2<Float>, max: SIMD2<Float>) {
        var lo = SIMD2<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for p in polygon { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        return (lo, hi)
    }
    public static func == (a: Bed, b: Bed) -> Bool { a.polygon == b.polygon && a.name == b.name }

    /// "0x0,256x0,256x256,0x256" (Prusa bed_shape / Orca printable_area) or JSON array items.
    public static func parse(points: [String]) -> Bed? {
        var poly: [SIMD2<Float>] = []
        for item in points {
            let parts = item.split(separator: "x")
            guard parts.count == 2, let x = FastNumber.double(parts[0]), let y = FastNumber.double(parts[1]) else { continue }
            poly.append(SIMD2(Float(x), Float(y)))
        }
        guard poly.count >= 3 else { return nil }
        let b = Bed(polygon: poly, name: nil).bounds
        guard b.max.x - b.min.x > 1, b.max.y - b.min.y > 1, b.max.x - b.min.x < 5000, b.max.y - b.min.y < 5000 else { return nil }
        return Bed(polygon: poly, name: nil)
    }
    public static func parse(_ s: String) -> Bed? {
        parse(points: s.split(separator: ",").map { String($0).trimmed })
    }
}

/// One renderable part (already in world coordinates).
public struct MeshPart: Sendable {
    public let name: String
    /// What is drawn; simplified when the source has more triangles than a renderer should get.
    public let mesh: TriangleMesh
    /// 1-based plate id (Bambu/Orca projects), nil = not on a plate.
    public let plate: Int?
    /// Size, volume and triangle count of the source.
    public let stats: MeshStats
    public init(name: String, mesh: TriangleMesh, plate: Int? = nil, stats: MeshStats? = nil) {
        self.name = name; self.mesh = mesh; self.plate = plate; self.stats = stats ?? MeshStats(mesh)
    }
}

/// Why a result is incomplete. Each reason has its own sentence: a file that is cut off is not "too large".
public enum PartialReason: Sendable {
    case timeBudget, tooLarge, incompleteFile
    public var note: String {
        switch self {
        case .timeBudget: return L10n.t("Time budget reached; showing a partial result.")
        case .tooLarge: return L10n.t("The model is too large; showing a partial result.")
        case .incompleteFile: return L10n.t("The file is incomplete; showing what could be read.")
        }
    }
}

/// Info rows grouped into sections (rendered by the info panel and summarised in tests).
public struct InfoSection: Equatable, Sendable {
    public var title: String
    public var rows: [(String, String)]
    /// Rows hold file text (3MF titles and designers, object names in the key column, slicer and
    /// G-code metadata, STEP headers): every key and value is masked here, in one place, like every
    /// text viewer (`TextMasking.label`). The app's own labels have nothing to mask.
    public init(_ title: String, _ rows: [(String, String)]) {
        self.title = title
        self.rows = rows.map { (TextMasking.label($0.0), TextMasking.label($0.1)) }
    }
    public static func == (a: InfoSection, b: InfoSection) -> Bool {
        a.title == b.title && a.rows.count == b.rows.count && zip(a.rows, b.rows).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

/// Unit of the file's coordinates. Print formats use millimetres, glTF metres (spec);
/// OBJ and PLY do not define one, so no unit is shown for them.
public enum LengthUnit: Sendable { case millimetre, metre, undefined }

/// Everything a 3D preview needs: parts, palette, bed, metadata.
public struct Model3D: Sendable {
    public var format: String
    public var parts: [MeshPart] = []
    public var palette: [RGBA] = [.model]
    public var upAxis: UpAxis = .z
    public var bed: Bed?
    public var unit: LengthUnit = .millimetre
    public var sections: [InfoSection] = []
    public var notes: [String] = []
    public var embeddedImages: [EmbeddedImage] = []
    /// Number of plates (Bambu/Orca), 0 if none.
    public var plateCount = 0
    /// Plate names for the selector (index = plate id - 1).
    public var plateNames: [String] = []
    /// Set when parts of the file are missing from the result.
    public var partialReason: PartialReason?
    public var partial: Bool { partialReason != nil }

    public init(format: String) { self.format = format }

    /// Triangles in the file; `drawnTriangleCount` can be lower.
    public var triangleCount: Int { parts.reduce(0) { $0 + $1.stats.triangles } }
    public var drawnTriangleCount: Int { parts.reduce(0) { $0 + $1.mesh.triangleCount } }
    public var isSimplified: Bool { parts.contains { $0.mesh.triangleCount < $0.stats.triangles } }
    public var isEmpty: Bool { parts.allSatisfy(\.mesh.isEmpty) }
    /// Notes for the info panel.
    public var panelNotes: [String] {
        isSimplified && !partial ? notes + [L10n.t("Large model: drawn with fewer triangles. Size, volume and triangle count are exact.")] : notes
    }

    public func parts(onPlate plate: Int?) -> [MeshPart] {
        guard let plate, plateCount > 1 else { return parts }
        let on = parts.filter { $0.plate == plate }
        return on.isEmpty ? parts : on
    }

    public func bounds(plate: Int? = nil) -> Bounds3D {
        var b = Bounds3D()
        for part in parts(onPlate: plate) { b.add(part.stats.bounds) }
        return b
    }

    /// Signed-tetrahedron volume (file units³, absolute value). Meaningful for closed meshes.
    public func volume(plate: Int? = nil) -> Double {
        parts(onPlate: plate).reduce(0) { $0 + abs($1.stats.signedVolume) }
    }

    /// Standard "Model" info rows: size, triangle count, volume.
    public func modelSection(plate: Int? = nil) -> InfoSection {
        let b = bounds(plate: plate)
        var rows: [(String, String)] = []
        if !b.isEmpty {
            rows.append((L10n.t("Size"), Format.dimensions(b.size, unit: unit)))
        }
        let tris = parts(onPlate: plate).reduce(0) { $0 + $1.stats.triangles }
        rows.append((L10n.t("Triangles"), Format.count(tris)))
        let vol = volume(plate: plate)
        if vol > 0, vol.isFinite { rows.append((L10n.t("Volume"), Format.volume(vol, unit: unit))) }
        let names = Set(parts(onPlate: plate).map(\.name))
        if names.count > 1 { rows.append((L10n.t("Objects"), "\(names.count)")) }
        return InfoSection(L10n.t("Model"), rows)
    }
}

/// Number and unit formatting for the cards (stable, locale-independent digits).
public enum Format {
    public static func number(_ v: Double, decimals: Int = 1) -> String {
        if !v.isFinite { return "-" }
        let s = String(format: "%.\(decimals)f", v)
        if decimals > 0, s.contains(".") {
            var t = s
            while t.hasSuffix("0") { t.removeLast() }
            if t.hasSuffix(".") { t.removeLast() }
            return t
        }
        return s
    }

    public static func count(_ n: Int) -> String {
        var s = String(n)
        var out = ""
        while s.count > 3 { out = "," + s.suffix(3) + out; s.removeLast(3) }
        return s + out
    }

    public static func dimensions(_ s: SIMD3<Float>, unit: LengthUnit = .millimetre) -> String {
        let decimals = unit == .millimetre ? 1 : 3
        let text = [s.x, s.y, s.z].map { number(Double($0), decimals: decimals) }.joined(separator: " × ")
        switch unit {
        case .millimetre: return text + " mm"
        case .metre: return text + " m"
        case .undefined: return text
        }
    }

    /// Volume given in cubic file units.
    public static func volume(_ v: Double, unit: LengthUnit = .millimetre) -> String {
        switch unit {
        case .millimetre: return "\(number(v / 1000, decimals: 2)) cm³"
        case .metre: return v < 0.01 ? "\(number(v * 1_000_000, decimals: 2)) cm³" : "\(number(v, decimals: 3)) m³"
        case .undefined: return number(v, decimals: 3)
        }
    }

    public static func duration(seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "-" }
        let s = Int(clamped: seconds.rounded())
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60, sec = s % 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(sec)s" }
        return "\(sec)s"
    }

    /// Parses "1d 2h 3m 4s", "22m 50s", "01:02:03" into seconds.
    public static func parseDuration(_ s: String) -> Double? {
        let t = s.trimmed
        if t.contains(":") {
            let parts = t.split(separator: ":").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard !parts.isEmpty, parts.count <= 3 else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        var total = 0.0
        var any = false
        var num = ""
        for ch in t {
            if ch.isNumber || ch == "." { num.append(ch); continue }
            guard let v = Double(num) else { num = ""; continue }
            switch ch {
            case "d": total += v * 86400; any = true
            case "h": total += v * 3600; any = true
            case "m": total += v * 60; any = true
            case "s": total += v; any = true
            default: break
            }
            num = ""
        }
        if !any, let v = Double(t) { return v }
        return any ? total : nil
    }

    public static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}
