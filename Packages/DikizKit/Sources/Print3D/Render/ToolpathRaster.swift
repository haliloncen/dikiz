import CoreGraphics
import Foundation

/// CPU top-view rasteriser for G-code toolpaths: colour by feature (;TYPE:), brightness by height, no
/// CoreGraphics path building (5M+ segments would be slow).
///
/// Layers are drawn from the top down into empty pixels only. That gives the same picture as
/// painting upwards, but when the budget ends only the lowest layers are missing, and those are
/// mostly covered.
public enum ToolpathRaster {
    public struct Style {
        public var background: RGBA?          // nil = transparent
        public var bed: RGBA?                 // rounded bed square behind the print
        public var filament: RGBA?            // colour when the file has no ;TYPE: comments
        public var margin: CGFloat = 0.06
        public var lineWidth = 1              // pixels (1 or 2)
        public init() {}
    }

    public struct Output {
        public var image: CGImage
        /// False when layers were left out to stay within the budget.
        public var complete: Bool
    }

    /// Pixel steps of a quick render: about 0.4 s on an M3 Max.
    public static let quickSteps = 160_000_000

    /// Renders layers `0..<layerLimit` (all when nil) into an image of `width`×`height` pixels. Above
    /// `maxSteps` pixel steps the top layers are drawn in full and the ones below thinned out.
    public static func render(_ tp: Toolpath, width: Int, height: Int, layerLimit: Int? = nil, style: Style = Style(),
                              bounds: CGRect? = nil, maxSteps: Int = quickSteps, deadline: Deadline = .none) -> Output? {
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        var px = [UInt8](repeating: 0, count: width * height * 4)
        func output(_ complete: Bool) -> Output? {
            ImageDecoding.makeImage(premultipliedRGBA: px, width: width, height: height).map { Output(image: $0, complete: complete) }
        }
        guard tp.hasExtrusion else {
            if let bg = style.background { fillEmpty(&px, width, 0..<width, 0..<height, bg) }
            return output(true)
        }
        let box = bounds ?? CGRect(x: CGFloat(tp.minX), y: CGFloat(tp.minY), width: CGFloat(max(tp.maxX - tp.minX, 1e-3)), height: CGFloat(max(tp.maxY - tp.minY, 1e-3)))
        let usableW = CGFloat(width) * (1 - 2 * style.margin), usableH = CGFloat(height) * (1 - 2 * style.margin)
        let scale = Float(min(usableW / box.width, usableH / box.height))
        let ox = Float(CGFloat(width) / 2) - Float(box.midX) * scale
        let oy = Float(CGFloat(height) / 2) + Float(box.midY) * scale  // image rows go down

        // Feature palette: index by kind (0 travel, 1 unknown, 2.. features).
        var palette: [RGBA] = [RGBA(0, 0, 0, 0), style.filament.map(SceneBuilder.displayColour) ?? RGBA(0.95, 0.55, 0.10)]
        for f in tp.features { palette.append(FeatureColours.colour(for: f)) }
        let starts = tp.layerStarts
        let layers = min(max(layerLimit ?? starts.count, 0), starts.count)
        func points(_ layer: Int) -> Range<Int> {
            let from = layer == 0 ? 1 : max(starts[layer], 1)
            return from..<max(from, layer + 1 < starts.count ? starts[layer + 1] : tp.pointCount)
        }
        let maxZ = max(tp.maxZ, 1e-3)
        let thick = style.lineWidth > 1
        var complete = true
        tp.xy.withUnsafeBufferPointer { xy in
            tp.kinds.withUnsafeBufferPointer { kinds in
                px.withUnsafeMutableBufferPointer { p in
                    // Cost of each layer in pixel steps.
                    let cost = (0..<layers).map { layer in
                        points(layer).reduce(into: Float(0)) { sum, i in
                            if kinds[i] > 0 { sum += max(abs(xy[i * 2] - xy[i * 2 - 2]), abs(xy[i * 2 + 1] - xy[i * 2 - 1])) * scale + 1 }
                        }
                    }
                    var left = Float(maxSteps)
                    var rest = cost.reduce(0, +)   // cost of this layer and all below it
                    let overBudget = rest > left
                    var every = 1
                    var sinceCheck = 0
                    for layer in stride(from: layers - 1, through: 0, by: -1) {
                        if overBudget && every == 1 && left < Float(maxSteps) / 2 {
                            every = Int(min(rest / max(left, 1), 1e6).rounded(.up)) | 1 // odd: infill alternates its direction
                        }
                        rest -= cost[layer]
                        if every > 1 && layer % every != 0 { complete = false; continue } // layer 0 is always drawn
                        left = max(left - cost[layer], 0)
                        let shade = layerShade(tp.layerZ[layer], maxZ)
                        for i in points(layer).reversed() {
                            let k = Int(kinds[i])
                            guard k > 0 else { continue }
                            let x0 = xy[i * 2 - 2] * scale + ox, y0 = oy - xy[i * 2 - 1] * scale
                            let x1 = xy[i * 2] * scale + ox, y1 = oy - xy[i * 2 + 1] * scale
                            let c = k < palette.count ? palette[k] : palette[1]
                            let colour = (UInt8(min(255, c.r * shade * 255)), UInt8(min(255, c.g * shade * 255)), UInt8(min(255, c.b * shade * 255)))
                            sinceCheck += line(p.baseAddress!, width, height, x0, y0, x1, y1, colour, thick)
                            if sinceCheck > 1 << 20 {
                                sinceCheck = 0
                                if deadline.expired { complete = false; return }
                            }
                        }
                    }
                }
            }
        }
        if let bed = style.bed {
            func clamp(_ v: Float, _ limit: Int) -> Int { min(max(Int(clamped: v), 0), limit) }
            fillEmpty(&px, width, clamp(ox + Float(box.minX) * scale - 3, width)..<clamp(ox + Float(box.maxX) * scale + 4, width),
                      clamp(oy - Float(box.maxY) * scale - 3, height)..<clamp(oy - Float(box.minY) * scale + 4, height), bed)
        }
        if let bg = style.background { fillEmpty(&px, width, 0..<width, 0..<height, bg) }
        return output(complete)
    }

