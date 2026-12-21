import Foundation

/// lottie-ios trusts its input: a precomposition that contains itself, two layers that are each
/// other's parent, a star with 1e30 points, a gradient with fewer colours than it says or an
/// animated value without keyframes end in a crash or a hang. This pass repairs what can be
/// repaired (numbers, parents, stars, gradients) and refuses the rest.
enum LottieChecker {
    /// Layers after every precomposition is expanded. The largest real sample has about 1,100.
    static let maxExpandedLayers = 20_000
    static let maxNesting = 64
    /// No number in the real samples is above 100,000; larger ones mostly mean millions of dashes.
    static let maxNumber = 1e5
    static let maxStarPoints = 100.0

    /// The top-level dictionary, safe to hand to `LottieAnimation(dictionary:)`.
    static func checked(_ data: Data) throws -> [String: Any] {
        // JSON may also be UTF-16 or UTF-32; the byte scan below reads UTF-8 only and no exporter writes those.
        guard !data.prefix(4).contains(0), !data.starts(with: [0xff, 0xfe]), !data.starts(with: [0xfe, 0xff]),
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let layers = root["layers"] as? [[String: Any]],
              ["fr", "ip", "op", "w", "h"].allSatisfy({ root[$0] is NSNumber }) else { throw LottieSupport.LottieError.notLottie }
        let raw = RawScan(data)
        if raw.hasEmptyKeyframes { throw LottieSupport.LottieError.malformed }
        if !(root["v"] is String) { root["v"] = "5.0.0" }
        if let rate = number(root["fr"]), !(rate > 0) { root["fr"] = NSNumber(value: 30) }
        root["layers"] = repaired(layers)
        if let assets = root["assets"] as? [[String: Any]] {
            root["assets"] = assets.map { asset -> [String: Any] in
                guard let inner = asset["layers"] as? [[String: Any]] else { return asset }
                var asset = asset
                asset["layers"] = repaired(inner)
                return asset
            }
        }
        try checkExpansion(root)
        if raw.hasExtremeNumbers, let clamped = clamp(root) as? [String: Any] { root = clamped }
        return root
    }

    // MARK: Layers

    private static func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    private static func repaired(_ layers: [[String: Any]]) -> [[String: Any]] {
        var out = layers
        for i in out.indices {
            // Stretch 0 divides by zero for every nested frame.
            if let stretch = number(out[i]["sr"]), !(abs(stretch) >= 0.001) { out[i]["sr"] = NSNumber(value: 1) }
            if let shapes = out[i]["shapes"] as? [[String: Any]], let fixed = repairedShapes(shapes, depth: 0) { out[i]["shapes"] = fixed }
        }
        if hasParentLoop(out) { for i in out.indices { out[i]["parent"] = nil } }
        return out
    }

    private static func hasParentLoop(_ layers: [[String: Any]]) -> Bool {
        var parent: [Double: Double] = [:]
        for l in layers { if let i = number(l["ind"]), let p = number(l["parent"]) { parent[i] = p } }
        var depth: [Double: Int] = [:]
        for start in parent.keys where depth[start] == nil {
            var chain: [Double] = []
            var at: Double? = start
            while let a = at, depth[a] == nil {
                chain.append(a)
                if chain.count > parent.count + 1 { return true }
                at = parent[a]
            }
            var d = at.flatMap { depth[$0] } ?? 0
            for a in chain.reversed() { d += 1; depth[a] = d }
            if d > 500 { return true } // resolved recursively by lottie-ios
        }
        return false
    }

    /// Precompositions are copied into every layer that uses them: refuse loops and explosions.
    private static func checkExpansion(_ root: [String: Any]) throws {
        var assets: [String: [[String: Any]]] = [:]
        for a in root["assets"] as? [[String: Any]] ?? [] {
            if let id = a["id"] as? String, let layers = a["layers"] as? [[String: Any]] { assets[id] = layers }
        }
        var done: [String: Int] = [:]
        var open = Set<String>()
        func cost(_ layers: [[String: Any]], _ depth: Int) throws -> Int {
            if depth > maxNesting { throw LottieSupport.LottieError.tooComplex }
            var total = 0
            for l in layers {
                total += 1
                if let ref = l["refId"] as? String, let inner = assets[ref] {
                    if let known = done[ref] { total += known } else {
                        guard open.insert(ref).inserted else { throw LottieSupport.LottieError.tooComplex }
                        let c = try cost(inner, depth + 1)
                        open.remove(ref)
                        done[ref] = c
                        total += c
                    }
                }
                if total > maxExpandedLayers { throw LottieSupport.LottieError.tooComplex }
            }
            return total
        }
        _ = try cost(root["layers"] as? [[String: Any]] ?? [], 0)
    }

    // MARK: Shapes

    /// nil when nothing had to change.
    private static func repairedShapes(_ shapes: [[String: Any]], depth: Int) -> [[String: Any]]? {
        guard depth < maxNesting else { return nil }
        var out: [[String: Any]]?
        for (i, shape) in shapes.enumerated() {
            var fixed: [String: Any]?
            switch shape["ty"] as? String {
            case "gr": fixed = (shape["it"] as? [[String: Any]]).flatMap { repairedShapes($0, depth: depth + 1) }.map { shape.merging(["it": $0]) { $1 } }
            case "sr": fixed = shape["pt"].map { shape.merging(["pt": starPoints($0)]) { $1 } }
            case "gf", "gs": fixed = (shape["g"] as? [String: Any]).flatMap(repairedGradient).map { shape.merging(["g": $0]) { $1 } }
            default: break
            }
            if let fixed {
                if out == nil { out = shapes }
                out?[i] = fixed
            }
        }
        return out
    }

