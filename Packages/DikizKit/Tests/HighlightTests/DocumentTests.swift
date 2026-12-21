import Core
import Foundation
import RenderKit
import SecretSniff
import TextCore
import XCTest
@testable import Highlight

final class DocumentTests: XCTestCase {
    func testEveryFixtureHasExpectedLanguage() throws {
        for name in allFixtures {
            let doc = try loadDocument(name)
            XCTAssertEqual(doc.languageID, fixtureLanguages[name], name)
            XCTAssertFalse(doc.chips.isEmpty, name)
            XCTAssertFalse(doc.text.isEmpty, name)
            // The shared index must describe the final text (after masking, swatches, wrapping).
            XCTAssertEqual(doc.lineIndex?.starts, LineIndex(doc.text as NSString).starts, name)
        }
    }

    /// Chips, summary and token scopes per line (golden text). English strings for stable output.
    func testGoldenDocuments() throws {
        L10n.turkish = false
        for name in allFixtures {
            let doc = try loadDocument(name)
            if let diff = Golden.checkText(describe(doc), golden: goldenURL("doc-\(name).txt")) {
                XCTFail("\(name): \(diff)")
            }
        }
    }

    private func chipTexts(_ name: String) throws -> [String] { try loadDocument(name).chips.map(\.text) }

    func testSummaries() throws {
        L10n.turkish = false
        let scene = try loadDocument("main.tscn")
        XCTAssertTrue(scene.summary.contains { $0.title == "Scene tree" && $0.rows.contains("  Player (CharacterBody2D)") }, "\(scene.summary)")
        XCTAssertTrue(scene.summary.contains { $0.title == "External resources" && $0.rows.contains("Script: res://player.gd") })
        XCTAssertTrue(scene.chips.contains { $0.text == "5 nodes" })
        let tex = try loadDocument("paper.tex")
        XCTAssertEqual(tex.summary.first?.rows, ["“A Synthetic Paper”", "Introduction  ·7", "  Background  ·10", "Conclusion  ·14"])
        let bib = try loadDocument("refs.bib")
        XCTAssertEqual(bib.summary.first?.rows.count, 2)
        XCTAssertTrue(bib.summary.first?.rows.first?.contains("On Synthetic Data") == true, "\(bib.summary)")
        let scad = try loadDocument("box.scad")
        XCTAssertTrue(scad.summary.first?.rows.contains { $0.contains("width = 40") } == true, "\(scad.summary)")
        XCTAssertTrue(try chipTexts("app.js.map").contains("3 sources"))
        XCTAssertTrue(try chipTexts("yarn.lock").contains { $0.contains("2 packages") })
        XCTAssertTrue(try chipTexts("Cargo.lock").contains { $0.contains("2 packages") })
        XCTAssertTrue(try chipTexts("change.diff").contains("+3 −2"))
        let jsonl = try loadDocument("events.jsonl")
        XCTAssertTrue(jsonl.chips.contains { $0.text == "4 records" } && jsonl.chips.contains { $0.text == "1 invalid" }, "\(jsonl.chips)")
        XCTAssertTrue(jsonl.text.contains("INVALID JSON"))
        XCTAssertTrue(try chipTexts("compose.yaml").contains("Docker Compose"))
        let k8s = try chipTexts("k8s.yaml")
        XCTAssertTrue(k8s.contains("Service, Deployment") && k8s.contains("2 documents"), "\(k8s)")
    }

