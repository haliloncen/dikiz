import AppKit
import Core
import RenderKit
import SecretSniff
import TextCore
import XCTest
@testable import PlainKit

/// Golden file next to this source (the bundle copy is read-only).
func golden(_ name: String, file: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

/// Per-test scratch folder for files that must have a special name (.env, .gitignore, ...).
final class Scratch {
    let dir: URL
    init() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("plainkit-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    func write(_ name: String, _ data: Data) -> URL {
        let url = dir.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
        return url
    }
    func copy(fixture name: String, as newName: String) -> URL {
        write(newName, (try? Data(contentsOf: fixture(name))) ?? Data())
    }
    deinit { try? FileManager.default.removeItem(at: dir) }
}

/// A window that is never ordered front: attaching a view runs the same layout and drawing as in
/// Quick Look without showing anything on the screen.
@MainActor
final class OffscreenWindow {
    let window: NSWindow
    init(_ view: NSView, size: CGSize = CGSize(width: 800, height: 600), appearance: NSAppearance.Name? = nil) {
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if let appearance { window.appearance = NSAppearance(named: appearance) }
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        window.contentView = root
        // The module's view alone over the whole window (DikizPreviewController.show puts it over the Dikiz bar, in a
        // PreviewComposition: AppexSupportTests).
        view.frame = root.bounds
        view.autoresizingMask = [.width, .height]
        root.addSubview(view)
        display()
    }
    func display() {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }
    func close() {
        window.contentView = nil
        window.close()
    }
}

class PlainTestCase: XCTestCase {
    var scratch: Scratch!
    override func setUp() {
        super.setUp()
        DisplayLanguage.override = .english
        scratch = Scratch()
    }
    override func tearDown() {
        scratch = nil
        DisplayLanguage.override = nil
        super.tearDown()
    }
}

// MARK: - Hex dump

final class HexDumpTests: PlainTestCase {
    func testFormatMatchesHexdumpC() {
        let data = Data((0..<20).map { UInt8($0 * 13 & 0xFF) } + Array("Hi!".utf8))
        let expected = """
        00000000  00 0d 1a 27 34 41 4e 5b  68 75 82 8f 9c a9 b6 c3  |...'4AN[hu......|
        00000010  d0 dd ea f7 48 69 21                              |....Hi!|

        """
        XCTAssertEqual(HexDump.format(data), expected)
        XCTAssertEqual(HexDump.format(Data()), "")
    }

    func testLimitAndGolden() {
        let data = SyntheticBinaries.blob(count: 100_000)
        let text = HexDump.format(data)
        XCTAssertEqual(text.split(separator: "\n").count, HexDump.maxBytes / 16)
        XCTAssertNil(Golden.checkText(HexDump.format(SyntheticBinaries.blob(count: 300)), golden: golden("hexdump-300.txt")))
    }
}

// MARK: - Text sniffing and decoding

final class TextSnifferTests: PlainTestCase {
    func decode(_ name: String, as fileName: String? = nil) throws -> PlainText? {
        let data = try Data(contentsOf: fixture(name))
        return TextSniffer.decode(data, fileName: fileName ?? name, truncated: false, totalBytes: Int64(data.count))
    }

    func testWindows1254TurkishIsDecodedCorrectly() throws {
        let t = try XCTUnwrap(try decode("tr-cp1254.txt"))
        XCTAssertEqual(t.encodingName, "Windows-1254")
        XCTAssertTrue(t.text.hasPrefix("Pijamalı hasta yağız şoföre çabucak güvendi."))
        XCTAssertTrue(t.text.contains("İĞÜŞÖÇ ığüşöç"))
        XCTAssertEqual(t.lineEnding, .lf)
    }

    func testISO88599TurkishLettersSurvive() throws {
        let t = try XCTUnwrap(try decode("tr-iso8859-9.txt"))
        XCTAssertTrue(t.text.contains("İĞÜŞÖÇ ığüşöç"))
    }

    func testUTF16WithoutBOM() throws {
        let t = try XCTUnwrap(try decode("utf16le-nobom.txt"))
        XCTAssertEqual(t.encodingName, "UTF-16LE")
        XCTAssertTrue(t.text.hasPrefix("UTF-16 without BOM: Türkçe metin"))
    }

    func testCRLFAndUTF8() throws {
        XCTAssertEqual(try decode("crlf-notes.txt")?.lineEnding, .crlf)
        XCTAssertEqual(try decode("notes")?.encodingName, "UTF-8")
    }

    func testNFOUsesCP437() throws {
        let t = try XCTUnwrap(try decode("cp437.nfo"))
        XCTAssertEqual(t.encodingName, "DOS (CP437)")
        XCTAssertTrue(t.text.hasPrefix("╔══"))
        XCTAssertTrue(t.text.contains("░▒▓█ synthetic nfo █▓▒░"))
        // The same bytes under another name follow the Windows order (not CP437).
        XCTAssertNotEqual(try decode("cp437.nfo", as: "cp437.txt")?.encodingName, "DOS (CP437)")
        // UTF-8 .nfo stays UTF-8 (Kodi metadata files are XML in UTF-8).
        let xml = Data("<?xml version=\"1.0\"?><movie><title>Dağ</title></movie>".utf8)
        XCTAssertEqual(TextSniffer.decode(xml, fileName: "movie.nfo", truncated: false, totalBytes: 10)?.encodingName, "UTF-8")
    }

    func testBinaryDetection() {
        XCTAssertTrue(TextSniffer.looksBinary(Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 0])))
        // No NUL but full of control bytes: binary, not "Windows-1254 text".
        XCTAssertTrue(TextSniffer.looksBinary(Data((0..<400).map { UInt8(1 + ($0 % 8)) })))
        XCTAssertFalse(TextSniffer.looksBinary(Data("plain text\twith tabs\r\n\u{1B}[31mred\u{1B}[0m\n".utf8)))
        XCTAssertFalse(TextSniffer.looksBinary(Data()))
        XCTAssertNil(TextSniffer.decode(Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0x0D]), fileName: "x", truncated: false, totalBytes: 8))
    }

    func testBinaryStart() {
        let (installer, textLength) = SyntheticBinaries.selfExtracting(textBytes: 10_000, payloadBytes: 60_000)
        XCTAssertFalse(TextSniffer.looksBinary(installer)) // the first 8 KB are text
        XCTAssertEqual(TextSniffer.binaryStart(installer), textLength)
        // Payload behind the first 64 KB.
        let (late, lateLength) = SyntheticBinaries.selfExtracting(textBytes: 150_000, payloadBytes: 60_000)
        XCTAssertEqual(TextSniffer.binaryStart(late), lateLength)
        // Text of any kind has no binary part: a log with a few stray NULs, ANSI colours, CP1254, UTF-16.
        var log = Data(String(repeating: "2026-12-19 12:00:00 \u{1B}[31merror\u{1B}[0m something\n", count: 4000).utf8)
        for at in [20_000, 90_000, 150_000] { log[at] = 0 }
        XCTAssertNil(TextSniffer.binaryStart(log))
        let turkish = String(repeating: "Pijamalı hasta yağız şoföre çabucak güvendi.\n", count: 500)
        XCTAssertNil(TextSniffer.binaryStart(turkish.data(using: .windowsCP1254)!))
        XCTAssertNil(TextSniffer.binaryStart(turkish.data(using: .utf16LittleEndian)!))
        XCTAssertNil(TextSniffer.binaryStart(Data([0xFF, 0xFE]) + turkish.data(using: .utf16LittleEndian)!))
        XCTAssertNil(TextSniffer.binaryStart(Data()))
        XCTAssertEqual(TextSniffer.binaryStart(SyntheticBinaries.blob(count: 100)), 0)
    }

    func testTruncatedUTF8TailIsTrimmed() {
        var data = Data("ağaç".utf8)
        data.removeLast() // cut inside "ç"
        let t = TextSniffer.decode(data, fileName: "x", truncated: true, totalBytes: 100)
        XCTAssertEqual(t?.encodingName, "UTF-8")
        XCTAssertEqual(t?.text, "ağa")
        XCTAssertEqual(t?.truncated, true)
    }

    func testTruncatedUTF16TailIsTrimmed() {
        for (encoding, bom) in [(String.Encoding.utf16LittleEndian, [UInt8]([0xFF, 0xFE])), (.utf16BigEndian, [0xFE, 0xFF]), (.utf16LittleEndian, []), (.utf16BigEndian, [])] {
            let whole = Data(bom) + "plain words first, then one emoji 😀".data(using: encoding)!
            for cut in 0...4 {
                let t = TextSniffer.decode(whole.dropLast(cut), fileName: "x", truncated: true, totalBytes: 100)
                XCTAssertEqual(t?.text, cut == 0 ? "plain words first, then one emoji 😀" : "plain words first, then one emoji ", "\(encoding) -\(cut)")
            }
        }
    }

    func testLongLinesAreFolded() {
        let line = String(repeating: "x", count: 12_000)
        let folded = TextSniffer.foldLongLines("a\n" + line + "\nb")
        XCTAssertNotNil(folded)
        XCTAssertEqual(folded?.split(separator: "\n").map(\.count), [1, 5000, 5000, 2000, 1])
        XCTAssertNil(TextSniffer.foldLongLines("short\nlines\n"))
        XCTAssertEqual(TextSniffer.longestLine("ab\nabcd\r\nabc"), 4)
    }
}

