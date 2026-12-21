import Core
import CryptoKit
import XCTest
@testable import ContainerCore

/// One assertion block per format row of the plan; `ListingGoldenTests` covers the full detail.
final class FormatTests: LaneTestCase {
    private let readmeStart = "# Dikiz fixture\n\nSynthetic archive"

    /// The same small project tree, packed every way we read: entry bytes must come out identical.
    func testReadmeIsIdenticalInEveryContainer() throws {
        let expected = try text(try open("project.zip"), "project/README.md")
        XCTAssertTrue(expected.hasPrefix(readmeStart))
        XCTAssertEqual(expected.utf8.count, 624)
        for name in ["project.tar", "project.tgz", "project.tar.bz2", "project.txz", "project.tar.zst", "project.tar.lz4",
                     "project.tar.lzma", "project.tar.Z", "project.7z", "project.rar", "project-rar4.rar"] {
            let doc = try open(name)
            XCTAssertEqual(try text(doc, "project/README.md"), expected, name)
            XCTAssertNil(doc.listing.partial, name)
        }
        let turkish = "project/src/Türkçe çıktı.txt"
        for name in ["project.zip", "project.tar", "project.7z", "project.tar.zst"] {
            let doc = try open(name)
            let it = try XCTUnwrap(doc.listing.items.first { $0.path.precomposedStringWithCanonicalMapping == turkish }, name)
            XCTAssertEqual(String(decoding: try doc.read(it, limit: 1000).data, as: UTF8.self), "şeğer İstanbul\n", name)
        }
    }

    func testReaderIsChosenByMagicNotByExtension() throws {
        let rar = try Data(contentsOf: fixture("project.rar"))
        XCTAssertEqual(try ArchiveInspector.open(url: tempFile(rar, "renamed.zip")).kind, .rar)
        let tgz = try Data(contentsOf: fixture("project.tgz"))
        XCTAssertEqual(try ArchiveInspector.open(url: tempFile(tgz, "noext")).kind, .tar)
        let txt = try ArchiveInspector.open(url: tempFile(Data("just text".utf8), "fake.7z"))
        XCTAssertEqual(txt.kind, .unknown)
    }

    func testZipVariants() throws {
        let z64 = try open("zip64.zip")
        XCTAssertEqual(z64.listing.items.map(\.path), ["big/one.txt", "big/two.txt"])
        XCTAssertEqual(try text(z64, "big/one.txt"), "zip64 one\n")
        let cp = try open("cp437.zip")
        XCTAssertEqual(cp.listing.items.map(\.path), ["über.txt".replacingOccurrences(of: "ü", with: "ü"), "plain.txt", "ünicode-ş.txt"])
        XCTAssertEqual(try text(try open("sfx.zip"), "payload.txt"), "after a stub\n")
        let m = try open("methods.zip")
        XCTAssertTrue(try text(m, "bzip2.txt").hasPrefix(readmeStart))
        XCTAssertTrue(try text(m, "lzma.txt").hasPrefix(readmeStart))
        XCTAssertTrue(try open("overlap.zip").warnings.contains(.overlappingEntries))
        let enc = try open("encrypted.zip")
        XCTAssertTrue(enc.warnings.contains(.encryptedEntries(1)))
        guard case .encrypted = enc.content(for: try item(enc, "secret-plan.txt")) else { return XCTFail("must be encrypted") }
        XCTAssertEqual(try text(enc, "public.txt"), "public\n")
    }

