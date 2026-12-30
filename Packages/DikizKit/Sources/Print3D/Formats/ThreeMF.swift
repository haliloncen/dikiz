import Core
import ContainerCore
import Foundation
import SecretSniff

/// 3MF reader: core spec + production extension (p:path components in other model parts),
/// materials (basematerials, colorgroup), Bambu/Orca/Creality project settings (plates,
/// filament colours, printable area) and PrusaSlicer configs. Zip/Zip64 via ContainerCore.
public enum ThreeMF {
    public struct Options {
        public var loadMeshes = true
        /// Uncompressed size limit for one model part (read through a window, never held as a whole).
        public var maxModelBytes = 1024 * 1024 * 1024
        public var maxTriangles = MeshLimits.maxTriangles
        /// Vertices of all objects together, also of those without triangles.
        public var maxVertices = MeshLimits.maxVertices
        /// Triangles kept for drawing; larger models are simplified.
        public var drawnTriangles = MeshLimits.previewTriangles
        public var deadline = Deadline.none
        public init() {}
    }

    /// Result of reading a 3MF package.
    public struct Document {
        public var model: Model3D
        /// Sliced plates (`Metadata/plate_N.gcode`, Bambu `.gcode.3mf`).
        public var gcodeEntries: [String] = []
        public var application: String?
    }

    static let thumbnailRelType = "http://schemas.openxmlformats.org/package/2006/relationships/metadata/thumbnail"

    // MARK: - Embedded thumbnail (fast path)

    /// Best embedded preview image (plate image, package thumbnail), or nil.
    public static func embeddedThumbnail(url: URL) throws -> EmbeddedImage? {
        let zip = try openZip(url)
        return try embeddedThumbnail(zip: zip)
    }

    static func openZip(_ url: URL) throws -> ZipArchive {
        do { return try ZipArchive(url: url) } catch {
            throw Print3DError.notRecognized("3MF zip: \(error)")
        }
    }

    static func embeddedThumbnail(zip: ZipArchive) throws -> EmbeddedImage? {
        for name in thumbnailCandidates(zip: zip) {
            guard let entry = zip.entry(named: name) ?? zip.entries.first(where: { $0.name.lowercased() == name.lowercased() }),
                  entry.uncompressedSize > 0, entry.uncompressedSize < 16 * 1024 * 1024,
                  let data = try? zip.data(for: entry, maxBytes: 16 * 1024 * 1024) else { continue }
            let format: EmbeddedImage.Format
            if data.hasPrefix(ImageDecoding.pngSignature) { format = .png }
            else if data.hasPrefix([0xFF, 0xD8]) { format = .jpeg }
            else { continue }
            return EmbeddedImage(format: format, data: data, source: name).withMeasuredSize()
        }
        return nil
    }

    /// Pictures tried at most: normally the first one is used, and each one tried is unpacked.
    static let maxThumbnailCandidates = 64

    static func thumbnailCandidates(zip: ZipArchive) -> [String] {
        var out: [String] = []
        let names = zip.entries.map(\.name)
        let lower = Set(names.map { $0.lowercased() })
        func add(_ n: String) { if out.count < maxThumbnailCandidates, lower.contains(n.lowercased()), !out.contains(n) { out.append(n) } }
        add("Metadata/plate_1.png")
        if let rels = zip.entry(named: "_rels/.rels"), let data = try? zip.data(for: rels, maxBytes: 1 << 20) {
            for rel in relationships(data) where rel.type == thumbnailRelType {
                add(normalize(rel.target))
            }
        }
        add("Metadata/thumbnail.png")
        add("Auxiliaries/.thumbnails/thumbnail_3mf.png")
        add("Auxiliaries/.thumbnails/thumbnail_middle.png")
        add("Metadata/plate_1_small.png")
        for n in names where n.lowercased().hasPrefix("metadata/") && (n.lowercased().hasSuffix(".png") || n.lowercased().hasSuffix(".jpg")) {
            let l = n.lowercased()
            if l.contains("pick_") || l.contains("no_light") || l.contains("top_") { continue }
            if out.count >= maxThumbnailCandidates { break }
            add(n)
        }
        return out
    }

