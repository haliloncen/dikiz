import Core
import CoreGraphics
import Foundation

/// ASCII DXF reader with an own minimal 2D renderer: LINE, ARC, CIRCLE, LWPOLYLINE,
/// POLYLINE/VERTEX, TEXT, MTEXT, INSERT (blocks, also DIMENSION blocks), ELLIPSE, SPLINE,
/// POINT, SOLID/TRACE, LEADER. Layers (colour, off/frozen), ACI and true colours. Model space only.
public enum DXF {
    public static let maxSegments = 3_000_000
    /// Group pairs of all entities.
    static let maxPairs = 8_000_000
    /// Entities in the model and in blocks. Each has about ten pairs, so `maxPairs` comes first.
    static let maxEntities = 2_000_000
    /// Text of one label.
    static let maxTextBytes = 64 * 1024

    public static func load(url: URL, deadline: Deadline = .none) throws -> VectorDrawing {
        let data = try FileReading.mappedForParsing(url, maxBytes: 1024 * 1024 * 1024)
        return try parse(data, deadline: deadline)
    }

    /// Group code and the place of its value. 12 bytes: one polyline can have millions. Files are at
    /// most 1 GB, so offsets fit; a code that does not fit means nothing to us.
    struct Pair {
        private let code32: Int32
        private let start: UInt32, end: UInt32
        var code: Int { Int(code32) }
        var vs: Int { Int(start) }
        var ve: Int { Int(end) }
        init(code: Int, vs: Int, ve: Int) { code32 = Int32(clamping: code); start = UInt32(clamping: vs); end = UInt32(clamping: ve) }
    }

    struct Layer { var colour: Int; var trueColour: RGBA?; var visible: Bool }

    /// An entity is only its place in the file (from the line with its name to the next entity); its
    /// pairs are read again when it is drawn.
    struct Entity {
        var start: Int
        var end: Int
    }

    public static func parse(_ data: Data, deadline: Deadline = .none) throws -> VectorDrawing {
        try parse(data, deadline: deadline, segments: maxSegments, entities: maxEntities)
    }

