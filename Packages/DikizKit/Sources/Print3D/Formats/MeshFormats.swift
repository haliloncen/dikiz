import Core
import Foundation

/// STL (ASCII and binary), OBJ and PLY readers. All produce `Model3D` in file units and keep at
/// most `drawn` triangles for the renderer; size, volume and counts are those of the file.
public enum STL {
    /// Binary STL is simplified while it is read, so this bounds time, not memory.
    public static let maxBinaryTriangles = 25_000_000

    public static func load(url: URL, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        let data = try FileReading.mappedForParsing(url, maxBytes: 2 * 1024 * 1024 * 1024)
        return try parse(data, deadline: deadline, drawn: drawn)
    }

    public static func isBinary(_ data: Data) -> Bool {
        guard data.count >= 84 else { return false }
        let n = data.withReader { $0.u32le(80) ?? 0 }
        if UInt64(84) + UInt64(n) * 50 == UInt64(data.count) { return true }
        // ASCII files start with "solid" and contain "facet" early.
        let head = data.prefix(512)
        let text = String(decoding: head, as: UTF8.self).lowercased()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("solid") && text.contains("facet") { return false }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("solid") && ASCII.textRatio(head) > 0.98 { return false }
        return true
    }

    public static func parse(_ data: Data, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        var model = Model3D(format: "STL")
        model.upAxis = .z
        let binary = isBinary(data)
        let part: MeshPart
        if binary {
            part = try parseBinary(data, deadline: deadline, drawn: drawn, partial: &model.partialReason)
        } else {
            let mesh = TriangleMesh(positions: parseASCII(data, deadline: deadline, partial: &model.partialReason))
            let stats = MeshStats(mesh)
            part = MeshPart(name: "STL", mesh: mesh.simplified(limit: drawn, stats: stats), stats: stats)
        }
        if part.mesh.isEmpty { throw Print3DError.noGeometry("STL without triangles") }
        model.parts = [part]
        var rows = model.modelSection().rows
        rows.append((L10n.t("Format"), binary ? "STL (\(L10n.t("binary")))" : "STL (ASCII)"))
        if !binary, let name = solidName(data), !name.isEmpty { rows.append((L10n.t("Title"), name)) }
        model.sections = [InfoSection(L10n.t("Model"), rows)]
        if let reason = model.partialReason { model.notes.append(reason.note) }
        return model
    }

    /// Reads straight from the mapped file. Up to `drawn` triangles are copied; larger files are only
    /// measured in the first pass and simplified in the second one.
    static func parseBinary(_ data: Data, deadline: Deadline, drawn: Int, partial: inout PartialReason?) throws -> MeshPart {
        guard data.count >= 84 else { throw Print3DError.truncated("STL header") }
        let declared = Int(data.withReader { $0.u32le(80) ?? 0 })
        let available = (data.count - 84) / 50
        var n = declared == 0 ? available : min(declared, available) // some writers leave the count at 0
        if declared > available { partial = .incompleteFile }
        if n > maxBinaryTriangles { n = maxBinaryTriangles; partial = .tooLarge }
        return data.withUnsafeBytes { raw in
            @inline(__always) func corner(_ triangle: Int, _ k: Int) -> SIMD3<Float> {
                let at = 84 + triangle * 50 + 12 + k * 12
                let v = SIMD3(raw.loadUnaligned(fromByteOffset: at, as: Float.self), raw.loadUnaligned(fromByteOffset: at + 4, as: Float.self),
                              raw.loadUnaligned(fromByteOffset: at + 8, as: Float.self))
                return v.x.isFinite && v.y.isFinite && v.z.isFinite ? v : .zero
            }
            var stats = MeshStats()
            var positions: [Float] = []
            let copy = n <= drawn
            if copy { positions.reserveCapacity(n * 9) }
            for t in 0..<n {
                if t & 0xFFFF == 0 && t > 0 && deadline.expired { partial = .timeBudget; n = t; break }
                let a = corner(t, 0), b = corner(t, 1), c = corner(t, 2)
                stats.add(a, b, c)
                if copy { for v in [a, b, c] { positions.append(v.x); positions.append(v.y); positions.append(v.z) } }
            }
            if copy { return MeshPart(name: "STL", mesh: TriangleMesh(positions: positions), stats: stats) }
            var simplifier = MeshSimplifier(bounds: stats.bounds, limit: drawn)
            for t in 0..<n {
                if t & 0xFFFF == 0 && t > 0 && deadline.expired { partial = .timeBudget; break }
                simplifier.add(corner(t, 0), corner(t, 1), corner(t, 2), colour: 0)
            }
            return MeshPart(name: "STL", mesh: simplifier.mesh(), stats: stats)
        }
    }

