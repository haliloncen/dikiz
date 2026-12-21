import AppKit
import Core
import Metal
import SceneKit
import simd

/// What a renderer draws: a model (optionally one plate), the camera and the look.
public struct RenderRequest {
    public var model: Model3D
    public var plate: Int?
    public var camera: OrbitCamera
    /// Pixel size of the output image.
    public var pixelSize: CGSize
    public var transparent = true
    public var background = RGBA(1, 1, 1, 0)
    /// Show the printer bed (preview) or only a small grid under the model (thumbnail).
    public var fullBed = false
    public var dark = false

    public init(model: Model3D, plate: Int? = nil, camera: OrbitCamera? = nil, pixelSize: CGSize) {
        self.model = model; self.plate = plate; self.pixelSize = pixelSize
        self.camera = camera ?? OrbitCamera.fitting(model: model, plate: plate, aspect: pixelSize.width / max(pixelSize.height, 1))
    }
}

/// Draws still images. The live view has its own path (`SceneBuilder.scene` in an SCNView; SceneKit
/// is soft-deprecated, so it stays behind that one function).
public protocol MeshRenderer {
    func render(_ request: RenderRequest) -> CGImage?
}

/// Orbit camera around a target, in SceneKit (Y-up) coordinates.
public struct OrbitCamera: Equatable, Sendable {
    public var target: SIMD3<Float>
    public var azimuth: Float      // radians, 0 = looking from +Z (front)
    public var elevation: Float    // radians
    public var distance: Float
    public var fieldOfView: Float = 30 // degrees, vertical

    public static let defaultAzimuth: Float = 35 * .pi / 180
    public static let defaultElevation: Float = 32 * .pi / 180

    public var position: SIMD3<Float> {
        target + distance * SIMD3(cos(elevation) * sin(azimuth), sin(elevation), cos(elevation) * cos(azimuth))
    }

    /// Elevated isometric view that fits the model bounds tightly (flat print parts stay visible).
    public static func fitting(model: Model3D, plate: Int?, aspect: CGFloat,
                               azimuth: Float = defaultAzimuth, elevation: Float = defaultElevation, margin: Float = 1.08) -> OrbitCamera {
        let b = SceneBuilder.sceneBounds(model: model, plate: plate)
        guard !b.isEmpty else { return OrbitCamera(target: .zero, azimuth: azimuth, elevation: elevation, distance: 10) }
        let target = b.center
        var cam = OrbitCamera(target: target, azimuth: azimuth, elevation: elevation, distance: 1)
        let forward = simd_normalize(cam.position - target)        // toward the camera
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), forward))
        let up = simd_cross(forward, right)
        let tanV = tan(cam.fieldOfView * .pi / 360)
        let tanH = tanV * Float(max(aspect, 0.05))
        var d: Float = 0
        for i in 0..<8 {
            let corner = SIMD3<Float>(i & 1 == 0 ? b.min.x : b.max.x, i & 2 == 0 ? b.min.y : b.max.y, i & 4 == 0 ? b.min.z : b.max.z) - target
            let x = abs(simd_dot(corner, right)), y = abs(simd_dot(corner, up)), z = simd_dot(corner, forward)
            d = max(d, z + x / tanH, z + y / tanV)
        }
        cam.distance = max(d * margin, b.radius * 0.1, 1e-3)
        return cam
    }

    /// A camera fitted for a picture `inset` points shorter, moved so that in a picture `height` points
    /// high the model keeps its size and sits above the bottom `inset` (where a floating cluster is).
    public func raised(clearing inset: CGFloat, of height: CGFloat) -> OrbitCamera {
        guard inset > 0, height > inset else { return self }
        var cam = self
        cam.distance = distance * Float(height / (height - inset))
        let forward = simd_normalize(position - target)
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), forward))
        let up = simd_cross(forward, right)
        // Half the inset, in scene units at the target: the picture centre moves down, the model up.
        let shift = Float(inset / height) * cam.distance * tan(fieldOfView * .pi / 360)
        cam.target -= up * shift
        return cam
    }
}