    static func parse(_ data: Data, deadline: Deadline = .none, segments: Int, entities: Int) throws -> VectorDrawing {
        if data.hasPrefix(Array("AutoCAD Binary DXF".utf8)) {
            var d = VectorDrawing(format: "DXF")
            d.notes.append(L10n.t("Binary DXF is not supported."))
            d.sections.append(InfoSection(L10n.t("File"), [(L10n.t("Format"), "DXF (\(L10n.t("binary")))")]))
            return d
        }
        var drawing = VectorDrawing(format: "DXF")
        try data.withUnsafeBytes { raw in
            guard let b = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { throw Print3DError.notRecognized("empty DXF") }
            var reader = PairReader(b: b, end: raw.count)
            var ctx = Context(b: b, deadline: deadline, segments: segments)
            var section = ""
            var currentBlock: String?
            var blockBase = CGPoint.zero
            var pending: (type: String, start: Int)?
            var sawSection = false
            var pairs = 0

            var inPolyline = false
            var inEmbeddedObject = false
            var stored = 0
            var entityBudget = ByteBudget(entities)

            /// Ends the entity that is being read at the offset `end`. False when there are too many.
            func flush(_ end: Int) -> Bool {
                guard let (type, start) = pending else { return true }
                pending = nil
                let e = Entity(start: start, end: end)
                if type == "SEQEND" || section == "HEADER" { return true }
                if section == "TABLES" { if type == "LAYER" { ctx.layer(e) }; return true }
                guard currentBlock != nil || section == "ENTITIES" else { return true }
                guard entityBudget.take(1) else { return false }
                if let name = currentBlock { ctx.blocks[name, default: []].append(e) } else { ctx.modelEntities.append(e) }
                return true
            }

            var at = 0
            while true {
                at = reader.i
                guard let pair = reader.next() else { break }
                pairs += 1
                if pairs & 0xFFFF == 0 && deadline.expired { drawing.partialReason = .timeBudget; break }
                if pair.code == 0 {
                    inEmbeddedObject = false
                    let name = ctx.string(pair).uppercased()
                    if inPolyline {
                        // POLYLINE → VERTEX... → SEQEND: vertices are folded into the polyline (marker code -1 in `pairs(of:)`).
                        if name == "VERTEX" { continue }
                        inPolyline = false
                    }
                    if !flush(at) { drawing.partialReason = .tooLarge; break }
                    switch name {
                    case "SECTION": sawSection = true; section = ""
                    case "ENDSEC": section = ""
                    case "EOF": break
                    case "BLOCK": currentBlock = ""; blockBase = .zero; pending = nil
                    case "ENDBLK": currentBlock = nil
                    default:
                        pending = (name, pair.vs)
                        if name == "POLYLINE" { inPolyline = true }
                    }
                    if name == "EOF" { break }
                    continue
                }
                if pair.code == 2 && section == "" && pending == nil && currentBlock == nil {
                    section = ctx.string(pair).uppercased()
                    continue
                }
                if section == "HEADER" {
                    if pair.code == 9 { ctx.headerVar = ctx.string(pair) }
                    else if ctx.headerVar == "$INSUNITS" && pair.code == 70 { ctx.insUnits = ctx.int(pair) }
                    else if ctx.headerVar == "$ACADVER" && pair.code == 1 { ctx.version = ctx.string(pair) }
                    else if ctx.headerVar == "$DWGCODEPAGE" && pair.code == 3 { ctx.codepage = ctx.string(pair) }
                    continue
                }
                if currentBlock != nil && pending == nil {
                    // BLOCK header groups: 2 name, 10/20 base point
                    if pair.code == 2 { currentBlock = ctx.string(pair) }
                    else if pair.code == 10 { blockBase.x = ctx.double(pair) }
                    else if pair.code == 20 { blockBase.y = ctx.double(pair) }
                    if let n = currentBlock, !n.isEmpty, pair.code == 20 { ctx.blockBases[n] = blockBase }
                    continue
                }
                // "Embedded Object" (R2018 MTEXT columns) uses the entity's own codes for other things.
                if pair.code == 101 { inEmbeddedObject = true }
                if inEmbeddedObject || pending == nil { continue }
                stored += 1
                if stored > maxPairs { drawing.partialReason = .tooLarge; break }
            }
            if !flush(min(at, raw.count)) { drawing.partialReason = .tooLarge }
            guard sawSection || !ctx.modelEntities.isEmpty else { throw Print3DError.notRecognized("DXF structure") }
            for e in ctx.modelEntities {
                if ctx.segmentBudget <= 0 { drawing.partialReason = .tooLarge; break }
                if deadline.expired { drawing.partialReason = .timeBudget; break }
                ctx.emit(e, transform: .identity, byBlock: .foreground, depth: 0, into: &drawing)
            }
            drawing.sections = ctx.sections(drawing)
        }
        if let reason = drawing.partialReason { drawing.notes.append(reason.note) }
        return drawing
    }

    // MARK: - Pair reader (code line, value line)

    struct PairReader {
        let b: UnsafePointer<UInt8>
        let end: Int
        var i = 0
        mutating func line() -> (Int, Int)? {
            guard i < end else { return nil }
            let s = i
            var e = end
            if let nl = memchr(b + i, 10, end - i) { e = UnsafePointer<UInt8>(nl.assumingMemoryBound(to: UInt8.self)) - b }
            i = e + 1
            var le = e
            if le > s && b[le - 1] == 13 { le -= 1 }
            return (s, le)
        }
        mutating func next() -> Pair? {
            while true {
                guard let (cs, ce) = line() else { return nil }
                var k = cs
                while k < ce && (b[k] == 32 || b[k] == 9) { k += 1 }
                guard let (code, _) = FastNumber.parseInt(b, k, ce) else {
                    if k == ce { continue } // blank line between pairs
                    return nil
                }
                guard let (vs, ve) = line() else { return nil }
                return Pair(code: code, vs: vs, ve: ve)
            }
        }
    }

    // MARK: - Context

    struct Context {
        let b: UnsafePointer<UInt8>
        let deadline: Deadline
        var headerVar = ""
        var insUnits = 0
        var version: String?
        var codepage: String?
        var layers: [String: Layer] = [:]
        var blocks: [String: [Entity]] = [:]
        var blockBases: [String: CGPoint] = [:]
        var modelEntities: [Entity] = []
        var segmentBudget: Int
        var entityCounts: [String: Int] = [:]
        var layerUse: [String: Int] = [:]