    static func normalize(_ target: String) -> String {
        var t = target
        while t.hasPrefix("/") { t.removeFirst() }
        return t.removingPercentEncoding ?? t
    }

    struct Relationship { var type: String; var target: String }

    static func relationships(_ data: Data) -> [Relationship] {
        data.withReader { r in
            var s = XMLScanner(r)
            var tag = XMLTag()
            var out: [Relationship] = []
            while s.next(&tag) {
                guard !tag.closing, s.nameIs(tag, "Relationship") else { continue }
                if let type = s.attribute(tag, "Type"), let target = s.attribute(tag, "Target") {
                    out.append(Relationship(type: type, target: target))
                }
            }
            return out
        }
    }

    // MARK: - Full read

    public static func load(url: URL, options: Options = Options()) throws -> Document {
        let zip = try openZip(url)
        var doc = Document(model: Model3D(format: "3MF"))
        var model = Model3D(format: "3MF")
        model.upAxis = .z

        if let img = try? embeddedThumbnail(zip: zip) { model.embeddedImages.append(img) }
        doc.gcodeEntries = zip.entries.map(\.name).filter { $0.lowercased().hasPrefix("metadata/") && $0.lowercased().hasSuffix(".gcode") }.sorted()

        // Main model part.
        var mainPath = "3D/3dmodel.model"
        if let rels = zip.entry(named: "_rels/.rels"), let data = try? zip.data(for: rels, maxBytes: 1 << 20) {
            if let rel = relationships(data).first(where: { $0.type.hasSuffix("/3dmodel") }) { mainPath = normalize(rel.target) }
        }
        if zip.entry(named: mainPath) == nil,
           let any = zip.entries.first(where: { $0.name.lowercased().hasPrefix("3d/") && $0.name.lowercased().hasSuffix(".model") }) {
            mainPath = any.name
        }

        let settings = ProjectSettings.read(zip: zip)
        model.bed = settings.bed
        var palette = PaletteBuilder()
        for c in settings.filamentColours { _ = palette.index(of: c) }

        var loader = ModelLoader(zip: zip, options: options, palette: palette, settings: settings)
        if options.loadMeshes, zip.entry(named: mainPath) != nil {
            try loader.loadBuild(mainPath: mainPath)
        } else if zip.entry(named: mainPath) == nil && doc.gcodeEntries.isEmpty && model.embeddedImages.isEmpty {
            throw Print3DError.notRecognized("3MF without a model part")
        }
        model.parts = loader.parts
        model.palette = loader.palette.colors
        // Positions are converted to mm while loading.
        model.partialReason = loader.partialReason
        let meta = loader.metadata
        doc.application = meta["Application"] ?? settings.application

        // Plates.
        if settings.plates.count > 0 {
            model.plateCount = settings.plates.count
            // Shown in the plate pull-down: file text, masked like every text viewer.
            model.plateNames = settings.plates.map { TextMasking.label($0.name) }
        }

        // Info sections.
        model.sections.append(model.modelSection())
        var file: [(String, String)] = []
        if let app = doc.application, !app.isEmpty { file.append((L10n.t("Application"), app)) }
        if let title = meta["Title"], !title.isEmpty { file.append((L10n.t("Title"), title)) }
        if let designer = meta["Designer"], !designer.isEmpty { file.append((L10n.t("Designer"), designer)) }
        if zip.entries.contains(where: { $0.uncompressedSize > 0xFFFF_FFFE || $0.localHeaderOffset > 0xFFFF_FFFE }) || loader.usedZip64 {
            file.append((L10n.t("Format"), "3MF (Zip64)"))
        }
        if model.plateCount > 1 { file.append((L10n.t("Plates"), "\(model.plateCount)")) }
        if !file.isEmpty { model.sections.append(InfoSection(L10n.t("File"), file)) }
        var printRows: [(String, String)] = []
        if let p = settings.printerModel, !p.isEmpty { printRows.append((L10n.t("Printer"), p)) }
        if let bed = settings.bed {
            let b = bed.bounds
            printRows.append((L10n.t("Bed"), "\(Format.number(Double(b.max.x - b.min.x))) × \(Format.number(Double(b.max.y - b.min.y))) mm"))
        }
        if let lh = settings.layerHeight { printRows.append((L10n.t("Layer height"), "\(lh) mm")) }
        if !settings.filamentTypes.isEmpty { printRows.append((L10n.t("Material"), settings.filamentTypes.joined(separator: ", "))) }
        if !settings.filamentColours.isEmpty { printRows.append((L10n.t("Colours"), settings.filamentColours.map(\.hexString).joined(separator: " "))) }
        if !printRows.isEmpty { model.sections.append(InfoSection(L10n.t("Print"), printRows)) }
        if !settings.sliceInfo.isEmpty { model.sections.append(InfoSection(L10n.t("Sliced plate"), settings.sliceInfo)) }
        let objectNames = Array(Set(model.parts.map(\.name))).sorted()
        if objectNames.count > 1 {
            let shown = objectNames.prefix(12).map { ($0, "") }
            var rows = Array(shown)
            if objectNames.count > 12 { rows.append(("+\(objectNames.count - 12) \(L10n.t("more"))", "")) }
            model.sections.append(InfoSection(L10n.t("Objects"), rows))
        }
        if loader.sawPaint { model.notes.append(L10n.t("Paint colours are not shown yet.")) }
        if let reason = loader.partialReason { model.notes.append(reason.note) }
        if let img = model.embeddedImages.first { model.sections.append(InfoSection(L10n.t("Embedded image"), [(img.source, "\(img.width)×\(img.height)")])) }
        doc.model = model
        return doc
    }