    func testZipBombHeaderWarnsWithoutInflating() throws {
        let started = Date()
        let doc = try open("bomb-header.zip")
        XCTAssertTrue(doc.warnings.contains { if case .zipBomb = $0 { return true }; return false }, "\(doc.warnings)")
        // Declared 4 GB, really 1000 bytes: reading is capped and never trusts the header.
        for i in doc.listing.items { _ = doc.content(for: i) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testHostileNames() throws {
        let doc = try open("hostile.zip")
        XCTAssertTrue(doc.warnings.contains(.pathTraversal(1)))
        XCTAssertTrue(doc.warnings.contains(.absolutePath(1)))
        XCTAssertTrue(doc.warnings.contains(.bidiName(1)))
        XCTAssertTrue(doc.warnings.contains(.controlCharacters(1)))
        XCTAssertTrue(doc.warnings.contains(.duplicateNames(1)))
        XCTAssertEqual(ArchiveSafety.displayName("doc\u{202E}txt.exe"), "doc⟨U+202E⟩txt.exe")
        let tar = try open("hostile.tar")
        XCTAssertTrue(tar.warnings.contains(.setuid(1)))
        XCTAssertTrue(tar.warnings.contains(.linkOutside(1)))
        XCTAssertTrue(tar.warnings.contains(.pathTraversal(1)))
    }

    func testPathChecks() {
        for p in ["../x", "a/../../b", "a\\..\\b", ".."] { XCTAssertTrue(ArchiveSafety.hasTraversal(p), p) }
        for p in ["a..b", "..a/b", "a/b.."] { XCTAssertFalse(ArchiveSafety.hasTraversal(p), p) }
        for p in ["/etc", "C:\\x", "c:/x", "~/x", "~", "\\\\srv\\x"] { XCTAssertTrue(ArchiveSafety.isAbsolute(p), p) }
        for p in ["etc/x", "c:x", "a~", "~$report.docx", "~backup/x"] { XCTAssertFalse(ArchiveSafety.isAbsolute(p), p) }
    }

    /// Links are only called out when they lead outside the place the archive is unpacked to.
    func testLinkTargets() throws {
        func warnings(_ items: [(String, ArchiveItem.Kind, String?)], _ kind: ContainerKind = .tar) -> [ArchiveWarning] {
            var l = ArchiveListing()
            l.items = items.enumerated().map { ArchiveItem(index: $0.offset, path: $0.element.0, kind: $0.element.1, size: 1, linkTarget: $0.element.2) }
            return ArchiveSafety.analyze(l, fileSize: 100, kind: kind)
        }
        for (path, target) in [("a/b/link", "../c"), ("a/b/link", "../../c"), ("node_modules/.bin/tsc", "../typescript/bin/tsc"), ("a/link", "./x/../y"),
                               ("Frameworks/X.framework/X", "Versions/Current/X"), ("~$report.docx", "x"), ("link", "a..b"), ("a/link", "..")] {
            XCTAssertEqual(warnings([(path, .symlink, target)]), [], "\(path) -> \(target)")
        }
        for (path, target) in [("a/link", "../../c"), ("link", "../c"), ("link", "/etc/passwd"), ("a/b/link", "x/../../../../c"), ("link", "~/x"), ("a/link", "C:\\x")] {
            XCTAssertEqual(warnings([(path, .symlink, target)]), [.linkOutside(1)], "\(path) -> \(target)")
        }
        // Hard links name an entry from the top of the archive.
        XCTAssertEqual(warnings([("a/b/hard", .hardlink, "a/file")]), [])
        XCTAssertEqual(warnings([("a/b/hard", .hardlink, "../file")]), [.linkOutside(1)])
        // A package is unpacked at "/", so absolute links are normal there; leaving the root is not.
        for kind in [ContainerKind.deb, .rpm] {
            XCTAssertEqual(warnings([("usr/lib/x.so", .symlink, "/usr/lib/x.so.1")], kind), [])
            XCTAssertEqual(warnings([("usr/x", .symlink, "../../../x")], kind), [.linkOutside(1)])
        }
    }

    func testZipSymlinkTargets() throws {
        func zip(_ target: String) -> Data {
            Make.zip([.init(name: "bin/real"), .init(name: "bin/link", data: Data(target.utf8), mode: 0o120777)])
        }
        let good = try ArchiveInspector.open(data: zip("../lib/x"), name: "a.zip", depth: 0)
        XCTAssertEqual(try item(good, "bin/link").kind, .symlink)
        XCTAssertEqual(try item(good, "bin/link").linkTarget, "../lib/x")
        XCTAssertTrue(good.warnings.isEmpty)
        let bad = try ArchiveInspector.open(data: zip("../../../etc/passwd"), name: "a.zip", depth: 0)
        XCTAssertEqual(bad.warnings, [.linkOutside(1)])
        // Not a link target at that size: left alone.
        XCTAssertNil(try item(ArchiveInspector.open(data: zip(String(repeating: "x", count: 5000)), name: "a.zip", depth: 0), "bin/link").linkTarget)
    }

    /// The hash of both files as bsdtar 3.7.4 unpacks them.
    func testSparseFiles() throws {
        let doc = try open("sparse.tar")
        XCTAssertEqual(doc.listing.items.map(\.path), ["sparse/old-gnu.bin", "sparse/pax.bin", "sparse/after.txt"])
        XCTAssertNil(doc.listing.partial)
        for name in ["sparse/old-gnu.bin", "sparse/pax.bin"] {
            let e = try item(doc, name)
            XCTAssertEqual(e.size, 24_576)
            let d = try doc.read(e, limit: 1 << 20)
            XCTAssertTrue(d.complete)
            XCTAssertEqual(Insecure.SHA1.hash(data: d.data).map { String(format: "%02x", $0) }.joined(), "c9ad487f8559069c38cffb24c2c928235590f989", name)
        }
        XCTAssertEqual(try text(doc, "sparse/after.txt"), "after\n")
    }

    func testXarNamesInBase64() throws {
        let doc = try open("turkish.xar")
        XCTAssertEqual(doc.listing.items.map(\.path), ["Belgeler", "Belgeler/Görüşme notları.txt"])
        XCTAssertEqual(try text(doc, "Belgeler/Görüşme notları.txt"), "İlk görüşme\n")
    }

    // MARK: zip limits

    func testZipOverTheEntryLimitIsListedInPart() throws {
        let data = Make.zip(names: (0..<500).map { "f\($0)" })
        let doc = try ArchiveInspector.open(data: data, name: "a.zip", depth: 0, budget: ScanBudget(maxEntries: 200))
        XCTAssertEqual(doc.listing.items.count, 200)
        XCTAssertEqual(doc.listing.partial, .entries(200))
        XCTAssertEqual(try text(doc, "f199"), "a")
        // Other modules rely on the strict initializer.
        XCTAssertEqual(try ZipArchive(source: DataSource(data)).entries.count, 500)
        let capped = try ZipArchive(source: DataSource(data), maxEntries: 10)
        XCTAssertEqual(capped.entries.count, 10)
        XCTAssertEqual(capped.declaredEntryCount, 500)
    }

    func testCutZipIsListedFromItsLocalHeaders() throws {
        for streamed in [false, true] {
            let files = (0..<50).map { Make.ZipFile(name: "dir/f\($0).txt", data: Data("content \($0)\n".utf8), streamed: streamed) }
            let full = Make.zip(files)
            let doc = try ArchiveInspector.open(data: Data(full.prefix(full.count / 3)), name: "a.zip", depth: 0)
            XCTAssertEqual(doc.kind, .zip)
            XCTAssertGreaterThan(doc.listing.items.count, 20)
            XCTAssertEqual(doc.listing.partial, .damaged("the data ends early"))
            XCTAssertEqual(try text(doc, "dir/f3.txt"), "content 3\n")
            let last = try XCTUnwrap(doc.listing.items.last)            // may be cut in the middle
            _ = doc.content(for: last)
        }
        // Made by ditto, with deflated data and descriptors.
        let real = try Data(contentsOf: fixture("project.zip"))
        let cut = try ArchiveInspector.open(data: Data(real.prefix(real.count * 3 / 5)), name: "a.zip", depth: 0)
        XCTAssertEqual(try text(cut, "project/README.md"), try text(open("project.zip"), "project/README.md"))
        XCTAssertNotNil(cut.listing.partial)
    }

    func testZipErrorsAreShownInWords() {
        for e in [ZipArchive.ZipError.notZip, .truncated, .encrypted, .unsupportedMethod(99), .tooLarge(5), .suspiciousRatio, .corrupt("Deflate")] {
            let s = L10n.error(e)
            XCTAssertFalse(s.contains("ZipError") || s.contains("zip:"), s)
        }
        XCTAssertThrowsError(try ArchiveInspector.open(data: Data([0x50, 0x4B, 3, 4]) + Data(count: 10), name: "a.zip", depth: 0)) {
            XCTAssertEqual(L10n.error($0), "the data ends early")
        }
    }

    func testNestedArchivesStopAfterTwoLevels() throws {
        let outer = try open("nested.zip")
        guard case .nested(let l1) = outer.content(for: try item(outer, "level1.tar.gz")) else { return XCTFail("level 1") }
        XCTAssertEqual(l1.depth, 1)
        XCTAssertEqual(try text(l1, "one.txt"), "level one\n")
        guard case .nested(let l2) = l1.content(for: try item(l1, "level2.zip")) else { return XCTFail("level 2") }
        XCTAssertEqual(l2.depth, 2)
        XCTAssertEqual(try text(l2, "two.txt"), "level two\n")
        guard case .nestedTooDeep = l2.content(for: try item(l2, "level3.zip")) else { return XCTFail("level 3 must not open") }
    }

    func testSecretsAreNeverShown() throws {
        let doc = try open("mixed.zip")
        for p in ["keys/id_ed25519", "notes/config.txt"] {
            guard case .secret = doc.content(for: try item(doc, p)) else { XCTFail("\(p) must be masked"); continue }
        }
        guard case .image(let img) = doc.content(for: try item(doc, "img/photo.png")) else { return XCTFail("image") }
        XCTAssertEqual([img.width, img.height], [40, 30])
        guard case .binary(_, let n) = doc.content(for: try item(doc, "data/blob.bin")) else { return XCTFail("binary") }
        XCTAssertEqual(n, 512)
        let gz = try open("id_ed25519.gz")
        guard case .secret = gz.content(for: gz.listing.items[0]) else { return XCTFail("gz secret must be masked") }
        // Same content under a harmless stored name, opened as id_rsa.gz: the outer name counts too.
        let renamed = try ArchiveInspector.open(url: tempFile(try Data(contentsOf: fixture("readme.md.gz")), "id_rsa.gz"))
        guard case .secret = renamed.content(for: renamed.listing.items[0]) else { return XCTFail("outer name must count") }
    }

    func testTarVariants() throws {
        let doc = try open("project.tar")
        XCTAssertEqual(try item(doc, "project/link-to-readme").linkTarget, "README.md")
        XCTAssertEqual(try item(doc, "project/hard-readme").kind, .hardlink)
        XCTAssertEqual(try item(doc, "project/bin/run.sh").mode.map { $0 & 0o777 }, 0o755)
        XCTAssertTrue(doc.listing.items.contains { $0.path.hasSuffix("long-directory-name/file.txt") })
        XCTAssertEqual(try open("gnu-longname.tar").listing.items.map(\.path), ["g/" + String(repeating: "x", count: 150) + ".txt"])
        XCTAssertEqual(try open("pax.tar").listing.items.map(\.path), ["p/" + String(repeating: "ç", count: 120) + ".txt"])
        let cut = try open("truncated.tgz")
        XCTAssertFalse(cut.listing.items.isEmpty)
        guard case .damaged = cut.listing.partial else { return XCTFail("\(String(describing: cut.listing.partial))") }
    }

    func testSingleCompressedFiles() throws {
        for (name, codec, start) in [("readme.md.gz", Codec.gzip, readmeStart), ("notes.txt.bz2", .bzip2, readmeStart),
                                     ("data.json.xz", .xz, "{\n  \"name\""), ("log.txt.zst", .zstd, readmeStart),
                                     ("text.lz4", .lz4, readmeStart), ("text.lzma", .lzma, readmeStart),
                                     ("text.Z", .compress, readmeStart), ("page.html.br", .brotli, "<!doctype html>")] {
            let doc = try open(name)
            XCTAssertEqual(doc.kind, .compressed, name)
            XCTAssertEqual(doc.singleCodec, codec, name)
            XCTAssertNil(doc.singleError, name)
            guard case .text(let t) = doc.content(for: doc.listing.items[0]) else { XCTFail("\(name) must be text"); continue }
            XCTAssertTrue(t.text.hasPrefix(start), name)
            XCTAssertFalse(t.truncated, name)
        }
        let md = try open("readme.md.gz")
        XCTAssertEqual(md.gzipInfo?.originalName, "readme.md")
        XCTAssertEqual(md.listing.items[0].size, 1872)
        let multi = try open("multi.gz")
        XCTAssertEqual(multi.gzipInfo?.members, 2)
        XCTAssertEqual(String(decoding: multi.singleHead?.data ?? Data(), as: UTF8.self), "first member\nsecond member\n")
        let png = try open("photo.png.gz")
        guard case .image(let img) = png.content(for: png.listing.items[0]) else { return XCTFail("gz png") }
        XCTAssertEqual(img.width, 32)
        XCTAssertNotNil(try open("not-really.gz").singleError)
        // Cut in the middle: the part that decoded is still shown, with the damage noted.
        let cut = try ArchiveInspector.open(url: tempFile(try Data(contentsOf: fixture("readme.md.gz")).dropLast(20), "cut.gz"))
        XCTAssertNotNil(cut.singleError)
        XCTAssertFalse(cut.singleHead?.data.isEmpty ?? true)
        guard case .text = cut.content(for: cut.listing.items[0]) else { return XCTFail("partial text") }
    }

    func testConcatenatedStreamsAndBadChecksum() throws {
        let gz = try Data(contentsOf: fixture("readme.md.gz")), xz = try Data(contentsOf: fixture("data.json.xz"))
        for (data, codec, parts) in [(gz + gz + gz, Codec.gzip, 3), (xz + xz, .xz, 2), (xz + Data(count: 8) + xz, .xz, 2)] {
            let one = ArchiveInspector.readTolerant(try codec.decoder(over: SourceStream(DataSource(codec == .gzip ? gz : xz))), max: 1 << 20).0
            let (got, error) = ArchiveInspector.readTolerant(try codec.decoder(over: SourceStream(DataSource(data))), max: 1 << 20)
            XCTAssertNil(error)
            XCTAssertEqual(got.count, one.count * parts)
        }
        var bad = gz
        bad[bad.count - 6] ^= 0xFF
        let (got, error) = ArchiveInspector.readTolerant(try Codec.gzip.decoder(over: SourceStream(DataSource(bad))), max: 1 << 20)
        XCTAssertEqual(got.count, 1872, "data before the bad checksum is kept")
        XCTAssertNotNil(error)
    }

    func testLargeLZ4AndZstdAgainstReferenceTools() throws {
        // Dependent and independent LZ4 blocks, multi-block zstd: compare with the source bytes.
        var rng = SeededRNG(seed: 7)
        var data = Data()
        while data.count < 700_000 {
            if Bool.random(using: &rng) { data.append(Data((0..<Int.random(in: 1...400, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) })) }
            else { data.append(Data("the quick brown fox \(data.count % 977) ".utf8)) }
        }
        let src = try tempFile(data, "big.bin")
        for (tool, args, codec) in [("/opt/homebrew/bin/lz4", ["-9", "-BD"], Codec.lz4), ("/opt/homebrew/bin/lz4", ["-1", "-B4"], .lz4),
                                    ("/opt/homebrew/bin/zstd", ["-12"], .zstd), ("/usr/bin/gzip", [], .gzip),
                                    ("/usr/bin/bzip2", [], .bzip2), ("/opt/homebrew/bin/xz", ["-6"], .xz),
                                    ("/usr/bin/compress", [], .compress)] {
            guard FileManager.default.isExecutableFile(atPath: tool) else { continue }
            let packed = try runTool(tool, args + ["-c"], input: src)
            let dec = try codec.decoder(over: SourceStream(DataSource(packed)))
            let (got, error) = ArchiveInspector.readTolerant(dec, max: 2_000_000)
            XCTAssertNil(error, "\(tool) \(args)")
            XCTAssertEqual(got, data, "\(tool) \(args)")
        }
    }

    func testRarHeadersAndVolumes() throws {
        XCTAssertEqual(try open("project.rar").formatName, "RAR 5")
        XCTAssertEqual(try open("project-rar4.rar").formatName, "RAR 4")
        let v = try open("volume.part2.rar")
        XCTAssertEqual(v.listing.volume, VolumeInfo(number: 2, isFirst: false))
        XCTAssertTrue(v.warnings.contains { if case .multiVolume = $0 { return true }; return false })
    }

    func testEncryptedHeadersAreReportedNotFailed() throws {
        for name in ["encrypted-headers.rar", "encrypted-headers.7z"] {
            let doc = try open(name)
            XCTAssertTrue(doc.warnings.contains(.encryptedHeaders), "\(name): \(doc.warnings) \(String(describing: doc.listing.partial))")
            XCTAssertTrue(doc.listing.items.isEmpty, name)
        }
    }

    func testDeveloperPackages() throws {
        func row(_ file: String, _ key: String) throws -> String? { try open(file).summary?.rows.first { $0.key == key }?.value }
        XCTAssertEqual(try row("dikiz_demo-1.2.0-py3-none-any.whl", "Version"), "1.2.0")
        XCTAssertEqual(try row("Dikiz.Demo.2.0.1.nupkg", "Version"), "2.0.1")
        XCTAssertEqual(try row("dikiz-demo-0.3.0.vsix", "Version"), "0.3.0")
        XCTAssertEqual(try row("dikiz-demo.xpi", "Version"), "1.0.4")
        XCTAssertEqual(try row("dikiz-demo.crx", "Version"), "1.0.4")
        XCTAssertEqual(try row("dikiz-demo-0.9.1.gem", "Version"), "0.9.1")
        XCTAssertEqual(try row("dikiz-demo-0.4.2.crate", "Version"), "0.4.2")
        XCTAssertNotNil(try open("dikiz-web.war").summary)
        XCTAssertNotNil(try open("android-lib.aar").summary)
    }

    func testAppleArchives() throws {
        for name in ["demo.aar", "demo.yaa", "demo.xar", "demo.cpgz"] {
            let doc = try open(name)
            let hello = try XCTUnwrap(doc.listing.items.first { $0.name == "hello.txt" }, name)
            XCTAssertEqual(String(decoding: try doc.read(hello, limit: 100).data, as: UTF8.self), "hello apple archive\n", name)
        }
        XCTAssertEqual(try open("demo.xip").formatName, "XIP")
        XCTAssertEqual(try open("android-lib.aar").kind, .zip)
        XCTAssertNotNil(try open("Demo_27.3_27D42_Restore.ipsw").summary)
    }

    func testDebAndRpm() throws {
        for name in ["dikiz-demo_1.0-1_arm64.deb", "dikiz-demo-zst.deb"] {
            let doc = try open(name)
            XCTAssertEqual(doc.summary?.rows.first { $0.key == "Version" }?.value, "1.0-1", name)
            XCTAssertEqual(try text(doc, "usr/bin/dikiz-demo"), "#!/bin/sh\necho demo\n", name)
        }
        let rpm = try open("dikiz-demo-1.0-1.aarch64.rpm")
        XCTAssertEqual(rpm.kind, .rpm)
        XCTAssertEqual(try text(rpm, "usr/bin/dikiz-demo"), "#!/bin/sh\necho rpm demo\n")
    }

    func testComics() throws {
        for name in ["demo.cbz", "demo.cbr", "demo.cb7", "demo.cbt"] {
            let doc = try open(name)
            let pages = ComicBook.pages(of: doc)
            XCTAssertEqual(pages.map(\.name), ["page1.png", "page2.png", "page10.png"], name)
            let img = try XCTUnwrap(ComicBook.pageImage(doc, pages[0], maxPixels: 512), name)
            XCTAssertEqual([img.width, img.height], [60, 90], name)
        }
        XCTAssertEqual(ComicBook.title(try open("demo.cbz")), "Dikiz Comics #7: Synthetic Adventure")
    }

    func testEntryBudgetGivesPartialListing() throws {
        let doc = try ArchiveInspector.open(url: fixture("project.tgz"), budget: ScanBudget(time: 5, maxEntries: 3))
        XCTAssertEqual(doc.listing.items.count, 3)
        guard case .entries = doc.listing.partial else { return XCTFail("\(String(describing: doc.listing.partial))") }
        let bytes = try ArchiveInspector.open(url: fixture("project.tar"), budget: ScanBudget(time: 5, maxBytes: 1024))
        guard case .bytes = bytes.listing.partial else { return XCTFail("\(String(describing: bytes.listing.partial))") }
    }

    private func runTool(_ path: String, _ args: [String], input: URL) throws -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardInput = try FileHandle(forReadingFrom: input)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, path)
        return d
    }
}

/// xorshift: the same "random" data on every run.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}
