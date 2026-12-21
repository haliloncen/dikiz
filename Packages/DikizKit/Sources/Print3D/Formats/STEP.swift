import Core
import Foundation

/// STEP (ISO 10303-21) header card: file name/author/organisation/software, schema (AP203,
/// AP214, AP242), units, product names and entity counts. No geometry (that needs a B-rep
/// kernel, plan M5a).
public enum STEP {
    public struct Summary: Sendable, Equatable {
        public var fileName: String?
        public var timeStamp: String?
        public var authors: [String] = []
        public var organizations: [String] = []
        public var preprocessor: String?
        public var originatingSystem: String?
        public var descriptions: [String] = []
        public var schemas: [String] = []
        public var products: [String] = []
        public var units: String?
        public var entityCounts: [String: Int] = [:]
        public var totalEntities = 0
        public var partial = false

        public var applicationProtocol: String? {
            for s in schemas.map({ $0.uppercased() }) {
                if s.hasPrefix("AP242") { return "AP242" }
                if s.hasPrefix("AUTOMOTIVE_DESIGN") { return "AP214" }
                if s.hasPrefix("CONFIG_CONTROL_DESIGN") { return "AP203" }
                if s.hasPrefix("AP203") { return "AP203e2" }
                if s.hasPrefix("STRUCTURAL_FRAME") { return "CIS/2" }
                if s.hasPrefix("AP238") || s.contains("INTEGRATED_CNC") { return "AP238" }
            }
            return nil
        }

        public var faces: Int { entityCounts["ADVANCED_FACE", default: 0] + entityCounts["FACE_SURFACE", default: 0] }
        public var solids: Int { entityCounts["MANIFOLD_SOLID_BREP", default: 0] + entityCounts["BREP_WITH_VOIDS", default: 0] }
        public var hasTessellation: Bool {
            entityCounts.keys.contains { $0.hasPrefix("TRIANGULATED_") || $0.hasPrefix("TESSELLATED_") || $0.contains("TRIANGULATED_SURFACE") }
        }

        /// Card sections.
        public func sections() -> [InfoSection] {
            var file: [(String, String)] = []
            if let n = fileName, !n.isEmpty { file.append((L10n.t("File"), n)) }
            if let ap = applicationProtocol { file.append((L10n.t("Schema"), "\(ap) (\(schemas.first ?? ""))")) }
            else if let s = schemas.first { file.append((L10n.t("Schema"), s)) }
            if let u = units { file.append((L10n.t("Units"), u)) }
            if let t = timeStamp, !t.isEmpty { file.append((L10n.t("Created"), t)) }
            let a = authors.filter { !$0.isEmpty }
            if !a.isEmpty { file.append((L10n.t("Author"), a.joined(separator: ", "))) }
            let o = organizations.filter { !$0.isEmpty }
            if !o.isEmpty { file.append((L10n.t("Organization"), o.joined(separator: ", "))) }
            if let s = originatingSystem, !s.isEmpty { file.append((L10n.t("Software"), s)) }
            if let p = preprocessor, !p.isEmpty, p != originatingSystem { file.append((L10n.t("Generator"), p)) }
            var out = [InfoSection("STEP", file)]
            if !products.isEmpty {
                var rows = products.prefix(15).map { ($0, "") }
                if products.count > 15 { rows.append(("+\(products.count - 15) \(L10n.t("more"))", "")) }
                out.append(InfoSection(L10n.t("Product"), rows))
            }
            var model: [(String, String)] = []
            if solids > 0 { model.append((L10n.t("Solids"), Format.count(solids))) }
            if faces > 0 { model.append((L10n.t("Faces"), Format.count(faces))) }
            let surfaceKinds = ["PLANE", "CYLINDRICAL_SURFACE", "CONICAL_SURFACE", "SPHERICAL_SURFACE", "TOROIDAL_SURFACE",
                                "B_SPLINE_SURFACE_WITH_KNOTS", "SURFACE_OF_REVOLUTION", "SURFACE_OF_LINEAR_EXTRUSION"]
            let surf = surfaceKinds.compactMap { k -> String? in
                let n = entityCounts[k, default: 0]
                return n > 0 ? "\(k.replacingOccurrences(of: "_SURFACE", with: "").replacingOccurrences(of: "_WITH_KNOTS", with: "").lowercased()) \(n)" : nil
            }
            if !surf.isEmpty { model.append((L10n.t("Surfaces"), surf.joined(separator: ", "))) }
            model.append((L10n.t("Entities"), Format.count(totalEntities) + (partial ? "+" : "")))
            out.append(InfoSection(L10n.t("Model"), model))
            return out
        }
    }

