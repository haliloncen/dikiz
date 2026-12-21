import CoreGraphics
import Foundation

/// Stable text form of a scene for golden tests (rounded to whole units).
public enum SceneDump {
    public static func text(_ scene: DiagramScene) -> String {
        func r(_ v: CGFloat) -> String { v.isFinite ? String(Num.int(Double(v.rounded()), in: -1_000_000_000...1_000_000_000)) : "nan" }
        func rect(_ b: CGRect) -> String { b.isNull ? "null" : "\(r(b.minX)),\(r(b.minY)) \(r(b.width))x\(r(b.height))" }
        func c(_ x: RGBA?) -> String { x.map(\.description) ?? "-" }
        var lines = ["scene bounds=\(rect(scene.bounds)) bg=\(c(scene.background)) elements=\(scene.elementCount)"]
        for n in scene.notes { lines.append("note \(n)") }
        for item in scene.items {
            switch item {
            case .shape(let s):
                var l = "shape \(s.kind) \(rect(s.path.boundingBoxOfPath)) fill=\(c(s.fill))"
                if s.fill != nil && s.fillStyle != .solid { l += "/\(s.fillStyle.rawValue)" }
                l += " stroke=\(c(s.stroke)) w=\(String(format: "%.1f", Double(s.lineWidth)))"
                if !s.dash.isEmpty { l += " dash" }
                if s.opacity < 1 { l += " a=\(String(format: "%.2f", Double(s.opacity)))" }
                lines.append(l)
            case .text(let t):
                let text = t.text.replacingOccurrences(of: "\n", with: "⏎")
                lines.append("text \"\(text)\" \(rect(t.frame)) size=\(r(t.fontSize)) \(t.align.rawValue)/\(t.vAlign.rawValue) color=\(c(t.color))\(t.bold ? " bold" : "")\(t.rotation != 0 ? " rot" : "")")
            case .image(let i):
                lines.append("image \(rect(i.frame)) \(i.image.map { "\($0.width)x\($0.height)" } ?? "placeholder")")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
