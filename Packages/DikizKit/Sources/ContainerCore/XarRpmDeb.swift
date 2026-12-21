import Compression
import Foundation
import SecretSniff
import Security

/// Key/value card shown above or beside the tree (manifest, control file, signature ...).
public struct SummaryCard: Sendable, Equatable {
    public var title: String
    public var rows: [Row]
    public struct Row: Sendable, Equatable {
        public let key: String
        public let value: String
        public init(_ key: String, _ value: String) { self.key = key; self.value = value }
    }
    public init(title: String, rows: [Row]) { self.title = title; self.rows = rows }

    /// Title and values through `TextMasking.label` (a description or a homepage URL with a
    /// password or a token in it); the keys are the app's own labels.
    public func masked() -> SummaryCard {
        SummaryCard(title: TextMasking.label(title), rows: rows.map { Row($0.key, TextMasking.label($0.value)) })
    }
}

// MARK: - xar (xip, xar; flat pkg belongs to PackageKit)

/// Own xar reader: header, zlib TOC (XML, no DTD/entities), heap. Never uses the deprecated libxar.
final class XarReader {
    struct File {
        var path: String
        var type: String
        var offset: UInt64?
        var length: UInt64?
        var size: UInt64?
        var encoding: String?
        var mtime: Date?
        var mode: UInt32?
        var link: String?
        var parent: Int?        // index in `files`; always smaller than the child's own index
    }

    let src: RandomAccessSource
    private(set) var files: [File] = []
    private(set) var heapStart: UInt64 = 0
    private(set) var creationTime: String?
    private(set) var checksumStyle: String?
    private(set) var certificates: [Data] = []
    private(set) var signatureStyles: [String] = []
    /// The table of contents was not read to its end (time, number of files, length of the paths).
    private(set) var isPartial = false