    public static func summary(url: URL, deadline: Deadline = .none) throws -> Summary {
        let data = try FileReading.mappedForParsing(url, maxBytes: 4 * 1024 * 1024 * 1024)
        return try summary(data, deadline: deadline)
    }

    public static func summary(_ data: Data, deadline: Deadline = .none) throws -> Summary {
        var s = Summary()
        let head = String(decoding: data.prefix(256 * 1024), as: UTF8.self)
        let trimmedHead = head.drop(while: { $0.isWhitespace || $0 == "\u{FEFF}" })
        guard trimmedHead.uppercased().hasPrefix("ISO-10303-21") else { throw Print3DError.notRecognized("STEP header") }
        // Header section
        if let h0 = head.range(of: "HEADER;", options: .caseInsensitive),
           let h1 = head.range(of: "ENDSEC;", options: .caseInsensitive, range: h0.upperBound..<head.endIndex) {
            let header = String(head[h0.upperBound..<h1.lowerBound])
            for stmt in statements(header) {
                let (name, params) = stmt
                switch name {
                case "FILE_DESCRIPTION":
                    if let d = params.first { s.descriptions = d.strings }
                case "FILE_NAME":
                    let p = params
                    if p.count > 0 { s.fileName = p[0].string }
                    if p.count > 1 { s.timeStamp = p[1].string }
                    if p.count > 2 { s.authors = p[2].strings }
                    if p.count > 3 { s.organizations = p[3].strings }
                    if p.count > 4 { s.preprocessor = p[4].string }
                    if p.count > 5 { s.originatingSystem = p[5].string }
                case "FILE_SCHEMA":
                    if let d = params.first { s.schemas = d.strings.map { $0.split(separator: " ").first.map(String.init) ?? $0 } }
                default: break
                }
            }
        }
        // Data section: entity counts, products, units (byte scan).
        var unitsText: String?
        data.withUnsafeBytes { raw in
            guard let b = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let end = raw.count
            var i = 0
            var n = 0
            var counts: [String: Int] = [:]
            var nameBuf = [UInt8]()
            nameBuf.reserveCapacity(64)
            while i < end {
                guard let hash = memchr(b + i, 35, end - i) else { break } // '#'
                var j = UnsafePointer<UInt8>(hash.assumingMemoryBound(to: UInt8.self)) - b + 1
                // instance name
                let digitsStart = j
                while j < end && b[j] >= 48 && b[j] <= 57 { j += 1 }
                guard j > digitsStart else { i = j; continue }
                while j < end && (b[j] == 32 || b[j] == 9 || b[j] == 13 || b[j] == 10) { j += 1 }
                guard j < end && b[j] == 61 else { i = j; continue } // '=' → this is a definition
                j += 1
                while j < end && (b[j] == 32 || b[j] == 9 || b[j] == 13 || b[j] == 10) { j += 1 }
                guard j < end else { break }
                let entityStart = j
                if b[j] == 40 { // complex entity "(A()B())": count each part
                    j += 1
                    var depth = 1
                    var partStart = -1
                    while j < end && depth > 0 {
                        let c = b[j]
                        if c == 39 { j += 1; while j < end && !(b[j] == 39 && (j + 1 >= end || b[j + 1] != 39)) { if b[j] == 39 { j += 1 }; j += 1 } }
                        else if c == 40 {
                            if depth == 1 && partStart >= 0 {
                                nameBuf.removeAll(keepingCapacity: true)
                                for k in partStart..<j where b[k] != 32 && b[k] != 10 && b[k] != 13 { nameBuf.append(ASCII.upper(b[k])) }
                                if !nameBuf.isEmpty && nameBuf.count < 64 { counts[String(decoding: nameBuf, as: UTF8.self), default: 0] += 1 }
                                partStart = -1
                            }
                            depth += 1
                        } else if c == 41 { depth -= 1 }
                        else if depth == 1 && partStart < 0 && ASCII.isLetter(c) { partStart = j }
                        j += 1
                    }
                    if unitsText == nil {
                        let len = min(j - entityStart, 400)
                        let text = String(decoding: UnsafeBufferPointer(start: b + entityStart, count: len), as: UTF8.self).uppercased()
                        if text.contains("LENGTH_UNIT") { unitsText = text }
                    }
                } else {
                    let ns = j
                    while j < end && (ASCII.isLetter(b[j]) || ASCII.isDigit(b[j]) || b[j] == 95) { j += 1 }
                    if j > ns && j - ns < 64 {
                        nameBuf.removeAll(keepingCapacity: true)
                        for k in ns..<j { nameBuf.append(ASCII.upper(b[k])) }
                        let name = String(decoding: nameBuf, as: UTF8.self)
                        counts[name, default: 0] += 1
                        if name == "PRODUCT" && s.products.count < 200 {
                            // PRODUCT('id','name',...)
                            var k = j
                            var depth = 0
                            let stop = min(end, j + 2048)
                            while k < stop && b[k] != 59 { if b[k] == 40 { depth += 1 } else if b[k] == 41 { depth -= 1 }; k += 1 }
                            let text = String(decoding: UnsafeBufferPointer(start: b + j, count: k - j), as: UTF8.self)
                            if let params = STEP.parameters(text), params.count >= 2 {
                                let id = params[0].string ?? "", label = params[1].string ?? ""
                                let shown = label.isEmpty ? id : label
                                if !shown.isEmpty && !s.products.contains(shown) { s.products.append(shown) }
                            }
                        }
                    }
                }
                n += 1
                i = j
                if n & 0x3FFF == 0 && deadline.expired { s.partial = true; break }
            }
            s.entityCounts = counts
            s.totalEntities = n
        }
        if let u = unitsText {
            if u.contains(".MILLI.") && u.contains(".METRE.") { s.units = "mm" }
            else if u.contains(".CENTI.") && u.contains(".METRE.") { s.units = "cm" }
            else if u.contains(".MICRO.") && u.contains(".METRE.") { s.units = "µm" }
            else if u.contains("'INCH'") { s.units = "inch" }
            else if u.contains("'FOOT'") { s.units = "ft" }
            else if u.contains(".METRE.") { s.units = "m" }
        }
        return s
    }

