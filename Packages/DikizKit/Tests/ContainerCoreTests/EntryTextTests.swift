import AppKit
import Core
import RenderKit
import SecretSniff
import XCTest
@testable import ContainerCore

/// Text of entries: cut, masked, indented and folded.
final class EntryTextTests: LaneTestCase {
    private func content(_ data: Data, _ archive: String, entry: String? = nil) throws -> EntryContent {
        let doc = try ArchiveInspector.open(data: data, name: archive, depth: 0)
        return doc.content(for: try entry.map { try item(doc, $0) } ?? XCTUnwrap(doc.listing.items.first))
    }

    private func text(_ data: Data, _ archive: String, entry: String? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> EntryText {
        let c = try content(data, archive, entry: entry)
        guard case .text(let t) = c else { throw Unexpected(what: "\(archive): \(Dump.content(c, indent: ""))") }
        return t
    }

    struct Unexpected: Error { let what: String }

    // MARK: .env

    private static let value = "synthetic-value-0001"
    private static let env = "# a note\nAPI_KEY=\(value)\nexport DB_PASS = \"\(value)\"\n#OLD_KEY=\(value)\nEMPTY=\n\nMULTI=\"\(value)\n\(value)\"\nLAST: '\(value)'\nstray \(value)\n"

    private func assertMasked(_ c: EntryContent, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        switch c {
        case .secret: break
        case .text(let t):
            XCTAssertFalse(t.text.contains(Self.value), what, file: file, line: line)
            XCTAssertTrue(t.masked, what, file: file, line: line)
            XCTAssertTrue(EntryViews.textNotes(t).contains("Values are masked."), what, file: file, line: line)
        case .nested(let d):
            for i in d.listing.items { assertMasked(d.content(for: i), what + "/" + i.path, file: file, line: line) }
        default: XCTFail("\(what): \(Dump.content(c, indent: ""))", file: file, line: line)
        }
    }

    func testEnvFilesAreMaskedInEveryContainer() throws {
        let env = Data(Self.env.utf8)
        for name in [".env", ".env.local", "prod.env", ".ENV", ".envrc", ".env.production"] {
            let path = "app/" + name
            let zip = Make.zip([.init(name: path, data: env)]), tar = Make.tar([(path, env)])
            assertMasked(try content(zip, "a.zip"), "zip \(name)")
            assertMasked(try content(tar, "a.tar"), "tar \(name)")
            assertMasked(try content(Make.gzip(tar), "a.tgz"), "tgz \(name)")
            assertMasked(try content(Make.gzip(env), name + ".gz"), "gz \(name)")                        // outer name only
            assertMasked(try content(Make.gzip(env, name: name), "backup.gz"), "gz header \(name)")      // original name only
            assertMasked(try content(Make.gzip(env, name: "notes.txt"), name + ".gz"), "gz with another name \(name)")
            assertMasked(try content(Make.lz4(env), name + ".lz4"), "lz4 \(name)")
            assertMasked(try content(Make.zip([.init(name: "inner.zip", data: zip)]), "a.zip"), "zip in zip \(name)")
            assertMasked(try content(Make.zip([.init(name: "x/\(name).gz", data: Make.gzip(env))]), "a.zip"), "gz in zip \(name)")
        }
        // 7z and cpio written by the system's bsdtar.
        let dir = try tempFile(env, ".env").deletingLastPathComponent()
        for (format, file) in [("7zip", "a.7z"), ("newc", "a.cpio")] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
            p.arguments = ["--format", format, "-cf", dir.appendingPathComponent(file).path, "-C", dir.path, ".env"]
            try p.run()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
            assertMasked(try content(Data(contentsOf: dir.appendingPathComponent(file)), file), file)
        }
    }