// MARK: - .env masking

final class EnvMaskingTests: PlainTestCase {
    func testMaskValuesKeepKeysAndComments() throws {
        let text = try String(contentsOf: fixture("env.fixture"), encoding: .utf8)
        let r = EnvMasking.mask(text)
        XCTAssertEqual(r.maskedValues, 4)
        XCTAssertEqual(r.text, """
        # sample settings
        DATABASE_URL=••••••
        export API_TOKEN="••••••"
        MULTI='••••••'

        EMPTY=
        PORT = ••••••

        """)
        XCTAssertFalse(r.text.contains("postgres"))
        XCTAssertFalse(r.text.contains("tok-123456"))
        XCTAssertFalse(r.text.contains("line two"))
    }

    func testCRLFAndKeysOnly() {
        let r = EnvMasking.mask("A=1\r\nB=\"2\"\r\n")
        XCTAssertEqual(r.text, "A=••••••\r\nB=\"••••••\"\r\n")
        XCTAssertEqual(EnvMasking.keysOnly("# c\nA=1\n\nB=2\n"), "A=••••••\nB=••••••")
    }
}

// MARK: - Names

final class NameRoutingTests: PlainTestCase {
    func testEnvNames() {
        for n in [".env", ".env.local", ".env.production", "prod.env", ".flaskenv", ".dev.vars", ".env~", ".env-prod", ".env_prod", ".env.bak", ".ENV", "..env.swp"] {
            XCTAssertEqual(EnvMasking.dialect(forFileName: n), .dotenv, n)
        }
        // Templates are env files too: masked like the rest (owner rule, 2026-12-19).
        for n in [".env.example", ".env.sample", ".env.template", ".env-example", ".env_sample", ".env.example~", "prod.env.dist", ".env.defaults", ".env.dist"] {
            XCTAssertEqual(EnvMasking.dialect(forFileName: n), .dotenv, n)
        }
        for n in [".envrc", ".envrc.local", ".envrc~", ".envrc.example"] { XCTAssertEqual(EnvMasking.dialect(forFileName: n), .shell, n) }
        for n in ["env", "environment.swift", ".environment", "~", ".bak"] {
            XCTAssertNil(EnvMasking.dialect(forFileName: n), n)
        }
    }