    // MARK: - Palette

    struct PaletteBuilder {
        var colors: [RGBA] = [.model]
        var lookup: [RGBA: UInt16] = [.model: 0]
        mutating func index(of c: RGBA) -> UInt16 {
            if let i = lookup[c] { return i }
            guard colors.count < 4096 else { return 0 }
            let i = UInt16(colors.count)
            colors.append(c); lookup[c] = i
            return i
        }
    }

    // MARK: - Model parts and build

    struct Component { var objectID: Int; var path: String?; var transform: Transform3D }
    struct ObjectDef {
        var id: Int
        var name: String?
        var type: String?
        var mesh: TriangleMesh?
        var components: [Component] = []
    }
    struct ModelFile {
        var unitScale: Float = 1
        var objects: [Int: ObjectDef] = [:]
        var items: [(objectID: Int, path: String?, transform: Transform3D)] = []
        var metadata: [String: String] = [:]
    }

    struct ModelLoader {
        let zip: ZipArchive
        let options: Options
        var palette: PaletteBuilder
        let settings: ProjectSettings
        var files: [String: ModelFile] = [:]
        var parts: [MeshPart] = []
        var metadata: [String: String] = [:]
        var partialReason: PartialReason?
        var sawPaint = false
        var usedZip64 = false
        var triangles = 0        // read from the parts
        var vertices: ByteBudget
        var placed = 0           // in all instances
        var instances = 0

        init(zip: ZipArchive, options: Options, palette: PaletteBuilder, settings: ProjectSettings) {
            self.zip = zip; self.options = options; self.palette = palette; self.settings = settings
            vertices = ByteBudget(options.maxVertices)
        }

        mutating func file(_ path: String) throws -> ModelFile? {
            let key = normalize(path)
            if let f = files[key] { return f }
            guard let entry = zip.entry(named: key) ?? zip.entries.first(where: { $0.name.lowercased() == key.lowercased() }) else { return nil }
            guard entry.uncompressedSize <= UInt64(options.maxModelBytes) else {
                partialReason = .tooLarge
                return nil
            }
            if entry.uncompressedSize > 0xFFFF_FFFE || entry.localHeaderOffset > 0xFFFF_FFFE { usedZip64 = true }
            let parsed = try parse(entry)
            files[key] = parsed
            return parsed
        }