    /// Archive entries go through TextMasking like the file viewers: shell startup files,
    /// configuration profiles and URLs with a password show no secret (synthetic FAKE values).
    func testOtherSecretsInEntriesAreMasked() throws {
        let entries: [(String, String, String)] = [
            ("home/.zshrc", "export EDITOR=vim\nexport OPENAI_API_KEY=FAKEarcAPIKEY0001\n", "FAKEarcAPIKEY0001"),
            ("home/config.fish", "set -gx GITHUB_TOKEN FAKEarcTOKEN0002\n", "FAKEarcTOKEN0002"),
            ("wifi.mobileconfig", "<?xml version=\"1.0\"?>\n<plist version=\"1.0\"><dict><key>PayloadType</key><string>com.apple.wifi.managed</string>"
                + "<key>Password</key><string>FAKEarcWIFI0003</string></dict></plist>\n", "FAKEarcWIFI0003"),
            ("notes.txt", "db postgres://ops:FAKEarcURL0004@db.example.invalid/app\n", "FAKEarcURL0004"),
            ("main.py", "TOKEN = \"ghp_FAKEarcTOKEN0000000000000000000000005\"\n", "FAKEarcTOKEN0000000000000000000000005"),
        ]
        for (path, body, secret) in entries {
            let t = try text(Make.zip([.init(name: path, data: Data(body.utf8))]), "a.zip")
            XCTAssertFalse(t.text.contains(secret), "\(path): \(t.text)")
            XCTAssertTrue(t.masked, path)
            let tar = try text(Make.tar([(path, Data(body.utf8))]), "a.tar")
            XCTAssertFalse(tar.text.contains(secret), "tar \(path)")
        }
        let plain = try text(Make.zip([.init(name: "readme.txt", data: Data("hello\n".utf8))]), "a.zip")
        XCTAssertFalse(plain.masked)
    }

    /// Names and comments stay (the masker itself: SecretSniffTests/EnvMaskingTests).
    func testEnvKeyNamesStay() throws {
        let t = try text(Make.zip([.init(name: ".env", data: Data(Self.env.utf8))]), "a.zip").text
        for shown in ["# a note", "API_KEY=\(EnvMasking.mask)", "#OLD_KEY=\(EnvMasking.mask)", "EMPTY=", "MULTI="] { XCTAssertTrue(t.contains(shown), "\(shown): \(t)") }
    }

    /// Key material in ComicInfo.xml stays out of the title and the details.
    @MainActor
    func testSecretInComicInfo() async throws {
        let body = "MIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678"
        let key = "-----BEGIN OPENSSH " + "PRIVATE KEY-----\n\(body)\n-----END OPENSSH " + "PRIVATE KEY-----"
        let page = try ArchiveInspector.open(url: fixture("demo.cbz"))
        let image = try page.read(try XCTUnwrap(ComicBook.pages(of: page).first), limit: 1 << 20).data
        let info = Data("<ComicInfo><Title>\(key)</Title><Writer>Ada</Writer></ComicInfo>".utf8)
        for (name, data) in [("a.cbz", Make.zip([.init(name: "ComicInfo.xml", data: info), .init(name: "1.png", data: image)])),
                             ("a.cbt", Make.tar([("ComicInfo.xml", info), ("1.png", image)]))] {
            let doc = try ArchiveInspector.open(url: try tempFile(data, name))
            ComicBook.loadSummary(doc)
            let shown = ([ComicBook.title(doc)] + (doc.summary?.rows ?? []).map { "\($0.key): \($0.value)" }).joined(separator: "\n")
            XCTAssertFalse(shown.contains("MIIfake"), name)
            XCTAssertTrue(shown.contains(SecretSniff.cardTitle), shown)
        }
    }

    func testEnvTemplatesAreMasked() throws {
        for name in [".env.example", "app/.env.sample", "app/.env.template", ".env.dist", ".env.defaults"] {
            let t = try text(Make.zip([.init(name: name, data: Data("A=fake-template-value\n".utf8))]), "a.zip")
            XCTAssertEqual(t.text, "A=••••••\n", name)
            XCTAssertTrue(t.masked, name)
        }
    }

    func testOrdinaryFilesStayReadable() throws {
        for name in ["environment.txt", "env", "my.envelope"] {
            let t = try text(Make.zip([.init(name: name, data: Data("A=hello\n".utf8))]), "a.zip")
            XCTAssertEqual(t.text, "A=hello\n", name)
            XCTAssertFalse(t.masked, name)
        }
    }