        init(b: UnsafePointer<UInt8>, deadline: Deadline, segments: Int) { self.b = b; self.deadline = deadline; segmentBudget = segments }

        /// Name and group pairs of an entity. A code -1 stands for the start of a POLYLINE's vertex.
        func pairs(of e: Entity) -> (type: String, pairs: [Pair]) {
            var reader = PairReader(b: b, end: e.end, i: e.start)
            var out: [Pair] = []
            out.reserveCapacity(min(16, (e.end - e.start) / 4))
            guard let name = reader.line() else { return ("", out) }
            var inEmbeddedObject = false
            while let pair = reader.next() {
                if pair.code == 0 { inEmbeddedObject = false; out.append(Pair(code: -1, vs: 0, ve: 0)); continue }
                if pair.code == 101 { inEmbeddedObject = true }
                if !inEmbeddedObject { out.append(pair) }
            }
            return (string(Pair(code: 0, vs: name.0, ve: name.1)).uppercased(), out)
        }

        func string(_ p: Pair) -> String {
            var s = p.vs, e = p.ve
            while s < e && (b[s] == 32 || b[s] == 9) { s += 1 }
            while e > s && (b[e - 1] == 32 || b[e - 1] == 9) { e -= 1 }
            return decode(Data(bytes: b + s, count: e - s))
        }

        /// UTF-8 since AutoCAD 2007 (and from most other programs); older files use the drawing's code page.
        func decode(_ d: Data) -> String {
            String(data: d, encoding: .utf8) ?? String(data: d, encoding: DXF.encoding(codepage: codepage)) ?? String(decoding: d, as: UTF8.self)
        }
        func double(_ p: Pair) -> CGFloat {
            var k = p.vs
            while k < p.ve && (b[k] == 32 || b[k] == 9) { k += 1 }
            let v = FastNumber.parseDouble(b, k, p.ve)?.0 ?? 0
            return v.isFinite ? CGFloat(v) : 0
        }
        func int(_ p: Pair) -> Int {
            var k = p.vs
            while k < p.ve && (b[k] == 32 || b[k] == 9) { k += 1 }
            return FastNumber.parseInt(b, k, p.ve)?.0 ?? 0
        }

        mutating func layer(_ e: Entity) {
            var name = "", colour = 7, flags = 0
            var tc: RGBA?
            for p in pairs(of: e).pairs {
                switch p.code {
                case 2: name = string(p)
                case 62: colour = int(p)
                case 70: flags = int(p)
                case 420: tc = trueColour(int(p))
                default: break
                }
            }
            if !name.isEmpty { layers[name] = Layer(colour: abs(colour), trueColour: tc, visible: colour >= 0 && flags & 1 == 0) }
        }

