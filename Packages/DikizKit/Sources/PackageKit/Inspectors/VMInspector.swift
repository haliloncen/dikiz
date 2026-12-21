import CoreGraphics
import Foundation

/// Virtual machines: UTM bundles, VMware .vmwarevm, Parallels .pvm, OVF descriptors and OVA appliances.
enum VMInspector {
    struct Summary {
        var name: String
        var os: String?
        var arch: String?
        var cpus: String?
        var memory: String?
        var backend: String?
    }

    // MARK: UTM

    static func inspectUTM(url: URL) throws -> Inspection {
        guard let config = Plist.dict(at: url.appendingPathComponent("config.plist")) else { throw ParseError.invalid("utm without config.plist") }
        let s = utmSummary(config, fallback: url.deletingPathExtension().lastPathComponent)
        var rep = Report(kind: L("UTM virtual machine"), title: s.name,
                         subtitle: [s.backend, s.arch, s.memory].compactMap { $0 }.joined(separator: " · "))
        var sec = Report.Section(L("Summary"))
        if let b = s.backend { sec.rows.append(.init(L("Backend"), b)) }
        if let a = s.arch { sec.rows.append(.init(L("Architecture"), a)) }
        if let c = s.cpus { sec.rows.append(.init(L("CPU cores"), c)) }
        if let m = s.memory { sec.rows.append(.init(L("Memory"), m)) }
        let system = config["System"] as? [String: Any] ?? [:]
        if let t = system["Target"] as? String { sec.rows.append(.init(L("Machine"), Fmt.clean(t))) }
        if let v = config["ConfigurationVersion"] { sec.rows.append(.init(L("Version"), "config v\(Plist.summary(v))")) }
        if let os = s.os { sec.rows.append(.init(L("Guest OS"), os)) }
        rep.add(sec)
        let info = config["Information"] as? [String: Any] ?? [:]
        if let notes = info["Notes"] as? String, !notes.isEmpty { rep.add(Report.Section(L("Notes"), text: PkgInspector.secretChecked(String(notes.prefix(4000)), name: "notes.txt", language: "plaintext"))) }
        let dataDir = url.appendingPathComponent("Data")
        var drives: [String] = []
        for d in (config["Drive"] as? [[String: Any]] ?? []).prefix(64) {
            let image = d["ImageName"] as? String
            var size = ""
            if let image, !image.contains("/"), let w = try? FileWindow(dataDir.appendingPathComponent(image)) {
                size = "  \(Fmt.bytes(w.size))"
                if let h = try? w.head(32), ByteReader(h).hasPrefix([0x51, 0x46, 0x49, 0xFB]), let virt = try? ByteReader(h).u64be(24) {
                    size += " (\(L("Capacity").lowercased()) \(Fmt.bytes(virt)))"
                }
            }
            let parts = [d["ImageType"] as? String, d["Interface"] as? String, (d["ReadOnly"] as? Bool) == true ? "read-only" : nil].compactMap { $0 }
            drives.append("\(image.map { Fmt.clean($0) } ?? "(\(L("empty")))")  \(parts.joined(separator: " · "))\(size)")
        }
        rep.add(Report.Section(L("Drives"), items: drives))
        let nets = (config["Network"] as? [[String: Any]] ?? []).map { n in
            [n["Mode"] as? String, n["Hardware"] as? String].compactMap { $0 }.map { Fmt.clean($0) }.joined(separator: " · ")
        }
        rep.add(Report.Section(L("Network"), items: nets))
        let displays = (config["Display"] as? [[String: Any]] ?? []).compactMap { $0["Hardware"] as? String }.map { Fmt.clean($0) }
        rep.add(Report.Section(L("Display"), items: displays))
        let shot = Images.decode(url: url.appendingPathComponent("screenshot.png"), maxPixel: 1600)
        return Inspection(report: rep, hero: shot)
    }