    func testEnvValuesAreMasked() throws {
        let doc = try loadDocument("app.env")
        XCTAssertTrue(doc.valuesMasked)
        XCTAssertFalse(doc.text.contains("fake-password"))
        XCTAssertFalse(doc.text.contains("line two"))
        XCTAssertTrue(doc.text.contains(EnvMasking.mask))
        XCTAssertTrue(doc.text.contains("API_TOKEN"))
        XCTAssertFalse(doc.text.contains("inline comment")) // what follows a value is hidden too
        let open = try loadDocument("app.env", maskEnvValues: false)
        XCTAssertFalse(open.valuesMasked)
        XCTAssertTrue(open.hasMaskableValues)
        XCTAssertTrue(open.text.contains("fake-password"))
        // Templates are masked like any env file (owner rule: no exceptions); Show values reveals them.
        let dir = try tempDirectory()
        for name in [".env.example", ".env.sample", ".env.defaults", ".env.template", ".env.dist", "prod.env.dist"] {
            let template = try write("API_TOKEN=fake-template-value\n", name, in: dir)
            guard case .document(let t) = try CodeDocument.load(url: template) else { return XCTFail(name) }
            XCTAssertFalse(t.text.contains("fake-template-value"), name)
            XCTAssertTrue(t.valuesMasked && t.hasMaskableValues, name)
            XCTAssertEqual(t.languageID, "dotenv", name)
            let source = try XCTUnwrap(t.source)
            XCTAssertTrue(CodeDocument.prepare(decoded: source, fileName: name, maskEnvValues: false, maskVPNKeys: false).text.contains("fake-template-value"), name)
        }
        let envrc = try write("use nix\n[ -z \"$T\" ] && export T=fake-token\n", ".envrc", in: dir)
        guard case .document(let shell) = try CodeDocument.load(url: envrc) else { return XCTFail("envrc") }
        XCTAssertEqual(shell.languageID, "shell")
        XCTAssertEqual(shell.text, "use nix\n[ -z \"$T\" ] && export T=\(EnvMasking.mask)\n")
    }

    /// Private and preshared keys are hidden whatever the env setting says.
    func testWireGuardKeysAreHidden() throws {
        L10n.turkish = false
        for setting in [true, false] {
            let doc = try loadDocument("wg0.conf", maskEnvValues: setting)
            XCTAssertTrue(doc.valuesMasked && doc.hasMaskableValues)
            XCTAssertTrue(doc.text.contains("PrivateKey = \(VPNConfig.mask)\n") && doc.text.contains("PresharedKey = \(VPNConfig.mask)\n"), doc.text)
            XCTAssertTrue(doc.text.contains("#PrivateKey = \(VPNConfig.mask)\n"), doc.text)
            XCTAssertTrue(doc.text.contains("PublicKey = cHVibGlj"), doc.text)
            XCTAssertTrue(doc.chips.contains { $0.text == "WireGuard" } && doc.chips.contains { $0.text == "Values hidden" })
        }
        let source = try XCTUnwrap(try loadDocument("wg0.conf").source)
        XCTAssertTrue(CodeDocument.prepare(decoded: source, fileName: "wg0.conf", maskVPNKeys: false).text.contains("PrivateKey = ZmFr"))
    }

    func testJSONLinesChips() throws {
        L10n.turkish = false
        let dir = try tempDirectory()
        let many = try write((0..<1_000).map { "{\"id\":\($0)}" }.joined(separator: "\n") + "\n", "many.jsonl", in: dir)
        guard case .document(let doc) = try CodeDocument.load(url: many) else { return XCTFail("text") }
        XCTAssertTrue(doc.chips.contains(CodeDocument.Chip("1,000 records")) && doc.chips.contains(CodeDocument.Chip("Showing first 200 records", emphasis: true)), "\(doc.chips)")
        // 9 MB: only the first 2 MB are read, so the count is partial and no record is broken.
        let record = "{\"id\":1,\"text\":\"" + String(repeating: "x", count: 980) + "\"}\n"
        let huge = try write(String(repeating: record, count: 9 << 20 / record.utf8.count), "huge.jsonl", in: dir)
        guard case .document(let cut) = try CodeDocument.load(url: huge) else { return XCTFail("text") }
        let whole = Limits.textShownBytesWhenHuge / record.utf8.count
        XCTAssertTrue(cut.chips.contains(CodeDocument.Chip("\(L10n.fmt(whole))+ records")), "\(cut.chips)")
        XCTAssertFalse(cut.chips.contains { $0.text.contains("invalid") }, "\(cut.chips)")
    }

    func testSourceMapWithLateMappings() throws {
        L10n.turkish = false
        let doc = try loadDocument("bundle.min.js.map")
        XCTAssertTrue(doc.chips.contains { $0.text == "3 sources" }, "\(doc.chips)")
        XCTAssertEqual(doc.summary.first?.rows.first, "../src/index.ts")
    }

