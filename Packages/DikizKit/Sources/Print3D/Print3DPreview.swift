import AppKit
import ContainerCore
import Core
import Foundation
import RenderKit
import SecretSniff

/// View factory for the Print3DPreview appex: 3D models (3MF, STL, OBJ, PLY, glTF), sliced files
/// (G-code, bgcode, UFP, .gcode.3mf), CAD files with embedded previews (SolidWorks, FreeCAD,
/// Blender), STEP header cards and 2D drawings (DXF, HP-GL).
public enum Print3DPreview {
    static let log = DikizLog(category: "print3d")

    @MainActor
    public static func makeView(for input: PreviewInput) async throws -> NSView {
        let url = input.url
        guard FileReading.isRegularFile(url) else { throw DikizError.declined("not a regular file") }
        let kind = Print3DKind.detect(url: url)
        // Parsing runs off the main thread; first content within Limits.previewFirstContentBudget.
        let budget = Limits.previewFirstContentBudget * 0.6
        let content = await UILanguage.detached(priority: .userInitiated) { () -> Content in
            guard let kind else { return .message("3D", L10n.t("Not a 3D model this preview understands."), .unsupported) }
            do { return try load(kind: kind, url: url, deadline: Deadline(seconds: budget)) } catch let e as Print3DError {
                log.logger.notice("print3d preview kind=\(kind.rawValue, privacy: .public) reason=\(e.logCode, privacy: .public)")
                return .message(kind.displayName, e.userMessage, .error)
            } catch { return .message(kind.displayName, L10n.t("The file could not be read."), .error) }
        }.value
        let view = build(content, url: url)
        switch input.settings.theme {
        case .light: view.appearance = NSAppearance(named: .aqua)
        case .dark: view.appearance = NSAppearance(named: .darkAqua)
        case .system: break
        }
        return view
    }

    // MARK: - Loading (background)

    enum Content {
        case model(Model3D, gcode: GCodeContent?)
        case gcode(GCodeContent)
        case image(title: String, CGImage?, placeholder: String, [InfoSection], [String])
        case vector(VectorDrawing)
        case text(String, note: String)
        /// Title, message and what the card says (spec 5.4 symbol).
        case message(String, String, CardView.Kind)
    }

    struct GCodeContent {
        var title: String
        var sections: [InfoSection]
        var notes: [String]
        var thumbnail: CGImage?
        var toolpath: Toolpath?
        var filament: RGBA?
        /// First picture of the toolpath, drawn here so the main thread never has to.
        var toolpathImage: CGImage?

        /// A long print has hundreds of millions of pixel steps: bounded here, completed by the canvas.
        func withToolpathImage() -> GCodeContent {
            guard let tp = toolpath, tp.hasExtrusion else { return self }
            var out = self
            let w = max(tp.maxX - tp.minX, 1e-3), h = max(tp.maxY - tp.minY, 1e-3)
            var style = ToolpathRaster.Style()
            style.filament = filament
            style.lineWidth = 2
            let side: Float = 1200
            out.toolpathImage = ToolpathRaster.render(tp, width: Int(max(side * min(w / h, 1), 16)), height: Int(max(side * min(h / w, 1), 16)), style: style,
                                                      deadline: Deadline(seconds: Limits.previewFirstContentBudget * 0.2))?.image
            return out
        }
    }