    static func utmSummary(_ config: [String: Any], fallback: String) -> Summary {
        let info = config["Information"] as? [String: Any] ?? [:]
        let system = config["System"] as? [String: Any] ?? [:]
        var s = Summary(name: Fmt.clean((info["Name"] as? String) ?? fallback))
        s.backend = (config["Backend"] as? String).map { $0 == "Apple" ? "Apple Virtualization" : Fmt.clean($0) }
        s.arch = (system["Architecture"] as? String).map { Fmt.clean($0) }
        if let c = system["CPUCount"] as? NSNumber { s.cpus = c.intValue == 0 ? "default" : c.stringValue }
        if let m = system["MemorySize"] as? NSNumber { s.memory = Fmt.bytes(satMul(m.uint64Value, 1 << 20)) }
        if let boot = system["Boot"] as? [String: Any], let os = boot["OperatingSystem"] as? String { s.os = Fmt.clean(os) }
        if s.os == nil, let icon = info["Icon"] as? String, (info["IconCustom"] as? Bool) != true { s.os = Fmt.clean(icon) }
        return s
    }

    // MARK: VMware

    static func inspectVMware(url: URL) throws -> Inspection {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
        guard let vmx = files.first(where: { $0.lowercased().hasSuffix(".vmx") }) else { throw ParseError.invalid("vmwarevm without .vmx") }
        let text = String(decoding: try FileWindow(url.appendingPathComponent(vmx)).head(1024 * 1024), as: UTF8.self)
        var kv: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline).prefix(5000) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let k = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
            kv[k] = v
        }
        let s = vmxSummary(kv, fallback: url.deletingPathExtension().lastPathComponent)
        var rep = Report(kind: L("VMware virtual machine"), title: s.name, subtitle: [s.os, s.memory].compactMap { $0 }.joined(separator: " · "))
        var sec = Report.Section(L("Summary"))
        if let os = s.os { sec.rows.append(.init(L("Guest OS"), os)) }
        if let c = s.cpus { sec.rows.append(.init(L("CPU cores"), c)) }
        if let m = s.memory { sec.rows.append(.init(L("Memory"), m)) }
        if let hw = kv["virtualhw.version"] { sec.rows.append(.init(L("Hardware"), "v\(Fmt.clean(hw))")) }
        if let fw = kv["firmware"] { sec.rows.append(.init(L("Firmware"), Fmt.clean(fw))) }
        rep.add(sec)
        let disks = kv.keys.filter { $0.hasSuffix(".filename") && ($0.hasPrefix("scsi") || $0.hasPrefix("sata") || $0.hasPrefix("nvme") || $0.hasPrefix("ide")) }
            .sorted().map { "\($0.dropLast(".filename".count)): \(Fmt.clean(kv[$0]!))" }
        rep.add(Report.Section(L("Disks"), items: disks))
        let nets = kv.keys.filter { $0.hasPrefix("ethernet") && $0.hasSuffix(".connectiontype") }.sorted().map { "\($0.dropLast(".connectiontype".count)): \(Fmt.clean(kv[$0]!))" }
        rep.add(Report.Section(L("Network"), items: nets))
        rep.add(Report.Section(L("Files"), items: files.prefix(100).map { Fmt.clean($0) }))
        return Inspection(report: rep)
    }

    static func vmxSummary(_ kv: [String: String], fallback: String) -> Summary {
        var s = Summary(name: Fmt.clean(kv["displayname"] ?? fallback))
        s.os = kv["guestos"].map { Fmt.clean($0) }
        s.cpus = kv["numvcpus"].map { Fmt.clean($0) }
        if let m = kv["memsize"], let mb = UInt64(m) { s.memory = Fmt.bytes(satMul(mb, 1 << 20)) }
        return s
    }

    // MARK: Parallels

    static func inspectParallels(url: URL) throws -> Inspection {
        let root = try XMLNode.parse(try FileWindow(url.appendingPathComponent("config.pvs")).head(8 * 1024 * 1024))
        let s = pvsSummary(root, fallback: url.deletingPathExtension().lastPathComponent)
        var rep = Report(kind: L("Parallels virtual machine"), title: s.name, subtitle: [s.cpus.map { "\($0) CPU" }, s.memory].compactMap { $0 }.joined(separator: " · "))
        var sec = Report.Section(L("Summary"))
        if let c = s.cpus { sec.rows.append(.init(L("CPU cores"), c)) }
        if let m = s.memory { sec.rows.append(.init(L("Memory"), m)) }
        if let os = s.os { sec.rows.append(.init(L("Guest OS"), os)) }
        rep.add(sec)
        let disks = root.descendants("Hdd").map { h -> String in
            let size = h.value("Size").flatMap(UInt64.init).map { "  \(Fmt.bytes(satMul($0, 1 << 20)))" } ?? ""
            return Fmt.clean(h.value("SystemName") ?? h.value("UserFriendlyName") ?? "disk") + size
        }
        rep.add(Report.Section(L("Disks"), items: disks))
        return Inspection(report: rep)
    }

    static func pvsSummary(_ root: XMLNode, fallback: String) -> Summary {
        var s = Summary(name: Fmt.clean(root.first("VmName")?.trimmedText ?? fallback))
        let hw = root.first("Hardware")
        s.cpus = hw?.child("Cpu")?.value("Number")
        if let ram = hw?.child("Memory")?.value("RAM"), let mb = UInt64(ram) { s.memory = Fmt.bytes(satMul(mb, 1 << 20)) }
        if let osType = root.first("OsType")?.trimmedText {
            s.os = "OsType \(Fmt.clean(osType, max: 16))"     // Parallels' numeric codes are not documented
        }
        return s
    }

    // MARK: OVF / OVA

    static func inspectOVF(url: URL) throws -> Inspection {
        let data = try FileWindow(url).head(16 * 1024 * 1024)
        return try ovfInspection(data, title: url.lastPathComponent, kind: L("Virtual machine description (OVF)"), extra: nil)
    }

    static func inspectOVA(url: URL) throws -> Inspection {
        let (data, tar) = try ovaDescriptor(url)
        let files = Report.Section(L("Files"), items: tar.entries.map { "\(Fmt.clean($0.name))  \(Fmt.bytes($0.size))" })
        var i = try ovfInspection(data, title: url.lastPathComponent, kind: L("Virtual appliance (OVA)"), extra: files)
        if let p = tar.problem { i.report.partial(p.sentence, detail: p.description) }
        return i
    }

    /// The .ovf comes first in an appliance, so it is usable even when a later entry is cut off.
    static func ovaDescriptor(_ url: URL) throws -> (Data, Tar.Listing) {
        let w = try FileWindow(url)
        let tar = try Tar.list(w, maxEntries: 1000)
        guard let ovf = tar.entries.first(where: { $0.name.lowercased().hasSuffix(".ovf") }), ovf.size <= 16 * 1024 * 1024 else {
            throw tar.problem ?? ParseError.invalid("ova without .ovf")
        }
        return (try w.read(at: ovf.offset, count: Int(ovf.size)), tar)
    }

    static func ovfSummary(_ root: XMLNode, fallback: String) -> Summary {
        let vs = root.first("VirtualSystem")
        var s = Summary(name: Fmt.clean(vs?.value("Name") ?? vs?.attr("id") ?? fallback))
        s.os = root.first("OperatingSystemSection")?.value("Description").map { Fmt.clean($0) }
        for item in root.descendants("Item") + root.descendants("StorageItem") {
            let type = item.value("ResourceType")
            let qty = item.value("VirtualQuantity")
            if type == "3" { s.cpus = qty }
            if type == "4", let q = qty, let n = UInt64(q) {
                let unit = item.value("AllocationUnits") ?? "byte * 2^20"
                s.memory = Fmt.bytes(satMul(n, allocationMultiplier(unit)))
            }
        }
        return s
    }

    static func allocationMultiplier(_ unit: String) -> UInt64 {
        let u = unit.replacingOccurrences(of: " ", with: "").lowercased()
        if let r = u.range(of: "2^"), let e = Int(u[r.upperBound...].prefix { $0.isNumber }), e >= 0, e < 60 { return 1 << UInt64(e) }
        if u.hasPrefix("gigabyte") || u == "gb" { return 1 << 30 }
        if u.hasPrefix("kilobyte") || u == "kb" { return 1 << 10 }
        if u.hasPrefix("byte") { return 1 }
        return 1 << 20
    }

    static func ovfInspection(_ data: Data, title: String, kind: String, extra: Report.Section?) throws -> Inspection {
        let root = try XMLNode.parse(data)
        guard root.localName == "Envelope" else { throw ParseError.invalid("not an OVF envelope") }
        let s = ovfSummary(root, fallback: title)
        var rep = Report(kind: kind, title: s.name, subtitle: [s.os, s.cpus.map { "\($0) CPU" }, s.memory].compactMap { $0 }.joined(separator: " · "))
        var sec = Report.Section(L("Summary"))
        if let os = s.os { sec.rows.append(.init(L("Guest OS"), os)) }
        if let c = s.cpus { sec.rows.append(.init(L("CPU cores"), c)) }
        if let m = s.memory { sec.rows.append(.init(L("Memory"), m)) }
        if let product = root.first("ProductSection") {
            let p = [product.value("Product"), product.value("Version"), product.value("Vendor")].compactMap { $0 }.map { Fmt.clean($0) }
            if !p.isEmpty { sec.rows.append(.init(L("Product"), p.joined(separator: " · "))) }
        }
        rep.add(sec)
        let disks = root.descendants("Disk").map { d -> String in
            let cap = d.attr("capacity").flatMap(UInt64.init).map { Fmt.bytes(satMul($0, allocationMultiplier(d.attr("capacityAllocationUnits") ?? "byte"))) } ?? "?"
            return "\(Fmt.clean(d.attr("diskId") ?? "disk"))  \(cap)  \(Fmt.clean(d.attr("fileRef") ?? ""))"
        }
        rep.add(Report.Section(L("Disks"), items: disks))
        let hw = (root.descendants("Item") + root.descendants("EthernetPortItem")).compactMap { $0.value("ElementName").map { Fmt.clean($0) } }
        rep.add(Report.Section(L("Hardware"), items: hw))
        let refs = root.descendants("File").map { f in "\(Fmt.clean(f.attr("href") ?? "?"))  \(f.attr("size").flatMap(UInt64.init).map { Fmt.bytes($0) } ?? "")" }
        rep.add(Report.Section(L("Disk files"), items: refs))
        if let extra { rep.add(extra) }
        return Inspection(report: rep)
    }

    /// Thumbnail facts for a VM path (file or bundle) without building a whole report.
    static func summary(for url: URL, ext: String) -> (Summary, CGImage?)? {
        switch ext {
        case "utm":
            guard let c = Plist.dict(at: url.appendingPathComponent("config.plist")) else { return nil }
            return (utmSummary(c, fallback: url.deletingPathExtension().lastPathComponent),
                    Images.decode(url: url.appendingPathComponent("screenshot.png"), maxPixel: 512))
        case "vmwarevm":
            guard let i = try? inspectVMware(url: url) else { return nil }
            return (Summary(name: i.report.title, os: i.report.sections.first?.rows.first { $0.key == L("Guest OS") }?.value,
                            cpus: i.report.sections.first?.rows.first { $0.key == L("CPU cores") }?.value,
                            memory: i.report.sections.first?.rows.first { $0.key == L("Memory") }?.value), nil)
        case "pvm":
            guard let d = try? FileWindow(url.appendingPathComponent("config.pvs")).head(8 * 1024 * 1024), let x = try? XMLNode.parse(d) else { return nil }
            return (pvsSummary(x, fallback: url.deletingPathExtension().lastPathComponent), nil)
        case "ovf":
            guard let d = try? FileWindow(url).head(16 * 1024 * 1024), let x = try? XMLNode.parse(d) else { return nil }
            return (ovfSummary(x, fallback: url.lastPathComponent), nil)
        case "ova":
            guard let (d, _) = try? ovaDescriptor(url), let x = try? XMLNode.parse(d) else { return nil }
            return (ovfSummary(x, fallback: url.lastPathComponent), nil)
        default: return nil
        }
    }
}

