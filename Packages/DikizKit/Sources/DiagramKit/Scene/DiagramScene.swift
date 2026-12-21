import CoreGraphics
import Foundation
import SecretSniff

/// A colour with straight (non-premultiplied) components in sRGB, 0...1.
public struct RGBA: Equatable, Sendable, CustomStringConvertible {
    public var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
    public init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

    public static let black = RGBA(0, 0, 0)
    public static let white = RGBA(1, 1, 1)

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a]) ?? CGColor(gray: 0, alpha: 1)
    }

    public func withAlpha(_ alpha: CGFloat) -> RGBA { RGBA(r, g, b, a * alpha) }

    public var description: String {
        func h(_ v: CGFloat) -> String { String(format: "%02x", Num.int(Double(v * 255).rounded(), in: 0...255)) }
        return "#" + h(r) + h(g) + h(b) + (a < 0.999 ? h(a) : "")
    }

    /// Parses `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()/rgba()`, `hsl()` (approx.), Graphviz HSV
    /// triples ("0.6 0.7 0.7") and CSS/X11 colour names; of `light-dark(a, b)` the light one and of
    /// `var(--name, fallback)` the fallback. `none`/`transparent` return nil.
    public static func parse(_ raw: String) -> RGBA? {
        guard raw.utf8.count <= 1024 else { return nil }
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for _ in 0..<8 {
            if s.hasPrefix("light-dark("), let args = cssArguments(s), let light = args.first { s = light }
            else if s.hasPrefix("var("), let args = cssArguments(s), args.count > 1 { s = args[1...].joined(separator: ",").trimmingCharacters(in: .whitespaces) }
            else { break }
        }
        if s.isEmpty || s == "none" || s == "transparent" || s == "invis" { return nil }
        // Graphviz colour lists "red:blue" / weighted "red;0.3:blue": take the first colour.
        if let colon = s.firstIndex(of: ":"), !s.hasPrefix("rgb"), !s.hasPrefix("hsl") { s = String(s[..<colon]) }
        if let semi = s.firstIndex(of: ";") { s = String(s[..<semi]) }
        if s.hasPrefix("/") { // Graphviz "/scheme/name": use the name part if it is a plain colour.
            s = String(s.split(separator: "/").last ?? "")
        }
        if s.hasPrefix("#") {
            let hex = Array(s.dropFirst())
            func v(_ i: Int, _ n: Int) -> CGFloat? {
                guard i + n <= hex.count, let x = Int(String(hex[i..<(i + n)]), radix: 16) else { return nil }
                return n == 1 ? CGFloat(x * 17) / 255 : CGFloat(x) / 255
            }
            switch hex.count {
            case 3: if let r = v(0, 1), let g = v(1, 1), let b = v(2, 1) { return RGBA(r, g, b) }
            case 4: if let r = v(0, 1), let g = v(1, 1), let b = v(2, 1), let a = v(3, 1) { return RGBA(r, g, b, a) }
            case 6: if let r = v(0, 2), let g = v(2, 2), let b = v(4, 2) { return RGBA(r, g, b) }
            case 8: if let r = v(0, 2), let g = v(2, 2), let b = v(4, 2), let a = v(6, 2) { return RGBA(r, g, b, a) }
            default: break
            }
            return nil
        }
        if s.hasPrefix("rgb") || s.hasPrefix("hsl"), let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")"), open < close {
            let parts = s[s.index(after: open)..<close]
                .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            func num(_ p: String, scale: CGFloat) -> CGFloat? {
                let percent = p.hasSuffix("%")
                guard let v = Num.parse(percent ? String(p.dropLast()) : p.replacingOccurrences(of: "deg", with: "")) else { return nil }
                return v / (percent ? 100 : scale)
            }
            guard parts.count >= 3 else { return nil }
            let alpha = parts.count >= 4 ? (num(parts[3], scale: 1) ?? 1) : 1
            if s.hasPrefix("rgb") {
                guard let r = num(parts[0], scale: 255), let g = num(parts[1], scale: 255), let b = num(parts[2], scale: 255) else { return nil }
                return RGBA(unit(r), unit(g), unit(b), unit(alpha))
            }
            guard let h = num(parts[0], scale: 360), let sat = num(parts[1], scale: 100), let l = num(parts[2], scale: 100) else { return nil }
            return hsl(h, unit(sat), unit(l), unit(alpha))
        }
        // Graphviz HSV: three numbers in 0...1 separated by spaces or commas.
        let nums = s.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
        if nums.count == 3, nums.allSatisfy({ $0 >= 0 && $0 <= 1 }) {
            return hsv(CGFloat(nums[0]), CGFloat(nums[1]), CGFloat(nums[2]))
        }
        let key = s.replacingOccurrences(of: " ", with: "")
        if let named = NamedColors.table[key] { return RGBA(CGFloat((named >> 16) & 0xff) / 255, CGFloat((named >> 8) & 0xff) / 255, CGFloat(named & 0xff) / 255) }
        // X11 numbered variants ("grey40", "lightblue2"): grey levels exactly, others fall back to the base name.
        if key.hasPrefix("gray") || key.hasPrefix("grey"), let level = Int(key.dropFirst(4)), (0...100).contains(level) {
            let v = CGFloat(level) / 100
            return RGBA(v, v, v)
        }
        let base = key.trimmingCharacters(in: CharacterSet.decimalDigits)
        if base != key, let named = NamedColors.table[base] {
            return RGBA(CGFloat((named >> 16) & 0xff) / 255, CGFloat((named >> 8) & 0xff) / 255, CGFloat(named & 0xff) / 255)
        }
        return nil
    }

    private static func unit(_ v: CGFloat) -> CGFloat { max(0, min(1, v)) }

    /// Top-level comma-separated arguments of one CSS function call ("f(a, g(b, c))" -> a, g(b, c)).
    static func cssArguments(_ s: String) -> [String]? {
        guard let open = s.firstIndex(of: "("), s.hasSuffix(")") else { return nil }
        var args = [""]
        var depth = 0
        for ch in s[s.index(after: open)...].dropLast() {
            if ch == "(" { depth += 1 } else if ch == ")" { depth -= 1 }
            if ch == "," && depth == 0 { args.append("") } else { args[args.count - 1].append(ch) }
        }
        return args.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func hsv(_ h: CGFloat, _ s: CGFloat, _ v: CGFloat) -> RGBA {
        let i = Int(floor(h * 6)) % 6, f = h * 6 - floor(h * 6)
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i {
        case 0: return RGBA(v, t, p)
        case 1: return RGBA(q, v, p)
        case 2: return RGBA(p, v, t)
        case 3: return RGBA(p, q, v)
        case 4: return RGBA(t, p, v)
        default: return RGBA(v, p, q)
        }
    }

    static func hsl(_ h: CGFloat, _ s: CGFloat, _ l: CGFloat, _ a: CGFloat) -> RGBA {
        func f(_ n: CGFloat) -> CGFloat {
            let k = (n + h * 12).truncatingRemainder(dividingBy: 12)
            let amp = s * min(l, 1 - l)
            return l - amp * max(-1, min(k - 3, 9 - k, 1))
        }
        return RGBA(f(0), f(8), f(4), a)
    }
}

