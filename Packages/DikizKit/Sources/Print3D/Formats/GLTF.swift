import Core
import Foundation

/// glTF 2.0 / GLB reader: meshes (triangles, strips, fans), node hierarchy transforms,
/// base colour factors, vertex colours, embedded base-colour textures (one colour per triangle), embedded
/// buffers (GLB BIN chunk, data: URIs). External .bin and image files are not read (Quick Look sandbox
/// gives access to this one file only).
public enum GLTF {
    public static let maxBytes: Int64 = 512 * 1024 * 1024
    /// The JSON (with base64 buffers in a .gltf) is decoded as a whole, unlike a GLB's binary chunk.
    public static let maxJSONBytes = 128 * 1024 * 1024
    /// Values in it. Foundation needs about 50 bytes for each, so `[[],[],…` would multiply in memory.
    static let maxJSONValues = 4_000_000

    /// Totals over all primitives of a file. Vertices, indices and triangles are what is copied out of
    /// the buffers (an accessor used again is not copied again); a buffer cannot hold more than its size
    /// allows, so a small file gets a small budget however its accessors overlap. `placed` counts the
    /// triangles of every node.
    struct Budgets {
        var vertices: ByteBudget
        var indices: ByteBudget
        var built = ByteBudget(2 * MeshLimits.maxTriangles)
        var placed = ByteBudget(2 * MeshLimits.maxTriangles)
        var instances = ByteBudget(2 * MeshLimits.maxInstances)     // nodes and the primitives they place

        init(bufferBytes: Int) {
            vertices = ByteBudget(min(2 * MeshLimits.maxVertices, 2_000_000 + bufferBytes / 4))
            indices = ByteBudget(min(6 * MeshLimits.maxTriangles, 6_000_000 + bufferBytes))
        }
    }

    public static func load(url: URL, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        let data = try FileReading.mappedForParsing(url, maxBytes: maxBytes)
        return try parse(data, deadline: deadline, drawn: drawn)
    }

    public static func parse(_ data: Data, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        try parse(data, deadline: deadline, drawn: drawn, budgets: nil)
    }