    /// Lower layers are darker. Z can be negative in a broken or hand-written file.
    @inline(__always) static func layerShade(_ z: Float, _ maxZ: Float) -> Float { 0.55 + 0.45 * min(max(z / maxZ, 0), 1) }

    private static func fillEmpty(_ px: inout [UInt8], _ width: Int, _ columns: Range<Int>, _ rows: Range<Int>, _ c: RGBA) {
        let r = UInt8(c.r * c.a * 255), g = UInt8(c.g * c.a * 255), b = UInt8(c.b * c.a * 255), a = UInt8(c.a * 255)
        for y in rows {
            for x in columns {
                let i = (y * width + x) * 4
                if px[i + 3] == 0 { px[i] = r; px[i + 1] = g; px[i + 2] = b; px[i + 3] = a }
            }
        }
    }

    /// DDA line into empty pixels, clipped per pixel. Returns the number of steps.
    @inline(__always)
    private static func line(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float,
                             _ c: (UInt8, UInt8, UInt8), _ thick: Bool) -> Int {
        let dx = x1 - x0, dy = y1 - y0
        let length = max(abs(dx), abs(dy)).rounded(.up)
        guard length < 100_000 else { return 0 }
        let n = max(Int(length), 1)
        let sx = dx / Float(n), sy = dy / Float(n)
        @inline(__always) func put(_ i: Int) {
            if p[i + 3] == 0 { p[i] = c.0; p[i + 1] = c.1; p[i + 2] = c.2; p[i + 3] = 255 }
        }
        var x = x0, y = y0
        for _ in 0...n {
            let ix = Int(x), iy = Int(y)
            if ix >= 0 && iy >= 0 && ix < w && iy < h {
                let i = (iy * w + ix) * 4
                put(i)
                if thick && ix + 1 < w && iy + 1 < h { put(i + 4); put(i + w * 4) }
            }
            x += sx; y += sy
        }
        return n
    }
}