/// How a closed shape is filled.
public enum FillStyle: String, Sendable {
    case solid, hachure, crossHatch
}

public struct SceneShape {
    /// Path in scene coordinates (y grows downwards, like SVG/draw.io/Excalidraw).
    public var path: CGPath
    public var fill: RGBA?
    public var fillStyle: FillStyle = .solid
    /// Gap between hatch lines in scene units (hachure/crossHatch only).
    public var hatchGap: CGFloat = 8
    public var stroke: RGBA?
    public var lineWidth: CGFloat = 1
    public var dash: [CGFloat] = []
    public var opacity: CGFloat = 1
    public var shadow = false
    public var roundCaps = false
    /// Short label for golden dumps ("rect", "edge", "arrowhead" ...).
    public var kind: String

    public init(kind: String, path: CGPath, fill: RGBA? = nil, stroke: RGBA? = .black, lineWidth: CGFloat = 1) {
        self.kind = kind; self.path = path; self.fill = fill; self.stroke = stroke; self.lineWidth = lineWidth
    }
}

public enum FontKind: Equatable, Sendable {
    case sans, serif, mono, hand
    case named(String)
}

public enum TextAlign: String, Sendable { case left, center, right }
public enum TextVAlign: String, Sendable { case top, middle, bottom }

public struct SceneText {
    public var text: String
    /// Box in scene coordinates; the text is aligned inside it (and may overflow it).
    public var frame: CGRect
    public var fontSize: CGFloat
    public var font: FontKind = .sans
    public var bold = false
    public var italic = false
    public var underline = false
    public var color: RGBA = .black
    public var align: TextAlign = .center
    public var vAlign: TextVAlign = .middle
    /// Wrap at the frame width; otherwise lines only break at newlines.
    public var wrap = false
    /// Line height as a multiple of the font size (nil = font default).
    public var lineHeight: CGFloat?
    /// Clockwise rotation in radians around the frame centre.
    public var rotation: CGFloat = 0
    public var opacity: CGFloat = 1
    /// Filled behind the text (edge labels).
    public var background: RGBA?
    /// Shrink the font so the longest line fits the frame width (Excalidraw: font metrics differ).
    public var shrinkToFit = false