    static func solidName(_ data: Data) -> String? {
        let head = String(decoding: data.prefix(256), as: UTF8.self)
        guard let line = head.split(whereSeparator: \.isNewline).first else { return nil }
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.lowercased().hasPrefix("solid") else { return nil }
        return String(t.dropFirst(5)).trimmed
    }

    /// One pass over the bytes: "vertex" in any case, followed by three numbers.
    static func parseASCII(_ data: Data, deadline: Deadline, partial: inout PartialReason?) -> [Float] {
        var out: [Float] = []
        // A facet takes at least 80 bytes of text. Reserved memory that is never written costs nothing,
        // growing by doubling would hold two copies.
        out.reserveCapacity(min(data.count / 80, MeshLimits.maxTriangles) * 9)
        let deadlineStep = 1 << 20
        data.withUnsafeBytes { raw in
            guard let b = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let end = raw.count
            var i = 0
            var nextCheck = deadlineStep
            while i + 6 < end {
                if i >= nextCheck {
                    nextCheck = i + deadlineStep
                    if deadline.expired { partial = .timeBudget; break }
                    if out.count / 9 >= MeshLimits.maxTriangles { partial = .tooLarge; break }
                }
                guard b[i] | 0x20 == 118, b[i + 1] | 0x20 == 101, b[i + 2] | 0x20 == 114, b[i + 3] | 0x20 == 116,
                      b[i + 4] | 0x20 == 101, b[i + 5] | 0x20 == 120 else { i += 1; continue }
                i += 6
                let before = out.count
                for _ in 0..<3 {
                    while i < end && (b[i] == 32 || b[i] == 9) { i += 1 }
                    guard let (v, n) = FastNumber.parseDouble(b, i, end) else { break }
                    out.append(Float(v)); i = n
                }
                if out.count - before != 3 { out.removeLast(out.count - before) }
            }
        }
        out.removeLast(out.count % 9)
        return out
    }
}

public enum OBJ {
    public static func load(url: URL, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        let data = try FileReading.mappedForParsing(url, maxBytes: 1024 * 1024 * 1024)
        return try parse(data, deadline: deadline, drawn: drawn)
    }

    /// Distinct, readable colours for materials whose .mtl we cannot read (sandbox).
    static let materialColours: [RGBA] = [
        RGBA(0.62, 0.68, 0.76), RGBA(0.85, 0.55, 0.35), RGBA(0.45, 0.70, 0.45), RGBA(0.80, 0.70, 0.35),
        RGBA(0.60, 0.50, 0.78), RGBA(0.40, 0.65, 0.80), RGBA(0.80, 0.45, 0.55), RGBA(0.55, 0.55, 0.55),
    ]