    func testPatternFilesAndGrammarPaths() {
        XCTAssertTrue(NameRouting.isPatternFile(".gitignore"))
        XCTAssertTrue(NameRouting.isPatternFile("CODEOWNERS"))
        XCTAssertFalse(NameRouting.isPatternFile("Dockerfile"))
        XCTAssertEqual(NameRouting.grammarPath(for: "Dockerfile"), "Dockerfile")
        // Same grammar as CodePreview (Justfile once got the Makefile grammar, Caddyfile shell).
        XCTAssertEqual(PlainColouring.languageID(fileName: "Justfile", text: "build:\n\tswift build"), "just")
        XCTAssertEqual(PlainColouring.languageID(fileName: "Caddyfile", text: "example.com {\n\troot * /srv\n}"), "conf")
    }

    func testShebangAndBadge() {
        XCTAssertEqual(NameRouting.shebangInterpreter("#!/usr/bin/env -S python3 -u"), "python3")
        XCTAssertEqual(NameRouting.shebangInterpreter("#!/bin/zsh"), "zsh")
        XCTAssertNil(NameRouting.shebangInterpreter("echo"))
        XCTAssertEqual(NameRouting.badge(fileName: "deploy", firstLine: "#!/usr/bin/env bash"), "BASH")
        XCTAssertEqual(NameRouting.badge(fileName: "info.nfo", firstLine: "x"), "NFO")
        XCTAssertNil(NameRouting.badge(fileName: ".gitignore", firstLine: "node_modules/"))
    }