    func testBinaryEnvIsNotDumped() throws {
        guard case .secret = try content(Make.zip([.init(name: ".env", data: Data([0, 1, 2, 3, 0xFF, 0xFE, 0, 0]))]), "a.zip") else { return XCTFail("shown") }
        guard case .secret = try content(Make.zip([.init(name: ".env", data: Make.zip(names: ["a"]))]), "a.zip") else { return XCTFail("opened") }
    }

    // MARK: cut

    private static let line = "0123456789 the quick brown fox jumps over the lazy dog\n"

    func testCutTextAlwaysSaysSo() throws {
        let limit = ArchiveLimits.entryTextBytes
        let whole = Make.repeated(Data(Self.line.utf8), total: 3 << 20)
        let part = whole.prefix(limit / 2 + 100_000), rest = whole.suffix(from: part.count)
        let files: [(String, Data, String?)] = [
            ("a.txt.lz4", Make.lz4(whole), nil),
            ("a.txt.gz", try Make.gzip(whole), nil),
            ("members.txt.gz", try Make.gzip(part) + Make.gzip(Data(rest)) , nil),          // the last size says less
            ("a.zip", Make.zip([.init(name: "a.txt", data: whole)]), "a.txt"),
            ("a.tar", Make.tar([("a.txt", whole)]), "a.txt"),
        ]
        for (name, data, entry) in files {
            let t = try text(data, name, entry: entry)
            XCTAssertTrue(t.truncated, name)
            XCTAssertLessThanOrEqual(t.text.utf8.count, limit, name)
            let note = try XCTUnwrap(EntryViews.textNotes(t).first, name)
            XCTAssertTrue(note.hasPrefix("Showing the first 2"), "\(name): \(note)")
            if let total = t.totalBytes { XCTAssertEqual(total, UInt64(whole.count), name) }
        }
        XCTAssertEqual(EntryViews.textNotes(try text(Make.lz4(whole), "a.txt.lz4")).first, "Showing the first 2.1 MB.")
        let short = try text(Make.lz4(Data(Self.line.utf8)), "a.txt.lz4")
        XCTAssertFalse(short.truncated)
        XCTAssertTrue(EntryViews.textNotes(short).isEmpty)
    }

    func testDamagedTailIsMarked() throws {
        var rng = SeededRNG(seed: 3)
        let noise = (0..<200_000).map { _ in "\(rng.next())\n" }.joined()
        let gz = try Make.gzip(Data(noise.utf8))
        let t = try text(Data(gz.prefix(gz.count / 4)), "a.txt.gz")
        XCTAssertTrue(t.truncated)
        XCTAssertTrue(noise.hasPrefix(t.text))
        XCTAssertGreaterThan(t.text.utf8.count, 100_000)
    }

    func testGzipSizeFieldIsOnlyTrustedWhenPossible() throws {
        func size(_ d: Data, decoded: Int = 0, members: Int = 1) -> UInt64? { ArchiveInspector.uncompressedSize(.gzip, src: DataSource(d), decoded: decoded, members: members) }
        let gz = try Make.gzip(Data(count: 1000))
        XCTAssertEqual(size(gz), 1000)
        XCTAssertNil(size(gz, decoded: 1001))
        XCTAssertNil(size(gz, members: 2))
        XCTAssertNil(size(Data(count: 200_000) + gz.suffix(8)), "the packed file is far larger than the size it gives")
    }

    // MARK: long lines

    private func longest(_ s: String) -> Int { s.split(whereSeparator: \.isNewline).map(\.utf16.count).max() ?? 0 }