        mutating func loadBuild(mainPath: String) throws {
            guard let main = try file(mainPath) else { throw Print3DError.notRecognized("3MF model part") }
            metadata = main.metadata
            let objectPlate = settings.objectPlate
            var sources: [PartSource] = []
            for item in main.items {
                if partialReason != nil { break }
                if options.deadline.expired { partialReason = .timeBudget; break }
                let objSettings = settings.objects[item.objectID]
                let colour: UInt16? = objSettings?.extruder.flatMap { settings.filamentColour(extruder: $0) }.map { palette.index(of: $0) }
                let name = objSettings?.name ?? main.objects[item.objectID]?.name ?? "Object \(item.objectID)"
                var source = PartSource(name: name, plate: objectPlate[item.objectID], instances: [])
                try instantiate(objectID: item.objectID, path: item.path ?? mainPath, transform: item.transform,
                                depth: 0, into: &source.instances, objectSettings: objSettings, inheritedColour: colour)
                if !source.instances.isEmpty { sources.append(source) }
            }
            // Files without a build section: show every mesh object once.
            if main.items.isEmpty {
                for (_, obj) in main.objects.sorted(by: { $0.key < $1.key }) {
                    guard let mesh = obj.mesh else { continue }
                    sources.append(PartSource(name: obj.name ?? "Object \(obj.id)", plate: nil, instances: [MeshInstance(mesh: mesh, transform: .identity)]))
                }
            }
            parts = PartBuilder.build(sources, limit: options.drawnTriangles)
        }

        mutating func instantiate(objectID: Int, path: String, transform: Transform3D, depth: Int,
                                  into out: inout [MeshInstance], objectSettings: ProjectSettings.ObjectSettings?,
                                  inheritedColour: UInt16?) throws {
            guard depth < 16 else { return }
            guard let f = try file(path), let obj = f.objects[objectID] else { return }
            if let type = obj.type, type == "support" || type == "solidsupport" { return }
            if var mesh = obj.mesh {
                guard placed + mesh.triangleCount <= 2 * options.maxTriangles, instances < MeshLimits.maxInstances else { partialReason = .tooLarge; return }
                placed += mesh.triangleCount
                instances += 1
                if mesh.triangleColors.isEmpty, let c = inheritedColour { mesh.colorIndex = c }
                let unit = Transform3D(m: [f.unitScale, 0, 0, 0, f.unitScale, 0, 0, 0, f.unitScale, 0, 0, 0])
                out.append(MeshInstance(mesh: mesh, transform: f.unitScale == 1 ? transform : unit.then(transform)))
            }
            for comp in obj.components {
                if partialReason != nil { return }
                if options.deadline.expired { partialReason = .timeBudget; return }
                // Bambu: part subtype decides whether a component is printed geometry.
                var colour = inheritedColour
                if let part = objectSettings?.parts[comp.objectID] {
                    if let sub = part.subtype, sub != "normal_part" { continue }
                    if let ex = part.extruder, let c = settings.filamentColour(extruder: ex) { colour = palette.index(of: c) }
                }
                try instantiate(objectID: comp.objectID, path: comp.path ?? path, transform: comp.transform.then(transform),
                                depth: depth + 1, into: &out, objectSettings: nil, inheritedColour: colour)
            }
        }

