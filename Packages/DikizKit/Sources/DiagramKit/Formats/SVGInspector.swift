import AppKit
import Foundation

/// Reads an SVG once, without drawing it: is it well-formed, and how much work is it? Rendering
/// cannot be interrupted and `<use>` copies can grow tenfold per level (a 3 KB file may stand for
/// 100 million shapes), so the cost decides which renderer gets the file, if any.
struct SVGInspector {
    struct Facts: Equatable {
        /// libxml2 read the document to its end.
        var wellFormed = false
        /// Line of the first error when not.
        var errorLine = 0
        var rootIsSVG = false
        /// Estimated work once every `<use>`, pattern, mask and marker is expanded; one unit is
        /// about 10 µs of CoreSVG on an M3 Max (a small shape). Saturates at `SVGInspector.maxCost`.
        var cost = 0
        /// The same for WebKit, where filters are much cheaper.
        var webCost = 0
        /// Coordinates no drawing needs (`SVGInspector.isExtreme`). CoreSVG dashes or tiles its way
        /// to them for minutes, so such files are only given to WebKit, which can be stopped.
        var extreme = false
        /// False when reading stopped at the deadline or at `maxElements`; `cost` is then a minimum.
        var complete = true
    }

    static let maxCost = 1_000_000_000
    static let maxElements = 1_000_000
    // Measured with CoreSVG at 512 px.
    static let pathBytesPerUnit = 25
    static let imageBytesPerUnit = 2000
    static let filterCost = 2500, webFilterCost = 200, maskCost = 80, paintServerCost = 20, groupOpacityCost = 80, textCost = 2

    static func inspect(_ data: Data, deadline: Date? = nil) -> Facts {
        let reader = Reader(deadline: deadline)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        let ok = parser.parse()
        var facts = Facts()
        facts.rootIsSVG = reader.rootIsSVG
        facts.complete = !reader.stopped
        facts.wellFormed = ok || reader.stopped
        facts.errorLine = ok ? 0 : parser.lineNumber
        let cost = reader.nestedEntities ? Cost(repeating: maxCost) : reader.expandedCost()
        facts.cost = cost[0]
        facts.webCost = cost[1]
        facts.extreme = reader.extreme
        if facts.extreme { facts.cost = maxCost }
        return facts
    }

    /// CoreSVG, WebKit.
    private typealias Cost = SIMD2<Int>

    /// Attributes whose numbers are sizes and positions.
    static let geometry: Set<String> = ["x", "y", "width", "height", "cx", "cy", "r", "rx", "ry", "x1", "y1", "x2", "y2", "dx", "dy", "d", "points",
                                        "viewBox", "transform", "patternTransform", "gradientTransform", "font-size", "stroke-width", "stroke-dasharray",
                                        "stroke-dashoffset", "markerWidth", "markerHeight", "refX", "refY"]

    /// Nine or more digits before the point, or an exponent such as 1e30 or 1e-320 (exporters do
    /// write "1e-05" and "-4.4e-16").
    static func isExtreme(_ value: String) -> Bool {
        var value = value
        return value.withUTF8 { p in
            var i = 0
            while i < p.count {
                guard p[i] >= 0x30 && p[i] <= 0x39 else { i += 1; continue }
                let start = i
                while i < p.count && p[i] >= 0x30 && p[i] <= 0x39 { i += 1 }
                if i - start >= 9, !(start > 0 && p[start - 1] == 0x2e) { return true }
                if i < p.count, p[i] == 0x2e { i += 1; while i < p.count && p[i] >= 0x30 && p[i] <= 0x39 { i += 1 } }
                if i < p.count, p[i] | 0x20 == 0x65 {
                    var j = i + 1, exponent = 0
                    if j < p.count, p[j] == 0x2d || p[j] == 0x2b { j += 1 }
                    while j < p.count && p[j] >= 0x30 && p[j] <= 0x39 { exponent = min(exponent * 10 + Int(p[j] - 0x30), 9999); j += 1 }
                    let negative = i + 1 < p.count && p[i + 1] == 0x2d
                    if exponent > (negative ? 30 : 8) { return true }
                    i = j
                }
            }
            return false
        }
    }

    private struct Reference { let at: Int; let target: String; let times: Int; let drawn: Bool }

    private final class Reader: NSObject, XMLParserDelegate {
        let deadline: Date?
        var stopped = false
        var rootIsSVG = false
        var nestedEntities = false
        var extreme = false
        /// Work of all elements before index i, in document order.
        private var before: [Cost] = [.zero]
        private var ranges: [String: Range<Int>] = [:]
        private var references: [Reference] = []
        private var open: [(id: String?, index: Int, hides: Bool)] = []
        private var hidden = 0

        /// Containers whose content is only drawn where something refers to it.
        static let templates: Set<String> = ["defs", "symbol", "clippath", "mask", "pattern", "marker", "lineargradient", "radialgradient", "filter"]