    func testDiffLinesAndLockfileNames() throws {
        L10n.turkish = false
        let patch = try loadDocument("feature.patch")
        XCTAssertTrue(patch.chips.contains { $0.text == "+1 −2" }, "\(patch.chips)")
        XCTAssertEqual(patch.diffLines.count, patch.lineIndex?.count)
        XCTAssertTrue(try chipTexts("package-lock.json").contains("npm · 2 packages"))
        XCTAssertTrue(try chipTexts("Gemfile.lock").contains("Bundler · 4 packages"))
        XCTAssertEqual(CodeLanguages.languageID(forFileName: "yarn.lock", content: "__metadata:\n  version: 8\n"), "yaml")
    }

    func testColourChunksCoverTheDocument() {
        for lines in [[], [10], Array(repeating: 10, count: 2_000), Array(repeating: 3_999, count: 50), [100_000, 5, 5], [5, 100_000, 5]] {
            let index = LineIndex(lines.map { String(repeating: "x", count: $0) }.joined(separator: "\n"))
            let chunks = ColourChunks(index)
            var next = 0
            for c in 0..<chunks.count {
                let r = chunks.lines(c)
                XCTAssertEqual(r.lowerBound, next)
                XCTAssertLessThanOrEqual(r.count, ColourChunks.maxLines)
                for line in r { XCTAssertEqual(chunks.chunk(containing: line), c) }
                next = r.upperBound
            }
            XCTAssertEqual(next, index.count)
        }
    }

    /// Minified code is broken into lines that are all coloured.
    func testMinifiedCodeIsBrokenAndColoured() throws {
        L10n.turkish = false
        let dir = try tempDirectory()
        let source = try String(contentsOf: fixture("app.min.js"), encoding: .utf8)
        let js = String(repeating: String(try XCTUnwrap(source.split(separator: "\n").last)), count: 60)
        let css = String(repeating: ".a,.b:hover{color:#fff;margin:0 auto}@media print{p{display:none}}", count: 400)
        for (name, text, words) in [("a.min.js", js, "function"), ("b.ts", js, "function"), ("c.min.css", css, "color")] {
            guard case .document(let doc) = try CodeDocument.load(url: try write(text, name, in: dir)) else { return XCTFail(name) }
            XCTAssertTrue(doc.chips.contains { $0.text == L10n.prettyPrinted }, "\(name): \(doc.chips)")
            let index = try XCTUnwrap(doc.lineIndex)
            XCTAssertLessThan(index.longestLine, 400, name)
            let prepared = CodePreview.prepare(doc, palette: CodePalette(mode: .light))
            let runs = prepared.colourer.runs(lines: 0..<index.count)
            let last = (doc.text as NSString).range(of: words, options: .backwards)
            XCTAssertTrue(runs.contains { NSLocationInRange(last.location, $0.range) }, "\(name): the end is not coloured")
        }
        // Nothing to break at: wrapped pieces stay short enough to be coloured.
        guard case .document(let data) = try CodeDocument.load(url: try write("x=" + String(repeating: "a+", count: 10_000) + "1", "d.js", in: dir)) else { return XCTFail("d.js") }
        XCTAssertLessThanOrEqual(data.lineIndex?.longestLine ?? .max, Limits.longLineNoColour)
        // A written file keeps its own line numbers around one long line.
        let written = String(repeating: "call();\n", count: 20) + "const d = [" + (0..<3_000).map(String.init).joined(separator: ",") + "];\nlast();\n"
        guard case .document(let w) = try CodeDocument.load(url: try write(written, "w.js", in: dir)) else { return XCTFail("w.js") }
        guard case let .mapped(source, _) = w.lineNumbers else { return XCTFail("\(w.lineNumbers)") }
        XCTAssertEqual(source[(w.lineIndex?.count ?? 0) - 1], 21)
        XCTAssertTrue(w.text.hasSuffix("];\nlast();\n"))
    }

    func testMinifiedJSONIsPrettyPrinted() throws {
        let dir = try tempDirectory()
        let items = (0..<200).map { "{\"id\":\($0),\"name\":\"item \($0)\"}" }.joined(separator: ",")
        let url = try write("{\"items\":[\(items)]}", "data.json", in: dir)
        guard case .document(let doc) = try CodeDocument.load(url: url) else { return XCTFail("text") }
        XCTAssertGreaterThan(LineIndex(doc.text as NSString).count, 400)
        XCTAssertTrue(doc.chips.contains { $0.text == L10n.prettyPrinted })
        let xmlURL = try write("<r>" + String(repeating: "<i a=\"1\">x</i>", count: 300) + "</r>", "data.xml", in: dir)
        guard case .document(let xml) = try CodeDocument.load(url: xmlURL) else { return XCTFail("text") }
        XCTAssertGreaterThan(LineIndex(xml.text as NSString).count, 250)
    }