    public static func parse(_ data: Data, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        var model = Model3D(format: "OBJ")
        model.upAxis = .y
        model.unit = .undefined
        var positions: [Float] = []
        var colours: [UInt16] = []      // per vertex, from the first "v x y z r g b" on
        var indices: [UInt32] = []
        // Typical lines are longer than 25 bytes; memory that is reserved but not written costs
        // nothing, growing by doubling would hold two copies.
        positions.reserveCapacity(min(data.count / 25, MeshLimits.maxVertices) * 3)
        indices.reserveCapacity(min(data.count / 25, MeshLimits.maxTriangles) * 3)
        var triColours: [UInt16] = []   // from the first triangle with a colour of its own on
        var materials: [String] = []
        var currentMaterial: UInt16 = 0
        var palette = ThreeMF.PaletteBuilder()
        var groups = Set<String>()
        var partial: PartialReason?
        var faceScratch: [Int] = []
        var vals: [Double] = []

        data.withUnsafeBytes { raw in
            guard let b = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let end = raw.count
            var i = 0
            var lines = 0
            while i < end {
                var lineEnd = i
                if let nl = memchr(b + i, 10, end - i) { lineEnd = UnsafePointer<UInt8>(nl.assumingMemoryBound(to: UInt8.self)) - b } else { lineEnd = end }
                var k = i
                while k < lineEnd && (b[k] == 32 || b[k] == 9) { k += 1 }
                if k + 1 < lineEnd {
                    let c0 = b[k], c1 = b[k + 1]
                    if c0 == 118 && (c1 == 32 || c1 == 9) { // "v "
                        var j = k + 2
                        vals.removeAll(keepingCapacity: true)
                        while vals.count < 6 {
                            while j < lineEnd && (b[j] == 32 || b[j] == 9) { j += 1 }
                            guard let (v, n) = FastNumber.parseDouble(b, j, lineEnd) else { break }
                            vals.append(v); j = n
                        }
                        if vals.count >= 3 {
                            if vals.count >= 6 && colours.isEmpty { colours = [UInt16](repeating: 0, count: positions.count / 3) }
                            positions.append(Float(vals[0])); positions.append(Float(vals[1])); positions.append(Float(vals[2]))
                            if vals.count >= 6 {
                                let scale: Double = (vals[3] > 1 || vals[4] > 1 || vals[5] > 1) ? 255 : 1
                                let q = { (v: Double) -> Float in Float((min(max(v / scale, 0), 1) * 15).rounded() / 15) }
                                colours.append(palette.index(of: RGBA(q(vals[3]), q(vals[4]), q(vals[5]))))
                            } else if !colours.isEmpty {
                                colours.append(0)
                            }
                        } else {
                            positions.append(0); positions.append(0); positions.append(0)
                            if !colours.isEmpty { colours.append(0) }
                        }
                    } else if c0 == 102 && (c1 == 32 || c1 == 9) { // "f "
                        faceScratch.removeAll(keepingCapacity: true)
                        var j = k + 2
                        let vcount = positions.count / 3
                        while j < lineEnd && faceScratch.count < 65_536 { // corners of one polygon
                            while j < lineEnd && (b[j] == 32 || b[j] == 9 || b[j] == 13) { j += 1 }
                            guard j < lineEnd, let (v, n) = FastNumber.parseInt(b, j, lineEnd) else { break }
                            let idx = v > 0 ? v - 1 : vcount + v
                            faceScratch.append(idx)
                            j = n
                            while j < lineEnd && b[j] != 32 && b[j] != 9 { j += 1 } // skip /vt/vn
                        }
                        if faceScratch.count >= 3 && indices.count / 3 <= MeshLimits.maxTriangles {
                            let a = faceScratch[0]
                            for t in 1..<(faceScratch.count - 1) {
                                let p = faceScratch[t], q = faceScratch[t + 1]
                                guard a >= 0, p >= 0, q >= 0, a < vcount, p < vcount, q < vcount else { continue }
                                let colour = colours.isEmpty ? currentMaterial : colours[a]
                                if colour != 0 && triColours.isEmpty { triColours = [UInt16](repeating: 0, count: indices.count / 3) }
                                indices.append(UInt32(a)); indices.append(UInt32(p)); indices.append(UInt32(q))
                                if colour != 0 || !triColours.isEmpty { triColours.append(colour) }
                            }
                        }
                    } else if lineEnd - k > 7, memcmp(b + k, "usemtl", 6) == 0 {
                        let name = String(decoding: UnsafeBufferPointer(start: b + k + 7, count: lineEnd - k - 7), as: UTF8.self).trimmed
                        var mi = materials.firstIndex(of: name)
                        if mi == nil && materials.count < 256 { materials.append(name); mi = materials.count - 1 }
                        currentMaterial = palette.index(of: materialColours[(mi ?? 0) % materialColours.count])
                    } else if (c0 == 111 || c0 == 103) && (c1 == 32 || c1 == 9) { // o / g
                        if groups.count < 10_000 {
                            groups.insert(String(decoding: UnsafeBufferPointer(start: b + k + 2, count: lineEnd - k - 2), as: UTF8.self).trimmed)
                        }
                    }
                }
                i = lineEnd + 1
                lines += 1
                if lines & 0x3FFF == 0 {
                    if indices.count / 3 > MeshLimits.maxTriangles || positions.count / 3 > MeshLimits.maxVertices { partial = .tooLarge; break }
                    if deadline.expired { partial = .timeBudget; break }
                }
            }
        }
        guard !indices.isEmpty else { throw Print3DError.noGeometry("OBJ without faces") }
        let vertexCount = positions.count / 3
        var mesh = TriangleMesh(positions: positions, indices: indices)
        mesh.triangleColors = triColours
        let stats = MeshStats(mesh)
        model.parts = [MeshPart(name: "OBJ", mesh: mesh.simplified(limit: drawn, stats: stats), stats: stats)]
        model.palette = palette.colors
        model.partialReason = partial
        var rows = model.modelSection().rows
        rows.append((L10n.t("Vertices"), Format.count(vertexCount)))
        if groups.count > 1 { rows.append((L10n.t("Objects"), "\(groups.count)")) }
        model.sections = [InfoSection(L10n.t("Model"), rows)]
        if !materials.isEmpty {
            var mrows = materials.prefix(12).map { ($0, "") }
            if materials.count > 12 { mrows.append(("+\(materials.count - 12) \(L10n.t("more"))", "")) }
            model.sections.append(InfoSection(L10n.t("Materials"), mrows))
            model.notes.append(L10n.t("External files are not available in Quick Look."))
        }
        if let partial { model.notes.append(partial.note) }
        return model
    }
}