/// Builds SceneKit scenes from `Model3D` for the live view, and holds the look (colours, lights, bed)
/// that the CPU renderer shares with it.
public enum SceneBuilder {
    // Lights, relative to SceneKit's 1000 = full. Directions are those the light travels in: the key
    // light in camera axes (right, up, backward), the fill light in scene axes.
    static let ambientLight: Float = 0.38, keyLight: Float = 0.82, fillLight: Float = 0.26
    static let keyAngles = SIMD3<Float>(-0.45, -0.55, 0), fillAngles = SIMD3<Float>(0.6, 2.6, 0)
    static let keyDirection = direction(keyAngles), fillDirection = direction(fillAngles)
    static let specularGrey: Float = 0.18
    static let specular = linear(RGBA(specularGrey, 0, 0)).r

    /// Front (-Z) of a node after SceneKit's Euler angles without roll.
    private static func direction(_ e: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(-sin(e.y) * cos(e.x), sin(e.x), -cos(e.y) * cos(e.x))
    }

    /// Converts file coordinates to SceneKit (Y-up): Z-up files rotate -90° about X.
    @inline(__always) static func toScene(_ p: SIMD3<Float>, _ up: UpAxis) -> SIMD3<Float> {
        up == .z ? SIMD3(p.x, p.z, -p.y) : p
    }

    static func sceneBounds(model: Model3D, plate: Int?) -> Bounds3D {
        let b = model.bounds(plate: plate)
        guard !b.isEmpty else { return b }
        var out = Bounds3D()
        for i in 0..<8 {
            out.add(toScene(SIMD3(i & 1 == 0 ? b.min.x : b.max.x, i & 2 == 0 ? b.min.y : b.max.y, i & 4 == 0 ? b.min.z : b.max.z), model.upAxis))
        }
        return out
    }

    /// Display colour: keep very light filaments visible on white backgrounds.
    static func displayColour(_ c: RGBA) -> RGBA {
        let lum = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        if lum > 0.86 { let k: Float = 0.86 / lum; return RGBA(c.r * k, c.g * k, c.b * k, 1) }
        return RGBA(c.r, c.g, c.b, 1)
    }