    func testColouringPicksGrammarsByName() {
        XCTAssertNotNil(PlainColouring.languageID(fileName: "Dockerfile", text: "FROM x"))
        XCTAssertNotNil(PlainColouring.languageID(fileName: "Justfile", text: "build:\n\tswift build"))
        XCTAssertNotNil(PlainColouring.languageID(fileName: "Brewfile", text: "brew \"git\""))
        XCTAssertNotNil(PlainColouring.languageID(fileName: "deploy", text: "#!/bin/sh\necho"))
        XCTAssertNil(PlainColouring.languageID(fileName: "LICENSE", text: "MIT License"))
        XCTAssertNil(PlainColouring.languageID(fileName: "notes", text: "hello"))
    }

    func testIgnoreColouringUsesSeveralColours() throws {
        let text = try String(contentsOf: fixture("gitignore.fixture"), encoding: .utf8)
        let a = IgnoreColouring.attributed(text, fontSize: 12)
        var colours = Set<NSColor>()
        a.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: a.length)) { v, _, _ in
            if let c = v as? NSColor { colours.insert(c) }
        }
        XCTAssertGreaterThanOrEqual(colours.count, 3)
        XCTAssertEqual(a.string, text)
    }
}

// MARK: - Binary formats

final class BinaryInspectorTests: PlainTestCase {
    func testThinMachO() throws {
        let data = SyntheticBinaries.machO()
        let file = try XCTUnwrap(MachO.parse(head: data, fileSize: Int64(data.count), source: MachO.memorySource(data)))
        XCTAssertFalse(file.universal)
        let s = try XCTUnwrap(file.primary)
        XCTAssertEqual(s.cpu, "arm64")
        XCTAssertEqual(s.fileType, 2)
        XCTAssertEqual(s.platform, "macOS")
        XCTAssertEqual(s.minOS, "15.0")
        XCTAssertEqual(s.sdk, "26.2")
        XCTAssertEqual(s.uuid, "10111213-1415-1617-1819-1A1B1C1D1E1F")
        XCTAssertEqual(s.dylibs, ["/usr/lib/libSystem.B.dylib", "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"])
        XCTAssertEqual(s.rpaths, ["@executable_path/../Frameworks"])
        XCTAssertEqual(s.signature, CodeSignatureInfo(identifier: "works.example.tool", teamID: "FAKETEAM01", adHoc: false, hardenedRuntime: true))
        XCTAssertEqual(s.segments.map(\.name), ["__PAGEZERO", "__TEXT"])
        XCTAssertFalse(s.truncated)
    }