    static func load(kind: Print3DKind, url: URL, deadline: Deadline) throws -> Content {
        switch kind {
        case .threeMF:
            var opts = ThreeMF.Options()
            opts.deadline = deadline
            let doc = try ThreeMF.load(url: url, options: opts)
            var gcode: GCodeContent?
            if let name = doc.gcodeEntries.first {
                gcode = try? gcodeFromPackage(url: url, entry: name, deadline: deadline)
                if doc.gcodeEntries.count > 1 { gcode?.notes.append("\(L10n.t("Plates")): \(doc.gcodeEntries.count)") }
            }
            if doc.model.isEmpty && gcode == nil && doc.model.embeddedImages.isEmpty {
                throw Print3DError.noGeometry("3MF without geometry")
            }
            return .model(doc.model, gcode: doc.model.isEmpty ? gcode?.withToolpathImage() : gcode)
        case .stl, .obj, .ply, .gltf:
            let model = try kind.loadModel(url: url, deadline: deadline)
            return .model(model, gcode: nil)
        case .gcode:
            let meta = try GCode.metadata(url: url)
            let data = try FileReading.mappedForParsing(url, maxBytes: GCode.maxFileBytes)
            let tp = ToolpathParser.parse(data, minStep: 0.1, layerHeight: meta.layerHeight, deadline: deadline)
            return .gcode(gcodeContent(title: url.lastPathComponent, meta: meta, toolpath: tp, format: "G-code").withToolpathImage())
        case .bgcode:
            let (doc, data) = try BGCode.read(url: url)
            let tp = BGCode.toolpath(doc, data: data, minStep: 0.1, deadline: deadline)
            var c = gcodeContent(title: url.lastPathComponent, meta: doc.metadata, toolpath: tp, format: "Binary G-code (bgcode)")
            let comp = doc.compressions.subtracting([0]).sorted().map { ["deflate", "heatshrink 11/4", "heatshrink 12/4"][min(Int($0) - 1, 2)] }
            c.sections.append(InfoSection(L10n.t("File"), [(L10n.t("Blocks"), "\(doc.blocks.count)"),
                                                            (L10n.t("Compression"), comp.isEmpty ? L10n.t("none") : comp.joined(separator: ", "))]))
            return .gcode(c.withToolpathImage())
        case .ufp:
            let package = try UFP.read(url: url)
            let gcode = package.gcode.flatMap { try? GCode.readPackaged(package.zip, entry: $0, minStep: 0.1, deadline: deadline) }
            guard gcode != nil || package.image != nil else { throw Print3DError.corrupt("UFP G-code") }
            var c = gcodeContent(title: url.lastPathComponent, meta: gcode?.0 ?? GCode.Metadata(), toolpath: gcode?.1, format: "Ultimaker Format Package (UFP)")
            if let i = package.image?.cgImage() { c.thumbnail = i }
            return .gcode(c.withToolpathImage())
        case .step:
            let s = try STEP.summary(url: url, deadline: deadline)
            var notes = [L10n.t("3D view needs a CAD kernel (planned).")]
            if s.hasTessellation { notes.append(L10n.t("Contains tessellated geometry.")) }
            return .image(title: url.lastPathComponent, nil, placeholder: "STEP", s.sections(), notes)
        case .solidworks:
            let p = try SolidWorks.read(url: url, deadline: deadline)
            return .image(title: url.lastPathComponent, p.image?.cgImage(), placeholder: "SLD", p.sections, p.notes)
        case .freecad:
            let p = try FreeCAD.read(url: url)
            return .image(title: url.lastPathComponent, p.image?.cgImage(), placeholder: "FreeCAD", p.sections, p.notes)
        case .blend:
            let p = try Blend.read(url: url, deadline: deadline)
            // l10n-scan: off (a product name)
            return .image(title: url.lastPathComponent, p.image?.cgImage(), placeholder: "Blender", p.sections, p.notes)
            // l10n-scan: on
        case .dxf:
            return .vector(try DXF.load(url: url, deadline: deadline))
        case .hpgl:
            let head = try FileReading.prefix(of: url, maxBytes: 8192)
            if HPGL.sniff(head) { return .vector(try HPGL.load(url: url, deadline: deadline)) }
            return try plainText(url: url)
        }
    }

    /// `.plt` is also used by gnuplot and others: show the text (after the secret check).
    static func plainText(url: URL) throws -> Content {
        let data = try FileReading.prefix(of: url, maxBytes: 256 * 1024)
        guard ASCII.textRatio(data) > 0.95 else { throw Print3DError.notRecognized("HP-GL") }
        if SecretSniff.check(fileName: url.lastPathComponent, prefix: data).isSecret {
            return .message(SecretSniff.cardTitle, SecretSniff.cardSubtitle, .withheld)
        }
        // Shown like every text viewer: tokens, URL passwords and sensitive assignments masked.
        let raw = String(decoding: data, as: UTF8.self)
        let text = TextMasking.mask(raw, fileName: url.lastPathComponent, languageID: "plaintext")?.text ?? raw
        return .text(text, note: L10n.t("Not an HP-GL plot file; showing text."))
    }

    static func gcodeFromPackage(url: URL, entry: String, deadline: Deadline) throws -> GCodeContent {
        let (meta, tp) = try GCode.readPackaged(try ZipArchive(url: url), entry: entry, minStep: 0.1, deadline: deadline)
        return gcodeContent(title: entry, meta: meta, toolpath: tp, format: "G-code (\(entry))")
    }