    func testLongLinesAreWrappedAndNumbered() throws {
        let dir = try tempDirectory()
        let url = try write("first\n" + String(repeating: "abcdefghi ", count: 2_000) + "\nlast\n", "notes.txt", in: dir)
        guard case .document(let doc) = try CodeDocument.load(url: url) else { return XCTFail("text") }
        guard case let .mapped(source, continuation) = doc.lineNumbers else { return XCTFail("\(doc.lineNumbers)") }
        XCTAssertEqual(source.first, 0)
        XCTAssertEqual(source.last, 2)
        // 20,000 characters in pieces of 4,000, the longest that are still coloured.
        XCTAssertEqual(continuation.filter { $0 }.count, 4)
        XCTAssertLessThanOrEqual(LineIndex(doc.text as NSString).longestLine, Limits.longLineNoColour)
    }

    func testLogEscapesBecomeRuns() throws {
        let doc = try loadDocument("server.out")
        XCTAssertFalse(doc.text.contains("\u{1b}"))
        XCTAssertFalse(doc.ansiRuns.isEmpty)
        XCTAssertTrue(doc.text.contains("ERROR [main]"))
    }

    func testCSSSwatches() throws {
        let doc = try loadDocument("sample.css")
        XCTAssertGreaterThanOrEqual(doc.swatches.count, 4)
        // The text is the file's own: copying must not add characters.
        XCTAssertEqual(doc.text, try String(contentsOf: fixture("sample.css"), encoding: .utf8))
        for s in doc.swatches {
            XCTAssertNotNil(CSSColours.parse((doc.text as NSString).substring(with: s.range)))
        }
        func found(_ css: String) -> [String] { CSSColours.swatches(in: css).map { (css as NSString).substring(with: $0.range) } }
        XCTAssertEqual(found("#fade { color: #abc }\na:hover #bad, #dad{border:1px solid rgb(1, 2, 3);background:#FFF}"), ["#abc", "rgb(1, 2, 3)", "#FFF"])
        XCTAssertEqual(found("$brand: #0969da;\n:root { --x: #12345678 }\n.a { .b:is(#add) { color: red } }"), ["#0969da", "#12345678"])
        XCTAssertEqual(CSSColours.parse("#0969da").map { Int(($0.0 * 255).rounded()) }, 9)
        let hsl = CSSColours.parse("hsl(120, 100%, 50%)")
        XCTAssertEqual(hsl?.1 ?? 0, 1, accuracy: 0.01)
        XCTAssertNil(CSSColours.parse("#12"))
        XCTAssertNil(CSSColours.parse("rgb(a, b, c)"))
    }

    func testLargeFilePolicies() throws {
        let dir = try tempDirectory()
        let line = "const value = compute(\"some text\", 42); // synthetic line\n"
        let big = try write(String(repeating: line, count: 3 * 1_048_576 / line.utf8.count), "big.js", in: dir)
        guard case .document(let visible) = try CodeDocument.load(url: big) else { return XCTFail("text") }
        XCTAssertEqual(visible.colourMode, .visibleOnly)
        XCTAssertFalse(visible.chips.contains { $0.text.hasPrefix("Showing first") })
        let huge = try write(String(repeating: line, count: 9 * 1_048_576 / line.utf8.count), "huge.js", in: dir)
        guard case .document(let cut) = try CodeDocument.load(url: huge) else { return XCTFail("text") }
        XCTAssertTrue(cut.chips.contains { $0.text == L10n.showingFirst(Int64(cut.text.utf8.count), of: 9 * 1_048_576 / Int64(line.utf8.count) * Int64(line.utf8.count)) }, "\(cut.chips)")
        XCTAssertLessThanOrEqual(cut.text.utf8.count, Limits.textShownBytesWhenHuge)
        let logLine = "2026-12-19 10:00:00 INFO tick\n"
        let log = try write(String(repeating: logLine, count: 5 * 1_048_576 / logLine.utf8.count) + "LAST LINE\n", "big.log", in: dir)
        guard case .document(let tail) = try CodeDocument.load(url: log) else { return XCTFail("text") }
        XCTAssertTrue(tail.scrollToEnd)
        XCTAssertTrue(tail.text.hasSuffix("LAST LINE\n"))
    }