    func testUniversalMachOAndGoldenDocument() throws {
        let data = SyntheticBinaries.universal()
        let info = BinaryInspector.inspect(head: data, fileSize: Int64(data.count), url: nil)
        XCTAssertEqual(info.title, "Mach-O universal binary")
        XCTAssertEqual(info.machO?.architectures, ["x86_64", "arm64"])
        XCTAssertEqual(info.machO?.slices.count, 2)
        XCTAssertEqual(info.machO?.primary?.cpu, "arm64")
        XCTAssertTrue(info.rows.contains(PlainRow("Signature", "works.example.fat · ad hoc")))
        let thin = SyntheticBinaries.machO(installName: "@rpath/Tool.dylib")
        let thinInfo = BinaryInspector.inspect(head: thin, fileSize: Int64(thin.count), url: nil)
        let doc = BinaryDocument.plainText(info: thinInfo, hex: HexDump.format(thin.prefix(256)))
        XCTAssertNil(Golden.checkText(doc, golden: golden("macho-thin.txt")))
        XCTAssertNil(Golden.checkText(BinaryDocument.plainText(info: info, hex: ""), golden: golden("macho-universal.txt")))
    }

    func testOtherMachOShapes() throws {
        let be = SyntheticBinaries.machO32BE()
        let f = try XCTUnwrap(MachO.parse(head: be, fileSize: Int64(be.count), source: MachO.memorySource(be)))
        XCTAssertEqual(f.primary?.cpu, "ppc")
        XCTAssertEqual(f.primary?.is64, false)
        XCTAssertEqual(f.primary?.minOS, "10.4")
        XCTAssertEqual(f.primary?.platform, "macOS")
        let java = SyntheticBinaries.javaClass()
        XCTAssertNil(MachO.parse(head: java, fileSize: 64, source: MachO.memorySource(java)))
        let info = BinaryInspector.inspect(head: java, fileSize: 64, url: nil)
        XCTAssertEqual(info.title, "Java class file")
        XCTAssertTrue(info.rows.contains(PlainRow("Version", "52 (Java 8)")))
    }

    func testRealSystemBinaryParses() throws {
        let url = URL(fileURLWithPath: "/bin/ls")
        let head = try FileReading.prefix(of: url, maxBytes: HexDump.maxBytes)
        let info = BinaryInspector.inspect(head: head, fileSize: FileReading.size(of: url) ?? 0, url: url)
        let file = try XCTUnwrap(info.machO)
        XCTAssertTrue(file.architectures.contains { $0.hasPrefix("arm64") })
        XCTAssertEqual(file.primary?.fileType, 2)
        XCTAssertNotNil(file.primary?.signature?.identifier)
        XCTAssertFalse(file.primary?.dylibs.isEmpty ?? true)
    }

    func testELFAndPE() {
        let elf = BinaryInspector.inspect(head: SyntheticBinaries.elf(), fileSize: 64, url: nil)
        XCTAssertEqual(elf.title, "ELF 64-bit shared object")
        XCTAssertTrue(elf.rows.contains(PlainRow("Machine", "AArch64")))
        XCTAssertTrue(elf.rows.contains(PlainRow("Byte order", "little-endian")))
        // Position-independent executables share ET_DYN with shared libraries.
        func title(_ data: Data, url: URL? = nil) -> String { BinaryInspector.inspect(head: data.prefix(HexDump.maxBytes), fileSize: Int64(data.count), url: url).title }
        for (is64, bigEndian) in [(true, false), (true, true), (false, false), (false, true)] {
            let bits = is64 ? "64" : "32"
            func elf(interpreter: Bool = false, flags1: UInt32? = nil) -> Data {
                SyntheticBinaries.elfDynamic(is64: is64, bigEndian: bigEndian, interpreter: interpreter, flags1: flags1)
            }
            XCTAssertEqual(title(elf()), "ELF \(bits)-bit shared object")
            XCTAssertEqual(title(elf(interpreter: true)), "ELF \(bits)-bit executable (PIE)")
            XCTAssertEqual(title(elf(flags1: 0x0800_0001)), "ELF \(bits)-bit executable (PIE)") // static PIE
            XCTAssertEqual(title(elf(flags1: 0x0000_0001)), "ELF \(bits)-bit shared object")
        }
        // The dynamic section of a large file lies behind the 64 KB that were read.
        let large = SyntheticBinaries.elfDynamic(flags1: 0x0800_0000, dynamicOffset: 200_000)
        XCTAssertEqual(title(large, url: scratch.write("static-pie", large)), "ELF 64-bit executable (PIE)")
        let pe = BinaryInspector.inspect(head: SyntheticBinaries.pe(), fileSize: 512, url: nil)
        XCTAssertEqual(pe.title, "Windows DLL (PE32+)")
        XCTAssertTrue(pe.rows.contains(PlainRow("Machine", "ARM64")))
        XCTAssertTrue(pe.rows.contains(PlainRow("Subsystem", "Windows console")))
        let exe = BinaryInspector.inspect(head: SyntheticBinaries.pe(machine: 0x8664, dll: false), fileSize: 512, url: nil)
        XCTAssertEqual(exe.title, "Windows executable (PE32+)")
        let dos = BinaryInspector.inspect(head: Data(Array("MZ".utf8) + [0, 0]), fileSize: 4, url: nil)
        XCTAssertEqual(dos.title, "DOS executable")
    }