        func trueColour(_ v: Int) -> RGBA {
            RGBA(Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
        }

        func ink(colour: Int?, trueColour tc: RGBA?, layer: String, byBlock: VectorDrawing.Ink) -> VectorDrawing.Ink {
            if let tc { return .colour(tc) }
            let c = colour ?? 256
            if c == 0 { return byBlock }
            if c == 256 || c < 0 {
                let l = layers[layer]
                if let t = l?.trueColour { return .colour(t) }
                return DXF.aci(l?.colour ?? 7)
            }
            return DXF.aci(c)
        }

        // swiftlint:disable:next cyclomatic_complexity function_body_length
        mutating func emit(_ e: Entity, transform t: CGAffineTransform, byBlock: VectorDrawing.Ink, depth: Int, into d: inout VectorDrawing) {
            guard segmentBudget > 0 else { d.partialReason = .tooLarge; return }
            let (type, pairs) = pairs(of: e)
            if depth > 0 && type == "ATTDEF" { return }
            var layer = "0"
            var colour: Int?
            var tc: RGBA?
            var paperSpace = false
            for p in pairs {
                switch p.code {
                case 8: layer = string(p)
                case 62: colour = int(p)
                case 420: tc = trueColour(int(p))
                case 67: paperSpace = int(p) == 1
                default: break
                }
            }
            if paperSpace && depth == 0 { return }
            if let l = layers[layer], !l.visible { return }
            if depth == 0 { entityCounts[type, default: 0] += 1; layerUse[layer, default: 0] += 1 }
            let ink = self.ink(colour: colour, trueColour: tc, layer: layer, byBlock: byBlock)
            func v(_ code: Int) -> CGFloat? { pairs.first(where: { $0.code == code }).map { double($0) } }
            func pt(_ xc: Int, _ yc: Int) -> CGPoint { CGPoint(x: v(xc) ?? 0, y: v(yc) ?? 0) }
            func add(_ pts: [CGPoint], closed: Bool = false, filled: Bool = false) {
                guard !pts.isEmpty else { return }
                if pts.count - 1 > segmentBudget { d.partialReason = .tooLarge }
                let kept = pts.prefix(segmentBudget + 1)
                segmentBudget -= max(1, kept.count - 1)
                d.add(kept.lazy.map { $0.applying(t) }, closed: closed, ink: ink, filled: filled)
            }
            let extrusionZ = v(230) ?? 1
            let mirror = extrusionZ < 0 // OCS with negative Z: mirror X
            func ocs(_ p: CGPoint) -> CGPoint { mirror ? CGPoint(x: -p.x, y: p.y) : p }

            switch type {
            case "LINE":
                add([pt(10, 20), pt(11, 21)])
            case "POINT":
                add([pt(10, 20)])
            case "CIRCLE":
                let c = ocs(pt(10, 20)), r = v(40) ?? 0
                add(VectorDrawing.arc(centre: c, radius: r, from: 0, to: 2 * .pi), closed: true)
            case "ARC":
                let c = pt(10, 20), r = v(40) ?? 0
                var a0 = (v(50) ?? 0) * .pi / 180, a1 = (v(51) ?? 360) * .pi / 180
                if mirror { (a0, a1) = (.pi - a1, .pi - a0) }
                add(VectorDrawing.arc(centre: ocs(c), radius: r, from: a0, to: a1))
            case "ELLIPSE":
                let c = pt(10, 20), major = pt(11, 21)
                let ratio = v(40) ?? 1
                var s0 = v(41) ?? 0, s1 = v(42) ?? (2 * .pi)
                if s1 <= s0 { s1 += 2 * .pi }
                let len = hypot(major.x, major.y)
                guard len > 0, ratio.isFinite else { break }
                let rot = atan2(major.y, major.x)
                let steps = max(8, min(256, Int(clamped: (s1 - s0) / (.pi / 60))))
                var pts: [CGPoint] = []
                for k in 0...steps {
                    let a = s0 + (s1 - s0) * CGFloat(k) / CGFloat(steps)
                    let x = len * cos(a), y = len * ratio * sin(a)
                    pts.append(CGPoint(x: c.x + x * cos(rot) - y * sin(rot), y: c.y + x * sin(rot) + y * cos(rot)))
                }
                add(pts)
                s0 = 0
            case "LWPOLYLINE":
                var verts: [(CGPoint, CGFloat)] = []
                var flags = 0
                var x: CGFloat?
                for p in pairs {
                    switch p.code {
                    case 70: flags = int(p)
                    case 10: x = double(p)
                    case 20: if let xx = x { verts.append((CGPoint(x: xx, y: double(p)), 0)); x = nil }
                    case 42: if !verts.isEmpty { verts[verts.count - 1].1 = double(p) }
                    default: break
                    }
                }
                if mirror { for i in verts.indices { verts[i] = (ocs(verts[i].0), -verts[i].1) } }
                add(DXF.bulgePolyline(verts, closed: flags & 1 != 0, limit: segmentBudget + 2), closed: flags & 1 != 0)
            case "POLYLINE":
                // vertices were collected into the entity by the parser (see `attachVertices`)
                var verts: [(CGPoint, CGFloat)] = []
                var flags = 0
                var inVertex = false
                var vx: CGFloat = 0, vy: CGFloat = 0, bulge: CGFloat = 0, vflags = 0
                func pushVertex() { if inVertex && vflags & 128 == 0 { verts.append((CGPoint(x: vx, y: vy), bulge)) } }
                for p in pairs {
                    if p.code == -1 { pushVertex(); inVertex = true; vx = 0; vy = 0; bulge = 0; vflags = 0; continue }
                    if !inVertex { if p.code == 70 { flags = int(p) }; continue }
                    switch p.code {
                    case 10: vx = double(p)
                    case 20: vy = double(p)
                    case 42: bulge = double(p)
                    case 70: vflags = int(p)
                    default: break
                    }
                }
                pushVertex()
                guard flags & 64 == 0 else { break } // polyface mesh: skip
                add(DXF.bulgePolyline(verts, closed: flags & 1 != 0, limit: segmentBudget + 2), closed: flags & 1 != 0)
            case "SOLID", "TRACE", "3DFACE":
                let p = [pt(10, 20), pt(11, 21), pt(13, 23), pt(12, 22)]
                add(type == "3DFACE" ? p : p, closed: true, filled: type != "3DFACE")
            case "LEADER":
                var pts: [CGPoint] = []
                var x: CGFloat?
                for p in pairs { if p.code == 10 { x = double(p) } else if p.code == 20, let xx = x { pts.append(CGPoint(x: xx, y: double(p))); x = nil } }
                add(pts)
            case "SPLINE":
                var ctrl: [CGPoint] = [], fit: [CGPoint] = [], knots: [CGFloat] = []
                var degree = 3
                var cx: CGFloat?, fx: CGFloat?
                for p in pairs {
                    switch p.code {
                    case 71: degree = int(p)
                    case 40: knots.append(double(p))
                    case 10: cx = double(p)
                    case 20: if let x = cx { ctrl.append(CGPoint(x: x, y: double(p))); cx = nil }
                    case 11: fx = double(p)
                    case 21: if let x = fx { fit.append(CGPoint(x: x, y: double(p))); fx = nil }
                    default: break
                    }
                }
                if ctrl.count >= 2 { add(DXF.bspline(ctrl, degree: degree, knots: knots)) } else if fit.count >= 2 { add(fit) }
            case "TEXT", "ATTRIB", "MTEXT":
                var bytes = Data()
                var height: CGFloat = 1, rot: CGFloat = 0
                var pos = CGPoint.zero, align = CGPoint.zero
                var hAlign = 0, vAlign = 0, attach = 1
                var hasAlign = false
                var dirX: CGFloat?, dirY: CGFloat?
                for p in pairs {
                    switch p.code {
                    case 1, 3: bytes.append(b + p.vs, count: min(p.ve - p.vs, DXF.maxTextBytes - bytes.count)) // long texts: pieces in file order, spaces count
                    case 10: pos.x = double(p)
                    case 20: pos.y = double(p)
                    case 11: align.x = double(p); hasAlign = true; dirX = double(p)
                    case 21: align.y = double(p); dirY = double(p)
                    case 40: height = double(p)
                    case 50: rot = double(p) * .pi / 180
                    case 72: hAlign = int(p)
                    case 71: attach = int(p)
                    case 73 where type == "TEXT", 74 where type == "ATTRIB": vAlign = int(p)
                    default: break
                    }
                }
                if type == "MTEXT" {
                    let text = DXF.cleanMText(decode(bytes))
                    hAlign = [0, 0, 1, 2, 0, 1, 2, 0, 1, 2][min(max(attach, 0), 9)]
                    if let dx = dirX, let dy = dirY, pairs.contains(where: { $0.code == 11 }) { rot = atan2(dy, dx) }
                    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                    let topOffset: CGFloat = attach <= 3 ? -height : attach <= 6 ? CGFloat(lines.count - 1) * height * 0.8 - height / 2 : CGFloat(lines.count - 1) * height * 1.6
                    for (k, line) in lines.prefix(200).enumerated() {
                        let local = CGPoint(x: 0, y: topOffset - CGFloat(k) * height * 1.6)
                        let rotated = CGPoint(x: local.x * cos(rot) - local.y * sin(rot), y: local.x * sin(rot) + local.y * cos(rot))
                        addLabel(String(line), at: CGPoint(x: pos.x + rotated.x, y: pos.y + rotated.y), height: height, rotation: rot, align: hAlign, ink: ink, t: t, into: &d)
                    }
                } else {
                    var anchor = pos
                    if hasAlign && (hAlign == 3 || hAlign == 5) { // aligned / fit: from the first point towards the second
                        if align != pos { rot = atan2(align.y - pos.y, align.x - pos.x) }
                        hAlign = 0
                    } else if hasAlign && (hAlign != 0 || vAlign != 0) {
                        // 4 is "middle": centred in both directions. Vertical: 2 middle, 3 top.
                        let drop = hAlign == 4 || vAlign == 2 ? height / 2 : vAlign == 3 ? height : 0
                        anchor = CGPoint(x: align.x + drop * sin(rot), y: align.y - drop * cos(rot))
                    }
                    addLabel(DXF.cleanText(decode(bytes)), at: anchor, height: height, rotation: rot, align: hAlign == 4 ? 1 : min(max(hAlign, 0), 2), ink: ink, t: t, into: &d)
                }
            case "INSERT", "DIMENSION":
                guard depth < 8 else { break }
                var name = ""
                var ins = CGPoint.zero
                var sx: CGFloat = 1, sy: CGFloat = 1, rot: CGFloat = 0
                for p in pairs {
                    switch p.code {
                    case 2: name = string(p)
                    case 10: ins.x = double(p)
                    case 20: ins.y = double(p)
                    case 41: sx = double(p)
                    case 42: sy = double(p)
                    case 50: rot = double(p) * .pi / 180
                    default: break
                    }
                }
                guard let entities = blocks[name] else { break }
                if type == "DIMENSION" { ins = .zero; sx = 1; sy = 1; rot = 0 }
                let base = blockBases[name] ?? .zero
                var m = CGAffineTransform(translationX: -base.x, y: -base.y)
                m = m.concatenating(CGAffineTransform(scaleX: sx == 0 ? 1 : sx, y: sy == 0 ? 1 : sy))
                m = m.concatenating(CGAffineTransform(rotationAngle: rot))
                m = m.concatenating(CGAffineTransform(translationX: ins.x, y: ins.y))
                m = m.concatenating(t)
                for child in entities {
                    if deadline.expired { d.partialReason = .timeBudget; break }
                    if segmentBudget <= 0 { d.partialReason = .tooLarge; break }
                    emit(child, transform: m, byBlock: ink, depth: depth + 1, into: &d)
                }
            default:
                break
            }
        }

        mutating func addLabel(_ text: String, at p: CGPoint, height: CGFloat, rotation: CGFloat, align: Int, ink: VectorDrawing.Ink,
                               t: CGAffineTransform, into d: inout VectorDrawing) {
            guard !text.isEmpty, height.isFinite, height > 0 else { return }
            // A label takes as much memory as a few segments, a long text more.
            segmentBudget -= 4 + text.utf8.count / 16
            let scale = sqrt(abs(t.a * t.d - t.b * t.c))
            let angle = atan2(t.b, t.a)
            d.labels.append(VectorDrawing.Label(position: p.applying(t), height: height * (scale > 0 ? scale : 1),
                                                rotation: rotation + angle, text: text, ink: ink, alignment: align))
        }

        func sections(_ d: VectorDrawing) -> [InfoSection] {
            var out: [InfoSection] = []
            var file: [(String, String)] = [(L10n.t("Format"), "DXF")]
            if let v = version { file.append((L10n.t("Version"), DXF.versionName(v))) }
            let units = [1: "inch", 2: "ft", 3: "mile", 4: "mm", 5: "cm", 6: "m", 7: "km", 8: "µin", 9: "mil", 10: "yd"][insUnits]
            if let u = units { file.append((L10n.t("Units"), u)) }
            let b = d.bounds
            if !b.isNull {
                file.append((L10n.t("Extents"), "\(Format.number(Double(b.width), decimals: 2)) × \(Format.number(Double(b.height), decimals: 2))\(units.map { " " + $0 } ?? "")"))
            }
            file.append((L10n.t("Blocks"), "\(blocks.keys.filter { !$0.hasPrefix("*") }.count)"))
            out.append(InfoSection(L10n.t("File"), file))
            let counts = entityCounts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            if !counts.isEmpty { out.append(InfoSection(L10n.t("Entities"), counts.prefix(12).map { ($0.key, Format.count($0.value)) })) }
            let used = layerUse.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            if !used.isEmpty {
                var rows = used.prefix(16).map { l -> (String, String) in
                    let c = layers[l.key].map { $0.trueColour?.hexString ?? "ACI \($0.colour)" } ?? "ACI 7"
                    return (l.key, "\(Format.count(l.value)) · \(c)")
                }
                if used.count > 16 { rows.append(("+\(used.count - 16) \(L10n.t("more"))", "")) }
                out.append(InfoSection(L10n.t("Layers"), rows))
            }
            return out
        }
    }