    public init(text: String, frame: CGRect, fontSize: CGFloat) {
        self.text = text; self.frame = frame; self.fontSize = fontSize
    }
}

public struct SceneImage {
    public var image: CGImage?
    public var frame: CGRect
    public var rotation: CGFloat = 0
    public var opacity: CGFloat = 1
    /// Shown in a placeholder box when `image` is nil.
    public var placeholder: String

    public init(image: CGImage?, frame: CGRect, placeholder: String) {
        self.image = image; self.frame = frame; self.placeholder = placeholder
    }
}

public enum SceneItem {
    case shape(SceneShape)
    case text(SceneText)
    case image(SceneImage)

    /// Bounding box in scene coordinates (stroke and rotation included approximately).
    public var bounds: CGRect {
        switch self {
        case .shape(let s):
            let b = s.path.boundingBoxOfPath
            guard !b.isNull else { return .null }
            return b.insetBy(dx: -s.lineWidth / 2, dy: -s.lineWidth / 2)
        case .text(let t): return SceneItem.rotated(t.frame, by: t.rotation)
        case .image(let i): return SceneItem.rotated(i.frame, by: i.rotation)
        }
    }

    static func rotated(_ r: CGRect, by angle: CGFloat) -> CGRect {
        guard angle != 0, !r.isNull else { return r }
        let t = CGAffineTransform(translationX: r.midX, y: r.midY).rotated(by: angle).translatedBy(x: -r.midX, y: -r.midY)
        return r.applying(t)
    }
}

/// Everything a diagram renderer needs: items in paint order, the content bounds and a
/// background. Produced by the format parsers, drawn by `SceneRenderer`.
public struct DiagramScene {
    public var items: [SceneItem] = []
    public var background: RGBA? = .white
    /// Notes for the info bar ("12 shapes drawn approximately").
    public var notes: [String] = []
    /// Number of source elements represented (shapes, nodes ...), for the info bar.
    public var elementCount = 0

    public init(items: [SceneItem] = [], background: RGBA? = .white) {
        self.items = items; self.background = background
    }

    public var isEmpty: Bool { items.isEmpty }

    /// Every text the scene draws, one per line (secret checks run on this: the parsers decode
    /// entities, compressed draw.io pages and JSON escapes that a raw-byte scan cannot see).
    public var shownText: String {
        items.compactMap { item -> String? in if case .text(let t) = item { return t.text } else { return nil } }.joined(separator: "\n")
    }

    /// The scene with every text it draws masked like the text viewers (`TextMasking.label`: tokens,
    /// URL passwords, sensitive assignments). Runs after the secret check (`DiagramPreview.isSecret`).
    /// One pass over `shownText` first, so a scene with nothing to hide comes back as it is.
    public func maskingTexts() -> DiagramScene {
        guard TextMasking.mask(shownText, fileName: "", languageID: "plaintext") != nil else { return self }
        var copy = self
        copy.items = items.map { item in
            guard case .text(var t) = item else { return item }
            t.text = TextMasking.label(t.text)
            return .text(t)
        }
        return copy
    }

    /// Union of all item bounds; a 1x1 rect at the origin for empty scenes.
    public var bounds: CGRect {
        var u = CGRect.null
        for item in items {
            let b = item.bounds
            if !b.isNull, b.width.isFinite, b.height.isFinite { u = u.union(b) }
        }
        if u.isNull { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return u.standardized
    }

    public mutating func add(_ s: SceneShape) { items.append(.shape(s)) }
    public mutating func add(_ t: SceneText) { if !t.text.isEmpty { items.append(.text(t)) } }
    public mutating func add(_ i: SceneImage) { items.append(.image(i)) }
}
