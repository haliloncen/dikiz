import AppKit
import Core
import RenderKit
import TextCore
import XCTest
@testable import Highlight

/// Performance budgets: text thumbnail warm median ≤ 50 ms, 1 MB code preview first
/// content ≤ 150 ms. Medians of warm runs; numbers are printed.
@MainActor
final class PerfTests: XCTestCase {
    private func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }

    private func bigSwift(_ bytes: Int, in dir: URL) throws -> URL {
        let block = """
        /// Synthetic function number N.
        func compute(_ x: Int, name: String = "value") throws -> [String: Double] {
            guard x > 0 else { throw NSError(domain: "demo", code: 42) }
            let ratio = Double(x) * 3.14159 / 0x1F // comment
            return [name: ratio, "other \\(x)": -1.5e-3]
        }

        """
        return try write(String(repeating: block, count: bytes / block.utf8.count), "big.swift", in: dir)
    }

    private func firstContent(_ url: URL, settings: SharedSettings = SharedSettings()) async throws -> Double {
        let t0 = Date()
        let view = try await CodePreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: settings))
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return Date().timeIntervalSince(t0) * 1000
    }

    func testPreviewFirstContent() async throws {
        let dir = try tempDirectory()
        for (label, bytes, budget) in [("1 MB", 1_048_576, 150.0), ("8 MB", 8 * 1_048_576, 5_000.0), ("20 MB", 20 * 1_048_576, 5_000.0)] {
            let url = try bigSwift(bytes, in: dir)
            _ = try await firstContent(url)
            var times: [Double] = []
            for _ in 0..<5 { times.append(try await firstContent(url)) }
            print("PERF code preview first content \(label): median \(String(format: "%.1f", median(times))) ms (runs \(times.map { String(format: "%.0f", $0) }))")
            XCTAssertLessThan(median(times), budget, label)
        }
    }

    /// Types with a summary parser, overlays or a pretty-printer get the same 1 MB budget.
    func testPreviewFirstContentOtherTypes() async throws {
        let dir = try tempDirectory()
        let mb = 1_048_576
        func fill(_ block: String) -> String { String(repeating: block, count: mb / block.utf8.count) }
        let cases: [(String, String)] = [
            ("big.yaml", fill("- name: item\n  kind: Thing\n  values: [1, 2, 3] # note\n  text: \"hello\"\n")),
            ("turkish.yaml", fill("- açıklama: çok güzel bir değer\n  başlık: Şu dosya\n")),
            ("big.log", fill("\u{1b}[32m2026-12-19 10:00:00 INFO\u{1b}[0m [main] request id=42 took 12ms from http://127.0.0.1/a\n")),
            ("big.diff", fill("@@ -1,3 +1,3 @@\n context line here\n-const a = 1;\n+const a = 2;\n")),
            ("big.css", fill(".card { color: #0969da; background: rgb(1, 2, 3); margin: 4px; }\n")),
            ("big.tscn", "[gd_scene format=3]\n" + fill("[node name=\"N\" type=\"Node2D\" parent=\".\"]\nposition = Vector2(1, 2)\n")),
            ("big.jsonl", fill("{\"ts\":\"2026-12-19T10:00:00Z\",\"level\":\"info\",\"n\":[1,2,3]}\n")),
            ("min.json", "[" + fill("{\"a\":1,\"b\":\"text\",\"c\":[1,2]},") + "0]"),
            ("min.xml", "<r>" + fill("<i a=\"1\"><b>text</b></i>") + "</r>"),
            ("big.env", fill("SOME_KEY=fake-value-0000 # note\n")),
            ("yarn.lock", fill("lodash@^4.17.21:\n  version \"4.17.21\"\n  resolved \"https://example.invalid/l.tgz\"\n\n")),
            ("min.js", fill("var a=function(t,e){if(!t||e>1)return t/2;for(var n=0;n<9;n++)e+=t[n];return{a:e,b:\"x;y\"}};")),
            ("min.ts", fill("var a=function(t,e){if(!t||e>1)return t/2;for(var n=0;n<9;n++)e+=t[n];return{a:e,b:\"x;y\"}};")),
            ("min.css", fill(".card,.b:hover{color:#0969da;background:rgb(1,2,3);margin:4px}@media print{p{display:none}}")),
            ("late.js.map", "{\"version\":3,\"sources\":[\"a.ts\"],\"sourcesContent\":[\"" + fill("let a = \\\"x\\\"; // line\\n") + "\"],\"mappings\":\"AAAA\"}"),
            ("wg0.conf", "[Interface]\nPrivateKey = fake\n" + fill("[Peer]\nPublicKey = abc=\nAllowedIPs = 10.0.0.1/32\n")),
            ("package-lock.json", "{\"packages\":{" + fill("\"node_modules/a\":{\"version\":\"1.0.0\",\"dev\":true},\n") + "\"b\":{}}}"),
            ("big.tex", fill("\\section{Title} Text with $x^2$ and \\cite{key} % comment\n")),
            ("big.bib", fill("@article{key2026,\n  title = {A Title},\n  year = 2026\n}\n")),
        ]
        for (name, text) in cases {
            let url = try write(text, name, in: dir)
            _ = try await firstContent(url)
            var times: [Double] = []
            for _ in 0..<5 { times.append(try await firstContent(url)) }
            print("PERF code preview first content 1 MB \(name): median \(String(format: "%.1f", median(times))) ms")
            XCTAssertLessThan(median(times), 150, name)
        }
    }

    func testThumbnailWarm() throws {
        let dir = try tempDirectory()
        let big = try bigSwift(1_048_576, in: dir)
        let json = try write("{\"a\":[" + Array(repeating: "{\"x\":1,\"y\":\"text\"}", count: 60_000).joined(separator: ",") + "]}", "min.json", in: dir)
        for (label, url) in [("sample.swift", fixture("sample.swift")), ("1 MB swift", big), ("1.2 MB minified json", json), ("server.out", fixture("server.out")),
                             ("2 MB tscn", try write("[gd_scene format=3]\n[node name=\"R\" type=\"Node\"]\n" + String(repeating: "[node name=\"N\" type=\"Node2D\" parent=\".\"]\nposition = Vector2(1, 2)\n", count: 30_000), "big.tscn", in: dir)),
                             ("2 MB diff", try write(String(repeating: "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1,2 +1,2 @@\n context line here\n-const a = 1;\n+const a = 2;\n", count: 20_000), "big.diff", in: dir)),
                             ("2 MB Cargo.lock", try write(String(repeating: "[[package]]\nname = \"a\"\nversion = \"1.0.0\"\n\n", count: 44_000), "Cargo.lock", in: dir)),
                             ("2 MB package-lock.json", try write("{\"packages\":{" + String(repeating: "\"node_modules/a\":{\"version\":\"1.0.0\",\"dev\":true},\n", count: 40_000) + "\"b\":{}}}", "package-lock.json", in: dir)),
                             ("2 MB source map", try write("{\"version\":3,\"sources\":[" + String(repeating: "\"../src/components/file.ts\",", count: 70_000) + "\"b\"]}", "big.map", in: dir)),
                             ("2 MB tex", try write("\\title{T}\n" + String(repeating: "\\section{Title} Text with $x^2$ and \\cite{key} % comment\n", count: 33_000), "big.tex", in: dir)),
                             ("2 MB bib", try write(String(repeating: "@article{key2026,\n  title = {A Title},\n  year = 2026\n}\n", count: 38_000), "big.bib", in: dir)),
                             ("k8s.yaml", fixture("k8s.yaml")), ("app.min.js", fixture("app.min.js"))] {
            let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 512, height: 512), scale: 2, contentType: nil)
            _ = try CodeThumbnails.drawing(for: input).flatMap { ThumbnailCanvas.png(of: $0, scale: 2) }
            var times: [Double] = []
            for _ in 0..<7 {
                let t0 = Date()
                _ = try CodeThumbnails.drawing(for: input).flatMap { ThumbnailCanvas.png(of: $0, scale: 2) }
                times.append(Date().timeIntervalSince(t0) * 1000)
            }
            print("PERF text thumbnail \(label): median \(String(format: "%.1f", median(times))) ms")
            XCTAssertLessThan(median(times), 50, label)
        }
    }
}
