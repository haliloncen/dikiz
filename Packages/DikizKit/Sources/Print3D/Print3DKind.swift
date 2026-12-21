import ContainerCore
import Core
import Foundation

/// Which reader handles a file (by extension, then by sniffing the first bytes).
public enum Print3DKind: String, CaseIterable, Sendable {
    case threeMF, gcode, bgcode, ufp, stl, obj, ply, gltf, step, solidworks, freecad, blend, dxf, hpgl

    public static func detect(url: URL) -> Print3DKind? {
        let name = url.lastPathComponent.lowercased()
        switch url.pathExtension.lowercased() {
        case "3mf": return .threeMF
        case "gcode", "gco", "g", "gc": return .gcode
        case "bgcode": return .bgcode
        case "ufp": return .ufp
        case "stl": return .stl
        case "obj": return .obj
        case "ply": return .ply
        case "gltf", "glb": return .gltf
        case "step", "stp": return .step
        case "sldprt", "sldasm", "slddrw": return .solidworks
        case "fcstd": return .freecad
        case "blend", "blend1", "blend2": return .blend
        case "dxf": return .dxf
        case "plt", "hpgl", "hpg", "hgl": return .hpgl
        default: break
        }
        if name.hasSuffix(".gcode.3mf") { return .threeMF }
        return sniff(url: url)
    }

    /// Content sniffing for files whose extension is unknown or generic.
    public static func sniff(url: URL) -> Print3DKind? {
        guard let head = try? FileReading.prefix(of: url, maxBytes: 4096), !head.isEmpty else { return nil }
        if head.hasPrefix(Array("GCDE".utf8)) { return .bgcode }
        if head.hasPrefix(Array("glTF".utf8)) { return .gltf }
        if head.hasPrefix(Array("ply".utf8)) { return .ply }
        if head.hasPrefix(Array("BLENDER".utf8)) { return .blend }
        let text = String(decoding: head.prefix(512), as: UTF8.self)
        if text.hasPrefix("ISO-10303-21") { return .step }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("solid") && text.contains("facet") { return .stl }
        if HPGL.sniff(head) { return .hpgl }
        return nil
    }

    public var displayName: String {
        switch self {
        case .threeMF: return "3MF"
        case .gcode: return "G-code"
        case .bgcode: return "Binary G-code"
        case .ufp: return "UFP"
        case .stl: return "STL"
        case .obj: return "OBJ"
        case .ply: return "PLY"
        case .gltf: return "glTF"
        case .step: return "STEP"
        case .solidworks: return "SolidWorks"
        case .freecad: return "FreeCAD"
        case .blend: return "Blender"
        case .dxf: return "DXF"
        case .hpgl: return "HP-GL"
        }
    }

    /// True for meshes rendered with the 3D renderer.
    public var isMesh: Bool { [.threeMF, .stl, .obj, .ply, .gltf].contains(self) }

    /// Loads a mesh model (3MF, STL, OBJ, PLY, glTF/GLB).
    /// `drawn` is the number of triangles kept for drawing; larger models are simplified while loading.
    public func loadModel(url: URL, deadline: Deadline, drawn: Int = MeshLimits.previewTriangles) throws -> Model3D {
        switch self {
        case .threeMF:
            var opts = ThreeMF.Options()
            opts.deadline = deadline
            opts.drawnTriangles = drawn
            return try ThreeMF.load(url: url, options: opts).model
        case .stl: return try STL.load(url: url, deadline: deadline, drawn: drawn)
        case .obj: return try OBJ.load(url: url, deadline: deadline, drawn: drawn)
        case .ply: return try PLY.load(url: url, deadline: deadline, drawn: drawn)
        case .gltf: return try GLTF.load(url: url, deadline: deadline, drawn: drawn)
        default: throw Print3DError.unsupported("not a mesh format")
        }
    }
}

/// Ultimaker Format Package (.ufp): OPC zip with /3D/model.gcode and /Metadata/thumbnail.png.
public enum UFP {
    public struct Package {
        public let zip: ZipArchive
        public var image: EmbeddedImage?
        /// Name of the G-code entry, read with `GCode.readPackaged`.
        public var gcode: String?
    }

    public static func read(url: URL) throws -> Package {
        let zip: ZipArchive
        do { zip = try ZipArchive(url: url) } catch { throw Print3DError.notRecognized("UFP zip: \(error)") }
        let names = zip.entries.map(\.name)
        var out = Package(zip: zip, gcode: names.first { $0.lowercased().hasSuffix(".gcode") })
        if let thumb = names.first(where: { $0.lowercased().hasSuffix("thumbnail.png") }) ?? names.first(where: { $0.lowercased().hasSuffix(".png") }),
           let entry = zip.entry(named: thumb), let png = try? zip.data(for: entry, maxBytes: 16 << 20), png.hasPrefix(ImageDecoding.pngSignature) {
            out.image = EmbeddedImage(format: .png, data: png, source: thumb).withMeasuredSize()
        }
        if out.image == nil && out.gcode == nil { throw Print3DError.notRecognized("UFP without G-code or thumbnail") }
        return out
    }
}
