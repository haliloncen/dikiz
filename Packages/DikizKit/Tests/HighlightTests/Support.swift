import Core
import Foundation
import RenderKit
import TextCore
import XCTest
@testable import Highlight

/// Golden files live in the source tree (Fixtures/golden); `DIKIZ_UPDATE_GOLDEN=1` rewrites them.
func goldenURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/golden").appendingPathComponent(name)
}

/// A fresh temporary directory for one test.
func tempDirectory() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-highlight-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

func write(_ text: String, _ name: String, in dir: URL) throws -> URL {
    let u = dir.appendingPathComponent(name)
    try Data(text.utf8).write(to: u)
    return u
}

/// All text fixtures of this target (regular files, golden folder excluded).
let allFixtures: [String] = {
    let dir = fixture("").standardizedFileURL
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    return names.filter { $0 != "README.md" && $0 != "golden" && !$0.hasPrefix(".") }.sorted()
}()

/// Expected language id per fixture.
let fixtureLanguages: [String: String] = [
    "sample.js": "javascript", "sample.ts": "typescript", "sample.tsx": "tsx", "sample.py": "python",
    "sample.sh": "shell", "sample.sql": "sql", "sample.swift": "swift", "sample.c": "c", "sample.cpp": "cpp",
    "sample.m": "objective-c", "Sample.java": "java", "Sample.kt": "kotlin", "sample.go": "go", "sample.rs": "rust",
    "sample.zig": "zig", "sample.rb": "ruby", "sample.lua": "lua", "sample.php": "php", "sample.pl": "perl",
    "sample.css": "css", "sample.scss": "scss", "Sample.vue": "vue", "Sample.svelte": "svelte",
    "Sample.astro": "astro", "player.gd": "gdscript", "main.tscn": "godot-resource", "theme.tres": "godot-resource",
    "project.godot": "godot-resource", "icon.svg.import": "godot-resource", "water.gdshader": "gdshader",
    "blur.glsl": "glsl", "lit.hlsl": "hlsl", "compute.metal": "metal", "shade.wgsl": "wgsl", "main.tf": "hcl",
    "values.yaml.j2": "jinja+yaml", "_helpers.tpl": "gotmpl+yaml", "index.html.erb": "erb+html",
    "card.hbs": "handlebars+html", "schema.graphql": "graphql", "schema.prisma": "prisma",
    "message.proto": "protobuf", "sample.hs": "haskell", "sample.ex": "elixir", "default.nix": "nix",
    "build.ps1": "powershell", "sample.jl": "julia", "sample.json": "json", "events.jsonl": "json",
    "app.js.map": "json", "compose.yaml": "yaml", "k8s.yaml": "yaml", "settings.ini": "ini", "sample.toml": "toml",
    "nginx.conf": "conf", "sample.xml": "xml", "yarn.lock": "yarnlock", "Cargo.lock": "toml", "app.env": "dotenv",
    "server.out": "log", "change.diff": "diff", "paper.tex": "latex", "refs.bib": "bibtex", "box.scad": "openscad",
    "wg0.conf": "conf", "workflow.yaml": "yaml", "feature.patch": "diff", "Gemfile.lock": "gemlock",
    "package-lock.json": "json", "bundle.min.js.map": "json", "app.min.js": "javascript",
    "Dockerfile": "dockerfile", "Makefile": "makefile", "Justfile": "just",
]

func loadDocument(_ name: String, maskEnvValues: Bool = true) throws -> CodeDocument {
    let outcome = try CodeDocument.load(url: fixture(name), maskEnvValues: maskEnvValues)
    guard case .document(let doc) = outcome else {
        throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(name) is not text: \(outcome)"])
    }
    return doc
}

/// Human-readable description of a prepared document (chips, summary, colour runs per line).
func describe(_ doc: CodeDocument, maxLines: Int = 60) -> String {
    var out = "language: \(doc.languageID)\n"
    out += "chips: " + doc.chips.map(\.text).joined(separator: " | ") + "\n"
    for s in doc.summary { out += "## \(s.title)\n" + s.rows.prefix(30).joined(separator: "\n") + "\n" }
    out += "---\n"
    let lang = CodeLanguages.language(doc.languageID)
    let tokenizer = LineTokenizerProbe(language: lang)
    let index = LineIndex(doc.text as NSString)
    let ns = doc.text as NSString
    for l in 0..<min(index.count, maxLines) {
        let line = ns.substring(with: index.contentRange(of: l, in: ns))
        out += tokenizer.describe(line) + "\n"
    }
    return out
}