    init(_ src: RandomAccessSource, deadline: Date? = nil) throws {
        self.src = src
        let h = try src.readUpTo(at: 0, count: 28)
        guard h.count >= 28, h.hasPrefixBytes(Array("xar!".utf8)) else { throw ContainerError.unsupported("not a xar archive") }
        let headerSize = UInt64(h.be16(4))
        let tocCompressed = h.be64(8)
        let tocSize = h.be64(16)
        guard headerSize >= 28, tocCompressed > 2, tocCompressed <= 64 << 20, tocSize <= 64 << 20, tocSize > 0 else {
            throw ContainerError.corrupt("xar header")
        }
        heapStart = headerSize + tocCompressed
        let z = try src.read(at: headerSize, count: Int(tocCompressed))
        // zlib wrapper: 2-byte header, raw DEFLATE, Adler-32.
        let deflated = z.dropFirst(2)
        var toc = Data(count: Int(tocSize))
        let n = toc.withUnsafeMutableBytes { dst in
            deflated.withUnsafeBytes { s in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, Int(tocSize),
                                          s.bindMemory(to: UInt8.self).baseAddress!, deflated.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { throw ContainerError.corrupt("xar toc") }
        toc = toc.prefix(n)
        let parser = TOCParser(deadline: deadline)
        let xml = XMLParser(data: toc)
        xml.shouldResolveExternalEntities = false
        xml.delegate = parser
        guard xml.parse() || !parser.files.isEmpty else { throw ContainerError.corrupt("xar toc xml") }
        files = parser.files
        isPartial = parser.stopped
        // Each path repeats its parents' names: a few long folder names could fill the memory.
        var pathBytes = 0
        for i in files.indices {
            if let p = files[i].parent { files[i].path = files[p].path + "/" + files[i].path }
            pathBytes += files[i].path.utf8.count
            if pathBytes > ArchiveLimits.listingNameBytes { files.removeSubrange((i + 1)...); isPartial = true; break }
        }
        creationTime = parser.creationTime
        checksumStyle = parser.checksumStyle
        certificates = parser.certificates.compactMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        signatureStyles = parser.signatureStyles
    }

    func data(of f: File, limit: Int, deadline: Date? = nil) throws -> EntryData {
        guard let off = f.offset, let len = f.length else { return EntryData(data: Data(), complete: true) }
        let size = f.size ?? len
        let start = heapStart &+ off
        guard start >= heapStart, start <= src.size, len <= src.size - start else { throw ContainerError.truncated }
        let raw = SourceStream(SubrangeSource(src, offset: start, length: len), deadline: deadline)
        let enc = (f.encoding ?? "application/octet-stream").lowercased()
        let stream: ByteStream
        if enc.contains("gzip") || enc.contains("zlib") {
            // xar's "application/x-gzip" is a zlib stream: skip the 2-byte header.
            let head = try raw.read(max: 2)
            guard head.count == 2 else { throw ContainerError.truncated }
            stream = CompressionDecoder(raw, algorithm: COMPRESSION_ZLIB, restartMagic: nil, deadline: deadline)
        } else if enc.contains("bzip2") {
            stream = try Codec.bzip2.decoder(over: raw, deadline: deadline)
        } else if enc.contains("xz") || enc.contains("lzma") {
            stream = try Codec.xz.decoder(over: raw, deadline: deadline)
        } else {
            stream = raw
        }
        let d = try StreamReader(stream).readAll(max: limit)
        return EntryData(data: d, complete: UInt64(d.count) >= size)
    }

    /// Signer names from the TOC's X.509 certificates (leaf first).
    var signers: [String] {
        certificates.compactMap { der in
            SecCertificateCreateWithData(nil, der as CFData).flatMap { SecCertificateCopySubjectSummary($0) as String? }
        }
    }

    private final class TOCParser: NSObject, XMLParserDelegate {
        var files: [File] = []
        var creationTime: String?
        var checksumStyle: String?
        var certificates: [String] = []
        var signatureStyles: [String] = []
        var stopped = false
        private let deadline: Date?
        private var elements = 0
        private var encodedName = false
        private var stack: [String] = []
        private let iso = ISO8601DateFormatter()
        private var open: [Int] = []          // indices of the <file> elements we are inside
        private var text = ""
        private var inData = false

        init(deadline: Date?) { self.deadline = deadline }

        private func stop(_ parser: XMLParser) { stopped = true; parser.abortParsing() }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            elements += 1
            if elements % 256 == 0, let deadline, Date() >= deadline { return stop(parser) }
            stack.append(name)
            text = ""
            switch name {
            case "file":
                if files.count >= ArchiveLimits.maxListedEntries { return stop(parser) }
                files.append(File(path: "", type: "file", parent: open.last))
                open.append(files.count - 1)
            case "name": encodedName = attributes["enctype"] == "base64"      // non-ASCII names
            case "data": inData = true
            case "encoding": if inData, let i = open.last { files[i].encoding = attributes["style"] }
            case "checksum": if stack.count >= 2 && stack[stack.count - 2] == "toc" { checksumStyle = attributes["style"] }
            case "signature", "x-signature": signatureStyles.append(attributes["style"] ?? name)
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if text.utf8.count < 1 << 20 { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if stopped { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let parent = stack.count >= 2 ? stack[stack.count - 2] : ""
            if let i = open.last {
                switch (name, parent) {
                case ("name", "file"):
                    let decoded = encodedName ? Data(base64Encoded: value, options: .ignoreUnknownCharacters) : nil
                    files[i].path = decoded.map { String(decoding: $0, as: UTF8.self) } ?? value
                case ("link", "file"): files[i].link = value
                case ("type", "file"): files[i].type = value
                case ("mode", "file"): files[i].mode = UInt32(value, radix: 8)
                case ("mtime", "file"): files[i].mtime = iso.date(from: value)
                case ("offset", "data"): files[i].offset = UInt64(value)
                case ("length", "data"): files[i].length = UInt64(value)
                case ("size", "data"): files[i].size = UInt64(value)
                default: break
                }
            }
            switch name {
            case "file":
                open.removeLast()
            case "data": inData = false
            case "creation-time": if parent == "toc" { creationTime = value }
            case "X509Certificate": if certificates.count < 8 { certificates.append(value) }
            default: break
            }
            stack.removeLast()
            text = ""
        }
    }

    /// "application/x-gzip" → "gzip", "application/octet-stream" → "stored".
    private static func methodName(_ style: String) -> String {
        let s = style.replacingOccurrences(of: "application/", with: "")
        return s == "octet-stream" ? "stored" : s.hasPrefix("x-") ? String(s.dropFirst(2)) : s
    }

    /// Items in TOC order.
    func listing() -> ArchiveListing {
        var l = ArchiveListing()
        for (i, f) in files.enumerated() {
            let kind: ArchiveItem.Kind = f.type == "directory" ? .directory : f.type == "symlink" ? .symlink : f.type == "hardlink" ? .hardlink : .file
            l.items.append(ArchiveItem(index: i, path: TarScanner.normalize(f.path), kind: kind,
                                       size: kind == .file ? (f.size ?? 0) : nil, packedSize: kind == .file ? f.length : nil,
                                       modified: f.mtime, mode: f.mode, linkTarget: kind == .symlink ? f.link : nil,
                                       method: f.encoding.map(Self.methodName)))
        }
        if isPartial { l.partial = .entries(files.count) }
        return l
    }
}

// MARK: - RPM (own header parser; payload only for inner previews)

final class RpmReader {
    let src: RandomAccessSource
    private(set) var tags: [Int: Value] = [:]
    private(set) var payloadOffset: UInt64 = 0
    let leadName: String

    enum Value { case int([UInt64]), string(String), strings([String]), binary(Data) }

    init(_ src: RandomAccessSource) throws {
        self.src = src
        let lead = try src.read(at: 0, count: 96)
        guard lead.hasPrefixBytes([0xED, 0xAB, 0xEE, 0xDB]) else { throw ContainerError.unsupported("not an RPM") }
        leadName = TarScanner.string(lead.slice(10, 66))
        // Signature header (skipped), padded to 8 bytes, then the main header.
        let (_, sigEnd) = try Self.header(src, at: 96, wanted: [])
        let mainStart = (sigEnd + 7) & ~7
        let (main, mainEnd) = try Self.header(src, at: mainStart, wanted: Self.wantedTags)
        tags = main
        payloadOffset = mainEnd
    }

    /// Tags this reader uses; nothing else is decoded.
    private static let wantedTags: Set<Int> = [1000, 1001, 1002, 1003, 1004, 1006, 1009, 1011, 1014, 1015, 1020, 1022, 1023, 1024,
                                               1025, 1026, 1027, 1028, 1030, 1034, 1036, 1049, 1116, 1117, 1118, 1124, 1125, 5008]

    /// Parses the `wanted` tags of one header structure; returns them and the offset after it.
    /// Strings of different tags never share bytes in a real header, so all of them together are not
    /// longer than the store; a crafted one could point thousands of tags at the same megabytes.
    static func header(_ src: RandomAccessSource, at offset: UInt64, wanted: Set<Int>) throws -> ([Int: Value], UInt64) {
        let h = try src.read(at: offset, count: 16)
        guard h.hasPrefixBytes([0x8E, 0xAD, 0xE8, 0x01]) else { throw ContainerError.corrupt("rpm header magic") }
        let count = Int(h.be32(8)), storeSize = Int(h.be32(12))
        guard count <= 65_536, storeSize <= 64 << 20 else { throw ContainerError.corrupt("rpm header size") }
        let index = try src.read(at: offset + 16, count: count * 16)
        let store = try src.read(at: offset + 16 + UInt64(count * 16), count: storeSize)
        var out: [Int: Value] = [:]
        var stringBytes = 0
        for i in 0..<count {
            let tag = Int(index.be32(i * 16)), type = index.be32(i * 16 + 4)
            guard wanted.contains(tag), out[tag] == nil else { continue }
            let off = Int(index.be32(i * 16 + 8)), n = Int(index.be32(i * 16 + 12))
            guard off >= 0, off < storeSize || n == 0, n <= 1 << 20 else { continue }
            switch type {
            case 2, 3, 4, 5:                                          // int8/16/32/64
                let width = [2: 1, 3: 2, 4: 4, 5: 8][Int(type)]!
                guard off + n * width <= storeSize else { continue }
                var v: [UInt64] = []
                v.reserveCapacity(n)
                for k in 0..<n {
                    let p = off + k * width
                    switch width {
                    case 1: v.append(UInt64(store.u8(p)))
                    case 2: v.append(UInt64(store.be16(p)))
                    case 4: v.append(UInt64(store.be32(p)))
                    default: v.append(store.be64(p))
                    }
                }
                out[tag] = .int(v)
            case 6, 8, 9:                                             // string, string array, i18n string
                var strings: [String] = []
                store.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                    var p = off
                    for _ in 0..<max(1, n) where p < storeSize {
                        let end = memchr(b.baseAddress! + p, 0, storeSize - p).map { UnsafeRawPointer($0) - b.baseAddress! } ?? storeSize
                        stringBytes += end - p + 1
                        guard stringBytes <= storeSize + 1 else { break }
                        strings.append(String(decoding: b[p..<end], as: UTF8.self))
                        p = end + 1
                    }
                }
                out[tag] = type == 6 ? .string(strings.first ?? "") : .strings(strings)
            case 7:
                guard off + n <= storeSize else { continue }
                out[tag] = .binary(store.slice(off, n))
            default: break
            }
        }
        return (out, offset + 16 + UInt64(count * 16) + UInt64(storeSize))
    }

    func string(_ tag: Int) -> String? {
        switch tags[tag] {
        case .string(let s)?: return s
        case .strings(let a)?: return a.first
        default: return nil
        }
    }
    func strings(_ tag: Int) -> [String] {
        switch tags[tag] {
        case .strings(let a)?: return a
        case .string(let s)?: return [s]
        default: return []
        }
    }
    func ints(_ tag: Int) -> [UInt64] { if case .int(let v)? = tags[tag] { return v }; return [] }

    var payloadCodec: Codec? {
        switch string(1125) ?? "gzip" {
        case "gzip": return .gzip
        case "bzip2": return .bzip2
        case "xz": return .xz
        case "lzma": return .lzma
        case "zstd": return .zstd
        default: return nil
        }
    }

    /// File list from BASENAMES/DIRNAMES/DIRINDEXES (or OLDFILENAMES); no payload decoding.
    func listing(budget: ScanBudget) -> ArchiveListing {
        var l = ArchiveListing()
        let base = strings(1117), dirs = strings(1118), idx = ints(1116)
        let split = !base.isEmpty && idx.count == base.count
        let names = split ? base : strings(1027)
        var pathBytes = 0                       // many files in one folder with a very long name
        let sizes = ints(5008).isEmpty ? ints(1028) : ints(5008)
        let modes = ints(1030), mtimes = ints(1034), links = strings(1036)
        for (i, name) in names.enumerated() {
            if i >= budget.maxEntries || pathBytes > ArchiveLimits.listingNameBytes { l.partial = .entries(i); break }
            let mode = i < modes.count ? UInt32(truncatingIfNeeded: modes[i]) : nil
            var kind: ArchiveItem.Kind = .file
            switch (mode ?? 0o100000) & 0o170000 {
            case 0o040000: kind = .directory
            case 0o120000: kind = .symlink
            case 0o020000, 0o060000: kind = .device
            default: kind = .file
            }
            let dir = split ? Int(exactly: idx[i]).flatMap { dirs.indices.contains($0) ? dirs[$0] : nil } ?? "" : ""
            let path = String((dir + name).drop { $0 == "/" })
            pathBytes += path.utf8.count
            l.items.append(ArchiveItem(index: i, path: path, kind: kind,
                                       size: kind == .file && i < sizes.count ? sizes[i] : nil,
                                       modified: i < mtimes.count ? Date.fromUnix(Double(mtimes[i])) : nil,
                                       mode: mode, linkTarget: kind == .symlink && i < links.count ? links[i] : nil))
        }
        return l
    }

    /// Bytes of a payload entry: decode the cpio payload until the path matches.
    func read(path: String, limit: Int, budget: ScanBudget) throws -> EntryData {
        guard let codec = payloadCodec else { throw ContainerError.unsupported("rpm payload \(string(1125) ?? "?")") }
        let raw = SourceStream(SubrangeSource(src, offset: payloadOffset, length: src.size - payloadOffset), deadline: budget.deadline)
        let scanner = CpioScanner(StreamReader(try codec.decoder(over: raw, deadline: budget.deadline)))
        while let it = try scanner.next() {
            if it.path == path { return try scanner.readEntry(it, limit: limit) }
            try checkDeadline(budget.deadline)
            try scanner.skipData(check: nil)
        }
        throw ContainerError.notFound
    }

    func summary() -> SummaryCard {
        var rows: [SummaryCard.Row] = []
        func add(_ k: String, _ v: String?) { if let v, !v.isEmpty { rows.append(.init(k, v)) } }
        let name = string(1000) ?? leadName
        var evr = string(1001) ?? "?"
        if let r = string(1002) { evr += "-" + r }
        if let e = ints(1003).first { evr = "\(e):" + evr }
        add(L10n.t("Package"), name)
        add(L10n.t("Version"), evr)
        add(L10n.t("Architecture"), string(1022))
        add(L10n.t("Summary"), string(1004))
        add(L10n.t("License"), string(1014))
        add("URL", string(1020))
        add(L10n.t("Vendor"), string(1011))
        add(L10n.t("Packager"), string(1015))
        if let t = ints(1006).first.flatMap({ Date.fromUnix(Double($0)) }) { add(L10n.t("Built"), L10n.date(t)) }
        if let s = ints(1009).first { add(L10n.t("Installed size"), L10n.bytes(s)) }
        let requires = strings(1049).filter { !$0.hasPrefix("rpmlib(") }
        if !requires.isEmpty { add(L10n.t("Requires"), Array(Set(requires)).sorted().prefix(12).joined(separator: ", ") + (requires.count > 12 ? " …" : "")) }
        let scripts = [(1023, "pre"), (1024, "post"), (1025, "preun"), (1026, "postun")].filter { string($0.0) != nil }.map(\.1)
        if !scripts.isEmpty { add(L10n.t("Scripts (not run)"), scripts.joined(separator: ", ")) }
        add(L10n.t("Payload"), "\(string(1124) ?? "cpio") · \(string(1125) ?? "gzip")")
        return SummaryCard(title: "RPM", rows: rows)
    }
}

// MARK: - Debian package (ar: debian-binary, control.tar.*, data.tar.*)

final class DebReader {
    let src: RandomAccessSource
    let members: [ArMember]
    private(set) var control: [(String, String)] = []
    private(set) var scripts: [String] = []
    private(set) var dataMember: ArMember?
    private(set) var formatVersion: String?
    private static let controlTime: TimeInterval = 0.5

    init(_ src: RandomAccessSource, deadline: Date? = nil) throws {
        self.src = src
        members = try ArReader.members(src)
        guard members.contains(where: { $0.name == "debian-binary" }) else { throw ContainerError.unsupported("not a deb") }
        if let v = members.first(where: { $0.name == "debian-binary" }), v.size <= 64 {
            formatVersion = String(decoding: try src.read(at: v.offset, count: Int(v.size)), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        dataMember = members.first { $0.name.hasPrefix("data.tar") }
        if let c = members.first(where: { $0.name.hasPrefix("control.tar") }) {
            let own = Date().addingTimeInterval(Self.controlTime)
            try? readControl(c, deadline: min(deadline ?? own, own))
        }
    }

    static func codec(forMember name: String) -> Codec? {
        let ext = (name as NSString).pathExtension
        return name.hasSuffix(".tar") ? nil : Codec.forExtension(ext)
    }

    private func readControl(_ m: ArMember, deadline: Date) throws {
        let raw = SourceStream(SubrangeSource(src, offset: m.offset, length: m.size), deadline: deadline)
        let stream = try Self.codec(forMember: m.name)?.decoder(over: raw, deadline: deadline) ?? raw
        let tar = TarScanner(StreamReader(stream))
        let scriptNames: Set<String> = ["preinst", "postinst", "prerm", "postrm", "config", "triggers"]
        var count = 0
        while let it = try tar.next(), count < 1000 {
            count += 1
            let name = it.name
            if name == "control", it.kind == .file {
                let d = try tar.readData(max: ArchiveLimits.manifestBytes)
                control = Self.parseControl(String(decoding: d, as: UTF8.self))
            } else if scriptNames.contains(name) {
                scripts.append(name)
                try tar.skipData(check: nil)
            } else {
                try tar.skipData(check: nil)
            }
        }
    }

    /// RFC 822-style fields; continuation lines are folded into the previous value.
    static func parseControl(_ text: String) -> [(String, String)] {
        var out: [(String, String)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                guard !out.isEmpty else { continue }
                let t = line.trimmingCharacters(in: .whitespaces)
                if out[out.count - 1].1.utf8.count < 4000 { out[out.count - 1].1 += "\n" + (t == "." ? "" : t) }
            } else if let colon = line.firstIndex(of: ":") {
                out.append((String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
                if out.count >= 1000 { break }
            }
        }
        return out
    }

    func field(_ k: String) -> String? { control.first { $0.0.caseInsensitiveCompare(k) == .orderedSame }?.1 }

    func summary() -> SummaryCard {
        var rows: [SummaryCard.Row] = []
        func add(_ k: String, _ v: String?) { if let v, !v.isEmpty { rows.append(.init(k, v)) } }
        add(L10n.t("Package"), field("Package"))
        add(L10n.t("Version"), field("Version"))
        add(L10n.t("Architecture"), field("Architecture"))
        add(L10n.t("Maintainer"), field("Maintainer"))
        if let kb = field("Installed-Size").flatMap(UInt64.init) {
            let (bytes, overflow) = kb.multipliedReportingOverflow(by: 1024)
            if !overflow { add(L10n.t("Installed size"), L10n.bytes(bytes)) }
        }
        add(L10n.t("Section"), field("Section"))
        add(L10n.t("Depends"), field("Depends"))
        add(L10n.t("Homepage"), field("Homepage"))
        add(L10n.t("Description"), field("Description").map { String($0.prefix(600)) })
        if !scripts.isEmpty { add(L10n.t("Scripts (not run)"), scripts.joined(separator: ", ")) }
        add(L10n.t("Members"), members.map(\.name).joined(separator: ", "))
        // l10n-scan: off (a distribution's name)
        return SummaryCard(title: "Debian", rows: rows)
        // l10n-scan: on
    }
}