    /// `p` colours of four numbers each, then pairs for the opacity. lottie-ios reads as many as
    /// `p` says, so the count and every array (one per keyframe) have to agree.
    private static func repairedGradient(_ g: [String: Any]) -> [String: Any]? {
        guard let count = number(g["p"]), let value = g["k"] as? [String: Any], let k = value["k"] as? [Any] else { return nil }
        let frames = k.compactMap { $0 as? [String: Any] }
        let arrays = frames.isEmpty ? [k.count] : frames.flatMap { f in ["s", "e"].compactMap { (f[$0] as? [Any])?.count } }
        let colours = max(0, min(Int(min(max(count, 0), 1000)), (arrays.min() ?? 0) / 4))
        guard Double(colours) != count || arrays.contains(where: { ($0 - colours * 4) % 2 != 0 }) else { return nil }
        func even(_ a: [Any]) -> [Any] { (a.count - colours * 4) % 2 == 0 ? a : Array(a.dropLast()) }
        var fixedValue = value
        fixedValue["k"] = frames.isEmpty ? even(k) : frames.map { f in
            var f = f
            for key in ["s", "e"] { if let a = f[key] as? [Any] { f[key] = even(a) } }
            return f
        }
        return g.merging(["p": NSNumber(value: colours), "k": fixedValue]) { $1 }
    }

    /// Point counts in 0...100, easing handles in 0...1 so no keyframe overshoots below zero.
    private static func starPoints(_ value: Any, key: String = "") -> Any {
        if let d = value as? [String: Any] { return Dictionary(uniqueKeysWithValues: d.map { ($0.key, starPoints($0.value, key: handles.contains(key) ? key : $0.key)) }) }
        if let a = value as? [Any] { return a.map { starPoints($0, key: key) } }
        guard key != "t", let v = number(value) else { return value }
        return NSNumber(value: min(max(v, 0), handles.contains(key) ? 1 : maxStarPoints))
    }
    private static let handles: Set<String> = ["i", "o", "x", "y"]

    // MARK: Numbers (always NSNumber, like the parser's: lottie-ios casts to Int or Double)

    static func clamp(_ value: Any) -> Any {
        if let d = value as? [String: Any] { return d.mapValues(clamp) }
        if let a = value as? [Any] { return a.map(clamp) }
        guard let v = number(value) else { return value }
        // Next to nothing is nothing: a scale of 1e-300 is inverted somewhere.
        if v != 0, abs(v) < 1e-6 { return NSNumber(value: 0) }
        guard !(abs(v) <= maxNumber) else { return value }
        return NSNumber(value: v.isNaN ? 0 : min(max(v, -maxNumber), maxNumber))
    }

    /// One pass over the bytes, so normal files (no such numbers) are not rebuilt.
    struct RawScan {
        /// A number token with an exponent or with six or more digits before the point.
        private(set) var hasExtremeNumbers = false
        /// `"k": []`: a value that has no value at any time.
        private(set) var hasEmptyKeyframes = false

        /// The key written as \\u006b.
        private static func isEscapedK(_ p: UnsafeRawBufferPointer, _ at: Int) -> Bool {
            String(decoding: p[at..<(at + 6)], as: UTF8.self).lowercased() == "\\u006b"
        }

        init(_ data: Data) {
            data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
                let n = p.count
                var i = 0
                var keyIsK = false
                while i < n {
                    let c = p[i]
                    if c == 0x22 { // string
                        let start = i + 1
                        i = start
                        while i < n && p[i] != 0x22 { i += p[i] == 0x5c ? 2 : 1 }
                        keyIsK = i < n && (i - start == 1 && p[start] == 0x6b || i - start == 6 && Self.isEscapedK(p, start))
                        i += 1
                        continue
                    }
                    if c >= 0x30 && c <= 0x39 {
                        var digits = 0
                        while i < n && p[i] >= 0x30 && p[i] <= 0x39 { digits += 1; i += 1 }
                        if digits >= 6 { hasExtremeNumbers = true }
                        if i < n && p[i] == 0x2e { i += 1; while i < n && p[i] >= 0x30 && p[i] <= 0x39 { i += 1 } }
                        if i < n && (p[i] == 0x65 || p[i] == 0x45) { hasExtremeNumbers = true }
                        keyIsK = false
                        continue
                    }
                    if c == 0x5b, keyIsK { // "k": [
                        var j = i + 1
                        while j < n && (p[j] == 0x20 || (p[j] >= 0x09 && p[j] <= 0x0d)) { j += 1 }
                        if j < n && p[j] == 0x5d { hasEmptyKeyframes = true; return }
                    }
                    if c != 0x3a && c != 0x20 && !(c >= 0x09 && c <= 0x0d) { keyIsK = false }
                    i += 1
                }
            }
        }
    }
}