    // MARK: - Part 21 parameter parsing (header only)

    indirect enum Value {
        case string(String), list([Value]), other(String)
        var string: String? { if case .string(let s) = self { return s }; return nil }
        var strings: [String] {
            switch self {
            case .string(let s): return [s]
            case .list(let l): return l.compactMap(\.string)
            case .other: return []
            }
        }
    }

    /// Splits "NAME(params);" statements.
    static func statements(_ text: String) -> [(String, [Value])] {
        var out: [(String, [Value])] = []
        var rest = Substring(text)
        while let paren = rest.firstIndex(of: "(") {
            let name = rest[..<paren].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            // find matching ';' outside strings
            var i = paren
            var inString = false
            var end = rest.endIndex
            while i < rest.endIndex {
                let c = rest[i]
                if c == "'" { inString.toggle() } else if c == ";" && !inString { end = i; break }
                i = rest.index(after: i)
            }
            let body = String(rest[paren..<end])
            if let params = parameters(String(body.dropFirst(0))) { out.append((name, params)) }
            rest = end < rest.endIndex ? rest[rest.index(after: end)...] : ""
        }
        return out
    }

    /// Real headers nest two or three lists; the parser recurses, so the depth must have an end.
    static let maxNesting = 32

    /// Parses "(a,'b',(c,d))" into values. Returns nil on garbage and on absurd nesting.
    static func parameters(_ text: String) -> [Value]? {
        let chars = Array(text)
        var i = 0
        func skip() { while i < chars.count && chars[i].isWhitespace { i += 1 } }
        func parseList(depth: Int) -> [Value]? {
            guard depth < maxNesting, i < chars.count, chars[i] == "(" else { return nil }
            i += 1
            var items: [Value] = []
            while true {
                skip()
                guard i < chars.count else { return items }
                if chars[i] == ")" { i += 1; return items }
                if chars[i] == "," { i += 1; continue }
                if chars[i] == "'" {
                    i += 1
                    var s = ""
                    while i < chars.count {
                        if chars[i] == "'" {
                            if i + 1 < chars.count && chars[i + 1] == "'" { s.append("'"); i += 2; continue }
                            i += 1; break
                        }
                        s.append(chars[i]); i += 1
                    }
                    items.append(.string(decodeString(s)))
                } else if chars[i] == "(" {
                    guard let l = parseList(depth: depth + 1) else { return nil }
                    items.append(.list(l))
                } else {
                    var s = ""
                    var depth = 0
                    while i < chars.count && !((chars[i] == "," || chars[i] == ")") && depth == 0) {
                        if chars[i] == "(" { depth += 1 } else if chars[i] == ")" { depth -= 1 }
                        s.append(chars[i]); i += 1
                    }
                    items.append(.other(s.trimmed))
                }
                if items.count > 10_000 { return items }
            }
        }
        skip()
        // allow leading name: "PRODUCT('a','b')" or "('a','b')"
        while i < chars.count && chars[i] != "(" { i += 1 }
        return parseList(depth: 0)
    }