/// ustar / GNU / pax tar headers (listing only).
enum Tar {
    struct Entry { var name: String; var size: UInt64; var offset: UInt64 }

    static func sniff(_ head: Data) -> Bool {
        head.count >= 262 && head.subdata(in: (head.startIndex + 257)..<(head.startIndex + 262)) == Data("ustar".utf8)
    }

    /// Entries in file order. `problem` says why the list stops early; nothing is thrown once an
    /// entry has been read. The last entry may reach past the end of the file.
    struct Listing { var entries: [Entry] = []; var problem: ParseError? }

    static func list(_ w: FileWindow, maxEntries: Int) throws -> Listing {
        var out = Listing()
        do {
            try walk(w, maxEntries: maxEntries, into: &out)
        } catch let e as ParseError where !out.entries.isEmpty {
            out.problem = e
        }
        return out
    }

    private static func walk(_ w: FileWindow, maxEntries: Int, into out: inout Listing) throws {
        var p: UInt64 = 0
        var longName: String?
        var pax: [String: String] = [:]
        let deadline = Deadline(seconds: Caps.parseSeconds)
        while p + 512 <= w.size {
            guard out.entries.count < maxEntries, !deadline.expired else { throw ParseError.tooLarge("tar entries") }
            let h = try w.read(at: p, count: 512)
            if h.allSatisfy({ $0 == 0 }) { return }
            let r = ByteReader(h)
            var name = try r.fixedString(0, 100)
            let type = try r.u8(156)
            var size = try number(r, 124, 12)
            let isHeader = [UInt8(ascii: "L"), UInt8(ascii: "K"), UInt8(ascii: "x"), UInt8(ascii: "g")].contains(type)
            if !isHeader, let s = pax["size"].flatMap({ UInt64($0) }) { size = s }       // more than the octal field can hold
            let prefix = try r.fixedString(345, 155)
            if !prefix.isEmpty && Tar.sniff(h) { name = prefix + "/" + name }
            let dataStart = p + 512
            let fits = size <= w.size - min(dataStart, w.size)
            if isHeader {
                guard fits else { throw ParseError.truncated }
                if size < 64 * 1024 {
                    let d = try w.read(at: dataStart, count: Int(size))
                    if type == UInt8(ascii: "L") { longName = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self) }
                    if type == UInt8(ascii: "x") { pax = paxRecords(d) }
                }
            } else {
                if let ln = longName ?? pax["path"] { name = ln }
                longName = nil
                pax = [:]
                if type == 0 || type == UInt8(ascii: "0") { out.entries.append(Entry(name: name, size: size, offset: dataStart)) }
                guard fits else { throw ParseError.truncated }
            }
            p = dataStart + (size + 511) / 512 * 512
        }
    }

    /// Octal text, or GNU base-256 (high bit of the first byte set) for 8 GiB and more.
    static func number(_ r: ByteReader, _ o: Int, _ n: Int) throws -> UInt64 {
        let d = try r.bytes(o, n)
        if let first = d.first, first & 0x80 != 0 {
            guard first & 0x40 == 0 else { throw ParseError.invalid("tar size") }        // negative
            var v = UInt64(first & 0x3F)
            for b in d.dropFirst() {
                guard v < 1 << 55 else { throw ParseError.invalid("tar size") }
                v = v << 8 | UInt64(b)
            }
            return v
        }
        guard let v = UInt64(try r.fixedString(o, n).trimmingCharacters(in: CharacterSet(charactersIn: " \0")), radix: 8) else { throw ParseError.invalid("tar size") }
        return v
    }

    /// pax extended header: "<length> <key>=<value>\n" records.
    static func paxRecords(_ d: Data) -> [String: String] {
        var out: [String: String] = [:]
        var rest = d[...]
        while let space = rest.firstIndex(of: 0x20), let len = Int(String(decoding: rest[rest.startIndex..<space], as: UTF8.self)),
              len > space - rest.startIndex + 1, len <= rest.count {
            let record = rest[(space + 1)..<(rest.startIndex + len)]
            if let eq = record.firstIndex(of: 0x3D) {
                out[String(decoding: record[record.startIndex..<eq], as: UTF8.self)] = String(decoding: record[(eq + 1)...].prefix { $0 != 0x0A }, as: UTF8.self)
            }
            rest = rest[(rest.startIndex + len)...]
        }
        return out
    }
}