    static func gcodeContent(title: String, meta: GCode.Metadata, toolpath: Toolpath?, format: String) -> GCodeContent {
        var rows = meta.rows()
        if let tp = toolpath {
            if meta.layerCount == nil && tp.layerCount > 0 { rows.append((L10n.t("Layers"), "\(tp.layerCount)")) }
            if meta.maxZ == nil && tp.maxZ > 0 { rows.append((L10n.t("Max height"), "\(Format.number(Double(tp.maxZ), decimals: 2)) mm")) }
            if tp.hasExtrusion {
                rows.append((L10n.t("Size"), "\(Format.number(Double(tp.maxX - tp.minX))) × \(Format.number(Double(tp.maxY - tp.minY))) × \(Format.number(Double(tp.maxZ))) mm"))
            }
        }
        var sections = [InfoSection(L10n.t("Print"), rows)]
        if let tp = toolpath, !tp.features.isEmpty {
            sections.append(InfoSection(L10n.t("Features"), [(tp.features.prefix(14).joined(separator: ", "), "")]))
        }
        var fileRows: [(String, String)] = [(L10n.t("Format"), format)]
        if !meta.thumbnails.isEmpty {
            fileRows.append((L10n.t("Thumbnails"), meta.thumbnails.map { "\($0.width)×\($0.height) \($0.format.rawValue.uppercased())" }.joined(separator: ", ")))
        }
        if let tp = toolpath { fileRows.append((L10n.t("Toolpath"), "\(Format.count(tp.lines)) \(L10n.t("lines")), \(Format.count(tp.extrusionMoves)) \(L10n.t("moves"))")) }
        sections.append(InfoSection(L10n.t("File"), fileRows))
        var notes: [String] = []
        if toolpath?.partial == true { notes.append(PartialReason.timeBudget.note) }
        return GCodeContent(title: title, sections: sections, notes: notes,
                            thumbnail: GCode.bestThumbnail(meta.thumbnails)?.cgImage(), toolpath: toolpath, filament: meta.filamentColours.first)
    }

    // MARK: - Views (main thread)

    @MainActor
    static func build(_ content: Content, url: URL) -> NSView {
        let name = url.lastPathComponent
        switch content {
        case .model(let model, let gcode):
            return modelView(model, gcode: gcode, name: name)
        case .gcode(let g):
            return gcodeView(g, name: name)
        case .image(let title, let image, let placeholder, let sections, let notes):
            let canvas = ImageCanvas(image: image, placeholder: placeholder)
            return SplitPreviewView(content: canvas, panel: InfoPanel(title: title, subtitle: nil, sections: sections, notes: notes))
        case .vector(let d):
            let canvas = VectorCanvas(drawing: d)
            return SplitPreviewView(content: canvas, panel: InfoPanel(title: name, subtitle: d.format, sections: d.sections, notes: d.notes))
        case .text(let text, let note):
            let tv = MonospacedTextView()
            tv.setPlainText(text)
            let panel = InfoPanel(title: name, subtitle: nil, sections: [], notes: [note])
            return SplitPreviewView(content: tv, panel: panel)
        case .message(let title, let message, let kind):
            return CardView(title: "\(title) · \(name)", subtitle: message, kind: kind)
        }
    }

    @MainActor
    static func modelView(_ model: Model3D, gcode: GCodeContent?, name: String) -> NSView {
        let plate = model.plateCount > 1 ? 1 : nil
        let left: NSView
        if model.isEmpty {
            // Sliced-only packages (.gcode.3mf without meshes) or files whose meshes were too large.
            if let g = gcode, let tp = g.toolpath, tp.hasExtrusion {
                left = ToolpathCanvas(toolpath: tp, filament: g.filament, firstImage: g.toolpathImage)
            } else {
                left = ImageCanvas(image: model.embeddedImages.first?.cgImage(), placeholder: model.format)
            }
        } else {
            left = ModelPreviewContent(model: model, plate: plate)
        }
        var sections = model.sections
        if plate != nil, !model.isEmpty, !sections.isEmpty { sections[0] = model.modelSection(plate: plate) }
        if let g = gcode { sections.insert(contentsOf: g.sections, at: min(1, sections.count)) }
        let image = model.isEmpty ? nil : model.embeddedImages.first?.cgImage()
        let panel = InfoPanel(title: name, subtitle: plate.map { "\(model.format) · \(L10n.t("Plate")) \($0)" } ?? model.format, sections: sections,
                              notes: model.panelNotes + (gcode?.notes ?? []), image: image)
        let split = SplitPreviewView(content: left, panel: panel)
        if let content = left as? ModelPreviewContent, model.plateCount > 1 {
            content.onPlateChange = { [weak split] plate in
                guard let split else { return }
                var s = model.sections
                if !s.isEmpty { s[0] = model.modelSection(plate: plate) }
                if let g = gcode { s.insert(contentsOf: g.sections, at: min(1, s.count)) }
                let p = InfoPanel(title: name, subtitle: plate.map { "\(model.format) · \(L10n.t("Plate")) \($0)" } ?? model.format, sections: s,
                                  notes: model.panelNotes + (gcode?.notes ?? []), image: image)
                split.replacePanel(with: p)
            }
        }
        return split
    }

    @MainActor
    static func gcodeView(_ g: GCodeContent, name: String) -> NSView {
        let left: NSView
        if let tp = g.toolpath, tp.hasExtrusion {
            left = ToolpathCanvas(toolpath: tp, filament: g.filament, firstImage: g.toolpathImage)
        } else {
            // l10n-scan: off (a format name)
            left = ImageCanvas(image: g.thumbnail, placeholder: "G-code")
            // l10n-scan: on
        }
        let panel = InfoPanel(title: name, subtitle: nil, sections: g.sections, notes: g.notes, image: g.thumbnail)
        return SplitPreviewView(content: left, panel: panel)
    }
}