    /// SceneKit reads vertex colours as linear values; palette colours are sRGB.
    static func linear(_ c: RGBA) -> RGBA {
        func f(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return RGBA(f(c.r), f(c.g), f(c.b), c.a)
    }

    /// Origin of the selected plate's bed. Bambu/Orca lay plates out on a grid with a gap of a fifth
    /// of the bed, so the cell that holds the plate's objects gives the offset.
    static func bedOffset(model: Model3D, plate: Int?, bed: Bed) -> SIMD2<Float> {
        guard plate != nil, model.plateCount > 1 else { return .zero }
        let bb = bed.bounds, c = model.bounds(plate: plate).center
        let step = (bb.max - bb.min) * 1.2
        guard step.x > 0, step.y > 0, c.x.isFinite, c.y.isFinite else { return .zero }
        return SIMD2(((c.x - bb.min.x) / step.x).rounded(.down) * step.x, ((c.y - bb.min.y) / step.y).rounded(.down) * step.y)
    }

    /// Geometry node for the model (or one plate), in SceneKit coordinates. Vertices are shared, live
    /// in Metal buffers (SceneKit copies anything else) and carry no normals: SceneKit then shades
    /// each face flat by itself. One element and material per colour.
    static func modelNode(_ model: Model3D, plate: Int?, device: MTLDevice) -> SCNNode? {
        let meshes = model.parts(onPlate: plate).map(\.mesh).filter { !$0.isEmpty }
        let vertexCount = meshes.reduce(0) { $0 + $1.vertexCount }
        var counts = [Int](repeating: 0, count: 1 << 16) // triangles per palette index
        for mesh in meshes {
            if mesh.triangleColors.count == mesh.triangleCount { for c in mesh.triangleColors { counts[Int(c)] += 1 } } else { counts[Int(mesh.colorIndex)] += mesh.triangleCount }
        }
        let colourOf = counts.indices.map { counts[$0] > 0 ? liveColour(model, UInt16($0)) : 0 }
        var perColour: [UInt32: Int] = [:]
        for (c, n) in counts.enumerated() where n > 0 { perColour[colourOf[c], default: 0] += n }
        guard vertexCount > 0, vertexCount < Int(UInt32.max),
              let vertices = device.makeBuffer(length: vertexCount * 12, options: .storageModeShared) else { return nil }
        struct Run { var buffer: MTLBuffer; var count = 0 }
        var runs: [UInt32: Run] = [:]
        for (colour, n) in perColour {
            guard let b = device.makeBuffer(length: n * 12, options: .storageModeShared) else { return nil }
            runs[colour] = Run(buffer: b)
        }
        let out = vertices.contents().bindMemory(to: Float.self, capacity: vertexCount * 3)
        var base = 0
        var bounds = Bounds3D()
        for mesh in meshes {
            mesh.positions.withUnsafeBufferPointer { p in
                for v in 0..<mesh.vertexCount {
                    let q = toScene(SIMD3(p[v * 3], p[v * 3 + 1], p[v * 3 + 2]), model.upAxis)
                    let o = (base + v) * 3
                    out[o] = q.x; out[o + 1] = q.y; out[o + 2] = q.z
                    bounds.add(q)
                }
            }
            let own = mesh.triangleColors.count == mesh.triangleCount
            var current = colourOf[Int(own ? mesh.triangleColors[0] : mesh.colorIndex)]
            var run = runs[current]
            for t in 0..<mesh.triangleCount {
                let i = mesh.indices.isEmpty ? (t * 3, t * 3 + 1, t * 3 + 2) : (Int(mesh.indices[t * 3]), Int(mesh.indices[t * 3 + 1]), Int(mesh.indices[t * 3 + 2]))
                guard max(i.0, i.1, i.2) < mesh.vertexCount else { continue }
                if own, case let colour = colourOf[Int(mesh.triangleColors[t])], colour != current {
                    runs[current] = run
                    current = colour
                    run = runs[colour]
                }
                guard let r = run else { continue }
                let q = r.buffer.contents().bindMemory(to: UInt32.self, capacity: r.buffer.length / 4) + r.count * 3
                q[0] = UInt32(base + i.0); q[1] = UInt32(base + i.1); q[2] = UInt32(base + i.2)
                run?.count += 1
            }
            runs[current] = run
            base += mesh.vertexCount
        }
        let source = SCNGeometrySource(buffer: vertices, vertexFormat: .float3, semantic: .vertex, vertexCount: vertexCount, dataOffset: 0, dataStride: 12)
        let drawn = runs.filter { $0.value.count > 0 }.sorted { $0.key < $1.key }
        let geometry = SCNGeometry(sources: [source], elements: drawn.map {
            SCNGeometryElement(buffer: $0.value.buffer, primitiveType: .triangles, primitiveCount: $0.value.count, bytesPerIndex: 4)
        })
        geometry.materials = drawn.map { colour, _ in
            let material = SCNMaterial()
            material.lightingModel = .blinn
            material.diffuse.contents = NSColor(srgbRed: CGFloat(colour >> 16 & 0xFF) / 255, green: CGFloat(colour >> 8 & 0xFF) / 255, blue: CGFloat(colour & 0xFF) / 255, alpha: 1)
            material.specular.contents = NSColor(white: CGFloat(specularGrey), alpha: 1)
            material.shininess = 0.25
            material.isDoubleSided = true
            return material
        }
        // SceneKit cannot read bounds out of a Metal buffer.
        if !bounds.isEmpty { geometry.boundingBox = (SCNVector3(bounds.min.x, bounds.min.y, bounds.min.z), SCNVector3(bounds.max.x, bounds.max.y, bounds.max.z)) }
        return SCNNode(geometry: geometry)
    }

    /// Display colour as 0xRRGGBB. Vertex-coloured scans have thousands of shades; every shade is a
    /// draw call here, so large palettes are reduced to 4 bits per channel.
    private static func liveColour(_ model: Model3D, _ index: UInt16) -> UInt32 {
        let c = displayColour(Int(index) < model.palette.count ? model.palette[Int(index)] : .model)
        let steps: Float = model.palette.count > 256 ? 7 : 255
        func byte(_ v: Float) -> UInt32 { UInt32(((v * steps).rounded() / steps * 255).rounded()) }
        return byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b)
    }