    func testBinaryAndSecretAndVideo() throws {
        let dir = try tempDirectory()
        let macho = dir.appendingPathComponent("tool.js")
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0]).write(to: macho)
        guard case .binary(let kind, _) = try CodeDocument.load(url: macho) else { return XCTFail("binary") }
        XCTAssertEqual(kind, "Mach-O")
        let pem = try write("-----BEGIN PRIVATE KEY-----\nMIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n-----END PRIVATE KEY-----\n", "key.txt", in: dir)
        guard case .secret = try CodeDocument.load(url: pem) else { return XCTFail("secret") }
        let video = dir.appendingPathComponent("clip.ts")
        try syntheticTransportStream(packets: 40).write(to: video)
        guard case .transportStream(let info, let size) = try CodeDocument.load(url: video) else { return XCTFail("video") }
        XCTAssertEqual(info?.streams, ["H.264 video", "AAC audio"])
        XCTAssertEqual(info?.packets, 40)
        XCTAssertEqual(size, 40 * 188)
    }

    /// `.mod`, `.sum`, `.work`, `.test`, `.keys`, ... are claimed through dyn ids, which take EVERY
    /// file with that suffix: the content decides, env values stay masked, binaries get a card.
    func testDynSuffixFilesDecideByContent() throws {
        let dir = try tempDirectory()
        for name in [".env.test", ".env.ci", ".env.keys"] {
            let url = try write("# synthetic\nAPI_TOKEN=fake-value-123\nDEBUG=true\n", name, in: dir)
            guard case .document(let doc) = try CodeDocument.load(url: url, catalogEntryID: "env") else { return XCTFail(name) }
            XCTAssertEqual(doc.languageID, "dotenv", name)
            XCTAssertTrue(doc.valuesMasked, name)
            XCTAssertFalse(doc.text.contains("fake-value-123"), name)
        }
        let goTest = dir.appendingPathComponent("pkg.test")
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0] + [UInt8](repeating: 0, count: 64)).write(to: goTest)
        guard case .binary(let kind, _) = try CodeDocument.load(url: goTest, catalogEntryID: "env") else { return XCTFail("go test binary") }
        XCTAssertEqual(kind, "Mach-O")
        var mod = [UInt8](repeating: 0, count: 2_048)
        mod.replaceSubrange(0..<9, with: Array("synthetic".utf8))
        mod.replaceSubrange(1_080..<1_084, with: Array("M.K.".utf8))
        let tracker = dir.appendingPathComponent("song.mod")
        try Data(mod).write(to: tracker)
        guard case .binary(let trackerKind, _) = try CodeDocument.load(url: tracker, catalogEntryID: "go-module-files") else { return XCTFail("tracker") }
        XCTAssertEqual(trackerKind, "ProTracker module (MOD)")
        let goMod = try write("module example.com/x\n\ngo 1.23\n", "go.mod", in: dir)
        guard case .document(let gm) = try CodeDocument.load(url: goMod, catalogEntryID: "build-files") else { return XCTFail("go.mod") }
        XCTAssertEqual(gm.languageID, "gomod")
        let goSum = try write("golang.org/x/text v0.20.0 h1:gK/Kv2otX8gz+wn7Rmb3vT96ZwuoxnQlY+HlJVj7Qug=\n", "go.sum", in: dir)
        guard case .document(let gs) = try CodeDocument.load(url: goSum) else { return XCTFail("go.sum") }
        XCTAssertEqual(gs.languageID, "gosum")
        let otherSum = try write("d41d8cd98f00b204e9800998ecf8427e  empty.txt\n", "files.sum", in: dir)
        guard case .document(let os) = try CodeDocument.load(url: otherSum) else { return XCTFail("other sum") }
        XCTAssertEqual(os.languageID, "plaintext")
        let scpt = dir.appendingPathComponent("tool.scpt")
        try Data(Array("FasdUAS 1.101.10".utf8) + [0x0E, 0, 0, 0, 0x04, 0x0F, 0xFF, 0xFF]).write(to: scpt)
        guard case .binary(let scptKind, _) = try CodeDocument.load(url: scpt) else { return XCTFail("scpt") }
        XCTAssertEqual(scptKind, "Compiled AppleScript")
        // Camcorder .MOD video (MPEG program stream) reaches the go.mod claim: named, from the head.
        let clip = dir.appendingPathComponent("MOV001.MOD")
        try Data([0x00, 0x00, 0x01, 0xBA, 0x44, 0x00, 0x04, 0x00, 0x04, 0x01] + [UInt8](repeating: 0, count: 4_096)).write(to: clip)
        guard case .binary(let clipKind, let clipSize) = try CodeDocument.load(url: clip, catalogEntryID: "go-module-files") else { return XCTFail("MOD video") }
        XCTAssertEqual(clipKind, "MPEG program stream video (MOD/TOD, MPG, VOB)")
        XCTAssertEqual(clipSize, 4_106)
    }

    /// The env entry's suffix claims (`.prod`, `.ci`, `.keys`, `.test`, ...) also bring files whose
    /// names are not env files. Their values stay hidden until Show values, whatever the env setting.
    func testEnvSuffixFilesWithOtherNamesHideValues() throws {
        let dir = try tempDirectory()
        // KEY=value files: masked like .env, coloured as dotenv.
        for (name, body) in [("app.prod", "# synthetic\nDB_PASSWORD=synthetic-pw-111\nDB_HOST=db.invalid\n"),
                             ("config.ci", "API_TOKEN=synthetic-token-222\nREGION=eu\n"),
                             ("settings.local", "export SECRET_KEY=synthetic-key-333\n")] {
            let url = try write(body, name, in: dir)
            for setting in [true, false] {
                guard case .document(let doc) = try CodeDocument.load(url: url, catalogEntryID: "env", maskEnvValues: setting) else { return XCTFail(name) }
                XCTAssertEqual(doc.languageID, "dotenv", name)
                XCTAssertTrue(doc.hasMaskableValues && doc.valuesMasked, name)
                for secret in ["synthetic-pw-111", "synthetic-token-222", "synthetic-key-333", "db.invalid"] {
                    XCTAssertFalse(doc.text.contains(secret), "\(name): \(doc.text)")
                }
                // Show values brings them back.
                let open = CodeDocument.prepare(decoded: try XCTUnwrap(doc.source), fileName: name, catalogEntryID: "env",
                                                maskEnvValues: false, maskVPNKeys: false)
                let value = body.components(separatedBy: "=")[1].components(separatedBy: "\n")[0]
                XCTAssertTrue(open.text.contains(value), "\(name): \(open.text)")
                XCTAssertTrue(open.hasMaskableValues && !open.valuesMasked, name)
            }
        }
        // Key dumps: `.keys` is a secret name (card, nothing shown); the pure pipeline masks them too.
        let keyLines = "master_key_00 = 0123456789abcdef0123456789abcdef\nmaster_key_01 = fedcba9876543210fedcba9876543210\n"
        for name in ["prod.keys", "title.keys"] {
            let url = try write(keyLines, name, in: dir)
            guard case .secret = try CodeDocument.load(url: url, catalogEntryID: "env") else { return XCTFail(name) }
            let decoded = DecodedText(text: keyLines, encoding: .utf8, encodingName: "UTF-8", hadBOM: false, lineEnding: .lf,
                                      truncated: false, totalBytes: Int64(keyLines.utf8.count))
            let doc = CodeDocument.prepare(decoded: decoded, fileName: name)
            XCTAssertFalse(doc.text.contains("0123456789abcdef"), name)
            XCTAssertFalse(doc.text.contains("fedcba9876543210"), name)
            XCTAssertTrue(doc.text.contains("master_key_00"), name)
        }
        XCTAssertTrue(SecretSniff.checkName("prod.keys").isSecret)
        XCTAssertFalse(SecretSniff.checkName(".env.keys").isSecret, "dotenvx keys file: masked as env, not hidden whole")
        // Prose and test data: assignments and long tokens hidden, the rest readable.
        let notes = try write("Expected output\nhello world\npassword = synthetic-pw-444\nsee ghp1234567890abcdefghijklmnopqrstuvwx\n", "case.test", in: dir)
        guard case .document(let n) = try CodeDocument.load(url: notes, catalogEntryID: "env") else { return XCTFail("notes") }
        XCTAssertTrue(n.text.contains("hello world"), n.text)
        XCTAssertFalse(n.text.contains("synthetic-pw-444"), n.text)
        XCTAssertFalse(n.text.contains("ghp1234567890abcdefghijklmnopqrstuvwx"), n.text)
        XCTAssertTrue(n.valuesMasked)
        // Shell scripts by shebang: masked like .envrc.
        let script = try write("#!/bin/sh\nexport TOKEN=synthetic-tok-555\necho done\n", "deploy.prod", in: dir)
        guard case .document(let s) = try CodeDocument.load(url: script, catalogEntryID: "env") else { return XCTFail("script") }
        XCTAssertEqual(s.languageID, "shell")
        XCTAssertFalse(s.text.contains("synthetic-tok-555"), s.text)
        XCTAssertTrue(s.text.contains("echo done"), s.text)
        // A name or content that makes a structured language keeps that language's rules.
        let docker = try write("FROM alpine:3\nRUN echo hi\n", "Dockerfile.dev", in: dir)
        guard case .document(let d) = try CodeDocument.load(url: docker, catalogEntryID: "env") else { return XCTFail("Dockerfile.dev") }
        XCTAssertEqual(d.languageID, "dockerfile")
        XCTAssertFalse(d.valuesMasked)
        XCTAssertTrue(d.text.contains("FROM alpine:3"))
        // Plain text without anything to hide stays as it is.
        let plain = try write("just some words\n", "readme.preview", in: dir)
        guard case .document(let p) = try CodeDocument.load(url: plain, catalogEntryID: "env") else { return XCTFail("plain") }
        XCTAssertFalse(p.hasMaskableValues)
        XCTAssertTrue(p.text.contains("just some words"))
    }

    /// The suffixes masked for other names are exactly the env entry's suffix claims, template
    /// words (`example`, `sample`, `defaults`) included, minus `env` itself (`*.env` is an env name).
    func testEnvClaimSuffixesMatchCatalog() throws {
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { dir.deleteLastPathComponent() }
        let yaml = try String(contentsOf: dir.appendingPathComponent("Catalog/code.yaml"), encoding: .utf8)
        let entry = try XCTUnwrap(yaml.components(separatedBy: "\n  - id: ").first { $0.hasPrefix("env\n") })
        let line = try XCTUnwrap(entry.split(separator: "\n").first { $0.hasPrefix("    extensions: [") })
        let exts = Set(line.dropFirst("    extensions: [".count).dropLast().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        XCTAssertEqual(CodeDocument.envClaimSuffixes, exts.subtracting(["env"]))
    }
}