    /// Part 21 string escapes: \X2\hhhh..\X0\ (UTF-16), \X\hh (ISO 8859-1), \S\c, \\.
    static func decodeString(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""
        let c = Array(s)
        var i = 0
        while i < c.count {
            if c[i] == "\\" && i + 3 < c.count && c[i + 1] == "X" && c[i + 2] == "2" && c[i + 3] == "\\" {
                i += 4
                var hex = ""
                while i < c.count && c[i] != "\\" { hex.append(c[i]); i += 1 }
                var units: [UInt16] = []
                var h = Substring(hex)
                while h.count >= 4 { if let v = UInt16(h.prefix(4), radix: 16) { units.append(v) }; h = h.dropFirst(4) }
                out += String(decoding: units, as: UTF16.self)
                // skip "\X0\"
                if i + 3 < c.count && c[i + 1] == "X" && c[i + 2] == "0" { i += 4 } else { i += 1 }
                continue
            }
            if c[i] == "\\" && i + 4 < c.count && c[i + 1] == "X" && c[i + 2] == "\\" {
                if let v = UInt8(String(c[(i + 3)...(i + 4)]), radix: 16) { out.unicodeScalars.append(Unicode.Scalar(v)) }
                i += 5; continue
            }
            if c[i] == "\\" && i + 3 < c.count && c[i + 1] == "S" && c[i + 2] == "\\" {
                if let a = c[i + 3].asciiValue { out.unicodeScalars.append(Unicode.Scalar(a + 128)) }
                i += 4; continue
            }
            if c[i] == "\\" && i + 1 < c.count && c[i + 1] == "\\" { out.append("\\"); i += 2; continue }
            out.append(c[i]); i += 1
        }
        return out
    }
}