    /// Bed or footprint grid under the model.
    static func gridNode(_ grid: BedGrid, dark: Bool) -> SCNNode {
        let ends = grid.lines.flatMap { [SCNVector3($0.0.x, $0.0.y, $0.0.z), SCNVector3($0.1.x, $0.1.y, $0.1.z)] }
        let lines = SCNGeometry(sources: [SCNGeometrySource(vertices: ends)],
                                elements: [SCNGeometryElement(indices: (0..<Int32(ends.count)).map { $0 }, primitiveType: .line)])
        lines.materials = [constant(BedGrid.lineColour(dark: dark))]
        let plane = SCNPlane(width: CGFloat(grid.maxX - grid.minX), height: CGFloat(grid.maxZ - grid.minZ))
        plane.materials = [constant(BedGrid.plateColour(dark: dark))]
        let planeNode = SCNNode(geometry: plane)
        planeNode.eulerAngles.x = -.pi / 2
        planeNode.position = SCNVector3((grid.minX + grid.maxX) / 2, grid.plateY, (grid.minZ + grid.maxZ) / 2)
        let group = SCNNode()
        group.addChildNode(planeNode)
        group.addChildNode(SCNNode(geometry: lines))
        return group
    }

    private static func constant(_ c: RGBA) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
        m.isDoubleSided = true
        return m
    }

    /// Complete scene with camera and lights. Returns (scene, cameraNode); nil without Metal.
    public static func scene(_ request: RenderRequest, device: MTLDevice) -> (SCNScene, SCNNode)? {
        guard let modelNode = modelNode(request.model, plate: request.plate, device: device) else { return nil }
        let scene = SCNScene()
        scene.background.contents = request.transparent ? NSColor.clear
            : NSColor(srgbRed: CGFloat(request.background.r), green: CGFloat(request.background.g), blue: CGFloat(request.background.b), alpha: 1)
        if let grid = BedGrid(model: request.model, plate: request.plate, fullBed: request.fullBed) {
            scene.rootNode.addChildNode(gridNode(grid, dark: request.dark))
        }
        scene.rootNode.addChildNode(modelNode)
        func light(_ type: SCNLight.LightType, _ intensity: Float, _ angles: SIMD3<Float> = .zero) -> SCNNode {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = type
            node.light?.intensity = CGFloat(intensity * 1000)
            node.light?.color = NSColor.white
            node.eulerAngles = SCNVector3(angles.x, angles.y, angles.z)
            return node
        }
        scene.rootNode.addChildNode(light(.ambient, ambientLight))
        scene.rootNode.addChildNode(light(.directional, fillLight, fillAngles))
        let cameraNode = SCNNode()
        cameraNode.name = "camera"
        cameraNode.camera = SCNCamera()
        cameraNode.addChildNode(light(.directional, keyLight, keyAngles))
        apply(request.camera, to: cameraNode, reach: Reach(request))
        scene.rootNode.addChildNode(cameraNode)
        return (scene, cameraNode)
    }

    /// Sizes that place the clipping planes. They depend on model and plate only: compute them once,
    /// not for every mouse event.
    struct Reach {
        var radius: Float
        /// Diagonal of the plate: the whole bed stays visible, also when a small part stands on it.
        var bed: Float
        init(_ request: RenderRequest) {
            radius = max(sceneBounds(model: request.model, plate: request.plate).radius, 1e-3)
            bed = BedGrid(model: request.model, plate: request.plate, fullBed: request.fullBed).map { simd_length(SIMD2($0.maxX - $0.minX, $0.maxZ - $0.minZ)) } ?? 0
        }
    }

    static func apply(_ cam: OrbitCamera, to node: SCNNode, reach: Reach) {
        let p = cam.position
        node.position = SCNVector3(p.x, p.y, p.z)
        node.look(at: SCNVector3(cam.target.x, cam.target.y, cam.target.z), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        node.camera?.fieldOfView = CGFloat(cam.fieldOfView)
        node.camera?.zNear = Double(zNear(cam, reach))
        node.camera?.zFar = Double(cam.distance + reach.radius * 8 + reach.bed)
    }

    static func zNear(_ cam: OrbitCamera, _ reach: Reach) -> Float {
        max(cam.distance - reach.radius * 4, cam.distance * 0.01, 1e-4)
    }
}