        /// Parses one model part with the byte scanner, window by window.
        mutating func parse(_ entry: ZipArchive.Entry) throws -> ModelFile {
            var result = ModelFile()
            let deadline = options.deadline
            let room = options.maxTriangles - triangles
            var read = 0
            var vertexBudget = vertices
            var stop: PartialReason?
            var tag = XMLTag()
            var groups: [Int: [UInt16]] = [:]
            var current: ObjectDef?
            var currentGroup: (id: Int, colours: [UInt16])?
            var objectDefault: UInt16?
            var positions: [Float] = []
            var indices: [UInt32] = []
            var triColours: [UInt16] = []   // only once a triangle has its own colour
            var definitions = 0             // objects, components and build items

            func finishObject() {
                guard var obj = current else { return }
                if !indices.isEmpty {
                    var mesh = TriangleMesh(positions: positions, indices: indices, colorIndex: objectDefault ?? 0)
                    mesh.triangleColors = triColours
                    obj.mesh = mesh
                }
                result.objects[obj.id] = obj
                current = nil
                positions = []; indices = []; triColours = []; objectDefault = nil
            }

            let stream: ZipEntryStream
            do { stream = try ZipEntryStream(url: zip.url, entry: entry, maxBytes: options.maxModelBytes) } catch let e as Print3DError {
                throw e
            } catch { throw Print3DError.corrupt("3MF part: \(error)") }
            let outcome = try stream.forEachWindow { window, isLast -> Int? in
                let r = ByteReader(window)
                var s = XMLScanner(r)
                while s.next(&tag) {
                    let n = tag.nameEnd - tag.nameStart
                    let first = r.base[tag.nameStart]
                    if !tag.closing && n == 6 && first == 118 /* v */ && s.nameIs(tag, "vertex") {
                        var x = 0.0, y = 0.0, z = 0.0
                        s.forEachAttribute(tag) { name, value in
                            if name.count == 1 {
                                switch r.base[name.lowerBound] {
                                case 120: x = s.double(value) ?? 0
                                case 121: y = s.double(value) ?? 0
                                case 122: z = s.double(value) ?? 0
                                default: break
                                }
                            }
                            return true
                        }
                        if !vertexBudget.take(1) { stop = .tooLarge; return nil }
                        positions.append(Float(x)); positions.append(Float(y)); positions.append(Float(z))
                        continue
                    }
                    if !tag.closing && n == 8 && first == 116 /* t */ && s.nameIs(tag, "triangle") {
                        var v1 = -1, v2 = -1, v3 = -1, pid = -1, p1 = -1
                        s.forEachAttribute(tag) { name, value in
                            if name.count == 2 && r.base[name.lowerBound] == 118 { // v1 v2 v3
                                switch r.base[name.lowerBound + 1] {
                                case 49: v1 = s.int(value) ?? -1
                                case 50: v2 = s.int(value) ?? -1
                                case 51: v3 = s.int(value) ?? -1
                                default: break
                                }
                            } else if s.equals(name, "pid") { pid = s.int(value) ?? -1 }
                            else if s.equals(name, "p1") { p1 = s.int(value) ?? -1 }
                            else if s.equals(name, "paint_color") || s.equals(name, "mmu_segmentation") { sawPaint = true }
                            return true
                        }
                        let vc = positions.count / 3
                        guard v1 >= 0, v2 >= 0, v3 >= 0, v1 < vc, v2 < vc, v3 < vc else { continue }
                        var own: UInt16?
                        if pid >= 0, let g = groups[pid] {
                            let idx = p1 >= 0 ? p1 : 0
                            if idx < g.count { own = g[idx] }
                        }
                        if own != nil && triColours.isEmpty { triColours = [UInt16](repeating: objectDefault ?? 0, count: indices.count / 3) }
                        indices.append(UInt32(v1)); indices.append(UInt32(v2)); indices.append(UInt32(v3))
                        if own != nil || !triColours.isEmpty { triColours.append(own ?? objectDefault ?? 0) }
                        read += 1
                        if read & 0x3FFF == 0 {
                            if read > room { stop = .tooLarge; return nil }
                            if deadline.expired { stop = .timeBudget; return nil }
                        }
                        continue
                    }
                    if tag.closing {
                        if s.nameIs(tag, "object") { finishObject() }
                        else if s.nameIs(tag, "basematerials") || s.nameIs(tag, "colorgroup") {
                            if let g = currentGroup { groups[g.id] = g.colours }
                            currentGroup = nil
                        }
                        continue
                    }
                    if s.nameIs(tag, "model") {
                        if let unit = s.attribute(tag, "unit") { result.unitScale = ThreeMF.unitScale(unit) }
                    } else if s.nameIs(tag, "metadata") {
                        if !isLast && !s.textIsComplete(after: tag) { return tag.start } // the value continues in the next window
                        if result.metadata.count < 1000, let name = s.attribute(tag, "name") {
                            let value = s.text(after: tag)
                            if !value.isEmpty { result.metadata[name.split(separator: ":").last.map(String.init) ?? name] = value }
                        }
                    } else if s.nameIs(tag, "basematerials") || s.nameIs(tag, "colorgroup") {
                        currentGroup = (s.attribute(tag, "id").flatMap { Int($0) } ?? -1, [])
                        if tag.selfClosing { currentGroup = nil }
                    } else if s.nameIs(tag, "base") {
                        let c = s.attribute(tag, "displaycolor").flatMap(RGBA.hex) ?? .model
                        currentGroup?.colours.append(palette.index(of: c))
                    } else if s.nameIs(tag, "color") {
                        let c = s.attribute(tag, "color").flatMap(RGBA.hex) ?? .model
                        currentGroup?.colours.append(palette.index(of: c))
                    } else if s.nameIs(tag, "object") {
                        finishObject()
                        definitions += 1
                        if definitions > MeshLimits.maxInstances { stop = .tooLarge; return nil }
                        let id = s.attribute(tag, "id").flatMap { Int($0) } ?? -1
                        current = ObjectDef(id: id, name: s.attribute(tag, "name"), type: s.attribute(tag, "type"))
                        if let pid = s.attribute(tag, "pid").flatMap({ Int($0) }), let g = groups[pid] {
                            let idx = s.attribute(tag, "pindex").flatMap { Int($0) } ?? 0
                            if idx >= 0 && idx < g.count { objectDefault = g[idx] }
                        }
                        if tag.selfClosing { finishObject() }
                    } else if s.nameIs(tag, "component") {
                        guard let oid = s.attribute(tag, "objectid").flatMap({ Int($0) }) else { continue }
                        definitions += 1
                        if definitions > MeshLimits.maxInstances { stop = .tooLarge; return nil }
                        let t = s.attribute(tag, "transform").map(ThreeMF.parseTransform) ?? .identity
                        current?.components.append(Component(objectID: oid, path: s.attribute(tag, "path").map(ThreeMF.normalize), transform: t))
                    } else if s.nameIs(tag, "item") {
                        guard let oid = s.attribute(tag, "objectid").flatMap({ Int($0) }) else { continue }
                        definitions += 1
                        if definitions > MeshLimits.maxInstances { stop = .tooLarge; return nil }
                        let t = s.attribute(tag, "transform").map(ThreeMF.parseTransform) ?? .identity
                        result.items.append((oid, s.attribute(tag, "path").map(ThreeMF.normalize), t))
                    }
                }
                if deadline.expired && !isLast { stop = .timeBudget; return nil }
                return s.resume
            }
            finishObject()
            triangles += read
            vertices = vertexBudget
            if let stop { partialReason = stop }
            else if outcome == .damaged {
                // Keep what came before the damage; without any geometry it is simply a broken file.
                guard result.objects.values.contains(where: { $0.mesh != nil }) else { throw Print3DError.corrupt("3MF part") }
                partialReason = .incompleteFile
            }
            return result
        }
    }

