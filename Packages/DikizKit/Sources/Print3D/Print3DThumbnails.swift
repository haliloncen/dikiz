import AppKit
import Core
import CoreText
import Foundation
import RenderKit

/// Thumbnail hook for Print3D (called by the Print3DThumbnail appex).
/// Order: embedded image (slicer/CAD preview) → offscreen render (mesh, toolpath, 2D drawing)
/// → card (STEP). nil = decline (the system keeps its icon).
public enum Print3DThumbnails {
    static let log = DikizLog(category: "print3d")

    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        guard FileReading.isRegularFile(input.url), let kind = Print3DKind.detect(url: input.url) else { return nil }
        // 2 s ceiling overall (Limits.thumbnailBudget): parsing stops at 1.3 s, rendering needs the rest.
        let deadline = Deadline(seconds: Limits.thumbnailBudget * 0.65)
        do {
            return try make(kind: kind, input: input, deadline: deadline)
        } catch let e as Print3DError {
            log.logger.notice("print3d thumbnail declined kind=\(kind.rawValue, privacy: .public) reason=\(e.logCode, privacy: .public)")
            return nil
        }
    }

    static func badge(_ kind: Print3DKind, _ url: URL) -> String {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".gcode.3mf") { return "GCODE" }
        let ext = url.pathExtension.uppercased()
        return ext.isEmpty ? kind.displayName.uppercased() : ext
    }

    static func make(kind: Print3DKind, input: ThumbnailInput, deadline: Deadline) throws -> ThumbnailDrawing? {
        let url = input.url, maxSize = input.maximumSize
        let badge = Print3DThumbnails.badge(kind, url)
        switch kind {
        case .threeMF:
            if let cg = try ThreeMF.embeddedThumbnail(url: url)?.cgImage() { return image(cg, maxSize, badge) }
            return try mesh(kind, input, deadline, badge)
        case .stl, .obj, .ply, .gltf:
            return try mesh(kind, input, deadline, badge)
        case .gcode:
            let meta = try GCode.metadata(url: url)
            if let cg = GCode.bestThumbnail(meta.thumbnails)?.cgImage() { return image(cg, maxSize, badge) }
            let data = try FileReading.mappedForParsing(url, maxBytes: GCode.maxFileBytes)
            let tp = ToolpathParser.parse(data, minStep: minStep(meta.bed, input), layerHeight: meta.layerHeight, deadline: deadline)
            return toolpath(tp, filament: meta.filamentColours.first, input, badge)
        case .bgcode:
            let (doc, data) = try BGCode.read(url: url)
            if let cg = GCode.bestThumbnail(doc.thumbnails)?.cgImage() { return image(cg, maxSize, badge) }
            guard let tp = BGCode.toolpath(doc, data: data, minStep: minStep(doc.metadata.bed, input), deadline: deadline) else { return nil }
            return toolpath(tp, filament: doc.metadata.filamentColours.first, input, badge)
        case .ufp:
            let package = try UFP.read(url: url)
            if let cg = package.image?.cgImage() { return image(cg, maxSize, badge) }
            guard let gcode = package.gcode else { return nil }
            let (meta, tp) = try GCode.readPackaged(package.zip, entry: gcode, minStep: minStep(nil, input), deadline: deadline)
            return toolpath(tp, filament: meta.filamentColours.first, input, badge)
        case .step:
            return stepCard(try STEP.summary(url: url, deadline: deadline), maxSize, badge)
        case .solidworks:
            guard let cg = try SolidWorks.read(url: url, deadline: deadline).image?.cgImage() else { return nil }
            return image(cg, maxSize, badge, page: true)
        case .freecad:
            guard let cg = try FreeCAD.read(url: url).image?.cgImage() else { return nil }
            return image(cg, maxSize, badge)
        case .blend:
            guard let cg = try Blend.read(url: url, deadline: deadline).image?.cgImage() else { return nil }
            return image(cg, maxSize, badge)
        case .dxf:
            return vector(try DXF.load(url: url, deadline: deadline), maxSize, badge)
        case .hpgl:
            guard let head = try? FileReading.prefix(of: url, maxBytes: 8192), HPGL.sniff(head) else { return nil }
            return vector(try HPGL.load(url: url, deadline: deadline), maxSize, badge)
        }
    }

    /// Thinning step for top views: about one kept point per output pixel of the bed.
    static func minStep(_ bed: Bed?, _ input: ThumbnailInput) -> Float {
        let px = Float(max(input.maximumSize.width, 32) * max(input.scale, 1))
        guard let b = bed?.bounds else { return 0.3 }
        let extent = max(b.max.x - b.min.x, b.max.y - b.min.y)
        return min(max(extent / px * 0.6, 0.05), 0.6)
    }

    // MARK: - Drawings

    /// Aspect-fit embedded image. `page` puts it on a white card (CAD previews have opaque white).
    static func image(_ cg: CGImage, _ maxSize: CGSize, _ badge: String, page: Bool = false) -> ThumbnailDrawing {
        let iw = CGFloat(max(cg.width, 1)), ih = CGFloat(max(cg.height, 1))
        let k = min(maxSize.width / iw, maxSize.height / ih)
        let size = CGSize(width: max(1, floor(iw * k)), height: max(1, floor(ih * k)))
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ctx.interpolationQuality = .high
            if page { ThumbnailCanvas.drawPage(in: ctx, size: size) }
            ctx.draw(cg, in: CGRect(origin: .zero, size: size).insetBy(dx: page ? 1 : 0, dy: page ? 1 : 0))
            return true
        }
    }

    static func mesh(_ kind: Print3DKind, _ input: ThumbnailInput, _ deadline: Deadline, _ badge: String) throws -> ThumbnailDrawing? {
        let model = try log.interval("parse") { try kind.loadModel(url: input.url, deadline: deadline, drawn: MeshLimits.thumbnailTriangles) }
        guard !model.isEmpty else { return nil }
        let side = min(input.maximumSize.width, input.maximumSize.height)
        let px = max(32, min(2048, side * max(input.scale, 1)))
        let req = RenderRequest(model: model, plate: model.plateCount > 1 ? 1 : nil, pixelSize: CGSize(width: px, height: px))
        guard let cg = log.interval("render", { SoftwareRenderer().render(req) }) else { return nil }
        let size = CGSize(width: side, height: side)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(origin: .zero, size: size))
            return true
        }
    }

    static func toolpath(_ tp: Toolpath, filament: RGBA?, _ input: ThumbnailInput, _ badge: String) -> ThumbnailDrawing? {
        guard tp.hasExtrusion else { return nil }
        let side = min(input.maximumSize.width, input.maximumSize.height)
        let px = Int(max(32, min(2048, side * max(input.scale, 1))))
        var style = ToolpathRaster.Style()
        style.filament = filament
        style.margin = 0.10
        style.lineWidth = px >= 400 ? 2 : 1
        let limit = Deadline(seconds: Limits.thumbnailBudget * 0.2)
        guard let cg = log.interval("render", { ToolpathRaster.render(tp, width: px, height: px, style: style, deadline: limit) })?.image else { return nil }
        let size = CGSize(width: side, height: side)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            let inset = size.width * 0.03
            let plate = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            ctx.addPath(CGPath(roundedRect: plate, cornerWidth: size.width * 0.05, cornerHeight: size.width * 0.05, transform: nil))
            ctx.setFillColor(CGColor(gray: 0.95, alpha: 1))
            ctx.setStrokeColor(CGColor(gray: 0.80, alpha: 1))
            ctx.setLineWidth(max(1, size.width / 200))
            ctx.drawPath(using: .fillStroke)
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(origin: .zero, size: size))
            return true
        }
    }

    static func vector(_ d: VectorDrawing, _ maxSize: CGSize, _ badge: String) -> ThumbnailDrawing? {
        let box = d.bounds
        guard !d.isEmpty, !box.isNull else { return nil }
        let aspect = min(max(box.width / max(box.height, 1e-6), 0.6), 1.67)
        var w = maxSize.width, h = w / aspect
        if h > maxSize.height { h = maxSize.height; w = h * aspect }
        let size = CGSize(width: max(1, floor(w)), height: max(1, floor(h)))
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ThumbnailCanvas.drawPage(in: ctx, size: size)
            let inset = size.width * 0.07
            d.draw(in: ctx, rect: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset),
                   foreground: CGColor(gray: 0.1, alpha: 1), lightBackground: true, lineWidth: max(0.6, size.width / 280))
            return true
        }
    }

    /// STEP has no embedded preview and no mesh without a CAD kernel: an informative card.
    static func stepCard(_ s: STEP.Summary, _ maxSize: CGSize, _ badge: String) -> ThumbnailDrawing {
        let size = ThumbnailCanvas.pageSize(fitting: maxSize)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ThumbnailCanvas.drawPage(in: ctx, size: size)
            ctx.textMatrix = .identity
            let w = size.width, margin = w * 0.09
            func text(_ t: String, _ y: CGFloat, size fs: CGFloat, bold: Bool, gray: CGFloat) {
                let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, fs, nil)
                let attr = NSAttributedString(string: t, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
                ])
                let line = CTLineCreateWithAttributedString(attr)
                let trunc = CTLineCreateTruncatedLine(line, Double(w - 2 * margin), .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))) ?? line
                ctx.textPosition = CGPoint(x: margin, y: y)
                CTLineDraw(trunc, ctx)
            }
            var y = size.height - margin - w * 0.13
            text("STEP", y, size: w * 0.15, bold: true, gray: 0.25)
            y -= w * 0.11
            if let ap = s.applicationProtocol { text(ap, y, size: w * 0.085, bold: false, gray: 0.45); y -= w * 0.13 }
            for p in s.products.prefix(3) { text(p, y, size: w * 0.075, bold: false, gray: 0.2); y -= w * 0.095 }
            y = max(y, margin + w * 0.30)
            if s.faces > 0 { text("\(Format.count(s.faces)) \(L10n.t("Faces").lowercased())", margin + w * 0.19, size: w * 0.07, bold: false, gray: 0.4) }
            if let u = s.units { text(u, margin + w * 0.08, size: w * 0.07, bold: false, gray: 0.4) }
            return true
        }
    }
}