    /// `$DWGCODEPAGE` ("ANSI_1254", "DOS850") as an encoding; Western European when unknown.
    static func encoding(codepage: String?) -> String.Encoding {
        guard let name = codepage?.uppercased(), name.hasPrefix("ANSI_") || name.hasPrefix("DOS"), let page = UInt32(name.drop { !$0.isNumber }) else { return .windowsCP1252 }
        let cf = CFStringConvertWindowsCodepageToEncoding(page)
        return cf == kCFStringEncodingInvalidId ? .windowsCP1252 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    // MARK: - Geometry helpers

    /// Polyline with bulges (arc segments): bulge = tan(theta/4). Stops after `limit` points.
    static func bulgePolyline(_ verts: [(CGPoint, CGFloat)], closed: Bool, limit: Int = .max) -> [CGPoint] {
        guard !verts.isEmpty else { return [] }
        var out: [CGPoint] = [verts[0].0]
        let n = verts.count
        let segs = closed ? n : n - 1
        guard segs > 0 else { return out }
        for i in 0..<segs where out.count < limit {
            let (p0, bulge) = verts[i]
            let p1 = verts[(i + 1) % n].0
            if abs(bulge) < 1e-9 || !bulge.isFinite || abs(bulge) > 1e6 { out.append(p1); continue }
            let theta = 4 * atan(bulge)
            let chord = hypot(p1.x - p0.x, p1.y - p0.y)
            guard chord > 0 else { continue }
            let r = chord / (2 * sin(abs(theta) / 2))
            let mid = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
            let h = sqrt(max(0, r * r - chord * chord / 4))
            let dir = CGPoint(x: (p1.x - p0.x) / chord, y: (p1.y - p0.y) / chord)
            let sign: CGFloat = (bulge > 0) == (abs(theta) < .pi) ? 1 : -1
            let c = CGPoint(x: mid.x - dir.y * h * sign, y: mid.y + dir.x * h * sign)
            let a0 = atan2(p0.y - c.y, p0.x - c.x)
            let steps = max(2, min(64, Int(clamped: abs(theta) / (.pi / 36))))
            for k in 1...steps {
                let a = a0 + theta * CGFloat(k) / CGFloat(steps)
                out.append(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
            }
        }
        return out
    }

    /// De Boor evaluation; falls back to a clamped uniform knot vector.
    static func bspline(_ ctrl: [CGPoint], degree rawDegree: Int, knots rawKnots: [CGFloat]) -> [CGPoint] {
        let n = ctrl.count
        let p = max(1, min(rawDegree, n - 1, 10))
        var knots = rawKnots
        if knots.count != n + p + 1 {
            knots = (0..<(n + p + 1)).map { i in CGFloat(i < p + 1 ? 0 : i > n ? n - p : i - p) }
        }
        guard let lo = knots.first, let hi = knots.last, hi > lo else { return ctrl }
        let start = knots[p], end = knots[n]
        guard end > start else { return ctrl }
        let samples = min(400, max(16, n * 8))
        var out: [CGPoint] = []
        for s in 0...samples {
            var u = start + (end - start) * CGFloat(s) / CGFloat(samples)
            if s == samples { u = end - 1e-9 * max(1, abs(end)) }
            var k = p
            while k < n - 1 && u >= knots[k + 1] { k += 1 }
            var d = (0...p).map { j -> CGPoint in let idx = j + k - p; return idx >= 0 && idx < n ? ctrl[idx] : ctrl[n - 1] }
            if p >= 1 {
                for r in 1...p {
                    for j in stride(from: p, through: r, by: -1) {
                        let i = j + k - p
                        guard i >= 0, i + p - r + 1 < knots.count else { continue }
                        let den = knots[i + p - r + 1] - knots[i]
                        let a = den == 0 ? 0 : (u - knots[i]) / den
                        d[j] = CGPoint(x: (1 - a) * d[j - 1].x + a * d[j].x, y: (1 - a) * d[j - 1].y + a * d[j].y)
                    }
                }
            }
            out.append(d[p])
        }
        return out
    }

    static func cleanText(_ s: String) -> String {
        var t = s
        for (k, v) in [("%%c", "⌀"), ("%%C", "⌀"), ("%%d", "°"), ("%%D", "°"), ("%%p", "±"), ("%%P", "±"), ("%%u", ""), ("%%U", ""), ("%%o", ""), ("%%O", "")] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return unicodeEscapes(t)
    }

    static func unicodeEscapes(_ s: String) -> String {
        guard s.contains("\\U+") || s.contains("\\u+") else { return s }
        var out = ""
        var rest = Substring(s)
        while let r = rest.range(of: "\\U+", options: .caseInsensitive) {
            out += rest[..<r.lowerBound]
            let hex = rest[r.upperBound...].prefix(4)
            if hex.count == 4, let v = UInt32(hex, radix: 16), let u = Unicode.Scalar(v) {
                out.unicodeScalars.append(u); rest = rest[rest.index(r.upperBound, offsetBy: 4)...]
            } else { out += "\\U+"; rest = rest[r.upperBound...] }
        }
        return out + rest
    }

    /// Strips MTEXT formatting codes (\P newline, {\fArial|b0;...}, \H, \C, \S stacking...).
    static func cleanMText(_ s: String) -> String {
        var out = ""
        var it = Array(s)
        var i = 0
        while i < it.count {
            let c = it[i]
            if c == "{" || c == "}" { i += 1; continue }
            if c == "\\" && i + 1 < it.count {
                let n = it[i + 1]
                switch n {
                case "P", "n": out.append("\n"); i += 2
                case "~": out.append(" "); i += 2
                case "\\", "{", "}": out.append(n); i += 2
                case "L", "l", "O", "o", "K", "k": i += 2
                case "S":
                    i += 2
                    while i < it.count && it[i] != ";" { out.append(it[i] == "^" || it[i] == "#" ? "/" : it[i]); i += 1 }
                    i += 1
                case "U", "u":
                    out += unicodeEscapes(String(it[i..<min(it.count, i + 7)])); i += 7
                default:
                    // \fArial|b0|i0;  \H2.5;  \C1;  \A1;  \W0.8;  \Q15;  \T1.2;
                    i += 2
                    while i < it.count && it[i] != ";" { i += 1 }
                    i += 1
                }
                continue
            }
            out.append(c)
            i += 1
        }
        it = []
        return cleanText(out)
    }

    static func versionName(_ v: String) -> String {
        let names = ["AC1009": "R12", "AC1012": "R13", "AC1014": "R14", "AC1015": "2000", "AC1018": "2004",
                     "AC1021": "2007", "AC1024": "2010", "AC1027": "2013", "AC1032": "2018"]
        return names[v].map { "AutoCAD \($0) (\(v))" } ?? v
    }

    /// AutoCAD Color Index → RGB (standard palette, computed from its hue/brightness layout).
    static func aci(_ index: Int) -> VectorDrawing.Ink {
        switch index {
        case 7, 0: return .foreground
        case 1: return .colour(RGBA(1, 0, 0))
        case 2: return .colour(RGBA(1, 1, 0))
        case 3: return .colour(RGBA(0, 1, 0))
        case 4: return .colour(RGBA(0, 1, 1))
        case 5: return .colour(RGBA(0, 0, 1))
        case 6: return .colour(RGBA(1, 0, 1))
        case 8: return .colour(RGBA(0.255, 0.255, 0.255))
        case 9: return .colour(RGBA(0.5, 0.5, 0.5))
        case 250...255:
            let g: [Float] = [0.2, 0.357, 0.518, 0.678, 0.839, 1.0]
            let v = g[index - 250]
            return .colour(RGBA(v, v, v))
        case 10...249:
            let row = (index - 10) / 10, col = (index - 10) % 10
            let hue = Float(row) * 15
            let value: [Float] = [1.0, 0.647, 0.498, 0.298, 0.149]
            let v = value[col / 2]
            let s: Float = col % 2 == 0 ? 1 : 0.5
            return .colour(hsv(hue, s, v))
        default: return .foreground
        }
    }

    static func hsv(_ h: Float, _ s: Float, _ v: Float) -> RGBA {
        let c = v * s
        let hp = h / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        var r: Float = 0, g: Float = 0, b: Float = 0
        switch Int(hp) % 6 {
        case 0: (r, g, b) = (c, x, 0)
        case 1: (r, g, b) = (x, c, 0)
        case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c)
        case 4: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        let m = v - c
        return RGBA(r + m, g + m, b + m)
    }
}