public enum PLY {
    enum Encoding { case ascii, little, big }
    enum ScalarType {
        case i8, u8, i16, u16, i32, u32, f32, f64
        init?(_ s: String) {
            switch s {
            case "char", "int8": self = .i8
            case "uchar", "uint8": self = .u8
            case "short", "int16": self = .i16
            case "ushort", "uint16": self = .u16
            case "int", "int32": self = .i32
            case "uint", "uint32": self = .u32
            case "float", "float32": self = .f32
            case "double", "float64": self = .f64
            default: return nil
            }
        }
        var size: Int {
            switch self { case .i8, .u8: return 1; case .i16, .u16: return 2; case .i32, .u32, .f32: return 4; case .f64: return 8 }
        }
    }
    struct Property { var name: String; var type: ScalarType; var listCount: ScalarType? }
    struct Element { var name: String; var count: Int; var properties: [Property] }
    /// Gaussian-splat files have about 60 properties per vertex; nothing sensible has a thousand.
    static let maxProperties = 1024

    public static func load(url: URL, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        let data = try FileReading.mappedForParsing(url, maxBytes: 1024 * 1024 * 1024)
        return try parse(data, deadline: deadline, drawn: drawn)
    }

    public static func parse(_ data: Data, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        guard data.hasPrefix(Array("ply".utf8)) else { throw Print3DError.notRecognized("PLY magic") }
        // Header
        guard let headerEnd = data.range(of: Data("end_header".utf8), in: data.startIndex..<min(data.endIndex, data.startIndex + 64 * 1024)) else {
            throw Print3DError.truncated("PLY header")
        }
        var bodyStart = headerEnd.upperBound - data.startIndex
        let bytes = [UInt8](data.prefix(bodyStart + 2))
        if bodyStart < bytes.count && bytes[bodyStart] == 13 { bodyStart += 1 }
        if bodyStart < bytes.count && bytes[bodyStart] == 10 { bodyStart += 1 }
        let header = String(decoding: data.prefix(headerEnd.lowerBound - data.startIndex), as: UTF8.self)
        var encoding = Encoding.ascii
        var elements: [Element] = []
        var comments: [String] = []
        for rawLine in header.split(whereSeparator: \.isNewline) {
            let parts = rawLine.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard let key = parts.first else { continue }
            switch key {
            case "format":
                guard parts.count >= 2 else { break }
                encoding = parts[1] == "binary_little_endian" ? .little : parts[1] == "binary_big_endian" ? .big : .ascii
            case "element":
                guard parts.count >= 3, let n = Int(parts[2]), n >= 0 else { throw Print3DError.corrupt("PLY element") }
                elements.append(Element(name: parts[1], count: n, properties: []))
            case "property":
                guard !elements.isEmpty else { break }
                if parts.count >= 5, parts[1] == "list", let c = ScalarType(parts[2]), let t = ScalarType(parts[3]) {
                    elements[elements.count - 1].properties.append(Property(name: parts[4], type: t, listCount: c))
                } else if parts.count >= 3, let t = ScalarType(parts[1]) {
                    elements[elements.count - 1].properties.append(Property(name: parts[2], type: t, listCount: nil))
                } else {
                    throw Print3DError.unsupported("PLY property")
                }
            case "comment", "obj_info":
                if comments.count < 4 { comments.append(parts.dropFirst().joined(separator: " ")) }
            default: break
            }
        }
        guard let vertexElement = elements.first(where: { $0.name == "vertex" }) else { throw Print3DError.notRecognized("PLY without vertices") }
        guard elements.allSatisfy({ $0.properties.count <= maxProperties }) else { throw Print3DError.unsupported("PLY with too many properties") }
        let hasFaces = elements.contains { $0.name == "face" && $0.count > 0 }
        // Point clouds are measured, not stored, so only meshes have a vertex limit.
        guard !hasFaces || vertexElement.count <= MeshLimits.maxVertices else { throw Print3DError.tooLarge("PLY vertices") }

        var positions: [Float] = []
        var vertexColour: [UInt16] = []
        var indices: [UInt32] = []
        var palette = ThreeMF.PaletteBuilder()
        var partial: PartialReason?
        var cloud = Bounds3D()
        var points = 0
        let names = vertexElement.properties.map(\.name)
        let ix = names.firstIndex(of: "x"), iy = names.firstIndex(of: "y"), iz = names.firstIndex(of: "z")
        let ir = names.firstIndex(of: "red") ?? names.firstIndex(of: "diffuse_red")
        let ig = names.firstIndex(of: "green") ?? names.firstIndex(of: "diffuse_green")
        let ib = names.firstIndex(of: "blue") ?? names.firstIndex(of: "diffuse_blue")
        guard let ix, let iy, let iz else { throw Print3DError.notRecognized("PLY without x/y/z") }
        let hasColour = hasFaces && ir != nil && ig != nil && ib != nil
        if hasFaces { // header counts are only trusted as far as the file could hold them
            positions.reserveCapacity(min(vertexElement.count, data.count / 6) * 3)
        }

        try data.withUnsafeBytes { raw in
            guard let b = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var cursor = Cursor(b: b, end: raw.count, p: bodyStart, encoding: encoding)
            var values = [Double](repeating: 0, count: vertexElement.properties.count)
            var list: [Int] = []
            // An element without properties takes no bytes: its declared count means nothing.
            for element in elements where !element.properties.isEmpty {
                for n in 0..<element.count {
                    if n & 0x3FFF == 0 && deadline.expired { partial = .timeBudget; return }
                    if element.name == "vertex" {
                        for (pi, prop) in element.properties.enumerated() {
                            if let ct = prop.listCount {
                                guard let c = cursor.read(ct) else { partial = .incompleteFile; return }
                                for _ in 0..<max(0, min(Int(clamped: c), 1 << 16)) { guard cursor.read(prop.type) != nil else { partial = .incompleteFile; return } }
                            } else {
                                guard let v = cursor.read(prop.type) else { partial = .incompleteFile; return }
                                if pi < values.count { values[pi] = v } // a second "vertex" element may be longer
                            }
                        }
                        let p = SIMD3(Float(values[ix]), Float(values[iy]), Float(values[iz]))
                        points += 1
                        guard hasFaces else { cloud.add(p); continue }
                        if positions.count >= MeshLimits.maxVertices * 3 { partial = .tooLarge; return }
                        positions.append(p.x); positions.append(p.y); positions.append(p.z)
                        if hasColour {
                            let isFloat = vertexElement.properties[ir!].type == .f32 || vertexElement.properties[ir!].type == .f64
                            let s: Double = isFloat ? 1 : 255
                            let q = { (v: Double) -> Float in Float((min(max(v / s, 0), 1) * 15).rounded() / 15) }
                            vertexColour.append(palette.index(of: RGBA(q(values[ir!]), q(values[ig!]), q(values[ib!]))))
                        }
                    } else if element.name == "face" {
                        var gotIndices = false
                        for prop in element.properties {
                            if let ct = prop.listCount {
                                guard let c = cursor.read(ct) else { partial = .incompleteFile; return }
                                let count = Int(clamped: c)
                                guard count >= 0, count <= 1 << 16 else { throw Print3DError.corrupt("PLY face list") }
                                list.removeAll(keepingCapacity: true)
                                for _ in 0..<count {
                                    guard let v = cursor.read(prop.type) else { partial = .incompleteFile; return }
                                    list.append(Int(clamped: v))
                                }
                                if !gotIndices && (prop.name == "vertex_indices" || prop.name == "vertex_index") {
                                    gotIndices = true
                                    let vc = vertexElement.count
                                    if list.count >= 3 {
                                        for t in 1..<(list.count - 1) {
                                            let a = list[0], p = list[t], q = list[t + 1]
                                            guard a >= 0, p >= 0, q >= 0, a < vc, p < vc, q < vc else { continue }
                                            indices.append(UInt32(a)); indices.append(UInt32(p)); indices.append(UInt32(q))
                                        }
                                    }
                                }
                            } else {
                                guard cursor.read(prop.type) != nil else { partial = .incompleteFile; return }
                            }
                        }
                        if indices.count / 3 > MeshLimits.maxTriangles { partial = .tooLarge; return }
                    } else {
                        for prop in element.properties {
                            if let ct = prop.listCount {
                                guard let c = cursor.read(ct) else { partial = .incompleteFile; return }
                                for _ in 0..<max(0, min(Int(clamped: c), 1 << 16)) { guard cursor.read(prop.type) != nil else { partial = .incompleteFile; return } }
                            } else {
                                guard cursor.read(prop.type) != nil else { partial = .incompleteFile; return }
                            }
                        }
                    }
                }
            }
        }
        let formatRow = (L10n.t("Format"), "PLY (\(encoding == .ascii ? "ASCII" : L10n.t("binary")))")
        if !hasFaces { // point cloud: no surface to draw, but its facts are worth a panel
            var model = Model3D(format: "PLY")
            model.unit = .undefined
            model.partialReason = partial
            var rows = [(L10n.t("Points"), Format.count(points)), formatRow]
            if !cloud.isEmpty { rows.insert((L10n.t("Size"), Format.dimensions(cloud.size, unit: .undefined)), at: 0) }
            model.sections = [InfoSection(L10n.t("Point cloud"), rows)]
            model.notes = [L10n.t("Point clouds have no surface to draw.")]
            if let partial { model.notes.append(partial.note) }
            return model
        }
        guard !indices.isEmpty else { throw Print3DError.noGeometry("PLY without usable faces") }
        // Drop indices that point past the vertices actually read (truncated files).
        let vc = UInt32(positions.count / 3)
        if indices.contains(where: { $0 >= vc }) {
            var clean: [UInt32] = []
            clean.reserveCapacity(indices.count)
            var t = 0
            while t + 2 < indices.count {
                if indices[t] < vc && indices[t + 1] < vc && indices[t + 2] < vc { clean.append(contentsOf: indices[t...t + 2]) }
                t += 3
            }
            indices = clean
            partial = partial ?? .incompleteFile
            guard !indices.isEmpty else { throw Print3DError.noGeometry("PLY without usable faces") }
        }
        var model = Model3D(format: "PLY")
        model.upAxis = .y
        model.unit = .undefined
        var mesh = TriangleMesh(positions: positions, indices: indices)
        if hasColour && vertexColour.count == positions.count / 3 {
            var tc: [UInt16] = []
            tc.reserveCapacity(indices.count / 3)
            var t = 0
            while t + 2 < indices.count { tc.append(vertexColour[Int(indices[t])]); t += 3 }
            mesh.triangleColors = tc
        }
        let stats = MeshStats(mesh)
        model.parts = [MeshPart(name: "PLY", mesh: mesh.simplified(limit: drawn, stats: stats), stats: stats)]
        model.palette = palette.colors
        model.partialReason = partial
        var rows = model.modelSection().rows
        rows.append((L10n.t("Vertices"), Format.count(positions.count / 3)))
        rows.append(formatRow)
        if let c = comments.first, !c.isEmpty { rows.append((L10n.t("Notes"), c)) }
        model.sections = [InfoSection(L10n.t("Model"), rows)]
        if let partial { model.notes.append(partial.note) }
        return model
    }