    static func unitScale(_ unit: String) -> Float {
        switch unit.lowercased() {
        case "micron": return 0.001
        case "centimeter": return 10
        case "inch": return 25.4
        case "foot": return 304.8
        case "meter": return 1000
        default: return 1
        }
    }

    static func parseTransform(_ s: String) -> Transform3D {
        let v = s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).compactMap { FastNumber.double($0) }.map(Float.init)
        return v.count == 12 && v.allSatisfy(\.isFinite) ? Transform3D(m: v) : .identity
    }
}

/// Slicer project settings stored in 3MF packages (Bambu/Orca/Creality JSON, Prusa INI) and
/// the per-object/plate layout from `Metadata/model_settings.config`.
struct ProjectSettings {
    struct PartSettings { var subtype: String?; var extruder: Int?; var name: String? }
    struct ObjectSettings { var name: String?; var extruder: Int?; var parts: [Int: PartSettings] = [:] }
    struct Plate { var id: Int; var name: String; var objectIDs: [Int] }

    var bed: Bed?
    var printerModel: String?
    var application: String?
    var layerHeight: String?
    var filamentColours: [RGBA] = []
    var filamentTypes: [String] = []
    var objects: [Int: ObjectSettings] = [:]
    var plates: [Plate] = []
    var sliceInfo: [(String, String)] = []

