import CoreGraphics
import Core
import Foundation
import RenderKit
import SecretSniff
import TextCore

/// Thumbnail hook for DiagramKit (to be called by MediaThumbnail for family "diagram"). Native drawing only: CoreSVG for SVG/SVGZ, our scene renderer
/// for draw.io/Excalidraw/Graphviz, lottie-ios offscreen for Lottie, a facts card for Rive (no runtime).
public enum DiagramThumbnails {
    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let url = input.url
        let deadline = Date().addingTimeInterval(Limits.thumbnailBudget * 0.6)
        if SecretSniff.check(url: url).isSecret { return nil }
        guard let format = DiagramFormat.detect(url: url) else { return nil }
        let size = FileReading.size(of: url) ?? 0
        switch format {
        case .svg, .svgz:
            let pixels = CGSize(width: input.maximumSize.width * input.scale, height: input.maximumSize.height * input.scale)
            return try SVGSupport.thumbnail(url: url, maximumSize: input.maximumSize, pixels: pixels)
        case .drawio:
            guard size <= DrawIO.maxFileBytes else { return nil }
            let pages = try DrawIO.pages(from: try FileReading.mapped(url, maxBytes: DrawIO.maxFileBytes), deadline: deadline)
            guard let first = pages.first?.scene, !first.isEmpty, !DiagramPreview.isSecret(first, name: pages[0].name, url: url) else { return nil }
            return sceneDrawing(first, maximumSize: input.maximumSize, badge: format.badge)
        case .excalidraw:
            guard size <= Excalidraw.maxFileBytes else { return nil }
            let scene = try Excalidraw.scene(from: try FileReading.mapped(url, maxBytes: Excalidraw.maxFileBytes), deadline: deadline)
            guard !scene.isEmpty, !DiagramPreview.isSecret(scene, url: url) else { return nil }
            return sceneDrawing(scene, maximumSize: input.maximumSize, badge: format.badge)
        case .graphviz:
            guard let decoded = try TextDecoding.read(url, maxBytes: Graphviz.maxSourceBytes),
                  !SecretSniff.checkShown(text: decoded.text, fileName: url.lastPathComponent).isSecret else { return nil }
            let outcome = try Graphviz.render(decoded.text, deadline: deadline)
            guard let scene = outcome.scene, !scene.isEmpty else { return nil }
            return sceneDrawing(scene, maximumSize: input.maximumSize, badge: format.badge)
        case .lottie:
            guard let box = try LottieSupport.thumbnail(url: url, maximumSize: input.maximumSize) else { return nil }
            let image = box.image
            return ThumbnailDrawing(contextSize: box.size, badge: format.badge) { ctx in
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(origin: .zero, size: box.size))
                return true
            }
        case .rive:
            // No Rive runtime: a facts card from the header and the object walk (artboard, size, counts).
            let rive = try RiveFile.parse(try FileReading.prefix(of: url, maxBytes: 1 << 20), deadline: deadline)
            return ThumbnailCanvas.factsCard(title: rive.artboards.first?.name.map(TextMasking.label) ?? url.deletingPathExtension().lastPathComponent,
                                             lines: riveFacts(rive), badge: format.badge, maximumSize: input.maximumSize)
        }
    }

    static func riveFacts(_ rive: RiveFile) -> [String] {
        var lines: [String] = []
        if let a = rive.artboards.first, let w = a.width, let h = a.height, w > 0, h > 0 { lines.append("\(Num.display(w)) × \(Num.display(h))") }
        if rive.artboards.count > 1 { lines.append("\(L10n.t("Artboards")): \(rive.artboards.count)\(rive.complete ? "" : "+")") }
        if rive.complete || rive.animations > 0 { lines.append("\(L10n.t("Animations")): \(rive.animations)") }
        if rive.complete || rive.stateMachines > 0 { lines.append("\(L10n.t("State machines")): \(rive.stateMachines)") }
        lines.append("Rive \(rive.major).\(rive.minor)")
        return lines
    }

    /// Fits the scene into a context whose aspect follows the diagram (clamped to 1:2 ... 2:1).
    public static func sceneDrawing(_ scene: DiagramScene, maximumSize: CGSize, badge: String?) -> ThumbnailDrawing {
        let scene = scene.maskingTexts() // the labels are file text: masked like every text viewer
        let b = scene.bounds
        var aspect = b.width / max(b.height, 1)
        aspect = max(0.5, min(2, aspect))
        var w = maximumSize.width, h = w / aspect
        if h > maximumSize.height { h = maximumSize.height; w = h * aspect }
        let size = CGSize(width: max(1, floor(w)), height: max(1, floor(h)))
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let pad = max(2, min(size.width, size.height) * 0.05)
            SceneRenderer.draw(scene, in: ctx, target: rect.insetBy(dx: pad, dy: pad), maxScale: 6, fillBackground: true,
                               fillRect: rect, deadline: Date().addingTimeInterval(Limits.thumbnailBudget * 0.4))
            ctx.setStrokeColor(Theme.thumbnail.border.cgColor)
            ctx.setLineWidth(max(1, size.width / 256))
            ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            return true
        }
    }
}