    func testMagicNames() {
        func name(_ bytes: [UInt8], at offset: Int = 0) -> String {
            var d = [UInt8](repeating: 0, count: offset) + bytes
            d += [UInt8](repeating: 0, count: 600)
            return BinaryInspector.inspect(head: Data(d), fileSize: Int64(d.count), url: nil).title
        }
        XCTAssertEqual(name([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "PNG image")
        XCTAssertEqual(name([0x1F, 0x8B, 0x08]), "gzip compressed data")
        XCTAssertEqual(name(Array("SQLite format 3".utf8) + [0]), "SQLite 3 database")
        XCTAssertEqual(name(Array("ustar".utf8), at: 257), "tar archive")
        XCTAssertEqual(name(Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WEBP".utf8)), "WebP image")
        XCTAssertEqual(name(Array("bplist00".utf8)), "Binary property list")
        XCTAssertEqual(name([0x00, 0x00, 0x00, 0x01, 0x42, 0x75, 0x64, 0x31]), "Finder metadata (.DS_Store)")
        XCTAssertEqual(name([0x13, 0x37, 0x00, 0x42]), "Binary file")
        DisplayLanguage.override = .turkish
        XCTAssertEqual(name([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "PNG görüntüsü")
    }

    /// Finder's decimal units, as the Dikiz bar under the preview writes the same file's size (1 KB = 1000 bytes).
    func testByteStrings() {
        XCTAssertEqual(PlainStrings.byteString(512), "512 bytes")
        XCTAssertEqual(PlainStrings.byteString(1536), "2 KB")
        XCTAssertEqual(PlainStrings.byteString(65536), "66 KB")
        XCTAssertEqual(PlainStrings.byteString(1_500_000), "1.5 MB")
        XCTAssertEqual(PlainStrings.byteString(3_355_443), "3.4 MB")
        XCTAssertEqual(PlainStrings.byteString(5_000_000_000_001), "5 TB")
        XCTAssertEqual(PlainStrings.exactBytes(1234), "1 KB (1,234 bytes)")
        XCTAssertEqual(PlainStrings.exactBytes(582), "582 bytes", "under 1 KB the size is exact already")
        DisplayLanguage.override = .turkish
        XCTAssertEqual(PlainStrings.byteString(1_500_000), "1,5 MB")
        XCTAssertEqual(PlainStrings.byteString(512), "512 bayt")
        XCTAssertEqual(PlainStrings.exactBytes(1234), "1 KB (1.234 bayt)")
    }
}

/// Holistic review 2026-12-19: a Turkish (CP1254) .nfo was decoded as DOS art.
final class TurkishNFOTests: XCTestCase {
    func testTurkishNFOIsNotCP437() throws {
        let cp1254 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsLatin5.rawValue)))
        let text = "Şarkı listesi: Işık, Güneş, Çiçek, Öğle, Üzüm.\nBu dosya Türkçe yazıldı; ağaç, kuş, dağ.\n"
        let data = try XCTUnwrap(text.data(using: cp1254))
        let t = try XCTUnwrap(TextSniffer.decode(data, fileName: "bilgi.nfo", truncated: false, totalBytes: Int64(data.count)))
        XCTAssertNotEqual(t.encodingName, "DOS (CP437)")
        XCTAssertTrue(t.text.contains("Şarkı") && t.text.contains("ağaç"), t.text)
    }
}