    var objectPlate: [Int: Int] {
        var map: [Int: Int] = [:]
        for p in plates { for o in p.objectIDs where map[o] == nil { map[o] = p.id } }
        return map
    }

    func filamentColour(extruder: Int) -> RGBA? {
        extruder >= 1 && extruder <= filamentColours.count ? filamentColours[extruder - 1] : nil
    }

    static func read(zip: ZipArchive) -> ProjectSettings {
        var s = ProjectSettings()
        func entryData(_ name: String, max: Int = 8 << 20) -> Data? {
            guard let e = zip.entry(named: name) ?? zip.entries.first(where: { $0.name.lowercased() == name.lowercased() }) else { return nil }
            return try? zip.data(for: e, maxBytes: max)
        }
        if let data = entryData("Metadata/project_settings.config") {
            s.applyJSON(data)
        }
        if let data = entryData("Metadata/Slic3r_PE.config") ?? entryData("Metadata/PrusaSlicer.config") {
            s.applyINI(data)
        }
        if let data = entryData("Metadata/model_settings.config") {
            s.applyModelSettings(data)
        }
        if let data = entryData("Metadata/slice_info.config") {
            s.applySliceInfo(data)
        }
        return s
    }

    mutating func applyJSON(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        func strings(_ k: String) -> [String] {
            if let a = obj[k] as? [String] { return a }
            if let s = obj[k] as? String { return s.split(separator: ";").map(String.init) }
            return []
        }
        if let area = obj["printable_area"] as? [String] { bed = Bed.parse(points: area) }
        else if let area = obj["printable_area"] as? String { bed = Bed.parse(area) }
        if let m = obj["printer_model"] as? String, !m.isEmpty { printerModel = m }
        else if let m = obj["printer_settings_id"] as? String, !m.isEmpty { printerModel = m }
        bed?.name = printerModel
        filamentColours = strings("filament_colour").compactMap(RGBA.hex)
        filamentTypes = Array(NSOrderedSet(array: strings("filament_type"))).compactMap { $0 as? String }
        if let lh = obj["layer_height"] as? String { layerHeight = lh }
    }

    mutating func applyINI(_ data: Data) {
        let text = String(decoding: data, as: UTF8.self)
        var kv: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            var l = Substring(line)
            if l.hasPrefix(";") { l = l.dropFirst() }
            guard let eq = l.firstIndex(of: "=") else { continue }
            kv[l[..<eq].trimmingCharacters(in: .whitespaces)] = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
        if bed == nil, let b = kv["bed_shape"] { bed = Bed.parse(b) }
        if printerModel == nil { printerModel = kv["printer_model"].flatMap { $0.isEmpty ? nil : $0 } ?? kv["printer_settings_id"] }
        if filamentColours.isEmpty, let c = kv["extruder_colour"] ?? kv["filament_colour"] {
            filamentColours = c.split(separator: ";").compactMap { RGBA.hex(String($0)) }
        }
        if filamentTypes.isEmpty, let t = kv["filament_type"] { filamentTypes = Array(Set(t.split(separator: ";").map(String.init))).sorted() }
        if layerHeight == nil { layerHeight = kv["layer_height"] }
    }