/// Plate with grid lines under the model, in scene coordinates: the printer bed or a margin around
/// the model.
struct BedGrid {
    var minX, maxX, minZ, maxZ: Float
    var floorY: Float
    var plateY: Float
    var lines: [(SIMD3<Float>, SIMD3<Float>)] = []

    static func plateColour(dark: Bool) -> RGBA { dark ? RGBA(0.20, 0.20, 0.20) : RGBA(0.93, 0.93, 0.93) }
    static func lineColour(dark: Bool) -> RGBA { dark ? RGBA(0.42, 0.42, 0.42) : RGBA(0.70, 0.70, 0.70) }

    init?(model: Model3D, plate: Int?, fullBed: Bool) {
        let sb = SceneBuilder.sceneBounds(model: model, plate: plate)
        guard !sb.isEmpty else { return nil }
        floorY = sb.min.y
        minX = sb.min.x; maxX = sb.max.x; minZ = sb.min.z; maxZ = sb.max.z
        if fullBed, model.upAxis == .z, let bed = model.bed {
            let bb = bed.bounds, off = SceneBuilder.bedOffset(model: model, plate: plate, bed: bed)
            // bed (x, y) → scene (x, -y)
            minX = min(minX, bb.min.x + off.x); maxX = max(maxX, bb.max.x + off.x)
            minZ = min(minZ, -bb.max.y - off.y); maxZ = max(maxZ, -bb.min.y - off.y)
        } else {
            let pad = max(sb.size.x, sb.size.z) * 0.12 + 1
            minX -= pad; maxX += pad; minZ -= pad; maxZ += pad
        }
        let extent = max(maxX - minX, maxZ - minZ)
        guard extent.isFinite, extent > 0 else { return nil }
        plateY = floorY - extent * 0.0015
        // Grid step: 1-2-5 series giving ~8-20 cells.
        var step: Float = pow(10, floor(log10(extent / 10)))
        if extent / step > 20 { step *= 2 }
        if extent / step > 20 { step *= 2.5 }
        minX = floor(minX / step) * step; maxX = ceil(maxX / step) * step
        minZ = floor(minZ / step) * step; maxZ = ceil(maxZ / step) * step
        guard step > 0, minX.isFinite, maxX.isFinite, minZ.isFinite, maxZ.isFinite else { return nil }
        // Counted, not added up: far from the origin `x + step` can round back to x.
        for i in 0...min(Int(clamped: ((maxX - minX) / step).rounded()), 1000) {
            let x = minX + Float(i) * step
            lines.append((SIMD3(x, floorY, minZ), SIMD3(x, floorY, maxZ)))
        }
        for i in 0...min(Int(clamped: ((maxZ - minZ) / step).rounded()), 1000) {
            let z = minZ + Float(i) * step
            lines.append((SIMD3(minX, floorY, z), SIMD3(maxX, floorY, z)))
        }
    }
}