    func testMinifiedJSONAndXMLAreIndented() throws {
        let json = "[" + (0..<1000).map { "{\"id\":\($0),\"name\":\"a, {b} \\\" [c]\",\"tags\":[],\"o\":{}}" }.joined(separator: ",") + "]"
        let t = entryText(json, name: "a.json")
        XCTAssertTrue(t.reformatted)
        XCTAssertFalse(t.folded)
        XCTAssertLessThan(longest(t.text), 100)
        XCTAssertTrue(t.text.hasPrefix("[\n  {\n    \"id\": 0,\n    \"name\": \"a, {b} \\\" [c]\",\n    \"tags\": [],\n    \"o\": {}\n  },\n"), String(t.text.prefix(120)))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(t.text.utf8)) as? NSArray, try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSArray)

        let xml = "<?xml version=\"1.0\"?><!-- a > b --><r>" + (0..<1000).map { "<i k=\"a>b\" n='\($0)'><t>text \($0)</t><e/></i>" }.joined() + "<![CDATA[<x>]]></r>"
        let x = entryText(xml, name: "a.xml")
        XCTAssertTrue(x.reformatted)
        XCTAssertTrue(x.text.hasPrefix("<?xml version=\"1.0\"?>\n<!-- a > b -->\n<r>\n  <i k=\"a>b\" n='0'>\n    <t>text 0</t>\n    <e/>\n  </i>\n"), String(x.text.prefix(160)))
        XCTAssertTrue(x.text.hasSuffix("</i>\n  <![CDATA[<x>]]>\n</r>"), String(x.text.suffix(60)))

        // JSON Lines with one long record, and text that is neither.
        let lines = entryText("{\"a\":1}\n{\"b\":\"\(String(repeating: "x", count: 5100))\"}\n{\"c\":2}", name: "a.jsonl")
        XCTAssertTrue(lines.text.hasPrefix("{\n  \"a\": 1\n}\n{\n"), String(lines.text.prefix(30)))
        XCTAssertFalse(entryText(String(repeating: "{ok} ", count: 2000)).reformatted)
        XCTAssertFalse(entryText("{\"a\":1}", name: "a.json").reformatted, "short lines stay as they are")
    }

    func testNumberOfLinesIsLimited() {
        let source = String(repeating: "ab\n", count: 150_000)
        let t = entryText(source)
        XCTAssertTrue(t.truncated)
        XCTAssertEqual(t.text.utf8.count, 300_000)
        XCTAssertEqual(t.shownBytes, 300_000)
        let exact = entryText(String(source.prefix(300_000)))
        XCTAssertFalse(exact.truncated)
        let json = entryText("[" + String(repeating: "1,", count: 150_000) + "0]", name: "a.json")
        XCTAssertTrue(json.reformatted && json.truncated)
        XCTAssertEqual(json.text.utf8.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }, ArchiveLimits.entryTextLines)
        XCTAssertLessThan(json.shownBytes, 210_000)
    }

    func testHostileNestingDoesNotGrowTheOutput() {
        let deep = String(repeating: "[", count: 1 << 20)
        let t = entryText(deep, name: "a.json")
        XCTAssertLessThan(t.text.utf8.count, Reindent.maxOutput + 1 << 20)
        XCTAssertTrue(t.truncated)
        for s in ["{\"a", "[\"\\", "<a", "<!--", "<a b=\"", "<", "<![CDATA["] {
            XCTAssertNotNil(Reindent.format(s, name: s.hasPrefix("<") ? "a.xml" : "a.json"), s)
        }
    }

    func testLongLinesAreFoldedAtTheLimit() {
        let emoji = String(repeating: "ş😀", count: 4000)                     // 12,000 UTF-16 units
        let source = "short\n" + emoji + "\r\nend " + String(repeating: "x", count: 4500)
        let t = entryText(source, name: "a.log")
        XCTAssertTrue(t.folded)
        XCTAssertLessThanOrEqual(longest(t.text), Limits.longLineFold)
        XCTAssertEqual(t.colourable, 6, "nothing after the first long line is coloured")
        XCTAssertEqual(t.text.replacingOccurrences(of: "\n", with: ""), source.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: ""))
        let medium = entryText("a\n" + String(repeating: "y", count: 4500))      // too long to colour, short enough to show
        XCTAssertFalse(medium.folded)
        XCTAssertEqual(medium.colourable, 2)
        XCTAssertEqual(entryText("a\nb\n").colourable, 4)
    }

    /// An entry that does not decode as text is shown as a hex dump; its ASCII column goes
    /// through the same masks as text (review 2026-12-19).
    func testHexDumpOfAnEntryHidesCredentials() throws {
        var bytes = Array("export OPENAI_API_KEY=FAKEarcKEY0001\nmysql -pFAKEarcPASS0002 app\n".utf8)
        bytes += [0x00, 0xFF, 0xFE, 0x00, 0xC3, 0x28, 0x00, 0x80, 0x81, 0x00]
        let zip = Make.zip([.init(name: "dump/.bash_history", data: Data(bytes))])
        let c = try content(zip, "a.zip")
        switch c {
        case .binary(let hex, _):
            var ascii = ""
            for line in hex.split(separator: "\n") { ascii += line.dropFirst(60) }
            XCTAssertFalse(ascii.contains("FAKEarc"), hex)
            XCTAssertTrue(ascii.contains("OPENAI_API_KEY=") && ascii.contains("•"), hex)
        case .text(let t):
            XCTAssertFalse(t.text.contains("FAKEarc"), t.text)
        case .secret: break
        default: XCTFail(Dump.content(c, indent: ""))
        }
        // The hex dump itself: hidden bytes are dots in both columns.
        let dump = EntryContent.hexDump(Data("AB".utf8), hidden: [1..<2])
        XCTAssertEqual(dump, "00000000  41 ••" + String(repeating: " ", count: 43) + "  A•")
    }

    /// File text that the details card, the header and the badge thumbnail show on their own (the
    /// zip comment, a gzip comment, manifest and ComicInfo rows) goes through the same masking.
    func testCommentsAndSummariesAreMasked() throws {
        let secret = "FAKEarcCOMMENT0001"
        let comment = Data("built by https://ci:\(secret)@ci.example.invalid/job".utf8)
        var zip = Make.zip([.init(name: "a.txt")])
        zip.removeLast(2)
        zip += Make.le(UInt64(comment.count), 2) + comment
        let doc = try ArchiveInspector.open(url: try tempFile(zip, "c.zip"))
        let shown = try XCTUnwrap(doc.listing.comment)
        XCTAssertFalse(shown.contains(secret), shown)
        XCTAssertTrue(shown.contains("built by https://ci:"), shown)

        // gzip header with FCOMMENT (flag 16).
        let body = Data("hello\n".utf8)
        var gz = Data([0x1F, 0x8B, 8, 16, 0, 0, 0, 0, 0, 3]) + Data("token=ghp_FAKEarcGZIP000000000000000000000002".utf8) + [0]
        gz += try (body as NSData).compressed(using: .zlib) as Data
        gz += Make.le(UInt64(Make.crc32(body)), 4) + Make.le(UInt64(body.count), 4)
        let single = try ArchiveInspector.open(url: try tempFile(gz, "notes.txt.gz"))
        let gzComment = try XCTUnwrap(single.gzipInfo?.comment)
        XCTAssertFalse(gzComment.contains("FAKEarcGZIP"), gzComment)

        let card = SummaryCard(title: "pkg", rows: [.init("Homepage", "https://u:FAKEarcROW0003@example.invalid"), .init("Version", "1.0")]).masked()
        XCTAssertFalse(card.rows[0].value.contains("FAKEarcROW0003"), card.rows[0].value)
        XCTAssertEqual(card.rows[1].value, "1.0")
    }

    /// ComicInfo rows (title, summary) shown in the comic header and the details card.
    @MainActor
    func testComicInfoRowsAreMasked() async throws {
        let page = try ArchiveInspector.open(url: fixture("demo.cbz"))
        let image = try page.read(try XCTUnwrap(ComicBook.pages(of: page).first), limit: 1 << 20).data
        let info = Data("<ComicInfo><Title>Issue 1</Title><Summary>preview at https://ed:FAKEarcCOMIC0004@cdn.example.invalid</Summary></ComicInfo>".utf8)
        let doc = try ArchiveInspector.open(url: try tempFile(Make.zip([.init(name: "ComicInfo.xml", data: info), .init(name: "1.png", data: image)]), "b.cbz"))
        ComicBook.loadSummary(doc)
        let shown = ([ComicBook.title(doc)] + (doc.summary?.rows ?? []).map { "\($0.key): \($0.value)" }).joined(separator: "\n")
        XCTAssertFalse(shown.contains("FAKEarcCOMIC0004"), shown)
    }
}