    mutating func applyModelSettings(_ data: Data) {
        data.withReader { r in
            var s = XMLScanner(r)
            var tag = XMLTag()
            var currentObject: Int?
            var currentPart: Int?
            var currentPlate: Plate?
            var inInstance = false
            while s.next(&tag) {
                if tag.closing {
                    if s.nameIs(tag, "object") { currentObject = nil }
                    else if s.nameIs(tag, "part") { currentPart = nil }
                    else if s.nameIs(tag, "plate") { if let p = currentPlate { plates.append(p) }; currentPlate = nil }
                    else if s.nameIs(tag, "model_instance") { inInstance = false }
                    continue
                }
                if s.nameIs(tag, "object"), currentPlate == nil {
                    currentObject = s.attribute(tag, "id").flatMap { Int($0) }
                    if let id = currentObject, objects[id] == nil { objects[id] = ObjectSettings() }
                } else if s.nameIs(tag, "part"), let oid = currentObject {
                    currentPart = s.attribute(tag, "id").flatMap { Int($0) }
                    if let pid = currentPart { objects[oid]?.parts[pid] = PartSettings(subtype: s.attribute(tag, "subtype")) }
                } else if s.nameIs(tag, "plate") {
                    currentPlate = Plate(id: plates.count + 1, name: "", objectIDs: [])
                } else if s.nameIs(tag, "model_instance") {
                    inInstance = true
                } else if s.nameIs(tag, "metadata") {
                    let key = s.attribute(tag, "key") ?? ""
                    let value = s.attribute(tag, "value") ?? ""
                    if var plate = currentPlate {
                        if inInstance, key == "object_id", let id = Int(value) { plate.objectIDs.append(id) }
                        else if key == "plater_id", let id = Int(value) { plate.id = id }
                        else if key == "plater_name" { plate.name = value }
                        currentPlate = plate
                    } else if let oid = currentObject {
                        if let pid = currentPart {
                            if key == "extruder" { objects[oid]?.parts[pid]?.extruder = Int(value) }
                            if key == "name" { objects[oid]?.parts[pid]?.name = value }
                        } else {
                            if key == "extruder" { objects[oid]?.extruder = Int(value) }
                            if key == "name" { objects[oid]?.name = value }
                        }
                    }
                }
            }
        }
        plates.sort { $0.id < $1.id }
    }

    mutating func applySliceInfo(_ data: Data) {
        data.withReader { r in
            var s = XMLScanner(r)
            var tag = XMLTag()
            var plates = 0
            var prediction: Double?
            var weight: Double?
            var filaments: [String] = []
            while s.next(&tag) {
                guard !tag.closing else { continue }
                if s.nameIs(tag, "plate") { plates += 1 }
                guard plates <= 1 else { continue } // first plate only
                if s.nameIs(tag, "metadata") {
                    let key = s.attribute(tag, "key") ?? "", value = s.attribute(tag, "value") ?? ""
                    if key == "prediction" { prediction = Double(value) }
                    if key == "weight" { weight = Double(value) }
                } else if s.nameIs(tag, "filament") {
                    let type = s.attribute(tag, "type") ?? "?"
                    let colour = s.attribute(tag, "color") ?? ""
                    let grams = s.attribute(tag, "used_g") ?? ""
                    filaments.append("\(type) \(colour) \(grams.isEmpty ? "" : grams + " g")".trimmed)
                }
            }
            if let p = prediction { sliceInfo.append((L10n.t("Print time"), Format.duration(seconds: p))) }
            if let w = weight, w > 0 { sliceInfo.append((L10n.t("Filament"), "\(Format.number(w, decimals: 2)) g")) }
            for f in filaments.prefix(8) { sliceInfo.append((L10n.t("Material"), f)) }
        }
    }
}
