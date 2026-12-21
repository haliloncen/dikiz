import Foundation

/// WebAssembly binary: a core module or a component (WASI 0.2 and later). Sections, imports,
/// exports, producers. Never instantiated. One section we cannot read does not hide the others.
struct WasmModule: Equatable {
    /// Component layer: same header and custom sections, its own section ids.
    var isComponent = false
    var coreModules = 0
    var nestedComponents = 0
    /// Sections that could not be read completely ("import: invalid: import kind").
    var problems: [String] = []
    /// The file ends inside a section, or time ran out.
    var truncated = false
    var version: UInt32 = 0
    var sections: [String] = []
    var imports: [String] = []
    var exports: [String] = []
    var typeCount = 0
    var importedFunctions = 0
    var definedFunctions = 0
    var tables = 0
    var memories: [String] = []
    var globals = 0
    var dataSegments = 0
    var elementSegments = 0
    var startFunction: UInt64?
    var customSections: [String] = []
    var producers: [Report.Row] = []
    var features: [String] = []
    var moduleName: String?

    static func sniff(_ head: Data) -> Bool { ByteReader(head).hasPrefix([0x00, 0x61, 0x73, 0x6D]) }

    static let sectionNames = [1: "type", 2: "import", 3: "function", 4: "table", 5: "memory", 6: "global",
                               7: "export", 8: "start", 9: "element", 10: "code", 11: "data", 12: "datacount", 13: "tag"]
    static let componentSectionNames = [1: "core module", 2: "core instance", 3: "core type", 4: "component", 5: "instance", 6: "alias",
                                        7: "type", 8: "canonical function", 9: "start", 10: "import", 11: "export", 12: "value"]
    static let kinds = [0: "func", 1: "table", 2: "memory", 3: "global", 4: "tag"]

    static func parse(_ d: Data) throws -> WasmModule {
        let r = ByteReader(d)
        guard sniff(d) else { throw ParseError.invalid("wasm magic") }
        var m = WasmModule()
        m.version = UInt32(try r.u16le(4))
        m.isComponent = try r.u16le(6) == 1            // "layer": 0 core module, 1 component
        var p = 8
        let deadline = Deadline(seconds: Caps.parseSeconds)
        while p < d.count {
            guard m.sections.count < 10_000, !deadline.expired, let id = (try? r.u8(p)).map(Int.init),
                  let (size, n) = try? LEB128.unsigned(r, p + 1) else { m.truncated = true; break }
            let start = p + 1 + n
            let end = start + min(Int(clamping: size), max(0, d.count - start))
            let s = Section(r: r, p: start, end: end)
            do {
                if id == 0 {
                    let name = try s.name()
                    m.customSections.append(Fmt.clean(name, max: 80))
                    try m.parseCustom(name, s)
                } else if m.isComponent {
                    try m.parseComponentSection(id, s)
                } else {
                    try m.parseSection(id, s)
                }
            } catch {
                m.problems.append("\(m.sectionName(id)): \(error)")
            }
            let label = id == 0 ? "custom “\(m.customSections.last ?? "")”" : m.sectionName(id)
            m.sections.append("\(label)  \(Fmt.bytes(end - start))")
            if size > UInt64(end - start) { m.truncated = true; break }
            p = end
        }
        return m
    }

    func sectionName(_ id: Int) -> String {
        id == 0 ? "custom" : (isComponent ? Self.componentSectionNames : Self.sectionNames)[id] ?? "id \(id)"
    }

    private mutating func parseSection(_ id: Int, _ s: Section) throws {
        switch id {
        case 1: typeCount = Int(try s.count())
        case 2: try parseImports(s)
        case 3: definedFunctions = Int(try s.count())
        case 4: tables += Int(try s.count())
        case 5:
            let count = try s.count()
            for _ in 0..<min(count, 100) { memories.append(try s.limits(pages: true)) }
        case 6: globals += Int(try s.count())
        case 7: try parseExports(s)
        case 8: startFunction = try s.uleb()
        case 9: elementSegments = Int(try s.count())
        case 11: dataSegments = Int(try s.count())
        default: break
        }
    }

    // MARK: Components (section layout of the WebAssembly component model binary format)

