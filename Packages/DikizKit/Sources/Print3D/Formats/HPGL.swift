import Core
import CoreGraphics
import Foundation

/// HP-GL / HP-GL/2 plotter and vinyl-cutter files (.plt, .hpgl, .hpg): a minimal plotter
/// interpreter (IN, SP, PU, PD, PA, PR, PE, CI, AA, AR, EA, ER, RA, RR, LB, DT). PCL/PJL wrappers
/// are skipped. `.plt` is generic, so the content is sniffed first.
public enum HPGL {
    public static let plotterUnitsPerMM: CGFloat = 40

    static let mnemonics: Set<String> = ["IN", "SP", "PU", "PD", "PA", "PR", "CI", "AA", "AR", "EA", "ER", "RA", "RR",
                                         "LB", "DT", "SC", "IP", "LT", "VS", "PW", "DF", "RO", "SI", "DI", "WU", "PE",
                                         "BP", "PS", "NP", "PC", "FT", "SD", "SS", "TR", "MC", "CO", "PG", "EW", "WG", "LA", "CT"]

    /// True when the first bytes look like HP-GL (after PCL/PJL wrappers).
    public static func sniff(_ data: Data) -> Bool {
        let head = data.prefix(8192)
        // Encoded polylines (PE) are 8-bit data: an init command in front is enough then.
        let starts = head.hasPrefix(Array("IN".utf8)) || head.hasPrefix(Array("BP".utf8))
        guard !head.isEmpty, starts || ASCII.textRatio(head) > 0.9 || head.contains(0x1B) else { return false }
        var found = Set<String>()
        var tokens = 0
        tokenize(head, maxTokens: 400) { cmd, _, _ in
            tokens += 1
            if mnemonics.contains(cmd) { found.insert(cmd) }
            return true
        }
        let drawing = !found.isDisjoint(with: ["PD", "PA", "PU", "CI", "PE"])
        return drawing && (found.contains("IN") || found.contains("SP") || found.count >= 3) && found.count * 1 >= 2
    }

    public static func load(url: URL, deadline: Deadline = .none) throws -> VectorDrawing {
        let data = try FileReading.mappedForParsing(url, maxBytes: 512 * 1024 * 1024)
        return try parse(data, deadline: deadline)
    }

    static let penColours: [RGBA] = [
        RGBA(0, 0, 0), RGBA(0.85, 0.1, 0.1), RGBA(0.1, 0.6, 0.1), RGBA(0.1, 0.2, 0.85),
        RGBA(0, 0.6, 0.7), RGBA(0.7, 0.1, 0.7), RGBA(0.75, 0.6, 0), RGBA(0.9, 0.45, 0), RGBA(0.4, 0.4, 0.4),
    ]

    public static func parse(_ data: Data, deadline: Deadline = .none) throws -> VectorDrawing {
        try parse(data, deadline: deadline, points: 4_000_000)
    }

