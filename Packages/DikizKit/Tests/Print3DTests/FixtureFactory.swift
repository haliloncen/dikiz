import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import Print3D

/// Deterministic synthetic fixtures for every Print3D format (no real files, no secrets).
/// Tests write them into a temp directory; `DIKIZ_P3D_FIXTURE_DIR=<dir>` also exports them
/// (used for headless end-to-end renders with dikiz-render).
enum FixtureFactory {
    // MARK: - Images

    static func image(_ w: Int, _ h: Int, seed: Int = 1, noisy: Bool = false) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let px = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var rng = UInt32(truncatingIfNeeded: seed &* 2654435761)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                rng = rng &* 1664525 &+ 1013904223
                let n = noisy ? Int(rng >> 24) / 4 : 0
                px[i] = UInt8(min(255, x * 200 / max(w - 1, 1) + n))
                px[i + 1] = UInt8(min(255, y * 200 / max(h - 1, 1) + n))
                px[i + 2] = UInt8(min(255, 120 + n))
                px[i + 3] = 255
            }
        }
        // a dark diagonal so orientation is checkable
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        ctx.setLineWidth(max(1, CGFloat(w) / 16))
        ctx.move(to: CGPoint(x: 0, y: 0)); ctx.addLine(to: CGPoint(x: w, y: h)); ctx.strokePath()
        return ctx.makeImage()!
    }

    static func png(_ w: Int, _ h: Int, noisy: Bool = false) -> Data {
        encode(image(w, h, noisy: noisy), type: .png)
    }
    static func jpeg(_ w: Int, _ h: Int) -> Data { encode(image(w, h), type: .jpeg) }

    static func encode(_ image: CGImage, type: UTType) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    static func rgba(_ w: Int, _ h: Int) -> [UInt8] {
        let img = image(w, h)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        out.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return out
    }

    static func qoi(_ w: Int, _ h: Int) -> Data { QOI.encode(rgba: rgba(w, h), width: w, height: h) }

    // MARK: - ZIP (stored/deflate, optional Zip64 end record)

    struct ZipItem { var name: String; var data: Data; var deflate = true }

    static func zip(_ items: [ZipItem], zip64: Bool = false) -> Data {
        var out = Data()
        var central = Data()
        func le16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func le32(_ v: UInt64, _ d: inout Data) { for k in 0..<4 { d.append(UInt8((v >> (8 * UInt64(k))) & 0xFF)) } }
        func le64(_ v: UInt64, _ d: inout Data) { for k in 0..<8 { d.append(UInt8((v >> (8 * UInt64(k))) & 0xFF)) } }
        for item in items {
            let name = Data(item.name.utf8)
            let body = item.deflate ? Inflate.deflate(item.data) : item.data
            let crc = CRC32.checksum(item.data)
            let offset = UInt64(out.count)
            let method = item.deflate ? 8 : 0
            le32(0x04034b50, &out); le16(20, &out); le16(0x800, &out); le16(method, &out); le16(0, &out); le16(0, &out)
            le32(UInt64(crc), &out); le32(UInt64(body.count), &out); le32(UInt64(item.data.count), &out)
            le16(name.count, &out); le16(0, &out)
            out.append(name); out.append(body)
            le32(0x02014b50, &central); le16(45, &central); le16(20, &central); le16(0x800, &central); le16(method, &central)
            le16(0, &central); le16(0, &central); le32(UInt64(crc), &central)
            if zip64 {
                le32(0xFFFFFFFF, &central); le32(0xFFFFFFFF, &central)
                le16(name.count, &central); le16(28, &central); le16(0, &central); le16(0, &central); le16(0, &central); le32(0, &central)
                le32(0xFFFFFFFF, &central); central.append(name)
                le16(1, &central); le16(24, &central); le64(UInt64(item.data.count), &central); le64(UInt64(body.count), &central); le64(offset, &central)
            } else {
                le32(UInt64(body.count), &central); le32(UInt64(item.data.count), &central)
                le16(name.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central); le32(0, &central)
                le32(offset, &central); central.append(name)
            }
        }
        let cdOffset = UInt64(out.count)
        out.append(central)
        if zip64 {
            let eocd64 = UInt64(out.count)
            le32(0x06064b50, &out); le64(44, &out); le16(45, &out); le16(45, &out); le32(0, &out); le32(0, &out)
            le64(UInt64(items.count), &out); le64(UInt64(items.count), &out); le64(UInt64(central.count), &out); le64(cdOffset, &out)
            le32(0x07064b50, &out); le32(0, &out); le64(eocd64, &out); le32(1, &out)
            le32(0x06054b50, &out); le16(0, &out); le16(0, &out); le16(0xFFFF, &out); le16(0xFFFF, &out)
            le32(0xFFFFFFFF, &out); le32(0xFFFFFFFF, &out); le16(0, &out)
        } else {
            le32(0x06054b50, &out); le16(0, &out); le16(0, &out); le16(items.count, &out); le16(items.count, &out)
            le32(UInt64(central.count), &out); le32(cdOffset, &out); le16(0, &out)
        }
        return out
    }

    // MARK: - Meshes

    /// Box as 8 vertices / 12 triangles (outward CCW winding).
    static func box(_ x: Float, _ y: Float, _ z: Float) -> (verts: [(Float, Float, Float)], tris: [(Int, Int, Int)]) {
        let v: [(Float, Float, Float)] = [(0, 0, 0), (x, 0, 0), (x, y, 0), (0, y, 0), (0, 0, z), (x, 0, z), (x, y, z), (0, y, z)]
        let t = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)]
        return (v, t)
    }

    static func modelXML(objects: String, build: String, extraNS: String = "", metadata: String = "", resources: String = "") -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!-- synthetic fixture -->
        <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" xmlns:m="http://schemas.microsoft.com/3dmanufacturing/material/2015/02" xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06"\(extraNS)>
        \(metadata)
        <resources>
        \(resources)
        \(objects)
        </resources>
        <build>
        \(build)
        </build>
        </model>
        """.utf8)
    }

    static func meshObject(id: Int, box b: (verts: [(Float, Float, Float)], tris: [(Int, Int, Int)]), name: String, attrs: String = "",
                           triAttr: (Int) -> String = { _ in "" }) -> String {
        var s = "<object id=\"\(id)\" name=\"\(name)\" type=\"model\"\(attrs)><mesh><vertices>\n"
        for v in b.verts { s += "<vertex x=\"\(v.0)\" y=\"\(v.1)\" z=\"\(v.2)\" />\n" }
        s += "</vertices><triangles>\n"
        for (i, t) in b.tris.enumerated() { s += "<triangle v1=\"\(t.0)\" v2=\"\(t.1)\" v3=\"\(t.2)\"\(triAttr(i)) />\n" }
        s += "</triangles></mesh></object>"
        return s
    }

    static let rels = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
     <Relationship Target="/3D/3dmodel.model" Id="rel-1" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
     <Relationship Target="/Metadata/thumbnail.png" Id="rel-2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/thumbnail"/>
    </Relationships>
    """.utf8)

    /// Core 3MF: coloured box (colorgroup per triangle) + plain box, no thumbnail.
    static func threeMFBasic(zip64: Bool = false) -> Data {
        let b1 = box(20, 30, 10), b2 = box(8, 8, 25)
        let resources = """
        <m:colorgroup id="5"><m:color color="#FF3030FF"/><m:color color="#30A040FF"/></m:colorgroup>
        <basematerials id="6"><base name="White" displaycolor="#F4F4F0"/></basematerials>
        """
        let objects = meshObject(id: 1, box: b1, name: "Coloured &amp; Box", attrs: " pid=\"5\" pindex=\"0\"", triAttr: { $0 % 2 == 0 ? " pid=\"5\" p1=\"1\"" : "" })
            + meshObject(id: 2, box: b2, name: "Tower", attrs: " pid=\"6\" pindex=\"0\"")
        let build = "<item objectid=\"1\" transform=\"1 0 0 0 1 0 0 0 1 100 100 0\"/><item objectid=\"2\" transform=\"1 0 0 0 1 0 0 0 1 130 100 0\"/>"
        let model = modelXML(objects: objects, build: build,
                             metadata: "<metadata name=\"Application\">FixtureFactory 1.0</metadata><metadata name=\"Title\">Test &lt;Box&gt;</metadata><metadata name=\"Designer\">Synthetic</metadata>",
                             resources: resources)
        return zip([ZipItem(name: "[Content_Types].xml", data: Data("<Types/>".utf8)), ZipItem(name: "_rels/.rels", data: rels),
                    ZipItem(name: "3D/3dmodel.model", data: model)], zip64: zip64)
    }

    /// Bambu/Orca-style project: production components in 3D/Objects, plates, filament colours,
    /// plate thumbnail (optional) and optional sliced plate G-code.
    static func threeMFBambu(thumbnail: Bool = true, gcode: Bool = false, plateName: String = "Front") -> Data {
        let partA = modelXML(objects: meshObject(id: 1, box: box(40, 40, 8), name: "base"), build: "")
        let partB = modelXML(objects: meshObject(id: 1, box: box(10, 10, 40), name: "pillar") + meshObject(id: 2, box: box(30, 4, 4), name: "modifier"), build: "")
        let objects = """
        <object id="3" type="model"><components>
          <component p:path="/3D/Objects/object_1.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0"/>
        </components></object>
        <object id="4" type="model"><components>
          <component p:path="/3D/Objects/object_2.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0"/>
          <component p:path="/3D/Objects/object_2.model" objectid="2" transform="1 0 0 0 1 0 0 0 1 0 0 20"/>
        </components></object>
        """
        let build = "<item objectid=\"3\" transform=\"1 0 0 0 1 0 0 0 1 108 108 0\" printable=\"1\"/><item objectid=\"4\" transform=\"1 0 0 0 1 0 0 0 1 400 120 0\" printable=\"1\"/>"
        let main = modelXML(objects: objects, build: build, metadata: "<metadata name=\"Application\">BambuStudio-01.10.00.89</metadata>")
        let modelSettings = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <config>
          <object id="3"><metadata key="name" value="Base plate"/><metadata key="extruder" value="1"/>
            <part id="1" subtype="normal_part"><metadata key="name" value="base"/></part></object>
          <object id="4"><metadata key="name" value="Pillar"/><metadata key="extruder" value="2"/>
            <part id="1" subtype="normal_part"><metadata key="name" value="pillar"/></part>
            <part id="2" subtype="modifier_part"><metadata key="name" value="mod"/></part></object>
          <plate><metadata key="plater_id" value="1"/><metadata key="plater_name" value="\(plateName)"/>
            <model_instance><metadata key="object_id" value="3"/><metadata key="instance_id" value="0"/></model_instance></plate>
          <plate><metadata key="plater_id" value="2"/><metadata key="plater_name" value=""/>
            <model_instance><metadata key="object_id" value="4"/><metadata key="instance_id" value="0"/></model_instance></plate>
        </config>
        """.utf8)
        let project = Data("""
        {"printer_model": "Fixture X1", "printable_area": ["0x0", "256x0", "256x256", "0x256"], "layer_height": "0.2",
         "filament_colour": ["#1E88E5", "#FDD835"], "filament_type": ["PLA", "PETG"], "nozzle_diameter": ["0.4"]}
        """.utf8)
        var items = [ZipItem(name: "[Content_Types].xml", data: Data("<Types/>".utf8)), ZipItem(name: "_rels/.rels", data: rels),
                     ZipItem(name: "3D/3dmodel.model", data: main), ZipItem(name: "3D/Objects/object_1.model", data: partA),
                     ZipItem(name: "3D/Objects/object_2.model", data: partB), ZipItem(name: "Metadata/model_settings.config", data: modelSettings),
                     ZipItem(name: "Metadata/project_settings.config", data: project)]
        if thumbnail { items.append(ZipItem(name: "Metadata/plate_1.png", data: png(256, 256), deflate: false)) }
        if gcode {
            items.append(ZipItem(name: "Metadata/plate_1.gcode", data: Data(gcodeText(thumbnails: []).utf8)))
            items.append(ZipItem(name: "Metadata/slice_info.config", data: Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <config><plate><metadata key="index" value="1"/><metadata key="prediction" value="3725"/><metadata key="weight" value="12.34"/>
            <filament id="1" type="PLA" color="#1E88E5" used_m="4.11" used_g="12.34"/></plate></config>
            """.utf8)))
        }
        return zip(items)
    }

    static func stlASCII() -> Data {
        let b = box(10, 20, 5)
        var s = "solid fixture-box\n"
        for t in b.tris {
            s += " facet normal 0 0 0\n  outer loop\n"
            for i in [t.0, t.1, t.2] { let v = b.verts[i]; s += "   vertex \(v.0) \(v.1) \(v.2)\n" }
            s += "  endloop\n endfacet\n"
        }
        return Data((s + "endsolid fixture-box\n").utf8)
    }

    /// Wavy height field: `cols` x `rows` cells, two triangles each.
    static func surface(_ cols: Int, _ rows: Int) -> [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] {
        func p(_ c: Int, _ r: Int) -> SIMD3<Float> {
            let x = Float(c) / Float(cols) * 150, y = Float(r) / Float(rows) * 150
            return SIMD3(x, y, 20 + 12 * sin(x / 12) * cos(y / 15))
        }
        var out: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
        out.reserveCapacity(cols * rows * 2)
        for r in 0..<rows { for c in 0..<cols {
            out.append((p(c, r), p(c + 1, r), p(c + 1, r + 1)))
            out.append((p(c, r), p(c + 1, r + 1), p(c, r + 1)))
        } }
        return out
    }

    /// Some CAD programs write every keyword in capitals; one lower-case "v" must not change the result.
    static func stlUpperCase() -> Data {
        Data((String(decoding: stlASCII(), as: UTF8.self).uppercased().replacingOccurrences(of: "ENDSOLID FIXTURE-BOX", with: "endsolid vertex-free")).utf8)
    }

    static func stlBinary(_ tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)]? = nil, header: String = "binary fixture") -> Data {
        let b = box(10, 20, 5)
        let list = tris ?? b.tris.map { t in
            let p = { (i: Int) in SIMD3<Float>(b.verts[i].0, b.verts[i].1, b.verts[i].2) }
            return (p(t.0), p(t.1), p(t.2))
        }
        var d = Data(count: 84 + list.count * 50)
        let h = Array(header.utf8.prefix(79))
        d.withUnsafeMutableBytes { raw in
            for (i, c) in h.enumerated() { raw[i] = c }
            var n = UInt32(list.count).littleEndian
            withUnsafeBytes(of: &n) { raw.baseAddress!.advanced(by: 80).copyMemory(from: $0.baseAddress!, byteCount: 4) }
            for (k, t) in list.enumerated() {
                let base = raw.baseAddress!.advanced(by: 84 + k * 50 + 12)
                var v: [Float] = [t.0.x, t.0.y, t.0.z, t.1.x, t.1.y, t.1.z, t.2.x, t.2.y, t.2.z]
                v.withUnsafeMutableBytes { base.copyMemory(from: $0.baseAddress!, byteCount: 36) }
            }
        }
        return d
    }

    static func obj() -> Data {
        Data("""
        # synthetic OBJ
        mtllib missing.mtl
        o CubeA
        v 0 0 0
        v 2 0 0
        v 2 2 0
        v 0 2 0
        v 0 0 2
        v 2 0 2
        v 2 2 2
        v 0 2 2
        vt 0 0
        vn 0 0 1
        usemtl Red
        f 1/1/1 2/1/1 3/1/1 4/1/1
        f -4 -3 -2 -1
        f 1 2 6 5
        usemtl Blue
        f 2 3 7 6
        f 3 4 8 7
        f 4 1 5 8
        """.utf8)
    }

    static func objVertexColours() -> Data {
        Data("""
        v 0 0 0 1 0 0
        v 1 0 0 0 1 0
        v 0 1 0 0 0 1
        v 0 0 1 1 1 0
        f 1 2 3
        f 1 2 4
        f 2 3 4
        f 1 3 4
        """.utf8)
    }

    static func plyASCII() -> Data {
        Data("""
        ply
        format ascii 1.0
        comment synthetic tetrahedron
        element vertex 4
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        element face 4
        property list uchar int vertex_indices
        end_header
        0 0 0 255 0 0
        1 0 0 0 255 0
        0 1 0 0 0 255
        0 0 1 255 255 0
        3 0 2 1
        3 0 1 3
        3 1 2 3
        3 0 3 2
        """.utf8)
    }

    /// 40 properties per vertex with the position at the end (Gaussian-splat files have about 60).
    static func plyWide(extra: Int = 37) -> Data {
        var s = "ply\nformat ascii 1.0\nelement vertex 4\n"
        for k in 0..<extra { s += "property float f_rest_\(k)\n" }
        s += "property float x\nproperty float y\nproperty float z\nelement face 4\nproperty list uchar int vertex_indices\nend_header\n"
        for v in ["0 0 0", "7 0 0", "0 5 0", "0 0 3"] { s += (0..<extra).map { "\($0 + 100) " }.joined() + v + "\n" }
        return Data((s + "3 0 2 1\n3 0 1 3\n3 1 2 3\n3 0 3 2\n").utf8)
    }

    /// Positions without faces.
    static func plyPoints() -> Data {
        Data("ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nend_header\n0 0 0\n4 0 1\n0 2 0\n".utf8)
    }

    static func plyBinary(bigEndian: Bool) -> Data {
        var d = Data("ply\nformat \(bigEndian ? "binary_big_endian" : "binary_little_endian") 1.0\nelement vertex 4\nproperty float x\nproperty float y\nproperty float z\nelement face 2\nproperty list uchar uint vertex_index\nproperty uchar flag\nend_header\n".utf8)
        func put<T: FixedWidthInteger>(_ v: T) { var x = bigEndian ? v.bigEndian : v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        for v in [(0, 0, 0), (3, 0, 0), (3, 3, 0), (0, 3, 1)] as [(Float, Float, Float)] { put(v.0.bitPattern); put(v.1.bitPattern); put(v.2.bitPattern) }
        for f in [[0, 1, 2], [0, 2, 3]] { put(UInt8(3)); for i in f { put(UInt32(i)) }; put(UInt8(7)) }
        return d
    }

    /// Cube with a rotated/translated parent node, one material, indexed ushort + one non-indexed primitive.
    static func gltfJSON(bufferURI: String?) -> (json: Data, bin: Data) {
        let b = box(1, 1, 1)
        var bin = Data()
        func f32(_ v: Float) { var x = v.bitPattern.littleEndian; withUnsafeBytes(of: &x) { bin.append(contentsOf: $0) } }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; withUnsafeBytes(of: &x) { bin.append(contentsOf: $0) } }
        for v in b.verts { f32(v.0); f32(v.1); f32(v.2) }                // view 0: 96 bytes
        for t in b.tris { u16(t.0); u16(t.1); u16(t.2) }                 // view 1: 72 bytes
        let tri: [(Float, Float, Float)] = [(0, 0, 0), (0.5, 0, 0), (0, 0.5, 0)]
        for v in tri { f32(v.0); f32(v.1); f32(v.2) }                    // view 2: 36 bytes
        for _ in tri { bin.append(contentsOf: [255, 0, 0, 255]) }        // view 3: 12 bytes, red
        let buffer = bufferURI == nil ? "{\"byteLength\": \(bin.count)}" : "{\"byteLength\": \(bin.count), \"uri\": \"\(bufferURI!)\"}"
        let json = """
        {"asset": {"version": "2.0", "generator": "FixtureFactory"}, "scene": 0, "scenes": [{"nodes": [0]}],
         "nodes": [{"name": "Root", "translation": [10, 0, 0], "rotation": [0, 0.7071068, 0, 0.7071068], "children": [1, 2]},
                   {"name": "Cube", "mesh": 0, "scale": [2, 3, 4]}, {"name": "Tri", "mesh": 1}],
         "meshes": [{"name": "Cube", "primitives": [{"attributes": {"POSITION": 0}, "indices": 1, "material": 0}]},
                    {"name": "Tri", "primitives": [{"attributes": {"POSITION": 2, "COLOR_0": 3}}]}],
         "materials": [{"name": "Green", "pbrMetallicRoughness": {"baseColorFactor": [0.1, 0.7, 0.2, 1]}}],
         "animations": [{"name": "Spin", "channels": []}],
         "accessors": [{"bufferView": 0, "componentType": 5126, "count": 8, "type": "VEC3"},
                       {"bufferView": 1, "componentType": 5123, "count": 36, "type": "SCALAR"},
                       {"bufferView": 2, "componentType": 5126, "count": 3, "type": "VEC3"},
                       {"bufferView": 3, "componentType": 5121, "normalized": true, "count": 3, "type": "VEC4"}],
         "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": 96}, {"buffer": 0, "byteOffset": 96, "byteLength": 72},
                         {"buffer": 0, "byteOffset": 168, "byteLength": 36}, {"buffer": 0, "byteOffset": 204, "byteLength": 12}],
         "buffers": [\(buffer)]}
        """
        return (Data(json.utf8), bin)
    }

    static func gltfDataURI() -> Data {
        let (_, bin) = gltfJSON(bufferURI: nil)
        return gltfJSON(bufferURI: "data:application/octet-stream;base64," + bin.base64EncodedString()).json
    }

    static func glb() -> Data {
        let (json, bin) = gltfJSON(bufferURI: nil)
        func pad(_ d: Data, _ c: UInt8) -> Data { var p = d; while p.count % 4 != 0 { p.append(c) }; return p }
        let j = pad(json, 0x20), b = pad(bin, 0)
        var out = Data("glTF".utf8)
        func le32(_ v: Int) { var x = UInt32(v).littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
        le32(2); le32(12 + 8 + j.count + 8 + b.count)
        le32(j.count); le32(0x4E4F534A); out.append(j)
        le32(b.count); le32(0x004E4942); out.append(b)
        return out
    }

    // MARK: - G-code

    /// Two concentric square loops + infill on `layers` layers, Orca/Prusa-style comments.
    static func gcodeText(thumbnails: [(String, Data, Int)] = [], layers: Int = 10, relativeE: Bool = true) -> String {
        var s = "; HEADER_BLOCK_START\n; generated by OrcaSlicer 2.1.1 on 2026-01-01 at 10:00:00\n; total layer number: \(layers)\n; model printing time: 21m 5s; total estimated time: 22m 50s\n; HEADER_BLOCK_END\n"
        for (tag, data, size) in thumbnails {
            let b64 = data.base64EncodedString()
            s += "\n; \(tag) begin \(size)x\(size) \(b64.count)\n"
            var rest = Substring(b64)
            while !rest.isEmpty { s += "; \(rest.prefix(78))\n"; rest = rest.dropFirst(78) }
            s += "; \(tag) end\n"
        }
        s += "\nG21\nG90\n\(relativeE ? "M83" : "M82")\nG28\nG92 E0\n"
        var e = 0.0
        func extrude(_ x: Double, _ y: Double, _ d: Double) -> String { e += d; return "G1 X\(String(format: "%.3f", x)) Y\(String(format: "%.3f", y)) E\(String(format: "%.5f", relativeE ? d : e))\n" }
        for l in 0..<layers {
            let z = 0.2 + Double(l) * 0.2
            s += ";LAYER_CHANGE\n;Z:\(String(format: "%.2f", z))\nG1 Z\(String(format: "%.2f", z)) F9000\n"
            s += ";TYPE:Outer wall\nG1 X100 Y100 F9000\n"
            s += extrude(140, 100, 1.3) + extrude(140, 140, 1.3) + extrude(100, 140, 1.3) + extrude(100, 100, 1.3)
            s += ";TYPE:Inner wall\nG0 X101 Y101\n"
            s += extrude(139, 101, 1.2) + extrude(139, 139, 1.2) + extrude(101, 139, 1.2) + extrude(101, 101, 1.2)
            s += ";TYPE:Sparse infill\n"
            for k in stride(from: 0.0, to: 36.0, by: 4.0) { s += "G1 X\(102 + k) Y102 F9000\n" + extrude(102 + k, 138, 1.1) }
            e += 0.5
            s += "; arcs\nG1 X110 Y150 F9000\nG2 X110 Y160 I0 J5 E\(String(format: "%.5f", relativeE ? 0.5 : e))\n"
        }
        s += "; filament used [g] = 3.75\n; filament used [mm] = 1254.20\n; estimated printing time (normal mode) = 22m 50s\n; total layers count = \(layers)\n"
        s += "; CONFIG_BLOCK_START\n; printer_model = Fixture K1\n; nozzle_diameter = 0.4\n; layer_height = 0.2\n; filament_type = PLA\n; filament_colour = #1E88E5\n; printable_area = 0x0,220x0,220x220,0x220\n; CONFIG_BLOCK_END\n"
        return s
    }

    static func bgcode(compression: UInt16, meatpack: Bool, thumbnail: Bool = true) -> Data {
        var out = Data("GCDE".utf8)
        func le16(_ v: Int) { out.append(UInt8(v & 0xFF)); out.append(UInt8((v >> 8) & 0xFF)) }
        func le32(_ v: Int) { for k in 0..<4 { out.append(UInt8((v >> (8 * k)) & 0xFF)) } }
        le32(1); le16(1)
        func block(_ type: Int, _ payload: Data, params: Data, compression: UInt16 = 0) {
            let body: Data
            switch compression {
            case 1: body = Data([0x78, 0x9C]) + Inflate.deflate(payload) + Data([0, 0, 0, 0]) // zlib wrapper (adler ignored)
            case 2: body = Heatshrink.encode(payload, windowBits: 11, lookaheadBits: 4)
            case 3: body = Heatshrink.encode(payload, windowBits: 12, lookaheadBits: 4)
            default: body = payload
            }
            let start = out.count
            le16(type); le16(Int(compression)); le32(payload.count)
            if compression != 0 { le32(body.count) }
            out.append(params); out.append(body)
            let crc = CRC32.checksum(out.subdata(in: start..<out.count))
            le32(Int(crc))
        }
        let ini = Data([0, 0])
        block(0, Data("Producer=PrusaSlicer 2.8.0+fixture\n".utf8), params: ini)
        block(3, Data("printer_model=MK4\nnozzle_diameter=0.4\nbed_shape=0x0,250x0,250x210,0x210\n".utf8), params: ini)
        if thumbnail { block(5, png(160, 120), params: Data([0, 0, 160, 0, 120, 0])) }
        block(4, Data("estimated printing time (normal mode)=1h 2m 3s\nfilament used [g]=10.5\nfilament_type=PETG\n".utf8), params: ini)
        block(2, Data("layer_height=0.2\nfilament_colour=#FF8000\n".utf8), params: ini)
        let text = gcodeText(layers: 4).split(separator: "\n").filter { !$0.hasPrefix("; ") }.joined(separator: "\n") + "\n"
        let bytes = Array(text.utf8)
        var i = 0
        while i < bytes.count { // blocks end at line ends
            var e = min(i + 900, bytes.count)
            while e < bytes.count && bytes[e - 1] != 10 { e += 1 }
            let chunk = Data(bytes[i..<e])
            let payload = meatpack ? MeatPack.encode(String(decoding: chunk, as: UTF8.self)) : chunk
            block(1, payload, params: Data([meatpack ? 2 : 0, 0]), compression: compression)
            i = e
        }
        return out
    }

    static func ufp() -> Data {
        zip([ZipItem(name: "[Content_Types].xml", data: Data("<Types/>".utf8)), ZipItem(name: "3D/model.gcode", data: Data(gcodeText(layers: 3).utf8)),
             ZipItem(name: "Metadata/thumbnail.png", data: png(96, 96))])
    }

    // MARK: - CAD

    static func step() -> Data {
        Data("""
        ISO-10303-21;
        HEADER;
        FILE_DESCRIPTION(('Open CASCADE Model'),'2;1');
        FILE_NAME('fixture bracket','2026-01-02T03:04:05',('Synthetic Author'),('Fixture Org'),'Open CASCADE STEP processor 7.9','FixtureFactory','Unknown');
        FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));
        ENDSEC;
        DATA;
        #1 = APPLICATION_CONTEXT('core data for automotive mechanical design processes');
        #7 = PRODUCT('bracket-01','Wall bracket \\X2\\00E7\\X0\\','',(#8));
        #8 = PRODUCT_CONTEXT('',#1,'mechanical');
        #20 = ( LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.) );
        #30 = ADVANCED_FACE('',(#31),#32,.T.);
        #31 = FACE_BOUND('',#33,.T.);
        #32 = PLANE('',#34);
        #35 = ADVANCED_FACE('',(#36),#37,.F.);
        #37 = CYLINDRICAL_SURFACE('',#34,5.);
        #40 = MANIFOLD_SOLID_BREP('',#41);
        ENDSEC;
        END-ISO-10303-21;
        """.utf8)
    }

    /// SolidWorks 2015+ style record stream: marker, sizes, nibble-swapped names.
    static func solidworks() -> Data {
        var out = Data([0x77, 0x9F, 0x22, 0xD6, 0, 0, 0, 0])
        func record(_ name: String, _ payload: Data, uncompressed: Int) {
            out.append(contentsOf: SolidWorks.marker)
            out.append(contentsOf: [UInt8](repeating: 0x11, count: 8))
            var v = UInt32(payload.count).littleEndian; withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
            v = UInt32(uncompressed).littleEndian; withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
            let n = Array(name.utf8).map { ($0 << 4) | ($0 >> 4) }
            v = UInt32(n.count).littleEndian; withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
            out.append(contentsOf: n); out.append(payload)
            out.append(contentsOf: [0, 0, 0, 0])
        }
        record("Contents/CMgr", Data("cmgr".utf8), uncompressed: 4)
        record("Contents/Config-0-Partition", Data("partition".utf8), uncompressed: 9)
        let p = png(320, 240)
        record("PreviewPNG", Inflate.deflate(p), uncompressed: p.count)
        record("Contents/Config-1-Partition", Data("x".utf8), uncompressed: 1)
        return out
    }

    /// OLE compound file with one big "PreviewPNG" stream and one mini stream.
    static func solidworksOLE() -> Data { cfb(streams: [("PreviewPNG", png(64, 64, noisy: true)), ("SmallInfo", Data("hello mini stream".utf8))]) }

    /// Minimal CFB writer (512-byte sectors, mini stream for small streams).
    static func cfb(streams: [(String, Data)], sectorSize ss: Int = 512) -> Data {
        let per = ss / 4
        var sectors: [Data] = []       // sector payloads after the header
        var fat: [UInt32] = []
        func addChain(_ d: Data) -> UInt32 {
            if d.isEmpty { return 0xFFFF_FFFE }
            let first = UInt32(sectors.count)
            var off = 0
            while off < d.count {
                var chunk = d.subdata(in: (d.startIndex + off)..<(d.startIndex + min(off + ss, d.count)))
                if chunk.count < ss { chunk.append(Data(count: ss - chunk.count)) }
                sectors.append(chunk)
                off += ss
                fat.append(off < d.count ? UInt32(sectors.count) : 0xFFFF_FFFE)
            }
            return first
        }
        var miniStream = Data(), miniFat: [UInt32] = []
        var entries: [(String, UInt8, UInt32, Int)] = []
        for (name, data) in streams {
            if data.count >= 4096 {
                entries.append((name, 2, addChain(data), data.count))
            } else {
                let first = UInt32(miniFat.count)
                var off = 0
                while off < data.count {
                    var chunk = data.subdata(in: (data.startIndex + off)..<(data.startIndex + min(off + 64, data.count)))
                    if chunk.count < 64 { chunk.append(Data(count: 64 - chunk.count)) }
                    miniStream.append(chunk)
                    off += 64
                    miniFat.append(off < data.count ? UInt32(miniFat.count + 1) : 0xFFFF_FFFE)
                }
                entries.append((name, 2, data.isEmpty ? 0xFFFF_FFFE : first, data.count))
            }
        }
        let miniStart = addChain(miniStream)
        var mf = Data(); for v in miniFat { var x = v.littleEndian; withUnsafeBytes(of: &x) { mf.append(contentsOf: $0) } }
        while mf.count % ss != 0 { mf.append(0xFF) }
        let miniFatStart = addChain(mf)
        // directory: root + entries
        var dir = Data()
        func dirEntry(_ name: String, _ type: UInt8, _ start: UInt32, _ size: Int) {
            var e = Data(count: 128)
            let units = Array(name.utf16)
            for (i, u) in units.enumerated() { e[i * 2] = UInt8(u & 0xFF); e[i * 2 + 1] = UInt8(u >> 8) }
            e[64] = UInt8((units.count + 1) * 2); e[66] = type; e[67] = 1
            for k in 0..<12 { e[68 + k] = 0xFF }
            for k in 0..<4 { e[116 + k] = UInt8((start >> (8 * UInt32(k))) & 0xFF); e[120 + k] = UInt8((size >> (8 * k)) & 0xFF) }
            dir.append(e)
        }
        dirEntry("Root Entry", 5, miniStart, miniStream.count)
        for e in entries { dirEntry(e.0, e.1, e.2, e.3) }
        while dir.count % ss != 0 { dirEntry("", 0, 0, 0) }
        let dirStart = addChain(dir)
        // FAT sector(s): include themselves
        let fatSectorCount = (fat.count + per) / (per - 1)
        let fatStart = UInt32(sectors.count)
        for k in 0..<fatSectorCount { fat.append(0xFFFF_FFFD); _ = k }
        while fat.count % per != 0 { fat.append(0xFFFF_FFFF) }
        var fatData = Data(); for v in fat { var x = v.littleEndian; withUnsafeBytes(of: &x) { fatData.append(contentsOf: $0) } }
        for k in 0..<fatSectorCount { sectors.append(fatData.subdata(in: (k * ss)..<((k + 1) * ss))) }
        var header = Data(CFB.signature)
        header.append(Data(count: 16))
        func le16(_ v: Int) { header.append(UInt8(v & 0xFF)); header.append(UInt8((v >> 8) & 0xFF)) }
        func le32(_ v: UInt32) { for k in 0..<4 { header.append(UInt8((v >> (8 * UInt32(k))) & 0xFF)) } }
        le16(0x3E); le16(ss == 4096 ? 4 : 3); le16(0xFFFE); le16(ss == 4096 ? 12 : 9); le16(6)
        header.append(Data(count: 6)); le32(0); le32(UInt32(fatSectorCount)); le32(dirStart); le32(0); le32(4096)
        le32(miniFatStart); le32(UInt32((miniFat.count + per - 1) / per)); le32(0xFFFF_FFFE); le32(0)
        for k in 0..<109 { le32(k < fatSectorCount ? fatStart + UInt32(k) : 0xFFFF_FFFF) }
        var out = header + Data(count: ss - header.count)
        for s in sectors { out.append(s) }
        return out
    }

    static func freecad() -> Data {
        let doc = """
        <?xml version='1.0' encoding='utf-8'?>
        <Document SchemaVersion="4" ProgramVersion="1.0R39109 (Git)" FileVersion="1">
          <Objects Count="2"><Object type="PartDesign::Body" name="Body" id="1"/><Object type="Sketcher::SketchObject" name="Sketch" id="2"/></Objects>
          <ObjectData Count="2">
            <Object name="Body"><Properties Count="1"><Property name="Label" type="App::PropertyString"><String value="Housing &amp; lid"/></Property></Properties></Object>
            <Object name="Sketch"><Properties Count="1"><Property name="Label" type="App::PropertyString"><String value="Base sketch"/></Property></Properties></Object>
          </ObjectData>
        </Document>
        """
        return zip([ZipItem(name: "Document.xml", data: Data(doc.utf8)), ZipItem(name: "thumbnails/Thumbnail.png", data: png(256, 256), deflate: false)])
    }

    /// .blend with TEST thumbnail, scene and objects. `style`: legacy ("BLENDER-v405") or 5 ("BLENDER17-01v0500").
    static func blend(style: Int = 4, gzip: Bool = false, zstd: Bool = false) -> Data {
        var out = style == 5 ? Data("BLENDER17-01v0500".utf8) : Data("BLENDER-v405".utf8)
        func block(_ code: String, _ body: Data) {
            var c = Array(code.utf8); while c.count < 4 { c.append(0) }
            out.append(contentsOf: c)
            func le32(_ v: Int) { var x = UInt32(truncatingIfNeeded: v).littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
            func le64(_ v: Int) { var x = UInt64(v).littleEndian; withUnsafeBytes(of: &x) { out.append(contentsOf: $0) } }
            if style == 5 { le32(0); le64(0xABCD); le64(body.count); le64(1) } else { le32(body.count); le64(0xABCD); le32(0); le32(1) }
            out.append(body)
        }
        var test = Data()
        func le32(_ v: Int, _ d: inout Data) { var x = UInt32(v).littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        le32(128, &test); le32(128, &test)
        // bottom-up rows
        let px = rgba(128, 128)
        for y in stride(from: 127, through: 0, by: -1) { test.append(contentsOf: px[(y * 128 * 4)..<((y + 1) * 128 * 4)]) }
        block("REND", Data(count: 72))
        block("TEST", test)
        func id(_ name: String) -> Data { var d = Data(count: 40); d.append(contentsOf: Array(name.utf8)); d.append(Data(count: 66 - name.utf8.count + 100)); return d }
        block("SC", id("SCScene")); block("OB", id("OBCube")); block("OB", id("OBCamera")); block("OB", id("OBLight")); block("ME", id("MECube")); block("MA", id("MAMaterial"))
        block("DATA", Data(count: 512)); block("DNA1", Data("SDNANAME".utf8)); block("ENDB", Data())
        if zstd { // frames of 64 KB and an empty skippable frame, like Blender's seekable output
            var z = Data()
            for at in stride(from: 0, to: out.count, by: 65_536) { z.append(Zstd.encode(out.subdata(in: at..<min(at + 65_536, out.count)))) }
            return z + Data([0x5E, 0x2A, 0x4D, 0x18, 4, 0, 0, 0, 1, 2, 3, 4])
        }
        guard gzip else { return out }
        var gz = Data([0x1F, 0x8B, 8, 8, 0, 0, 0, 0, 0, 3]); gz.append(contentsOf: Array("fixture.blend\0".utf8))
        gz.append(Inflate.deflate(out))
        var crc = CRC32.checksum(out).littleEndian; withUnsafeBytes(of: &crc) { gz.append(contentsOf: $0) }
        var n = UInt32(out.count).littleEndian; withUnsafeBytes(of: &n) { gz.append(contentsOf: $0) }
        return gz
    }

    // MARK: - 2D

    static func dxf() -> Data {
        func g(_ c: Int, _ v: String) -> String { "\(String(format: "%3d", c))\n\(v)\n" }
        var s = g(0, "SECTION") + g(2, "HEADER") + g(9, "$ACADVER") + g(1, "AC1015") + g(9, "$INSUNITS") + g(70, "4") + g(0, "ENDSEC")
        s += g(0, "SECTION") + g(2, "TABLES") + g(0, "TABLE") + g(2, "LAYER") + g(70, "3")
        for (n, c, f) in [("Outline", 5, 0), ("Holes", 1, 0), ("Hidden", -3, 0), ("Frozen", 2, 1)] {
            s += g(0, "LAYER") + g(2, n) + g(70, "\(f)") + g(62, "\(c)") + g(6, "CONTINUOUS")
        }
        s += g(0, "ENDTAB") + g(0, "ENDSEC")
        s += g(0, "SECTION") + g(2, "BLOCKS") + g(0, "BLOCK") + g(8, "0") + g(2, "BOLT") + g(70, "0") + g(10, "0") + g(20, "0")
        s += g(0, "CIRCLE") + g(8, "0") + g(62, "0") + g(10, "0") + g(20, "0") + g(40, "2")
        s += g(0, "LINE") + g(8, "0") + g(62, "0") + g(10, "-2") + g(20, "0") + g(11, "2") + g(21, "0")
        s += g(0, "ENDBLK") + g(8, "0") + g(0, "ENDSEC")
        s += g(0, "SECTION") + g(2, "ENTITIES")
        // plate 100x60 with rounded corners (bulge = tan(90/4))
        let bulge = "0.414213562"
        s += g(0, "LWPOLYLINE") + g(8, "Outline") + g(90, "8") + g(70, "1")
        for (x, y, b) in [(10, 0, "0"), (90, 0, bulge), (100, 10, "0"), (100, 50, bulge), (90, 60, "0"), (10, 60, bulge), (0, 50, "0"), (0, 10, bulge)] {
            s += g(10, "\(x)") + g(20, "\(y)") + g(42, b)
        }
        s += g(0, "LINE") + g(8, "Outline") + g(10, "0") + g(20, "30") + g(11, "100") + g(21, "30")
        s += g(0, "ARC") + g(8, "Holes") + g(10, "50") + g(20, "30") + g(40, "15") + g(50, "0") + g(51, "180")
        s += g(0, "CIRCLE") + g(8, "Hidden") + g(10, "50") + g(20, "30") + g(40, "500")  // layer off: not drawn
        s += g(0, "CIRCLE") + g(8, "Frozen") + g(10, "50") + g(20, "30") + g(40, "700")  // frozen: not drawn
        s += g(0, "POLYLINE") + g(8, "Holes") + g(66, "1") + g(70, "1") + g(0, "VERTEX") + g(10, "40") + g(20, "10") + g(0, "VERTEX") + g(10, "60") + g(20, "10")
        s += g(0, "VERTEX") + g(10, "50") + g(20, "20") + g(0, "SEQEND")
        for (x, y) in [(10, 10), (90, 10), (90, 50), (10, 50)] { s += g(0, "INSERT") + g(8, "Holes") + g(2, "BOLT") + g(10, "\(x)") + g(20, "\(y)") + g(41, "1.5") + g(42, "1.5") + g(50, "45") }
        s += g(0, "TEXT") + g(8, "0") + g(10, "20") + g(20, "40") + g(40, "4") + g(1, "Plate 100x60 %%c4")
        s += g(0, "MTEXT") + g(8, "0") + g(10, "60") + g(20, "45") + g(40, "3") + g(71, "1") + g(1, "{\\fArial|b1;Line one}\\PLine two")
        // A long text comes in pieces (3, 3, 1). Since R2018 an embedded object reuses the codes for the columns.
        s += g(0, "MTEXT") + g(8, "0") + g(10, "12") + g(20, "55") + g(40, "2") + g(71, "1") + g(3, "First piece, ") + g(3, "second piece") + g(1, " and the end")
        s += g(101, "Embedded Object") + g(70, "1") + g(10, "1.0") + g(20, "0.0") + g(11, "900") + g(21, "900") + g(40, "300") + g(71, "9")
        s += g(0, "ELLIPSE") + g(8, "0") + g(10, "30") + g(20, "15") + g(11, "8") + g(21, "0") + g(40, "0.5") + g(41, "0") + g(42, "6.283185307")
        s += g(0, "SPLINE") + g(8, "0") + g(71, "3") + g(10, "70") + g(20, "12") + g(10, "75") + g(20, "20") + g(10, "80") + g(20, "4") + g(10, "85") + g(20, "12")
        s += g(0, "ENDSEC") + g(0, "EOF")
        return Data(s.utf8)
    }

    static func hpgl() -> Data {
        Data("\u{1B}%-1BBP;IN;SP1;PU0,0;PD4000,0,4000,2000,0,2000,0,0;PU;SP2;PU2000,1000;CI600;PU1000,500;PR;PD400,0,0,400,-400,0;PA;PU500,1500;DT*;LBFixture*;SP3;PU3000,1500;PD;AA3000,1200,180;PU;SP0;".utf8)
    }

    /// Encoded polyline: the number format of HP-GL/2 `PE` (lowest digit first, sign in the lowest bit).
    static func peNumber(_ v: Int, sevenBit: Bool = false) -> [UInt8] {
        var n = v < 0 ? -v * 2 + 1 : v * 2
        let base = sevenBit ? 32 : 64
        var out: [UInt8] = []
        while n >= base { out.append(UInt8(63 + n % base)); n /= base }
        return out + [UInt8((sevenBit ? 95 : 191) + n)]
    }

    /// Cutter file that draws with PE only: a 100 x 50 mm rectangle, then a pen-up move and a triangle.
    static func hpglEncoded(sevenBit: Bool = false) -> Data {
        var d = Data("IN;SP1;PE".utf8)
        func put(_ flags: String, _ x: Int, _ y: Int) { d.append(contentsOf: Array(flags.utf8) + peNumber(x, sevenBit: sevenBit) + peNumber(y, sevenBit: sevenBit)) }
        if sevenBit { d.append(55) }
        put("<=", 0, 0); put("", 4000, 0); put("", 0, 2000); put("", -4000, 0); put("", 0, -2000)
        d.append(contentsOf: [58] + peNumber(2, sevenBit: sevenBit))
        put("<", 1000, 500); put("", 1000, 0); put("", -500, 800); put("", -500, -800)
        return d + Data(";PU;SP0;".utf8)
    }

    // MARK: - Files

    /// All fixtures by file name.
    static func all() -> [(String, Data)] {
        let png = FixtureFactory.png(220, 220), qoi = FixtureFactory.qoi(200, 200), jpg = FixtureFactory.jpeg(160, 160)
        return [
            ("basic.3mf", threeMFBasic()), ("zip64.3mf", threeMFBasic(zip64: true)), ("bambu.3mf", threeMFBambu()),
            ("bambu-nothumb.3mf", threeMFBambu(thumbnail: false)), ("sliced.gcode.3mf", threeMFBambu(thumbnail: true, gcode: true)),
            ("ascii.stl", stlASCII()), ("upper.stl", stlUpperCase()), ("binary.stl", stlBinary()), ("materials.obj", obj()), ("vertexcolor.obj", objVertexColours()),
            ("ascii.ply", plyASCII()), ("wide.ply", plyWide()), ("binary-le.ply", plyBinary(bigEndian: false)), ("binary-be.ply", plyBinary(bigEndian: true)),
            ("cube.glb", glb()), ("cube.gltf", gltfDataURI()),
            ("orca-png.gcode", Data(gcodeText(thumbnails: [("thumbnail", png, 220)]).utf8)),
            ("prusa-qoi.gcode", Data(gcodeText(thumbnails: [("thumbnail_QOI", qoi, 200), ("thumbnail_JPG", jpg, 160)]).utf8)),
            ("plain.gcode", Data(gcodeText(relativeE: false).utf8)),
            ("deflate.bgcode", bgcode(compression: 1, meatpack: false)), ("heatshrink.bgcode", bgcode(compression: 3, meatpack: true, thumbnail: false)),
            ("package.ufp", ufp()), ("bracket.step", step()), ("part.sldprt", solidworks()), ("old.sldasm", solidworksOLE()),
            ("housing.FCStd", freecad()), ("scene.blend", blend()), ("scene5.blend", blend(style: 5)), ("scene.blend1", blend(gzip: true)), ("scene-zstd.blend", blend(zstd: true)),
            ("plate.dxf", dxf()), ("plot.plt", hpgl()), ("encoded.plt", hpglEncoded()),
        ]
    }

    static func writeAll(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, data) in all() { try data.write(to: dir.appendingPathComponent(name)) }
    }
}