    static func parse(_ data: Data, deadline: Deadline = .none, drawn: Int = MeshLimits.previewTriangles, budgets given: Budgets?) throws -> Model3D {
        var json: Data
        var bin: Data?
        let isGLB = data.hasPrefix(Array("glTF".utf8))
        if isGLB {
            (json, bin) = try splitGLB(data)
        } else {
            json = data
        }
        guard json.count <= maxJSONBytes, values(in: json) <= maxJSONValues else { throw Print3DError.tooLarge("glTF JSON") }
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else {
            throw Print3DError.corrupt("glTF JSON")
        }
        var notes = Set<String>()
        let asset = root["asset"] as? [String: Any]
        let buffers = (root["buffers"] as? [[String: Any]]) ?? []
        var bufferData: [Data?] = []
        for (i, b) in buffers.enumerated() {
            if let uri = b["uri"] as? String {
                if uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") {
                    bufferData.append(Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters))
                } else {
                    bufferData.append(nil)
                    notes.insert(L10n.t("External files are not available in Quick Look."))
                }
            } else {
                bufferData.append(i == 0 ? bin : nil)
            }
        }
        var budgets = given ?? Budgets(bufferBytes: bufferData.reduce(0) { $0 + ($1?.count ?? 0) })
        let views = (root["bufferViews"] as? [[String: Any]]) ?? []
        let accessors = (root["accessors"] as? [[String: Any]]) ?? []
        let meshes = (root["meshes"] as? [[String: Any]]) ?? []
        let nodes = (root["nodes"] as? [[String: Any]]) ?? []
        let materials = (root["materials"] as? [[String: Any]]) ?? []
        let used = Set((root["extensionsUsed"] as? [String]) ?? [])
        if used.contains("KHR_draco_mesh_compression") || used.contains("EXT_meshopt_compression") || used.contains("KHR_meshopt_compression") {
            notes.insert(L10n.t("Compressed meshes (Draco/meshopt) are not supported."))
        }

        var palette = ThreeMF.PaletteBuilder()
        // Factors and vertex colours are linear (glTF 2.0, 3.9.2); palettes are sRGB.
        func srgb(_ x: Float) -> Float {
            let v = min(max(x.isFinite ? x : 0, 0), 1)
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        var materialColour: [UInt16] = []
        var materialFactor: [SIMD3<Float>] = []
        var materialTexture: [(texture: Int, texCoord: Int)?] = []
        for m in materials {
            var c = RGBA.model
            materialFactor.append(SIMD3(repeating: 1))
            let base = (m["pbrMetallicRoughness"] as? [String: Any])?["baseColorTexture"] as? [String: Any]
            materialTexture.append((base?["index"] as? Int).map { ($0, (base?["texCoord"] as? Int) ?? 0) })
            if let pbr = m["pbrMetallicRoughness"] as? [String: Any], let f = pbr["baseColorFactor"] as? [NSNumber], f.count >= 3 {
                materialFactor[materialFactor.count - 1] = SIMD3(f[0].floatValue, f[1].floatValue, f[2].floatValue)
                c = RGBA(srgb(f[0].floatValue), srgb(f[1].floatValue), srgb(f[2].floatValue), f.count > 3 ? f[3].floatValue : 1)
                // Textured materials often have a white factor: keep the neutral model colour then.
                if pbr["baseColorTexture"] != nil && c.r > 0.99 && c.g > 0.99 && c.b > 0.99 { c = .model }
            }
            materialColour.append(palette.index(of: c))
        }

        let textures = (root["textures"] as? [[String: Any]]) ?? []
        let images = (root["images"] as? [[String: Any]]) ?? []
        let samplers = (root["samplers"] as? [[String: Any]]) ?? []
        var textureCache: [Int: GLTFTexture?] = [:]
        var imageCache: [[Int]: GLTFTexture?] = [:]     // image and wrap modes: textures can share an image
        /// Decoded base-colour texture: image from a buffer view (GLB) or a data: URI; nil if missing or external.
        func texture(_ index: Int) -> GLTFTexture? {
            if let cached = textureCache[index] { return cached }
            var result: GLTFTexture?
            defer { textureCache.updateValue(result, forKey: index) }
            guard index >= 0, index < textures.count else { return nil }
            let t = textures[index]
            let webp = ((t["extensions"] as? [String: Any])?["EXT_texture_webp"] as? [String: Any])?["source"] as? Int
            guard let si = (t["source"] as? Int) ?? webp, si >= 0, si < images.count else { return nil }
            let image = images[si]
            var wrapS = 10497, wrapT = 10497
            if let si = t["sampler"] as? Int, si >= 0, si < samplers.count {
                wrapS = (samplers[si]["wrapS"] as? Int) ?? wrapS
                wrapT = (samplers[si]["wrapT"] as? Int) ?? wrapT
            }
            if let shared = imageCache[[si, wrapS, wrapT]] { result = shared; return result }
            var bytes: Data?
            if let vi = image["bufferView"] as? Int, vi >= 0, vi < views.count {
                let view = views[vi]
                let offset = (view["byteOffset"] as? Int) ?? 0, length = (view["byteLength"] as? Int) ?? 0
                if let bi = view["buffer"] as? Int, bi >= 0, bi < bufferData.count, let buffer = bufferData[bi],
                   offset >= 0, length > 0, offset <= buffer.count, length <= buffer.count - offset {
                    bytes = buffer.subdata(in: (buffer.startIndex + offset)..<(buffer.startIndex + offset + length))
                }
            } else if let uri = image["uri"] as? String {
                if uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") {
                    bytes = Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters)
                } else {
                    notes.insert(L10n.t("External files are not available in Quick Look."))
                }
            }
            result = bytes.flatMap { GLTFTexture(data: $0, wrapS: wrapS, wrapT: wrapT) }
            // 256 KB each at most: a file with more images than this reads some of them again.
            if imageCache.count >= 256 { imageCache = [:]; textureCache = [:] }
            imageCache.updateValue(result, forKey: [si, wrapS, wrapT])
            return result
        }

        struct Location { var buffer: Data; var start: Int; var stride: Int; var count: Int; var componentType: Int; var componentSize: Int; var normalized: Bool }
        /// Checks an accessor against its buffer. Offsets and strides are file data: bounded before any arithmetic.
        func locate(_ index: Int, components want: Int) -> Location? {
            guard index >= 0, index < accessors.count else { return nil }
            let a = accessors[index]
            guard let count = a["count"] as? Int, count >= 0, count <= 3 * MeshLimits.maxTriangles,
                  let type = a["type"] as? String, let ct = a["componentType"] as? Int else { return nil }
            let comps = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16][type] ?? 0
            guard comps >= want, let viewIndex = a["bufferView"] as? Int, viewIndex >= 0, viewIndex < views.count else { return nil }
            let view = views[viewIndex]
            guard let bi = view["buffer"] as? Int, bi >= 0, bi < bufferData.count, let buffer = bufferData[bi] else { return nil }
            let viewOffset = (view["byteOffset"] as? Int) ?? 0
            let accOffset = (a["byteOffset"] as? Int) ?? 0
            let csize = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][ct] ?? 0
            guard csize > 0 else { return nil }
            let stride = max((view["byteStride"] as? Int) ?? 0, comps * csize)
            let valid = 0...buffer.count
            guard valid.contains(viewOffset), valid.contains(accOffset), valid.contains(stride) || count <= 1,
                  count == 0 || viewOffset + accOffset + (count - 1) * (count > 1 ? stride : 0) + comps * csize <= buffer.count else { return nil }
            return Location(buffer: buffer, start: viewOffset + accOffset, stride: count > 1 ? stride : 0, count: count, componentType: ct, componentSize: csize,
                            normalized: (a["normalized"] as? Bool) ?? false)
        }

        /// Triangle indices, read as integers (a Float only holds them exactly up to 2^24).
        func accessorIndices(_ index: Int) -> [UInt32]? {
            guard let l = locate(index, components: 1), [5121, 5123, 5125].contains(l.componentType) else { return nil }
            return l.buffer.withUnsafeBytes { raw in
                (0..<l.count).map { i in
                    let p = l.start + i * l.stride
                    switch l.componentType {
                    case 5125: return raw.loadUnaligned(fromByteOffset: p, as: UInt32.self)
                    case 5123: return UInt32(raw.loadUnaligned(fromByteOffset: p, as: UInt16.self))
                    default: return UInt32(raw[p])
                    }
                }
            }
        }

        func accessorFloats(_ index: Int, components want: Int) -> [Float]? {
            guard let l = locate(index, components: want) else { return nil }
            let normalized = l.normalized
            var out = [Float](repeating: 0, count: l.count * want)
            l.buffer.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                for i in 0..<l.count {
                    let p = base + l.start + i * l.stride
                    for k in 0..<want {
                        let q = p + k * l.componentSize
                        var v: Float
                        switch l.componentType {
                        case 5126: v = q.loadUnaligned(as: Float.self)
                        case 5125: v = Float(q.loadUnaligned(as: UInt32.self))
                        case 5123: v = Float(q.loadUnaligned(as: UInt16.self)); if normalized { v /= 65535 }
                        case 5122: v = Float(q.loadUnaligned(as: Int16.self)); if normalized { v = max(v / 32767, -1) }
                        case 5121: v = Float(q.load(as: UInt8.self)); if normalized { v /= 255 }
                        default: v = Float(q.load(as: Int8.self)); if normalized { v = max(v / 127, -1) }
                        }
                        out[i * want + k] = v.isFinite ? v : 0
                    }
                }
            }
            return out
        }

        var partial: PartialReason?
        var sameAccessor: [[AnyHashable]: Int] = [:]
        /// First accessor that reads the same values: some exporters write one for every primitive.
        func shared(_ index: Int) -> Int {
            guard index >= 0, index < accessors.count else { return index }
            let a = accessors[index]
            let key = ["bufferView", "byteOffset", "count", "componentType", "type", "normalized"].map { (a[$0] as? AnyHashable) ?? AnyHashable(0) }
            if let first = sameAccessor[key] { return first }
            sameAccessor[key] = index
            return index
        }

        /// Positions of an accessor, read once. nil: broken, or `partial` says why not.
        var positionCache: [Int: [Float]] = [:]
        func positions(_ index: Int) -> [Float]? {
            if let p = positionCache[index] { return p }
            guard let at = locate(index, components: 3), at.count > 0 else { return nil }
            guard at.count <= MeshLimits.maxVertices, budgets.vertices.take(at.count) else { partial = .tooLarge; return nil }
            let p = accessorFloats(index, components: 3)
            positionCache[index] = p
            return p
        }

        struct TriangleKey: Hashable { var indices: Int?; var mode: Int; var vertices: Int }
        /// Triangle list of a primitive (strips and fans unrolled, corners outside the vertices dropped),
        /// made once for all primitives that share it.
        var triangleCache: [TriangleKey: [UInt32]] = [:]
        func triangles(_ key: TriangleKey) -> [UInt32]? {
            if let t = triangleCache[key] { return t }
            let count: Int
            if let ii = key.indices {
                guard let l = locate(ii, components: 1), [5121, 5123, 5125].contains(l.componentType) else { return nil }
                count = l.count
            } else { count = key.vertices }
            // Strips and fans: one triangle for each index.
            guard budgets.indices.take(key.mode == 4 ? count : 3 * count) else { partial = .tooLarge; return nil }
            let vcount = key.vertices
            let idx = key.indices.map { accessorIndices($0) ?? [] } ?? (0..<UInt32(vcount)).map { $0 }
            var tris: [UInt32] = []
            switch key.mode {
            case 5:
                if idx.count >= 3 {
                    for i in 0..<(idx.count - 2) {
                        if i % 2 == 0 { tris += [idx[i], idx[i + 1], idx[i + 2]] } else { tris += [idx[i + 1], idx[i], idx[i + 2]] }
                    }
                }
            case 6:
                if idx.count >= 3 { for i in 1..<(idx.count - 1) { tris += [idx[0], idx[i], idx[i + 1]] } }
            default:
                tris = idx.count % 3 == 0 ? idx : Array(idx.prefix(idx.count - idx.count % 3))
            }
            if tris.contains(where: { Int($0) >= vcount }) {
                var clean: [UInt32] = []
                clean.reserveCapacity(tris.count)
                var t = 0
                while t + 2 < tris.count {
                    if Int(tris[t]) < vcount && Int(tris[t + 1]) < vcount && Int(tris[t + 2]) < vcount {
                        clean.append(tris[t]); clean.append(tris[t + 1]); clean.append(tris[t + 2])
                    }
                    t += 3
                }
                tris = clean
            }
            triangleCache[key] = tris
            return tris
        }

        // Mesh cache in local coordinates.
        var meshCache: [Int: [TriangleMesh]] = [:]
        func meshPrimitives(_ mi: Int) -> [TriangleMesh] {
            if let m = meshCache[mi] { return m }
            var out: [TriangleMesh] = []
            guard mi >= 0, mi < meshes.count else { return out }
            for prim in (meshes[mi]["primitives"] as? [[String: Any]]) ?? [] {
                if deadline.expired { partial = .timeBudget; break }
                let mode = (prim["mode"] as? Int) ?? 4
                guard mode == 4 || mode == 5 || mode == 6 else { continue }
                if let ext = prim["extensions"] as? [String: Any], ext["KHR_draco_mesh_compression"] != nil { continue }
                guard let attrs = prim["attributes"] as? [String: Any], let pi = attrs["POSITION"] as? Int else { continue }
                guard let pos = positions(shared(pi)) else { if partial != nil { break }; continue }
                let vcount = pos.count / 3
                guard let tris = triangles(TriangleKey(indices: (prim["indices"] as? Int).map(shared), mode: mode, vertices: vcount)) else { if partial != nil { break }; continue }
                if tris.isEmpty { continue }
                guard budgets.built.take(tris.count / 3) else { partial = .tooLarge; break }
                var mesh = TriangleMesh(positions: pos, indices: tris)
                let material = (prim["material"] as? Int).flatMap { materialColour.indices.contains($0) ? $0 : nil }
                if let material { mesh.colorIndex = materialColour[material] }
                // COLOR_0 multiplies the base colour. One colour per triangle (its first corner), in
                // steps of 1/15, like vertex colours in OBJ and PLY.
                if let ci = attrs["COLOR_0"] as? Int, let rgb = accessorFloats(ci, components: 3), rgb.count == vcount * 3 {
                    let factor = material.map { materialFactor[$0] } ?? SIMD3(repeating: 1)
                    func q(_ v: Float) -> Float { (srgb(v) * 15).rounded() / 15 }
                    let perVertex = (0..<vcount).map { v in
                        palette.index(of: RGBA(q(rgb[v * 3] * factor.x), q(rgb[v * 3 + 1] * factor.y), q(rgb[v * 3 + 2] * factor.z)))
                    }
                    mesh.triangleColors = stride(from: 0, to: tris.count - 2, by: 3).map { perVertex[Int(tris[$0])] }
                }
                // Base-colour texture × factor (× COLOR_0): one colour per triangle, sampled at its centre
                // (counted twice) and corners, in the same 1/15 steps.
                if let material, let tex = materialTexture[material],
                   let ti = attrs["TEXCOORD_\(tex.texCoord)"] as? Int, let uv = accessorFloats(ti, components: 2), uv.count == vcount * 2,
                   let image = texture(tex.texture) {
                    let factor = materialFactor[material]
                    let vertexRGB = (attrs["COLOR_0"] as? Int).flatMap { accessorFloats($0, components: 3) }.flatMap { $0.count == vcount * 3 ? $0 : nil }
                    func linear(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                    func q(_ v: Float) -> Float { (srgb(v) * 15).rounded() / 15 }
                    mesh.triangleColors = stride(from: 0, to: tris.count - 2, by: 3).map { t in
                        let a = Int(tris[t]), b = Int(tris[t + 1]), c = Int(tris[t + 2])
                        var sum = image.sample(u: (uv[a * 2] + uv[b * 2] + uv[c * 2]) / 3, v: (uv[a * 2 + 1] + uv[b * 2 + 1] + uv[c * 2 + 1]) / 3) * 2
                        for k in [a, b, c] { sum += image.sample(u: uv[k * 2], v: uv[k * 2 + 1]) }
                        let s = sum / 5
                        var lin = SIMD3(linear(s.x), linear(s.y), linear(s.z)) * factor
                        if let rgb = vertexRGB { lin *= SIMD3(rgb[a * 3], rgb[a * 3 + 1], rgb[a * 3 + 2]) }
                        return palette.index(of: RGBA(q(lin.x), q(lin.y), q(lin.z)))
                    }
                }
                out.append(mesh)
            }
            meshCache[mi] = out
            return out
        }

        var sources: [PartSource] = []
        /// Primitives of a mesh for one node, as many as still fit.
        func place(_ mi: Int, _ transform: Transform3D) -> [MeshInstance] {
            var out: [MeshInstance] = []
            for m in meshPrimitives(mi) {
                guard budgets.placed.take(m.triangleCount), budgets.instances.take(1) else { partial = .tooLarge; break }
                out.append(MeshInstance(mesh: m, transform: transform))
            }
            return out
        }
        func visit(_ ni: Int, _ parent: Transform3D, depth: Int) {
            guard depth < 64, ni >= 0, ni < nodes.count, partial == nil else { return }
            if deadline.expired { partial = .timeBudget; return }
            guard budgets.instances.take(1) else { partial = .tooLarge; return }
            let n = nodes[ni]
            var local = Transform3D.identity
            if let m = n["matrix"] as? [NSNumber], m.count == 16 {
                local = Transform3D.fromColumnMajor4x4(m.map(\.floatValue))
            } else {
                local = Transform3D.trs(t: (n["translation"] as? [NSNumber])?.map(\.floatValue),
                                        r: (n["rotation"] as? [NSNumber])?.map(\.floatValue),
                                        s: (n["scale"] as? [NSNumber])?.map(\.floatValue))
            }
            let world = local.then(parent)
            if let mi = n["mesh"] as? Int {
                let instances = place(mi, world)
                if !instances.isEmpty {
                    let name = (n["name"] as? String) ?? (meshes[mi]["name"] as? String) ?? "Mesh \(mi)"
                    sources.append(PartSource(name: name, plate: nil, instances: instances))
                }
            }
            for c in (n["children"] as? [Int]) ?? [] { visit(c, world, depth: depth + 1) }
        }
        let scenes = (root["scenes"] as? [[String: Any]]) ?? []
        let sceneIndex = (root["scene"] as? Int) ?? 0
        if sceneIndex >= 0, sceneIndex < scenes.count, let roots = scenes[sceneIndex]["nodes"] as? [Int] {
            for r in roots { visit(r, .identity, depth: 0) }
        } else if !nodes.isEmpty {
            // No scene: treat nodes that are nobody's child as roots.
            var isChild = Set<Int>()
            for n in nodes { for c in (n["children"] as? [Int]) ?? [] { isChild.insert(c) } }
            for i in nodes.indices where !isChild.contains(i) { visit(i, .identity, depth: 0) }
        } else {
            for mi in meshes.indices where partial == nil {
                if deadline.expired { partial = .timeBudget }
                for i in place(mi, .identity) { sources.append(PartSource(name: "Mesh \(mi)", plate: nil, instances: [i])) }
            }
        }
        meshCache = [:]
        positionCache = [:]
        triangleCache = [:]
        let parts = PartBuilder.build(sources, limit: drawn)
        sources = []

        var model = Model3D(format: isGLB ? "GLB" : "glTF")
        model.upAxis = .y
        model.unit = .metre
        model.parts = parts
        model.palette = palette.colors
        model.partialReason = partial
        var rows = model.modelSection().rows
        rows.append((L10n.t("Meshes"), "\(meshes.count)"))
        rows.append((L10n.t("Nodes"), "\(nodes.count)"))
        model.sections.append(InfoSection(L10n.t("Model"), rows))
        var file: [(String, String)] = [(L10n.t("Format"), isGLB ? "GLB (glTF binary)" : "glTF (JSON)")]
        if let g = asset?["generator"] as? String { file.append((L10n.t("Generator"), g)) }
        if let v = asset?["version"] as? String { file.append((L10n.t("Version"), v)) }
        file.append((L10n.t("Materials"), "\(materials.count)"))
        if !textures.isEmpty { file.append((L10n.t("Textures"), "\(textures.count)")) }
        model.sections.append(InfoSection(L10n.t("File"), file))
        let animations = (root["animations"] as? [[String: Any]]) ?? []
        if !animations.isEmpty {
            var arows = animations.prefix(10).enumerated().map { (i, a) in ((a["name"] as? String) ?? "#\(i)", "\((a["channels"] as? [Any])?.count ?? 0) \(L10n.t("channels"))") }
            if animations.count > 10 { arows.append(("+\(animations.count - 10) \(L10n.t("more"))", "")) }
            model.sections.append(InfoSection(L10n.t("Animations"), arows))
        }
        model.notes = Array(notes).sorted()
        if let partial { model.notes.append(partial.note) }
        if parts.isEmpty && model.notes.isEmpty { model.notes.append(L10n.t("No geometry found.")) }
        return model
    }

    /// Upper bound for the number of JSON values: one per separator or bracket.
    private static func values(in json: Data) -> Int {
        json.withUnsafeBytes { raw in
            raw.reduce(into: 0) { n, c in if c == 44 || c == 91 || c == 123 { n += 1 } }
        }
    }

    static func splitGLB(_ data: Data) throws -> (Data, Data?) {
        try data.withReader { r in
            guard r.matches("glTF", at: 0), let version = r.u32le(4), version == 2, let length = r.u32le(8) else {
                throw Print3DError.notRecognized("GLB header")
            }
            let total = min(Int(length), r.count)
            var p = 12
            var json: Data?
            var bin: Data?
            while p + 8 <= total {
                guard let clen = r.u32le(p), let ctype = r.u32le(p + 4) else { break }
                let start = p + 8
                guard Int(clen) <= total - start else { throw Print3DError.truncated("GLB chunk") }
                let chunk = data[(data.startIndex + start)..<(data.startIndex + start + Int(clen))] // a slice: stays mapped
                if ctype == 0x4E4F_534A { json = chunk } else if ctype == 0x004E_4942 { bin = bin ?? chunk }
                p = start + Int(clen)
                p = (p + 3) & ~3
            }
            guard let j = json else { throw Print3DError.corrupt("GLB without JSON") }
            return (j, bin)
        }
    }
}