    /// `points` counts the corners of all strokes, circles and boxes; a label counts as a few.
    static func parse(_ data: Data, deadline: Deadline = .none, points: Int) throws -> VectorDrawing {
        guard sniff(data) else { throw Print3DError.notRecognized("HP-GL") }
        var d = VectorDrawing(format: "HP-GL")
        var pos = CGPoint.zero
        var penDown = false
        var absolute = true
        var pen = 1
        var current: [CGPoint] = []
        var currentPen = 1
        var pensUsed = Set<Int>()
        var labels = 0
        var commands = 0
        var scaled = false
        var budget = points
        func ink(_ p: Int) -> VectorDrawing.Ink { p <= 1 ? .foreground : .colour(penColours[(p - 1) % penColours.count]) }
        func endStroke() {
            if current.count >= 2 { d.add(current, ink: ink(currentPen)); budget -= current.count }
            current = []
        }
        func lineTo(_ p: CGPoint) {
            if penDown && pen > 0 {
                if current.isEmpty || currentPen != pen { endStroke(); current = [pos]; currentPen = pen }
                current.append(p)
                pensUsed.insert(pen)
            }
            pos = p
        }
        func move(_ p: CGPoint) {
            if !penDown { endStroke() }
            lineTo(p)
        }
        func arc(centre c: CGPoint, sweepDegrees: CGFloat) {
            let r = hypot(pos.x - c.x, pos.y - c.y)
            guard r > 0, r.isFinite, sweepDegrees.isFinite else { return }
            let a0 = atan2(pos.y - c.y, pos.x - c.x)
            let sweep = sweepDegrees * .pi / 180
            let steps = max(2, min(360, Int(clamped: abs(sweepDegrees) / 5)))
            for k in 1...steps {
                let a = a0 + sweep * CGFloat(k) / CGFloat(steps)
                lineTo(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
            }
        }
        tokenize(data, maxTokens: Int.max) { cmd, params, payload in
            commands += 1
            if commands & 0x3FFF == 0 && deadline.expired { d.partialReason = .timeBudget; return false }
            if budget - current.count <= 0 { d.partialReason = .tooLarge; return false }
            func pairs() -> [CGPoint] {
                stride(from: 0, to: params.count - 1, by: 2).map { CGPoint(x: params[$0], y: params[$0 + 1]) }
            }
            switch cmd {
            case "IN", "DF":
                endStroke(); penDown = false; absolute = true
                if cmd == "IN" { pos = .zero }
            case "SP":
                endStroke()
                pen = params.first.map { Int(clamped: $0) } ?? 0
            case "PU":
                penDown = false
                endStroke()
                for p in pairs() { move(absolute ? p : CGPoint(x: pos.x + p.x, y: pos.y + p.y)) }
            case "PD":
                penDown = true
                for p in pairs() { lineTo(absolute ? p : CGPoint(x: pos.x + p.x, y: pos.y + p.y)) }
            case "PA":
                absolute = true
                for p in pairs() { penDown ? lineTo(p) : move(p) }
            case "PR":
                absolute = false
                for p in pairs() { let q = CGPoint(x: pos.x + p.x, y: pos.y + p.y); penDown ? lineTo(q) : move(q) }
            case "CI":
                guard let r = params.first, r.isFinite, abs(r) > 0 else { break }
                endStroke()
                let c = pos
                let circle = VectorDrawing.arc(centre: c, radius: abs(r), from: 0, to: 2 * .pi)
                if pen > 0 { d.add(circle, closed: true, ink: ink(pen)); budget -= circle.count; pensUsed.insert(pen) }
                pos = c
            case "AA", "AR":
                guard params.count >= 3 else { break }
                let c = cmd == "AA" ? CGPoint(x: params[0], y: params[1]) : CGPoint(x: pos.x + params[0], y: pos.y + params[1])
                if !penDown { endStroke() }
                arc(centre: c, sweepDegrees: params[2])
            case "EA", "ER", "RA", "RR":
                guard params.count >= 2 else { break }
                let o = pos
                let p = cmd.hasSuffix("A") ? CGPoint(x: params[0], y: params[1]) : CGPoint(x: o.x + params[0], y: o.y + params[1])
                endStroke()
                if pen > 0 {
                    d.add([o, CGPoint(x: p.x, y: o.y), p, CGPoint(x: o.x, y: p.y)], closed: true, ink: ink(pen), filled: cmd.hasPrefix("R"))
                    budget -= 4
                    pensUsed.insert(pen)
                }
            case "PE":
                guard let payload else { break }
                var decoder = EncodedPolyline(payload)
                var moves = 0
                while let step = decoder.next() {
                    moves += 1
                    if moves & 0xFFFF == 0 && deadline.expired { d.partialReason = .timeBudget; return false }
                    if budget - current.count <= 0 { d.partialReason = .tooLarge; return false }
                    switch step {
                    case .pen(let n): endStroke(); pen = n
                    case .move(let p, let isAbsolute, let up):
                        penDown = !up
                        move(isAbsolute ? p : CGPoint(x: pos.x + p.x, y: pos.y + p.y))
                        penDown = true
                    }
                }
            case "LB":
                let text = payload.map { String(decoding: $0, as: UTF8.self).filter { !$0.isNewline && $0 != "\u{0}" } }
                if let t = text, !t.isEmpty, pen > 0 {
                    // default character height ≈ 0.375 cm = 150 plotter units
                    d.labels.append(VectorDrawing.Label(position: pos, height: 150, rotation: 0, text: t, ink: ink(pen), alignment: 0))
                    labels += 1
                    budget -= 4 + t.utf8.count / 16
                }
            case "SC":
                if !params.isEmpty { scaled = true }
            default: break
            }
            return true
        }
        endStroke()
        if let reason = d.partialReason { d.notes.append(reason.note) }
        var file: [(String, String)] = [(L10n.t("Format"), "HP-GL")]
        let b = d.bounds
        if !b.isNull {
            if scaled {
                file.append((L10n.t("Extents"), "\(Format.number(Double(b.width))) × \(Format.number(Double(b.height))) (SC)"))
            } else {
                file.append((L10n.t("Size"), "\(Format.number(Double(b.width / plotterUnitsPerMM))) × \(Format.number(Double(b.height / plotterUnitsPerMM))) mm"))
            }
        }
        file.append((L10n.t("Pens"), pensUsed.sorted().map(String.init).joined(separator: ", ")))
        file.append((L10n.t("Strokes"), Format.count(d.strokes.count)))
        if labels > 0 { file.append((L10n.t("Labels"), "\(labels)")) }
        d.sections = [InfoSection(L10n.t("File"), file)]
        if d.isEmpty { d.notes.append(L10n.t("No geometry found.")) }
        return d
    }

    /// Encoded polyline (PE), from the public HP-GL/2 description. Numbers are written in base 64 (one
    /// digit per byte from 63 on, the last digit has bit 7 set) or base 32 for 7-bit lines (last
    /// digit from 95 on), lowest digit first; the lowest bit of the result is the sign.
    struct EncodedPolyline {
        enum Step { case pen(Int), move(CGPoint, absolute: Bool, up: Bool) }
        private let bytes: UnsafeBufferPointer<UInt8>
        private var i = 0
        private var sevenBit = false
        private var fraction: CGFloat = 1

        init(_ bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

        mutating func next() -> Step? {
            var absolute = false, up = false
            while i < bytes.count {
                switch bytes[i] & 0x7F {
                case 58: // ':' pen number follows
                    i += 1
                    return number().map { .pen(abs(Int(clamped: $0))) }
                case 60: up = true; i += 1
                case 61: absolute = true; i += 1
                case 62: // '>' binary digits behind the point
                    i += 1
                    guard let digits = number() else { return nil }
                    fraction = CGFloat(1 << min(max(Int(clamped: digits), 0), 30))
                case 55: sevenBit = true; i += 1
                case 63...126:
                    guard let x = number(), let y = number() else { return nil }
                    return .move(CGPoint(x: x / fraction, y: y / fraction), absolute: absolute, up: up)
                default: i += 1 // line breaks
                }
            }
            return nil
        }

        private mutating func number() -> CGFloat? {
            var value = 0, shift = 0
            while i < bytes.count {
                let c = Int(bytes[i])
                let last = sevenBit ? c >= 95 : c >= 191
                let digit = c - (last ? (sevenBit ? 95 : 191) : 63)
                if c < 33 { i += 1; continue }
                guard digit >= 0, digit < (sevenBit ? 32 : 64), shift < 48 else { return nil }
                i += 1
                value |= digit << shift
                shift += sevenBit ? 5 : 6
                if last { return CGFloat(value & 1 == 0 ? value >> 1 : -(value >> 1)) }
            }
            return nil
        }
    }

    /// Splits HP-GL into (mnemonic, numeric params, raw bytes of LB and PE). Skips ESC sequences and PJL lines.
    static func tokenize(_ data: Data, maxTokens: Int, _ body: (String, [CGFloat], UnsafeBufferPointer<UInt8>?) -> Bool) {
        data.withUnsafeBytes { raw in
            guard let b = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let end = raw.count
            var i = 0
            var terminator: UInt8 = 3
            var tokens = 0
            var params: [CGFloat] = []
            while i < end && tokens < maxTokens {
                let c = b[i]
                if c == 0x1B { // ESC sequence: skip to its terminating letter
                    i += 1
                    var n = 0
                    while i < end && n < 64 { let ch = b[i]; i += 1; n += 1; if ch >= 64 && ch <= 90 && n > 1 { break } }
                    continue
                }
                if c == 64 && i + 4 < end && b[i + 1] == 80 && b[i + 2] == 74 && b[i + 3] == 76 { // @PJL line
                    while i < end && b[i] != 10 { i += 1 }
                    continue
                }
                guard ASCII.isLetter(c), i + 1 < end, ASCII.isLetter(b[i + 1]) else { i += 1; continue }
                let cmd = String(bytes: [ASCII.upper(c), ASCII.upper(b[i + 1])], encoding: .ascii) ?? ""
                i += 2
                tokens += 1
                if cmd == "LB" {
                    let s = i
                    while i < end && b[i] != terminator && i - s < 4096 { i += 1 }
                    let payload = UnsafeBufferPointer(start: b + s, count: i - s)
                    i += 1
                    if !body(cmd, [], payload) { return }
                    continue
                }
                if cmd == "DT" {
                    if i < end && b[i] != 59 { terminator = b[i]; i += 1 }
                    while i < end && b[i] != 59 && !ASCII.isLetter(b[i]) { i += 1 }
                    _ = body(cmd, [], nil)
                    continue
                }
                if cmd == "PE" { // encoded polyline, up to ';'
                    let s = i
                    while i < end && b[i] != 59 { i += 1 }
                    if !body(cmd, [], UnsafeBufferPointer(start: b + s, count: i - s)) { return }
                    continue
                }
                params.removeAll(keepingCapacity: true)
                while i < end {
                    let ch = b[i]
                    if ch == 59 { i += 1; break } // ';'
                    if ASCII.isLetter(ch) { break }
                    if ch == 45 || ch == 43 || ch == 46 || ASCII.isDigit(ch) {
                        if let (v, n) = FastNumber.parseDouble(b, i, end) {
                            if params.count < 100_000 { params.append(CGFloat(v)) }
                            i = n
                            continue
                        }
                    }
                    i += 1
                }
                if !body(cmd, params, nil) { return }
            }
        }
    }
}