    private mutating func parseComponentSection(_ id: Int, _ s: Section) throws {
        switch id {
        case 1: coreModules += 1
        case 4: nestedComponents += 1
        case 10:
            for _ in 0..<min(try s.count(), 100_000) {
                let name = try s.externalName()
                imports.append("\(Fmt.clean(name, max: 160))  (\(try s.externalType()))")
            }
        case 11:
            for _ in 0..<min(try s.count(), 100_000) {
                let name = try s.externalName()
                let sort = Int(try s.byte())
                if sort == 0 { _ = try s.byte() }                  // core:sort
                _ = try s.uleb()                                   // index
                exports.append("\(Fmt.clean(name, max: 160))  (\(Section.sorts[sort] ?? "?"))")
                if try s.byte() != 0 { _ = try s.externalType() }  // optional type ascription
            }
        default: break
        }
    }

    /// Cursor inside one section.
    final class Section {
        let r: ByteReader
        var p: Int
        let end: Int
        init(r: ByteReader, p: Int, end: Int) { self.r = r; self.p = p; self.end = end }
        func uleb() throws -> UInt64 {
            guard p < end else { throw ParseError.truncated }
            let (v, n) = try LEB128.unsigned(r, p)
            p += n
            return v
        }
        func count() throws -> UInt64 {
            let c = try uleb()
            guard c <= UInt64(max(0, end - p)) * 8 + 8 else { throw ParseError.invalid("count") }
            return c
        }
        func byte() throws -> UInt8 {
            guard p < end else { throw ParseError.truncated }
            defer { p += 1 }
            return try r.u8(p)
        }
        func name() throws -> String {
            let len = Int(clamping: try uleb())
            guard len <= max(0, end - p) else { throw ParseError.truncated }
            defer { p += len }
            return String(decoding: try r.bytes(p, len), as: UTF8.self)
        }
        func limits(pages: Bool) throws -> String {
            let flags = try byte()
            let min = try uleb()
            let max = flags & 1 != 0 ? try uleb() : nil
            if flags & 8 != 0 { _ = try uleb() }            // custom page size
            let unit: (UInt64) -> String = { pages ? "\($0) × 64 KB (\(Fmt.bytes($0 &* 65_536)))" : "\($0)" }
            var s = "min \(unit(min))"
            if let max { s += ", max \(unit(max))" }
            if flags & 2 != 0 { s += ", shared" }
            if flags & 4 != 0 { s += ", 64-bit" }
            return s
        }
        /// Value or reference type; `(ref null? heaptype)` has a second part.
        func valueType() throws { if [0x63, 0x64].contains(try byte()) { _ = try uleb() } }

        static let sorts = [0: "core module", 1: "func", 2: "value", 3: "type", 4: "component", 5: "instance"]
        func externalName() throws -> String {
            _ = try byte()                                  // name form: plain or versioned
            return try name()
        }
        func externalType() throws -> String {
            let sort = Int(try byte())
            switch sort {
            case 0: _ = try byte(); _ = try uleb()          // core module: 0x11, type index
            case 1, 4, 5: _ = try uleb()
            case 2, 3: if try byte() == 0 || sort == 2 { _ = try uleb() }       // bound: equal to an index, or a type / any resource
            default: throw ParseError.invalid("extern kind \(sort)")
            }
            return Self.sorts[sort]!
        }
    }

    mutating func parseImports(_ s: Section) throws {
        let count = try s.count()
        for _ in 0..<min(count, 100_000) {
            let module = try s.name(), field = try s.name()
            let kind = Int(try s.byte())
            switch kind {
            case 0: _ = try s.uleb(); importedFunctions += 1
            case 1: try s.valueType(); _ = try s.limits(pages: false); tables += 1
            case 2: memories.append(try s.limits(pages: true) + " (\(L("imported")))")
            case 3: try s.valueType(); _ = try s.byte(); globals += 1
            case 4: _ = try s.byte(); _ = try s.uleb()
            default: throw ParseError.invalid("import kind \(kind)")
            }
            imports.append("\(Fmt.clean(module, max: 80)).\(Fmt.clean(field, max: 120))  (\(Self.kinds[kind] ?? "?"))")
        }
    }