    struct Cursor {
        let b: UnsafePointer<UInt8>
        let end: Int
        var p: Int
        let encoding: Encoding

        mutating func read(_ t: ScalarType) -> Double? {
            switch encoding {
            case .ascii:
                while p < end && ASCII.isSpace(b[p]) { p += 1 }
                guard let (v, n) = FastNumber.parseDouble(b, p, end) else { return nil }
                p = n
                return v
            case .little, .big:
                let size = t.size
                guard p + size <= end else { return nil }
                var raw: UInt64 = 0
                if encoding == .little {
                    for k in 0..<size { raw |= UInt64(b[p + k]) << (8 * UInt64(k)) }
                } else {
                    for k in 0..<size { raw = raw << 8 | UInt64(b[p + k]) }
                }
                p += size
                switch t {
                case .i8: return Double(Int8(truncatingIfNeeded: raw))
                case .u8: return Double(UInt8(truncatingIfNeeded: raw))
                case .i16: return Double(Int16(truncatingIfNeeded: raw))
                case .u16: return Double(UInt16(truncatingIfNeeded: raw))
                case .i32: return Double(Int32(truncatingIfNeeded: raw))
                case .u32: return Double(UInt32(truncatingIfNeeded: raw))
                case .f32: let f = Float(bitPattern: UInt32(truncatingIfNeeded: raw)); return f.isFinite ? Double(f) : 0
                case .f64: let d = Double(bitPattern: raw); return d.isFinite ? d : 0
                }
            }
        }
    }
}

extension FileReading {
    /// Memory-maps a file for a byte parser (no copy); refuses files above `maxBytes`.
    static func mappedForParsing(_ url: URL, maxBytes: Int64) throws -> Data {
        do { return try FileReading.mapped(url, maxBytes: maxBytes) } catch FileReadingError.tooLarge(_, let size) {
            throw Print3DError.tooLarge("\(size) bytes")
        }
    }
}
