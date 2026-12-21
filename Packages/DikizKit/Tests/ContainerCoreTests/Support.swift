import AppKit
import Core
import RenderKit
import XCTest
@testable import ContainerCore

/// Golden files live in the source tree (written with DIKIZ_UPDATE_GOLDEN=1).
func golden(_ name: String, file: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

/// Every archive fixture (scripts, docs, goldens and crafted files excluded).
func allFixtures() -> [URL] {
    let dir = fixture(".").standardizedFileURL
    let skip: Set<String> = ["make_fixtures.py", "README.md", "golden", "crafted"]
    return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
        .filter { !skip.contains($0.lastPathComponent) && !$0.lastPathComponent.hasPrefix(".") }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

/// libarchive turns DOS times (RAR 4) into UTC with mktime, so the process zone matters too.
func pinTimeZone() { setenv("TZ", "UTC", 1); tzset() }

/// Fixed language and time zone so dumps and goldens do not depend on the machine.
class LaneTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        pinTimeZone()
        L10n.languageOverride = "en"
        L10n.timeZoneOverride = TimeZone(identifier: "UTC")
    }

    override func tearDown() {
        L10n.languageOverride = nil
        L10n.timeZoneOverride = nil
        super.tearDown()
    }

    func open(_ name: String) throws -> ArchiveDocument { try ArchiveInspector.open(url: fixture(name)) }

    func item(_ doc: ArchiveDocument, _ path: String, file: StaticString = #filePath, line: UInt = #line) throws -> ArchiveItem {
        try XCTUnwrap(doc.listing.items.first { $0.path == path }, "no \(path) in \(doc.listing.items.map(\.path))", file: file, line: line)
    }

    func text(_ doc: ArchiveDocument, _ path: String) throws -> String {
        String(decoding: try doc.read(try item(doc, path), limit: 1 << 20).data, as: UTF8.self)
    }

    func tempFile(_ data: Data, _ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-archive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }
}

/// Stable text form of a document: what the preview knows, without layout.
enum Dump {
    static func describe(_ doc: ArchiveDocument, indent: String = "") -> String {
        var out: [String] = []
        out.append("kind=\(doc.kind) format=\(doc.formatName) depth=\(doc.depth)")
        out.append("files=\(doc.listing.files.count) total=\(doc.listing.totalSize) packed=\(doc.listing.totalPacked.map(String.init) ?? "-")")
        if let c = doc.listing.comment { out.append("comment=\(c)") }
        if let p = doc.listing.partial { out.append("partial=\(p)") }
        if doc.listing.encryptedHeaders { out.append("encryptedHeaders") }
        if let v = doc.listing.volume { out.append("volume=\(v.number.map(String.init) ?? "?") first=\(v.isFirst)") }
        if let g = doc.gzipInfo { out.append("gzip name=\(g.originalName ?? "-") members=\(g.members)") }
        if let e = doc.singleError { out.append("error=\(e)") }
        for w in doc.warnings { out.append("warning \(ArchiveBrowserView.warningText(w))") }
        if let s = doc.summary {
            out.append("summary \(s.title)")
            for r in s.rows { out.append("  \(r.key): \(r.value.replacingOccurrences(of: "\n", with: "⏎"))") }
        }
        for i in doc.listing.items.prefix(60) {
            var l = "- \(ArchiveSafety.displayName(i.path)) [\(i.kind.rawValue)]"
            if let s = i.size { l += " size=\(s)" }
            if let p = i.packedSize { l += " packed=\(p)" }
            if let m = i.method { l += " method=\(m)" }
            if let m = i.mode { l += " mode=\(String(m & 0o7777, radix: 8))" }
            if let d = i.modified { l += " date=\(L10n.date(d))" }
            if i.isEncrypted { l += " encrypted" }
            if let t = i.linkTarget { l += " -> \(t)" }
            out.append(l)
            if i.kind == .file { out.append("    " + content(doc.content(for: i), indent: indent + "    ")) }
        }
        return out.map { indent + $0 }.joined(separator: "\n").trimmingCharacters(in: indent.isEmpty ? [] : .whitespaces)
    }

    static func content(_ c: EntryContent, indent: String) -> String {
        switch c {
        case .directory: return "directory"
        case .link(let t): return "link \(t ?? "-")"
        case .encrypted: return "encrypted"
        case .secret: return "secret"
        case .tooLarge(let n): return "too large \(n)"
        case .text(let t): return "text \(t.encoding) \(t.shownBytes)B\(t.truncated ? " cut" : "") «\(t.text.prefix(32).replacingOccurrences(of: "\n", with: "⏎"))»"
        case .image(let i): return "image \(i.width)x\(i.height)"
        case .nested(let d): return "nested: " + describe(d, indent: indent + "  ")
        case .nestedTooDeep: return "nested too deep"
        case .binary(let hex, let n): return "binary \(n.map(String.init) ?? "-")B \(hex.prefix(57))"
        case .failed(let s): return "failed \(s)"
        }
    }
}
