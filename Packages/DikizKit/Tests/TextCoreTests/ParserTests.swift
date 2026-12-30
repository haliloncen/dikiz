import Core
import Foundation
import XCTest
@testable import TextCore

final class ParserTests: XCTestCase {
    private func temp(_ text: String, _ name: String) throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-textcore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appendingPathComponent(name)
        try Data(text.utf8).write(to: u)
        return u
    }

    /// Deep indentation is skipped 16 spaces at a time; lines and widths stay what a plain count says,
    /// also where the text is read in pieces (every 65,536 characters).
    func testWideIndentationCountsEverySpace() {
        for spaces in [0, 1, 15, 16, 17, 31, 32, 33, 48, 200] {
            for ending in ["\n", "\r\n", "\r"] {
                for before in [0, 65_536 - 40, 65_536 - 16, 65_536 - 1, 65_536] {
                    let blanks = String(repeating: " ", count: spaces)
                    let lines = [String(repeating: "x", count: before), blanks + "{", "", blanks]
                    let text = lines.joined(separator: ending) as NSString, index = LineIndex(text)
                    let what = "\(spaces) spaces after \(before), \(ending.debugDescription)"
                    var starts = [0]
                    for line in lines.dropLast() { starts.append(starts[starts.count - 1] + line.utf16.count + ending.utf16.count) }
                    if spaces == 0 { starts.removeLast() } // the text ends with a line break
                    XCTAssertEqual(index.starts, starts, what)
                    XCTAssertEqual(index.longestLine, max(before, spaces + 1), what)
                    XCTAssertEqual(LineIndex.maxColumns(text), max(before, spaces + 1), what)
                }
            }
        }
    }

    func testLineIndex() {
        let s = "a\r\nbb\rccc\n\ndd"
        let i = LineIndex(s)
        XCTAssertEqual(i.count, 5)
        XCTAssertEqual(i.starts, [0, 3, 6, 10, 11])
        XCTAssertEqual(i.longestLine, 3)
        XCTAssertEqual(i.line(containing: 0), 0)
        XCTAssertEqual(i.line(containing: 9), 2)
        XCTAssertEqual(i.line(containing: 12), 4)
        XCTAssertEqual(i.contentRange(of: 0, in: s as NSString), NSRange(location: 0, length: 1))
        XCTAssertEqual(LineIndex("").count, 1)
        XCTAssertEqual(LineIndex("x\n").count, 1)
    }

    func testReadTail() throws {
        let lines = (0..<1_000).map { "line number \($0) çğş" }.joined(separator: "\n") + "\n"
        let url = try temp(lines, "a.log")
        let tail = try XCTUnwrap(try TextDecoding.readTail(url, maxBytes: 500))
        XCTAssertTrue(tail.fromEnd && tail.truncated)
        XCTAssertTrue(tail.text.hasPrefix("line number "))
        XCTAssertTrue(tail.text.hasSuffix("line number 999 çğş\n"))
        let whole = try XCTUnwrap(try TextDecoding.readTail(url, maxBytes: 1 << 20))
        XCTAssertFalse(whole.fromEnd)
    }

    func testPrettyPrinters() {
        let json = JSONPretty.format("{\"a\":[1,2,{\"b\":\"x,y{\"}],\"e\":{},\"f\":[]}")
        XCTAssertEqual(json, """
        {
          "a": [
            1,
            2,
            {
              "b": "x,y{"
            }
          ],
          "e": {},
          "f": []
        }
        """)
        XCTAssertNoThrow(JSONPretty.format("{\"a\":[1,2"))
        let xml = XMLPretty.format("<r a=\"1\"><b>t</b><c/><!-- x --></r>")
        XCTAssertTrue(xml.contains("\n  <b>t</b>\n"), xml)
        XCTAssertTrue(xml.contains("<c/>"), xml)
    }

    func testLongLines() throws {
        XCTAssertNil(LongLines.wrap("short\nlines\n"))
        let w = try XCTUnwrap(LongLines.wrap("x" + String(repeating: "y", count: 25) + "\nz\n", limit: 10))
        XCTAssertEqual(w.sourceLine, [0, 0, 0, 1])
        XCTAssertEqual(w.isContinuation, [false, true, true, false])
        XCTAssertEqual(w.text.components(separatedBy: "\n").count, 5)
    }

    func testANSI() {
        let r = ANSI.parse("\u{1b}[1;31mred\u{1b}[0m plain \u{1b}[38;2;1;2;3mrgb\u{1b}]0;title\u{7}")
        XCTAssertEqual(r.text, "red plain rgb")
        XCTAssertEqual(r.runs.count, 2)
        XCTAssertEqual(r.runs.first?.style.foreground, .indexed(1))
        XCTAssertEqual(r.runs.first?.style.bold, true)
        XCTAssertEqual(r.runs.last?.style.foreground, .rgb(1, 2, 3))
        XCTAssertNotNil(ANSI.cubeComponents(255))
        XCTAssertFalse(ANSI.containsEscapes("plain"))
    }

    func testSummaries() throws {
        let d = DiffStats.parse("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n+c\n")
        XCTAssertEqual([d.files, d.additions, d.deletions, d.hunks], [1, 2, 1, 1])

        let j = JSONLinesSummary.parse("{\"a\":1}\nnope\n{\"b\":2}\n")
        XCTAssertEqual([j.records, j.invalidCount, j.shownRecords], [3, 1, 3])
        XCTAssertFalse(j.partial)

        let map = try XCTUnwrap(SourceMapSummary.parse("{\"version\":3,\"sources\":[\"a.ts\",\"b.ts\"],\"names\":[\"x\"],\"mappings\":\"AAAA\"}"))
        XCTAssertEqual(map.sources, ["a.ts", "b.ts"])

        let yarn = try XCTUnwrap(LockfileSummary.parse(fileName: "yarn.lock", text: "\"a@^1\":\n  version \"1\"\n\nb@^2:\n  version \"2\"\n"))
        XCTAssertEqual(yarn.packages, 2)
        let cargo = try XCTUnwrap(LockfileSummary.parse(fileName: "Cargo.lock", text: "[[package]]\nname=\"a\"\n[[package]]\nname=\"b\"\n"))
        XCTAssertEqual(cargo.packages, 2)

        let y = YAMLSummary.parse("apiVersion: v1\nkind: Pod\n---\nkind: Service\n")
        XCTAssertEqual(y.documents, 2)
        XCTAssertEqual(y.kinds, ["Pod", "Service"])
        XCTAssertEqual(YAMLSummary.parse("services:\n  a:\n    image: x\n").flavour, "Docker Compose")
    }

    /// Strings of up to 15 bytes live inside the String value, not at a fixed address.
    func testLinesOfShortStrings() {
        for (text, expected) in [("", []), ("a", ["a"]), ("a\nb", ["a", "b"]), ("a\r\n\rb\n", ["a", "", "b"]), ("not a scene", ["not a scene"]),
                                 ("a line of more than 15 bytes\né", ["a line of more than 15 bytes", "é"])] {
            var lines: [String] = [], bytes: [String] = []
            forEachLine(text) { _, l in lines.append(String(l)); return true }
            forEachLineBytes(text) { _, l in bytes.append(l.string); return true }
            XCTAssertEqual(lines, expected)
            XCTAssertEqual(bytes, expected)
        }
    }

    func testGodotScene() throws {
        let s = try XCTUnwrap(GodotScene.parse("[gd_scene format=3 uid=\"uid://x\"]\n[ext_resource type=\"Script\" path=\"res://a.gd\" id=\"1\"]\n[node name=\"Root\" type=\"Node2D\"]\n[node name=\"A\" type=\"Sprite2D\" parent=\".\"]\n[node name=\"B\" parent=\"A\" instance=ExtResource(\"1\")]\n[connection signal=\"x\" from=\"A\" to=\".\" method=\"m\"]\n"))
        XCTAssertEqual(s.uid, "uid://x")
        XCTAssertEqual(s.nodes.map(\.depth), [0, 1, 2])
        XCTAssertEqual(s.extResources.first?.path, "res://a.gd")
        XCTAssertEqual(s.connections, 1)
        XCTAssertNil(GodotScene.parse("not a scene"))
    }

    func testDocumentOutlines() {
        let t = LaTeXOutline.parse("\\documentclass{article}\n\\title{T}\n% \\section{no}\n\\section{One}\n\\subsection{Two {nested}}\n")
        XCTAssertEqual(t.documentClass, "article")
        XCTAssertEqual(t.headings.map(\.title), ["One", "Two nested"])
        let b = BibTeXEntry.parse("@article{k1, title={A {B}}, year=2020}\n@comment{x}\n@book{k2,title=\"C\"}")
        XCTAssertEqual(b.map(\.key), ["k1", "k2"])
        XCTAssertEqual(b.first?.fields["title"], "A B")
        let p = SCADParameter.parse("// Width\nw = 10; // [1:20]\n/* [Hidden] */\nsecret = 1;\nmodule m() { x = 2; }\ny = 3;\n")
        XCTAssertEqual(p.map(\.name), ["w"])
        XCTAssertEqual(p.first?.hint, "[1:20]")
        XCTAssertEqual(p.first?.description, "Width")
        // A file comment above the first group marker is not the first parameter's description.
        let q = SCADParameter.parse("// Customizer parameters\n/* [Size] */\ncable = 6; // [3:12]\n// Wall\nwall = 1.6;\n")
        XCTAssertEqual(q.map(\.group), ["Size", "Size"])
        XCTAssertNil(q.first?.description)
        XCTAssertEqual(q.last?.description, "Wall")
    }

    func testSniffersForSharedSuffixes() {
        func tracker(_ tag: String, at offset: Int) -> Data {
            var d = [UInt8](repeating: 0, count: 1_100)
            d.replaceSubrange(offset..<(offset + tag.utf8.count), with: Array(tag.utf8))
            return Data(d)
        }
        XCTAssertEqual(ContentSniff.binaryKind(tracker("M.K.", at: 1_080)), "ProTracker module (MOD)")
        XCTAssertEqual(ContentSniff.binaryKind(tracker("12CH", at: 1_080)), "ProTracker module (MOD)")
        XCTAssertEqual(ContentSniff.binaryKind(tracker("Extended Module: ", at: 0)), "FastTracker module (XM)")
        XCTAssertEqual(ContentSniff.binaryKind(tracker("IMPM", at: 0)), "Impulse Tracker module (IT)")
        XCTAssertEqual(ContentSniff.binaryKind(tracker("SCRM", at: 44)), "Scream Tracker module (S3M)")
        XCTAssertNil(ContentSniff.trackerModule(Data(repeating: 0, count: 2_000)))
        XCTAssertNil(ContentSniff.trackerModule(Data([1, 2, 3])))
        XCTAssertEqual(ContentSniff.binaryKind(Data("FasdUAS 1.101.10\u{0}".utf8)), "Compiled AppleScript")
        XCTAssertEqual(ContentSniff.binaryKind(Data([0x80, 0x04, 0x95, 0x10])), "Python pickle")
        XCTAssertEqual(ContentSniff.binaryKind(Data("CPCH\u{0}\u{0}".utf8)), "Clang precompiled header")

        XCTAssertTrue(ContentSniff.looksLikePython("__requires__ = %(spec)r\n__import__('pkg_resources')\n"))
        XCTAssertTrue(ContentSniff.looksLikePython("from os import path\ndef main():\n    pass\n"))
        XCTAssertTrue(ContentSniff.looksLikePython("#!/usr/bin/env python3\nprint(1)\n"))
        XCTAssertFalse(ContentSniff.looksLikePython("#!/bin/sh\nimport foo\n"))
        XCTAssertFalse(ContentSniff.looksLikePython("import React from \"react\";\nexport default {}\n"))
        XCTAssertFalse(ContentSniff.looksLikePython("Dear %(name)s,\nthanks.\n"))

        XCTAssertEqual(ContentSniff.templateEngine("{{ .Values.name }}"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("{{- if .x }}a{{ end -}}"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("{% for x in y %}{{ x }}{% endfor %}"), .jinja)
        XCTAssertEqual(ContentSniff.templateEngine("{{ name | upper }}"), .jinja)
        XCTAssertEqual(ContentSniff.templateEngine("{{#each items}}{{this}}{{/each}}"), .handlebars)
        XCTAssertEqual(ContentSniff.templateEngine("<p><%= user.name %></p>"), .erb)
        XCTAssertNil(ContentSniff.templateEngine("%(spec)r and $HOME"))
        // Go templates that used to look like Handlebars or Jinja (chezmoi, Helm-style .tmpl).
        XCTAssertEqual(ContentSniff.templateEngine("{{/* c */}}\n{{ .X }}"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("{{- /* c */ -}}\nname: x\n"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("echo ${#a[@]} {{ .X }}"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("n=${#a[@]}\necho {{ env \"HOME\" }}\n# done #}\n"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("export X={{ env \"X\" | quote }}"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("{{ include \"x\" . | nindent 4 }}"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("{{ if eq .chezmoi.os \"darwin\" }}a{{ end }}"), .go)
        XCTAssertEqual(ContentSniff.templateEngine("{{ with $x := 1 }}{{ $x }}{{ end }}"), .go)
        // ... while Jinja and Handlebars keep theirs.
        XCTAssertEqual(ContentSniff.templateEngine("{# note #}\n{{ name }}"), .jinja)
        XCTAssertEqual(ContentSniff.templateEngine("{{ items | join(\", \") }}"), .jinja)
        XCTAssertEqual(ContentSniff.templateEngine("{%- if x -%}{{- x -}}{%- endif %}"), .jinja)
        XCTAssertEqual(ContentSniff.templateEngine("{{#if a}}x{{ else }}y{{/if}}"), .handlebars)
        XCTAssertEqual(ContentSniff.templateEngine("{{endpoint | upper}} {{rangeStart}}"), .jinja, "Go keywords only as whole words")
        XCTAssertFalse(ContentSniff.hasJinjaComment("${#arr[@]} #}"))
        XCTAssertTrue(ContentSniff.hasHandlebarsClose("{{/each}}"))
        XCTAssertFalse(ContentSniff.hasHandlebarsClose("{{/* c */}}"))
        XCTAssertEqual(ContentSniff.binaryKind(Data([0x00, 0x00, 0x01, 0xBA, 0x44, 0x00])), "MPEG program stream video (MOD/TOD, MPG, VOB)")

        XCTAssertTrue(ContentSniff.looksLikeLisp("; comment\n(defun f (x) x)\n"))
        XCTAssertFalse(ContentSniff.looksLikeLisp("__kernel void k() {}\n"))
        XCTAssertFalse(ContentSniff.looksLikeLisp("(* pascal-style comment *)\n"))
        XCTAssertTrue(ContentSniff.looksLikeLLVMIR("; ModuleID = 'a.c'\nsource_filename = \"a.c\"\n"))
        XCTAssertFalse(ContentSniff.looksLikeLLVMIR("%%\n[0-9]+ { return NUM; }\n%%\n"))
    }

    func testContentSniff() {
        XCTAssertEqual(ContentSniff.binaryKind(Data([0xCF, 0xFA, 0xED, 0xFE])), "Mach-O")
        XCTAssertEqual(ContentSniff.binaryKind(Data("PK\u{3}\u{4}".utf8)), "ZIP archive")
        XCTAssertNil(ContentSniff.binaryKind(Data("hello".utf8)))
        XCTAssertTrue(ContentSniff.looksMinified(longestLine: 5_000, lineCount: 1, length: 5_000))
        XCTAssertFalse(ContentSniff.looksMinified(longestLine: 100, lineCount: 100, length: 5_000))
        var ts = Data()
        for _ in 0..<5 { ts.append(0x47); ts.append(Data(repeating: 0xFF, count: 187)) }
        XCTAssertTrue(MPEGTS.isTransportStream(ts))
        XCTAssertFalse(MPEGTS.isTransportStream(Data("export const a = 1;\n".utf8)))
        XCTAssertNotNil(MPEGTS.info(ts, totalBytes: Int64(ts.count)))
    }

    /// `git format-patch` output: only hunks count, not the message, the separator or the signature.
    func testDiffCountsOnlyHunks() {
        let patch = """
        From 1111111111111111111111111111111111111111 Mon Sep 17 00:00:00 2001
        Subject: [PATCH] Example

        - first point
        - second point
        + third point
        ---
         a.txt | 2 +-
         1 file changed, 1 insertion(+), 1 deletion(-)

        diff --git a/a.txt b/a.txt
        index 1111111..2222222 100644
        --- a/a.txt
        +++ b/a.txt
        @@ -1,2 +1,2 @@
         same
        -old
        +new
        --\u{20}
        2.50.0

        """
        let s = DiffStats.parse(patch)
        XCTAssertEqual([s.files, s.additions, s.deletions, s.hunks], [1, 1, 1, 1])
        XCTAssertEqual(s.fileNames, ["a.txt"])
        XCTAssertEqual(s.lines.count, LineIndex(patch).count)
        XCTAssertEqual(s.lines.filter { $0 == .deleted }.count, 1)

        // A deleted SQL comment looks like a file header, an added `++ ` line like another file.
        let sql = DiffStats.parse("--- a/q.sql\n+++ b/q.sql\n@@ -1,3 +1,3 @@\n select 1;\n--- old comment\n-x\n+++ counter\n+y\n--- a/r.sql\n+++ /dev/null\n@@ -1 +0,0 @@\n--- gone\n\\ No newline at end of file\n")
        XCTAssertEqual([sql.files, sql.additions, sql.deletions, sql.hunks], [2, 2, 3, 2])
        XCTAssertEqual(sql.fileNames, ["q.sql", "r.sql"])

        let merge = DiffStats.parse("diff --cc a.c\nindex 1,2..3\n--- a/a.c\n+++ b/a.c\n@@@ -1,2 -1,2 +1,3 @@@\n  same\n- ours\n -theirs\n++both\n +one\n")
        XCTAssertEqual([merge.files, merge.additions, merge.deletions], [1, 2, 2])
        let normal = DiffStats.parse("2c2,3\n< old\n---\n> new\n> more\n")
        XCTAssertEqual([normal.files, normal.additions, normal.deletions, normal.hunks], [1, 2, 1, 1])
        let context = DiffStats.parse("*** a.txt\t2026\n--- b.txt\t2026\n***************\n*** 1,2 ****\n! old\n  x\n--- 1,3 ----\n! new\n  x\n+ more\n")
        XCTAssertEqual([context.files, context.additions, context.deletions], [1, 2, 1])
        // Wrong counts in a hand-edited patch end the hunk, not the parser.
        XCTAssertEqual(DiffStats.parse("--- a\n+++ b\n@@ -1,90 +1,90 @@\n-a\n+b\ndiff --git a/c b/c\n@@ -1 +1 @@\n-a\n+b\n").deletions, 2)
        XCTAssertEqual(DiffStats.parse("@@ ... @@\n-a\n+b\n+c\n").additions, 2)
    }

    func testJSONLinesOfACutFile() {
        let records = (0..<500).map { "{\"id\":\($0)}" }.joined(separator: "\n")
        let cut = JSONLinesSummary.parse(records + "\n{\"id\":5", truncated: true)
        XCTAssertEqual([cut.records, cut.invalidCount, cut.shownRecords], [500, 0, 200])
        XCTAssertTrue(cut.partial)
        // The cut happened to fall on a line end: the last record is whole.
        XCTAssertEqual(JSONLinesSummary.parse(records + "\n", truncated: true).records, 500)
        // In a whole file a broken last line is broken.
        XCTAssertEqual(JSONLinesSummary.parse(records + "\n{\"id\":5").invalidCount, 1)
        let one = JSONLinesSummary.parse("{\"text\":\"very lo", truncated: true)
        XCTAssertEqual([one.records, one.invalidCount], [0, 0])
        XCTAssertTrue(one.display.contains("very lo"))
        let many = JSONLinesSummary.parse(records, validateRecords: 100)
        XCTAssertEqual([many.records, many.checkedRecords], [500, 100])
    }

    func testSourceMapKeyOrderAndCutFiles() throws {
        let content = String(repeating: "let a = \\\"x\\\"; // {[,\\n", count: 200)
        let late = "{\"version\":3,\"sources\":[\"a.ts\",null,\"d\\u0131r/b.ts\"],\"sourcesContent\":[\"\(content)\",null],\"names\":[\"x\",\"y\"],\"mappings\":\"AAAA;BBBB\",\"file\":\"out.js\"}"
        let s = try XCTUnwrap(SourceMapSummary.parse(late))
        XCTAssertEqual(s.sources, ["a.ts", "(null)", "dır/b.ts"])
        XCTAssertEqual([s.version, s.names, s.mappingsLength], [3, 2, 9])
        XCTAssertEqual(s.file, "out.js")
        XCTAssertTrue(s.hasSourcesContent && !s.sourcesCut)
        let index = try XCTUnwrap(SourceMapSummary.parse("{\"version\":3,\"sections\":[{\"offset\":{\"line\":0,\"column\":0},\"map\":{\"version\":3,\"sources\":[\"a\"],\"mappings\":\"\"}},{\"map\":{\"sources\":[\"b\",\"c\"]}}]}"))
        XCTAssertEqual(index.sources, ["a", "b", "c"])
        XCTAssertTrue(index.isIndexMap)
        let cut = try XCTUnwrap(SourceMapSummary.parse("{\"version\":3,\"sources\":[\"a.ts\",\"b.ts\",\"c."))
        XCTAssertEqual(cut.sources, ["a.ts", "b.ts"])
        XCTAssertTrue(cut.sourcesCut)
        XCTAssertNil(SourceMapSummary.parse("{\"version\":3,\"name\":\"map\"}"))
        XCTAssertNil(SourceMapSummary.parse("// entity 0\n{\n\"classname\" \"worldspawn\"\n}\n")) // Quake map
        XCTAssertNil(SourceMapSummary.parse(""))
    }

    func testLockfilesByName() {
        func count(_ name: String, _ text: String) -> Int? { LockfileSummary.parse(fileName: name, text: text)?.packages }
        XCTAssertEqual(count("package-lock.json", "{\"name\":\"x\",\"packages\":{\"\":{},\"node_modules/a\":{\"v\":[1]},\"node_modules/b\":{}}}"), 2)
        XCTAssertEqual(count("package-lock.json", "{\"packages\":{\"\":{},\"node_modules/a\":{},\"node_modu"), 1)
        XCTAssertEqual(count("Package.resolved", "{\"originHash\":\"x\",\"pins\":[{\"identity\":\"a\"},{\"identity\":\"b\"}],\"version\":3}"), 2)
        XCTAssertEqual(count("Package.resolved", "{\"object\":{\"pins\":[{}]},\"version\":1}"), 1)
        XCTAssertEqual(count("composer.lock", "{\"packages\":[{},{}],\"packages-dev\":[{}]}"), 3)
        XCTAssertEqual(count("flake.lock", "{\"nodes\":{\"nixpkgs\":{},\"root\":{}}}"), 1)
        XCTAssertEqual(count("Pipfile.lock", "{\"_meta\":{},\"default\":{\"a\":{}},\"develop\":{\"b\":{}}}"), 2)
        XCTAssertEqual(count("deno.lock", "{\"version\":\"3\",\"packages\":{\"specifiers\":{\"x\":\"y\"},\"npm\":{\"a\":{},\"b\":{}}}}"), 2)
        XCTAssertEqual(count("bun.lock", "{\n  \"packages\": {\n    \"a\": [\"a@1\"],\n  },\n}\n"), 1)
        XCTAssertEqual(count("pnpm-lock.yaml", "lockfileVersion: '9.0'\n\npackages:\n\n  '@a/b@1.0.0':\n    resolution: {}\n\n  c@2.0.0:\n    resolution: {}\n\nsnapshots:\n\n  c@2.0.0: {}\n"), 2)
        XCTAssertEqual(count("Gemfile.lock", "GEM\n  remote: https://example.invalid/\n  specs:\n    rake (13.0)\n    rack (3.0)\n      rake\n\nPLATFORMS\n  ruby\n"), 2)
        XCTAssertEqual(count("yarn.lock", "# yarn lockfile v1\n\n\na@1, a@^1:\n  version \"1\"\n\n\"b@2\":\n  dependencies:\n    a \"1\"\n"), 2)
        XCTAssertEqual(count("yarn.lock", "__metadata:\n  version: 8\n\n\"a@npm:1\":\n  version: 1\n"), 1)
        XCTAssertEqual(count("Podfile.lock", "PODS:\n  - A (1.0):\n    - B\n  - B (2.0)\n\nDEPENDENCIES:\n  - A\n"), 2)
        XCTAssertEqual(count("pubspec.lock", "packages:\n  a:\n    version: \"1\"\n  b:\n    version: \"1\"\nsdks:\n  dart: \"1\"\n"), 2)
        XCTAssertEqual(count("mix.lock", "%{\n  \"a\": {:hex},\n  \"b\": {:hex},\n}\n"), 2)
        XCTAssertEqual(count("other.lock", "[[package]]\nname = \"a\"\n"), 1)
        XCTAssertNil(count("other.lock", "123\n"))
        XCTAssertTrue(LockfileSummary.isLockfileName("package-lock.json") && LockfileSummary.isLockfileName("Cargo.lock"))
        XCTAssertFalse(LockfileSummary.isLockfileName("package.json"))
    }

    /// Only white space is added, lines become short, and what must stay whole stays whole.
    func testMinifiedCodeIsBroken() throws {
        let unit = "function f(a,b){for(var i=0;i<a;i++){if(a/b/2>1&&/[/;{]+\\/x/g.test(b)){g('a;{b}\\'');return{x:1,y:`t;${h({a:\"}\"})}{`}}else{b=a}}}/*!k;{*/var s=\"x;y{\",t=(function(){z();return 1})();"
        let js = String(repeating: unit, count: 40)
        let f = try XCTUnwrap(CodePretty.format(js, .javascript))
        func bare(_ s: String) -> String { String(s.unicodeScalars.filter { $0 != " " && $0 != "\n" }) }
        XCTAssertEqual(bare(f.text), bare(js))
        let lines = f.text.components(separatedBy: "\n")
        XCTAssertGreaterThan(lines.count, 400)
        XCTAssertLessThan(lines.map(\.count).max() ?? 0, 200)
        XCTAssertEqual(f.sourceLine.count, LineIndex(f.text).count)
        XCTAssertTrue(f.sourceLine.allSatisfy { $0 == 0 })
        for whole in ["for(var i=0;i<a;i++){", "/[/;{]+\\/x/g.test(b)", "'a;{b}\\''", "`t;${h({a:\"}\"})}{`", "/*!k;{*/", "\"x;y{\"", "}else{", "})();"] {
            XCTAssertTrue(f.text.contains(whole), "\(whole) was broken: \(f.text.prefix(700))")
        }
        XCTAssertTrue(f.text.hasPrefix("function f(a,b){\n  for(var i=0;i<a;i++){\n    if("), f.text)

        let css = String(repeating: "@media (min-width:1px){.a,.b:hover{color:#fff;background:url(data:image/png;base64,AA//BB==)}}", count: 10)
        let c = try XCTUnwrap(CodePretty.format(css, .css))
        XCTAssertEqual(bare(c.text), bare(css))
        XCTAssertTrue(c.text.hasPrefix("@media (min-width:1px){\n  .a,.b:hover{\n    color:#fff;\n    background:url(data:image/png;base64,AA//BB==)\n  }\n}\n@media"), c.text)

        // A written file with one long data line: only that line changes, and numbers stay right.
        let written = "/* a */\nfunction a() {\n    if (x) { y(); }\n\treturn 1;\n}\nconst data = [" + (0..<200).map(String.init).joined(separator: ",") + "];\nlast();\n"
        let w = try XCTUnwrap(CodePretty.format(written, .javascript))
        XCTAssertTrue(w.text.hasPrefix("/* a */\nfunction a() {\n    if (x) { y(); }\n\treturn 1;\n}\nconst data = ["), w.text)
        XCTAssertTrue(w.text.hasSuffix("];\nlast();\n"), w.text)
        XCTAssertEqual(w.sourceLine.suffix(2), [6, 7])
        XCTAssertEqual(w.sourceLine.count, LineIndex(w.text).count + 1) // the empty line after the last break
        XCTAssertNil(CodePretty.format("a();\nb();\n", .javascript))
    }

    /// Damaged input never crashes or hangs the summaries.
    func testParsersOnGarbage() {
        var seed: UInt64 = 42
        func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed >> 33 }
        let alphabet = Array("{}[]()<>\"'\\/*#@=,:;\n\r\t abcXYZ019$%-+".unicodeScalars)
        for _ in 0..<300 {
            let n = Int(next() % 2_000)
            var s = ""
            for _ in 0..<n { s.unicodeScalars.append(alphabet[Int(next() % UInt64(alphabet.count))]) }
            let t0 = Date()
            _ = DiffStats.parse(s); _ = JSONLinesSummary.parse(s); _ = SourceMapSummary.parse(s)
            _ = LockfileSummary.parse(fileName: "x.lock", text: s); _ = YAMLSummary.parse(s); _ = GodotScene.parse(s)
            _ = LaTeXOutline.parse(s); _ = BibTeXEntry.parse(s); _ = SCADParameter.parse(s)
            _ = VPNConfig.masked(s)
            for flavour in [CodePretty.Flavour.javascript, .css, .scss] { _ = CodePretty.format(s, flavour) }
            _ = ANSI.parse(s); _ = JSONPretty.format(s); _ = XMLPretty.format(s); _ = LongLines.wrap(s, limit: 50)
            XCTAssertLessThan(Date().timeIntervalSince(t0), 1)
        }
    }

    /// One endless line of opening tokens per parser: work has to stay linear.
    func testEndlessLines() {
        let mb = 1 << 20
        let cases: [(String, [String], (String) -> Void)] = [
            ("diff", ["+", "-", "@@ -1", "diff --git a/", "@"], { _ = DiffStats.parse($0) }),
            ("jsonl", ["{", "[", "{\"a\":", "\""], { _ = JSONLinesSummary.parse($0) }),
            ("source map", ["{", "[", "{\"sections\":[", "{\"version\":3,\"sources\":[\"", "\\\""], { _ = SourceMapSummary.parse($0); _ = SourceMapSummary.parse("{\"version\":3,\"sources\":[" + $0) }),
            ("lock", ["{", "[[package]]", "{\"packages\":{", "  - "], { for n in ["x.lock", "yarn.lock", "Podfile.lock", "package-lock.json"] { _ = LockfileSummary.parse(fileName: n, text: $0) } }),
            ("yaml", ["{", "- ", "a: ", "'"], { _ = YAMLSummary.parse($0) }),
            ("godot", ["[node name=\"", "[node a=ExtResource(", "[", "[node a="], { _ = GodotScene.parse($0) }),
            ("latex", ["\\section{", "\\section[", "\\section[]", "\\title{}", "\\section*", "{", "\\section{a}"], { _ = LaTeXOutline.parse($0) }),
            ("latex option at the end", ["\\section["], { _ = LaTeXOutline.parse($0 + "]") }),
            ("bibtex", ["@article{", "@article{a,b={", "@", "{"], { _ = BibTeXEntry.parse($0) }),
            ("openscad", ["/* [", "a=1;", "{", "module "], { _ = SCADParameter.parse($0) }),
            ("vpn", ["[Interface]", "PrivateKey=", "A"], { _ = VPNConfig.masked($0) }),
            ("ansi", ["\u{1b}[", "\u{1b}]0;", "\u{1b}[31m", "\u{1b}[1;"], { _ = ANSI.parse($0) }),
            ("json", ["{", "[", "\"", "{\"a\":"], { _ = JSONPretty.format($0) }),
            ("xml", ["<", "<a ", "<!--", "<a>", "<![CDATA["], { _ = XMLPretty.format($0) }),
            ("javascript", ["{", "`${", "/", "/[", "(", "a/", "//", "/*", "'", "a,", "}"], { _ = CodePretty.format($0, .javascript) }),
            ("scss", ["#{", "{", "/", "\"", "}"], { _ = CodePretty.format($0, .scss) }),
            ("wrap", ["a", "\u{1F600}"], { _ = LongLines.wrap($0) }),
        ]
        for (name, tokens, parse) in cases {
            for token in tokens {
                let line = String(repeating: token, count: mb / token.utf8.count)
                let t0 = Date()
                parse(line)
                let dt = Date().timeIntervalSince(t0)
                print("ENDLESS \(name) «\(token.debugDescription)»: \(String(format: "%.0f", dt * 1000)) ms")
                XCTAssertLessThan(dt, 1, "\(name): one 1 MB line of \(token.debugDescription)")
            }
        }
    }
}