    mutating func parseExports(_ s: Section) throws {
        let count = try s.count()
        for _ in 0..<min(count, 100_000) {
            let name = try s.name()
            let kind = Int(try s.byte())
            _ = try s.uleb()
            exports.append("\(Fmt.clean(name, max: 120))  (\(Self.kinds[kind] ?? "?"))")
        }
    }

    mutating func parseCustom(_ name: String, _ s: Section) throws {
        switch name {
        case "producers":
            let fields = try s.count()
            for _ in 0..<min(fields, 32) {
                let field = try s.name()
                let values = try s.count()
                var parts: [String] = []
                for _ in 0..<min(values, 32) {
                    let n = try s.name(), v = try s.name()
                    parts.append(v.isEmpty ? n : "\(n) \(v)")
                }
                producers.append(.init(Fmt.clean(field, max: 40), Fmt.clean(parts.joined(separator: ", "))))
            }
        case "target_features":
            let count = try s.count()
            for _ in 0..<min(count, 128) {
                let prefix = try s.byte()
                features.append("\(Character(UnicodeScalar(prefix)))\(Fmt.clean(try s.name(), max: 60))")
            }
        case "component-name":
            if try s.byte() == 0 { _ = try s.uleb(); moduleName = Fmt.clean(try s.name(), max: 120) }
        case "name":
            while s.p < s.end {
                let sub = try s.byte()
                let size = Int(clamping: try s.uleb())
                if sub == 0 { moduleName = Fmt.clean(try s.name(), max: 120) }
                else {
                    guard size <= max(0, s.end - s.p) else { throw ParseError.truncated }
                    s.p += size
                }
            }
        default: break
        }
    }

    /// Short facts for the thumbnail card.
    var facts: [String] {
        (isComponent ? ["\(coreModules) core module"] : ["\(definedFunctions) func"]) + ["\(imports.count) import", "\(exports.count) export"] + exports.prefix(6)
    }

    func report(fileName: String, size: UInt64, loaded: UInt64) -> Report {
        var rep = Report(kind: isComponent ? L("WebAssembly component") : L("WebAssembly module"), title: moduleName ?? fileName,
                         // l10n-scan: off (a format name and version)
                         subtitle: "wasm v\(version) · \(Fmt.bytes(size))")
                         // l10n-scan: on
        var s = Report.Section(L("Summary"))
        if isComponent {
            s.rows = [.init(L("Core modules"), "\(coreModules)"), .init(L("Components"), "\(nestedComponents)"),
                      .init(L("Imports"), "\(imports.count)"), .init(L("Exports"), "\(exports.count)")]
        } else {
            s.rows = [.init(L("Functions"), "\(definedFunctions) + \(importedFunctions) \(L("imported"))"),
                      .init(L("Imports"), "\(imports.count)"), .init(L("Exports"), "\(exports.count)"),
                      .init(L("Types"), "\(typeCount)"), .init(L("Tables"), "\(tables)"), .init(L("Globals"), "\(globals)"),
                      .init(L("Data segments"), "\(dataSegments)")]
        }
        if loaded < size { rep.partial(L("The file is very large; only its beginning was read.")) } else if truncated { rep.partial(ParseError.truncated.sentence) }
        for p in problems { rep.partial(L("A section could not be read."), detail: p) }
        for m in memories { s.rows.append(.init(L("Memory"), m)) }
        if let startFunction { s.rows.append(.init(L("Start function"), "#\(startFunction)")) }
        s.rows.append(.init(L("File size"), Fmt.bytesExact(size)))
        rep.add(s)
        let imp = cappedList(imports), exp = cappedList(exports)
        rep.add(Report.Section(L("Imports"), items: imp.items, moreItems: imp.more))
        rep.add(Report.Section(L("Exports"), items: exp.items, moreItems: exp.more))
        rep.add(Report.Section(L("Producers"), rows: producers))
        rep.add(Report.Section(L("Target features"), items: features))
        rep.add(Report.Section(L("Sections"), items: Array(sections.prefix(200)), moreItems: max(0, sections.count - 200)))
        return rep
    }
}