        init(deadline: Date?) { self.deadline = deadline }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let index = before.count - 1
            if index >= SVGInspector.maxElements || (index % 256 == 255 && deadline.map { Date() > $0 } ?? false) {
                stopped = true
                parser.abortParsing()
                return
            }
            let local = name.split(separator: ":").last.map { $0.lowercased() } ?? name
            if index == 0 { rootIsSVG = local == "svg" }
            var bytes = 0, work = 1, filters = 0
            if local == "text" || local == "tspan" { work += SVGInspector.textCost }
            if let opacity = attributes["opacity"], opacity != "1" { work += local == "g" || local == "use" ? SVGInspector.groupOpacityCost : SVGInspector.paintServerCost }
            for (key, value) in attributes {
                if !extreme, SVGInspector.geometry.contains(key), SVGInspector.isExtreme(value) { extreme = true }
                if value.hasPrefix("data:") { work += value.utf8.count / SVGInspector.imageBytesPerUnit } else { bytes += value.utf8.count }
                if value.hasPrefix("#"), key == "href" || key.hasSuffix(":href") {
                    references.append(Reference(at: index, target: String(value.dropFirst()), times: 1, drawn: hidden == 0))
                } else if value.utf8.count < 4096, value.contains("url(") {
                    // A marker is drawn at every vertex of the path.
                    let times = key.hasPrefix("marker") ? 1 + (attributes["d"] ?? attributes["points"] ?? "").utf8.count / 16 : 1
                    if key == "filter" || value.contains("filter:") { filters += 1 }
                    else if key == "mask" || value.contains("mask:") { work += SVGInspector.maskCost }
                    else { work += SVGInspector.paintServerCost }
                    for part in value.components(separatedBy: "url(").dropFirst() {
                        let target = part.prefix { $0 != ")" }.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                        if target.hasPrefix("#") { references.append(Reference(at: index, target: String(target.dropFirst()), times: times, drawn: hidden == 0)) }
                    }
                }
            }
            work += bytes / SVGInspector.pathBytesPerUnit
            before.append(before[index] &+ Cost(work + filters * SVGInspector.filterCost, work + filters * SVGInspector.webFilterCost))
            let hides = Self.templates.contains(local)
            if hides { hidden += 1 }
            open.append((attributes["id"], index, hides))
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard let e = open.popLast() else { return }
            if e.hides { hidden -= 1 }
            if let id = e.id, ranges[id] == nil { ranges[id] = e.index..<(before.count - 1) }
        }

        /// Illustrator writes plain entities for namespaces. Entities with markup or other entities
        /// inside multiply content behind the estimate's back.
        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
            if let value, value.contains("<") || value.contains("&") || value.utf8.count > 4096 { nestedEntities = true }
        }

        func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { nil }

        func expandedCost() -> Cost {
            var known: [String: Cost] = [:]
            var open = Set<String>()
            let limit = Cost(repeating: SVGInspector.maxCost)
            func add(_ a: Cost, _ b: Cost, times: Int) -> Cost { pointwiseMin(limit, a &+ pointwiseMin(limit, b) &* Cost(repeating: times)) }
            /// First reference at or after element `index` (references are in document order).
            func firstReference(_ index: Int) -> Int {
                var lo = 0, hi = references.count
                while lo < hi { let mid = (lo + hi) / 2; if references[mid].at < index { lo = mid + 1 } else { hi = mid } }
                return lo
            }
            func cost(_ id: String, _ depth: Int) -> Cost {
                if let c = known[id] { return c }
                guard let range = ranges[id], depth < 200, open.insert(id).inserted else { return .zero } // unknown or circular: not drawn
                var total = before[range.upperBound] &- before[range.lowerBound]
                var k = firstReference(range.lowerBound)
                while k < references.count, references[k].at < range.upperBound, total != limit {
                    total = add(total, cost(references[k].target, depth + 1), times: references[k].times)
                    k += 1
                }
                open.remove(id)
                known[id] = total
                return total
            }
            var total = before[before.count - 1]
            for r in references where r.drawn && total != limit { total = add(total, cost(r.target, 0), times: r.times) }
            return pointwiseMin(limit, total)
        }
    }
}

/// One attempt to draw an SVG with CoreSVG on a thread of its own. Drawing cannot be cancelled:
/// whoever stops waiting goes on, and the thread ends by itself.
final class SVGTrial: @unchecked Sendable {
    enum Outcome {
        /// Drawn quickly: the vector image may be drawn again at any size.
        case fast(NSImage, CGImage)
        /// Drawn, but too slow to repeat: use these pixels.
        case slow(CGImage, NSSize)
        case noPicture
    }

    private let condition = NSCondition()
    private var outcome: Outcome?

    init(_ svg: Data, pixels: CGSize, fast: TimeInterval = 0.25) {
        let thread = Thread { [self] in
            let result = autoreleasepool { Self.draw(svg, pixels: pixels, fast: fast) }
            condition.lock()
            outcome = result
            condition.broadcast()
            condition.unlock()
        }
        thread.stackSize = 8 << 20 // CoreSVG recurses through nested groups
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// nil when it is not done after `timeout`.
    func wait(_ timeout: TimeInterval) -> Outcome? {
        let end = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while outcome == nil, condition.wait(until: end) {}
        return outcome
    }

    /// The same without blocking a thread.
    func result(within timeout: TimeInterval) async -> Outcome? {
        let end = Date().addingTimeInterval(timeout)
        while true {
            if let done = wait(0) { return done }
            if Date() > end || Task.isCancelled { return nil }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private static func draw(_ svg: Data, pixels: CGSize, fast: TimeInterval) -> Outcome {
        guard let image = SVGSupport.image(from: svg) else { return .noPicture }
        let scale = min(pixels.width / image.size.width, pixels.height / image.size.height)
        let w = Num.int(image.size.width * scale, in: 1...4096), h = Num.int(image.size.height * scale, in: 1...4096)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .noPicture }
        let start = Date()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let picture = ctx.makeImage() else { return .noPicture }
        return Date().timeIntervalSince(start) <= fast ? .fast(image, picture) : .slow(picture, image.size)
    }
}