/// Builds a small fake transport stream: PAT, PMT (H.264 + AAC) and null packets.
func syntheticTransportStream(packets: Int) -> Data {
    func packet(pid: Int, section: [UInt8]?) -> [UInt8] {
        var p: [UInt8] = [0x47, UInt8(section == nil ? 0x00 : 0x40) | UInt8(pid >> 8), UInt8(pid & 0xFF), 0x10]
        if let section { p.append(0x00); p += section }
        p += [UInt8](repeating: 0xFF, count: 188 - p.count)
        return p
    }
    func section(table: UInt8, body: [UInt8]) -> [UInt8] {
        let length = 5 + body.count + 4
        return [table, 0xB0 | UInt8(length >> 8), UInt8(length & 0xFF), 0x00, 0x01, 0xC1, 0x00, 0x00] + body + [0, 0, 0, 0]
    }
    let pat = section(table: 0x00, body: [0x00, 0x01, 0xE1, 0x00])
    let pmtBody: [UInt8] = [0xE1, 0x01, 0xF0, 0x00, 0x1B, 0xE1, 0x01, 0xF0, 0x00, 0x0F, 0xE1, 0x02, 0xF0, 0x00]
    let pmt = section(table: 0x02, body: pmtBody)
    var bytes = packet(pid: 0, section: pat) + packet(pid: 0x100, section: pmt)
    for _ in 2..<packets { bytes += packet(pid: 0x1FFF, section: nil) }
    return Data(bytes)
}
