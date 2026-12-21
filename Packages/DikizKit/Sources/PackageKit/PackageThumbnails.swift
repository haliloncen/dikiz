import AppKit
import ContainerCore
import Core
import RenderKit

/// Thumbnail hook for PackageKit (called by the MediaThumbnail appex).
/// App packages show their own icon, passes their card, VMs a screenshot or a facts card,
/// WebAssembly (binary and text) a facts card. Everything else returns nil: the system icon stays.
public enum PackageThumbnails {
    public static func drawing(for input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let url = PackageInspector.resolve(input.url)
        let ext = (input.url.pathExtension.isEmpty ? url : input.url).pathExtension.lowercased()
        switch ext {
        case "ipa", "tipa", "apk", "aab", "xapk", "xcarchive":
            guard let i = try? PackageInspector.inspect(url: input.url) else { return nil }
            guard let icon = i.icon else {
                return card(title: i.report.title, lines: facts(i.report, max: 5), badge: ext.uppercased(), maximumSize: input.maximumSize)
            }
            return iconDrawing(icon, badge: ext.uppercased(), maximumSize: input.maximumSize)
        case "utm", "vmwarevm", "pvm", "ova", "ovf":
            guard let (s, shot) = VMInspector.summary(for: url, ext: ext) else { return nil }
            if let shot { return imageDrawing(shot, badge: ext.uppercased(), maximumSize: input.maximumSize) }
            let lines = [s.os, s.arch, s.cpus.map { "\($0) CPU" }, s.memory].compactMap { $0 }
            return card(title: s.name, lines: lines, badge: ext.uppercased(), maximumSize: input.maximumSize)
        case "wasm":
            guard let w = try? FileWindow(url), let d = try? w.head(Int(min(w.size, 64 * 1024 * 1024))),
                  let m = try? WasmModule.parse(d) else { return nil }
            return card(title: m.moduleName ?? input.url.deletingPathExtension().lastPathComponent, lines: m.facts, badge: "WASM", maximumSize: input.maximumSize)
        case "wat":
            guard let w = try? FileWindow(url), let d = try? w.head(64 * 1024), let summary = DevInspector.watSummary(d, name: input.url.lastPathComponent) else { return nil }
            return card(title: summary.module ?? input.url.deletingPathExtension().lastPathComponent, lines: summary.facts, badge: "WAT", maximumSize: input.maximumSize)
        case "pkpass":
            guard let (p, _) = try? PassInspector.load(url) else { return nil }
            let k = min(input.maximumSize.width / PassInspector.cardSize.width, input.maximumSize.height / PassInspector.cardSize.height)
            let size = CGSize(width: max(1, floor(PassInspector.cardSize.width * k)), height: max(1, floor(PassInspector.cardSize.height * k)))
            return ThumbnailDrawing(contextSize: size) { ctx in
                PassInspector.draw(p, in: ctx, size: size)
                return true
            }
        default:
            return nil
        }
    }

    static func facts(_ r: Report, max: Int) -> [String] {
        var out = [r.kind]
        if let s = r.subtitle { out += s.components(separatedBy: " · ") }
        return Array(out.prefix(max))
    }

    /// App icon in the platform's rounded-square mask, centred, with a small type badge.
    static func iconDrawing(_ icon: CGImage, badge: String, maximumSize: CGSize) -> ThumbnailDrawing {
        let side = max(1, floor(min(maximumSize.width, maximumSize.height)))
        let size = CGSize(width: side, height: side)
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            let rect = CGRect(x: side * 0.06, y: side * 0.06, width: side * 0.88, height: side * 0.88)
            ctx.saveGState()
            ctx.interpolationQuality = .high
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width * 0.2237, cornerHeight: rect.width * 0.2237, transform: nil))
            ctx.clip()
            ctx.draw(icon, in: rect)
            ctx.restoreGState()
            return true
        }
    }

    static func imageDrawing(_ image: CGImage, badge: String, maximumSize: CGSize) -> ThumbnailDrawing {
        let k = min(maximumSize.width / CGFloat(image.width), maximumSize.height / CGFloat(image.height))
        let size = CGSize(width: max(1, floor(CGFloat(image.width) * k)), height: max(1, floor(CGFloat(image.height) * k)))
        return ThumbnailDrawing(contextSize: size, badge: badge) { ctx in
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
            return true
        }
    }

    /// Page with a title and a few fact lines (`ThumbnailCanvas.factsCard`).
    static func card(title: String, lines: [String], badge: String, maximumSize: CGSize) -> ThumbnailDrawing {
        ThumbnailCanvas.factsCard(title: title, lines: lines, badge: badge, maximumSize: maximumSize)
    }
}
