import SwiftHighlight
import TextCore
import XCTest
@testable import Highlight

/// Every Dikiz grammar compiles, registers and produces more than one scope on a sample.
final class GrammarTests: XCTestCase {
    static let samples: [(String, String)] = [
        ("gdscript", "extends Node2D\n@export var speed: float = 10.0\nfunc _ready() -> void:\n\tvar n = $Sprite2D\n\tprint(\"hi\") # c\n"),
        ("godot-resource", "[gd_scene load_steps=2 format=3 uid=\"uid://b1\"]\n[node name=\"Root\" type=\"Node2D\"]\nposition = Vector2(1, 2)\n"),
        ("glsl", "#version 330 core\nuniform vec3 color;\nvoid main() { gl_FragColor = vec4(color, 1.0); }\n"),
        ("gdshader", "shader_type canvas_item;\nuniform float speed : hint_range(0, 10) = 1.0;\nvoid fragment() { COLOR = texture(TEXTURE, UV); }\n"),
        ("hlsl", "float4 main(float2 uv : TEXCOORD0) : SV_Target { return float4(uv, 0, 1); }\n"),
        ("metal", "#include <metal_stdlib>\nkernel void k(device float *a [[buffer(0)]]) { a[0] = 1.0; }\n"),
        ("wgsl", "@fragment\nfn main(@location(0) uv: vec2<f32>) -> @location(0) vec4<f32> { return vec4<f32>(uv, 0.0, 1.0); }\n"),
        ("hcl", "resource \"aws_s3_bucket\" \"b\" {\n  bucket = \"name-${var.env}\"\n  count  = 2 # c\n}\n"),
        ("conf", "server {\n  listen 80;\n  root /var/www; # c\n}\n"),
        ("dotenv", "# c\nAPI_URL=https://example.invalid\nexport TOKEN=\"abc\"\n"),
        ("log", "2026-12-19 10:00:01 ERROR Something failed id=42\n2026-12-19 10:00:02 INFO ok\n"),
        ("gitignore", "# build\n/build/\n*.o\n!keep.o\n"),
        ("gomod", "module example.com/x\n\ngo 1.23\n\nrequire (\n\tgolang.org/x/text v0.20.0\n)\n"),
        ("cmake", "cmake_minimum_required(VERSION 3.20)\nproject(demo LANGUAGES CXX)\nadd_executable(demo main.cpp) # c\n"),
        ("just", "set shell := [\"bash\", \"-c\"]\n# build it\nbuild target='debug':\n    cargo build --{{target}}\n"),
        ("vue", "<template>\n  <p>{{ msg }}</p>\n</template>\n<script setup lang=\"ts\">\nconst msg: string = 'hi'\n</script>\n"),
        ("svelte", "<script>\n  let n = 0;\n</script>\n{#if n > 0}<p>{n}</p>{/if}\n"),
        ("astro", "---\nconst title: string = \"Hi\";\n---\n<h1>{title}</h1>\n"),
        ("prisma", "model User {\n  id    Int    @id @default(autoincrement())\n  email String @unique\n}\n"),
        ("haskell", "module Main where\nmain :: IO ()\nmain = putStrLn \"hi\" -- c\n"),
        ("elixir", "defmodule A do\n  def hi(name), do: \"hi #{name}\" # c\nend\n"),
        ("erlang", "-module(a).\nhi(Name) -> io:format(\"~p~n\", [Name]). % c\n"),
        ("ocaml", "let rec f x = if x = 0 then 1 else x * f (x - 1) (* c *)\n"),
        ("clojure", "(ns demo.core)\n(defn hi [name] (str \"hi \" name)) ; c\n"),
        ("julia", "function f(x::Int)\n    return x + 1 # c\nend\n"),
        ("r", "x <- c(1, 2, 3)\nprint(mean(x)) # c\n"),
        ("fsharp", "let add x y = x + y // c\nprintfn \"%d\" (add 1 2)\n"),
        ("nix", "{ pkgs ? import <nixpkgs> {} }:\nlet x = \"hi ${pkgs.hello}\"; in x # c\n"),
        ("powershell", "function Get-Hi { param([string]$Name) Write-Output \"hi $Name\" } # c\n"),
        ("batch", "@echo off\nrem c\nset NAME=world\necho hi %NAME%\n"),
        ("asm", "section .text\nglobal _start\n_start:\n    mov eax, 1 ; c\n"),
        ("fortran", "program hi\n  integer :: i\n  print *, 'hi' ! c\nend program hi\n"),
        ("vb", "Module M\n  Sub Main()\n    Dim x As Integer = 1 ' c\n  End Sub\nEnd Module\n"),
        ("scala", "object Main extends App {\n  val x: Int = 1 // c\n  println(s\"hi $x\")\n}\n"),
        ("groovy", "pipeline {\n  agent any\n  stages { stage('b') { steps { sh 'make' } } } // c\n}\n"),
        ("zig", "const std = @import(\"std\");\npub fn main() void { std.debug.print(\"hi\", .{}); } // c\n"),
        ("perl", "#!/usr/bin/perl\nmy $x = 1; # c\nprint \"hi $x\\n\";\n"),
        ("matlab", "function y = f(x)\n  y = x .^ 2; % c\nend\n"),
        ("latex", "\\documentclass{article}\n\\begin{document}\n\\section{Intro} Hello $x^2$ % c\n\\end{document}\n"),
        ("bibtex", "@article{key2026,\n  title = {A Title},\n  year = 2026\n}\n"),
        ("openscad", "// [Size]\nwidth = 10; // [1:100]\nmodule box() { cube([width, 2, 3]); }\n"),
        ("jinja+yaml", "name: {{ app_name }}\n{% if debug %}\nlevel: debug\n{% endif %}\n"),
        ("yaml", "a: 1\nb: \"x\"\n"),
        ("yarnlock", "a@1:\n  version \"1.0.0\"\n"),
        ("gemlock", "GEM\n  specs:\n    rake (13.0)\n"),
        ("gotmpl+yaml", "apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: {{ .Release.Name }}\n"),
        ("handlebars+html", "<p>{{#if ok}}{{name}}{{/if}}</p>\n"),
        ("erb+html", "<p><%= @user.name %></p>\n<%# c %>\n"),
        ("ejs+html", "<p><%= user.name %></p>\n"),
        ("pascal", "program Hi;\n{ c }\nvar i: Integer;\nbegin\n  WriteLn('hi', i); // c\nend.\n"),
        ("ada", "with Ada.Text_IO; use Ada.Text_IO;\nprocedure Hi is\nbegin\n   Put_Line (\"hi\"); -- c\nend Hi;\n"),
        ("applescript", "-- c\ntell application \"Finder\"\n  set n to count of windows\nend tell\n"),
        ("pkl", "// c\nname: String = \"app\"\nport = 8080\nclass Server { host: String }\n"),
        ("dylan", "define method hi (name :: <string>) => ()\n  format-out(\"hi %s\", name); // c\nend method;\n"),
        ("vim", "\" c\nset number tabstop=4\nlet g:x = 'a'\nnnoremap <leader>w :w<CR>\n"),
        ("gosum", "golang.org/x/text v0.20.0 h1:gK/Kv2otX8gz+wn7Rmb3vT96ZwuoxnQlY+HlJVj7Qug=\n"),
        ("pgn", "[Event \"Test\"]\n1. e4 e5 2. Nf3 {c} Nc6 1-0\n"),
        ("m3u", "#EXTM3U\n#EXTINF:123,Artist - Title\nhttps://example.invalid/a.mp3\n"),
        ("xcconfig", "// c\n#include \"Base.xcconfig\"\nSWIFT_VERSION = 5.0\nOTHER[sdk=macosx*] = $(inherited) YES\n"),
        ("xcfilelist", "# c\n$(SRCROOT)/App/Main.swift\n"),
        ("symbols", "# c\n_main\n_dikiz_*\n"),
        ("modulemap", "module Dikiz [system] {\n  header \"Dikiz.h\" // c\n  export *\n}\n"),
    ]

    func testEveryGrammarRegisters() {
        for g in CodeLanguages.ownGrammars {
            XCTAssertNotNil(CodeLanguages.registry.language(named: g.id), "grammar \(g.id) did not register")
        }
    }

    func testSamplesProduceSeveralScopes() {
        for (id, sample) in Self.samples {
            let lang = CodeLanguages.language(id)
            XCTAssertEqual(lang.id, id, "language \(id) missing")
            let tokens = lang.tokenize(sample, registry: CodeLanguages.registry)
            let scopes = Set(tokens.map(\.scope))
            XCTAssertGreaterThanOrEqual(scopes.count, 2, "\(id) produced \(scopes)")
        }
    }

    func testFileNameDetection() {
        let cases: [(String, String)] = [
            ("Dockerfile", "dockerfile"), ("Dockerfile.dev", "dockerfile"), ("api.dockerfile", "dockerfile"),
            ("Makefile", "makefile"), ("Justfile", "just"), (".zshrc", "shell"), (".bashrc", "shell"),
            ("CMakeLists.txt", "cmake"), ("Jenkinsfile", "groovy"), ("Vagrantfile", "ruby"), ("go.mod", "gomod"),
            ("player.gd", "gdscript"), ("main.tscn", "godot-resource"), ("project.godot", "godot-resource"),
            ("icon.svg.import", "godot-resource"), ("water.gdshader", "gdshader"), ("main.tf", "hcl"),
            ("App.vue", "vue"), ("values.yaml.j2", "jinja+yaml"), ("_helpers.tpl", "gotmpl+plaintext"),
            ("index.html.erb", "erb+html"), ("schema.prisma", "prisma"), ("a.ts", "typescript"),
            ("a.d.ts", "typescript"), ("a.tsx", "tsx"), (".env", "dotenv"), (".env.local", "dotenv"),
            ("server.log", "log"), ("server.out", "log"), ("change.diff", "diff"), ("paper.tex", "latex"), ("refs.bib", "bibtex"),
            ("part.scad", "openscad"), ("a.swift", "swift"), ("a.py", "python"), ("a.rs", "rust"),
            ("a.kt", "kotlin"), ("a.sql", "sql"), ("a.yaml", "yaml"), ("a.toml", "toml"), ("a.ini", "ini"),
            ("a.jsonl", "json"), ("a.map", "json"), ("a.xml", "xml"), ("a.css", "css"), ("a.graphql", "graphql"),
            ("feed.rss", "xml"), ("feed.atom", "xml"), ("subs.opml", "xml"),
            // Types macOS declares (exact claims) and names that used to be monochrome.
            ("a.pas", "pascal"), ("a.adb", "ada"), ("a.csh", "shell"), ("a.tcsh", "shell"), ("a.applescript", "applescript"),
            ("a.pkl", "pkl"), ("a.f77", "fortran"), ("a.f", "fortran"), ("a.nasm", "asm"), ("a.inl", "cpp"), ("a.i", "c"),
            ("a.mi", "objective-c"), ("a.iig", "cpp"), ("a.cl", "c"), ("a.defs", "c"), ("a.l", "c"), ("a.ypp", "cpp"),
            ("a.geom", "glsl"), ("a.gs", "glsl"), ("a.xcconfig", "xcconfig"), ("a.modulemap", "modulemap"),
            ("a.crash", "log"), ("a.ips", "json"), ("a.pgn", "pgn"), ("a.m3u8", "m3u"), ("a.uproject", "json"),
            ("a.canvas", "json"), ("a.storekit", "json"),
            ("Gymfile", "ruby"), ("Snapfile", "ruby"), ("Scanfile", "ruby"), ("Deliverfile", "ruby"),
            ("Berksfile", "ruby"), ("Capfile", "ruby"), ("Appfile", "ruby"), ("Matchfile", "ruby"), ("Pluginfile", "ruby"),
            ("Guardfile", "ruby"), ("Dangerfile", "ruby"), ("Fastfile", "ruby"), ("APKBUILD", "shell"), ("PKGBUILD", "shell"),
            (".vimrc", "vim"), (".inputrc", "conf"), ("Caddyfile", "conf"), ("Earthfile", "dockerfile"),
            ("go.sum", "gosum"), ("go.work", "gomod"), (".cshrc", "shell"),
        ]
        for (name, id) in cases {
            XCTAssertEqual(CodeHighlighter.languageID(forFileName: name), id, name)
        }
    }

    func testContentSniffing() {
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.m", content: "function y = f(x)\n  y = 1;\nend\n"), "matlab")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.m", content: "#import <Foundation/Foundation.h>\n@interface A : NSObject\n@end\n"), "objective-c")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "run", content: "#!/bin/bash\necho hi\n"), "shell")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "tool", content: "#!/usr/bin/env python3\nprint(1)\n"), "python")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.cfg", content: "[tool.x]\nname = \"a\"\n"), "toml")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.fs", content: "#version 330\nvoid main() {}\n"), "glsl")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.fs", content: "let x = 1\n"), "fsharp")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "data", content: "{\"a\": 1}"), "json")
        // Ambiguous extensions of the exact-UTI claims.
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.cl", content: "; c\n(defun f (x) x)\n"), "clojure")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.cl", content: "__kernel void k(__global float *a) {}\n"), "c")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.ll", content: "; ModuleID = 'a.c'\ndefine i32 @main() {\n"), "asm")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "a.ll", content: "%%\n[a-z]+ { return ID; }\n"), "cpp")
        // Measured 2026-12-19: a text crash report (.crash.synced) was coloured as JSON, a Chess.app plist as PGN.
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "App-2026-12-18-211407.crash.synced", content: "-----\nTranslated Report\n-----\n\nProcess: App [1]\n"), "log")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "App-2026-12-18-211407.ips.synced", content: "{\"app_name\":\"App\"}\n{\n  \"pid\" : 1\n}"), "json")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "App.synced"), "json")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "club.game", content: "<?xml version=\"1.0\"?>\n<!DOCTYPE plist>\n<plist version=\"1.0\"><dict/></plist>\n"), "xml")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "club.game", content: "[Event \"Club\"]\n\n1. e4 e5 *\n"), "pgn")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "Code.gs", content: "function onOpen() {\n}\n"), "javascript")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "Prefix.pch", content: "#import <UIKit/UIKit.h>\n"), "objective-c")
        // Suffixes claimed through dyn ids: the content decides, names win.
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "settings.test", content: "{\"a\": 1}"), "json")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: ".env.test", content: "A=1\n"), "dotenv")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "go.mod", content: "module x\n"), "gomod")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "notes.mod", content: "hello\n"), "plaintext")
    }

    /// `.tmpl` is engine-neutral: the inner extension or the content decides.
    func testTmplLanguage() {
        let pyTemplate = "# EASY-INSTALL-SCRIPT: %(spec)r,%(script_name)r\n__requires__ = %(spec)r\n__import__('pkg_resources').run_script(%(spec)r, %(script_name)r)\n"
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "script.tmpl", content: pyTemplate), "python")
        XCTAssertEqual(CodeHighlighter.displayName(forLanguageID: CodeHighlighter.languageID(forFileName: "script.tmpl", content: pyTemplate)), "Python")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "setup.py.tmpl", content: "import os\nprint(os.name)\n"), "python")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "setup.py.tmpl", content: "name = \"{{ .Name }}\"\n"), "gotmpl+python")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "page.html.tmpl", content: "{% if x %}<p>{{ x | e }}</p>{% endif %}\n"), "jinja+html")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "deploy.tmpl", content: "apiVersion: v1\nkind: Pod\nname: {{ .Values.n }}\n"), "gotmpl+yaml")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "run.tmpl", content: "#!/bin/sh\necho {{ .Cmd }}\n"), "gotmpl+shell")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "notes.tmpl", content: "Dear NAME,\n"), "plaintext")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "x.tmpl"), "gotmpl+plaintext")
        XCTAssertEqual(CodeHighlighter.languageID(forFileName: "_helpers.tpl"), "gotmpl+plaintext")
        // The first delimiter after a long licence header (past the first KB) still decides.
        let licence = String(repeating: "# Licensed under the Apache License, Version 2.0; see LICENSE for details.\n", count: 30)
        let late = licence + "apiVersion: v1\nkind: ConfigMap\ndata:\n  name: {{ .Values.name }}\n"
        XCTAssertGreaterThan(late.utf8.count, 2_048)
        XCTAssertEqual(CodeHighlighter.languageID(forPath: "/x/deploy.tmpl", content: late), "gotmpl+yaml")
        XCTAssertEqual(CodeLanguages.contentHead(late, fileName: "deploy.tmpl"), late)
        XCTAssertEqual(CodeLanguages.contentHead(late, fileName: "deploy.yaml").count, 1_024)
        let decoded = DecodedText(text: late, encoding: .utf8, encodingName: "UTF-8", hadBOM: false, lineEnding: .lf,
                                  truncated: false, totalBytes: Int64(late.utf8.count))
        XCTAssertTrue(CodeDocument.prepare(decoded: decoded, fileName: "deploy.tmpl").languageID.hasPrefix("gotmpl+"))
        // Every result is a language the registry can build.
        for id in ["python", "gotmpl+python", "jinja+html", "gotmpl+yaml", "gotmpl+shell"] {
            XCTAssertNotEqual(CodeLanguages.language(id).id, "plaintext", id)
        }
    }

    func testHints() {
        XCTAssertEqual(CodeHighlighter.languageID(forHint: "ts"), "typescript")
        XCTAssertEqual(CodeHighlighter.languageID(forHint: "gdscript"), "gdscript")
        XCTAssertEqual(CodeHighlighter.languageID(forHint: "Dockerfile"), "dockerfile")
        XCTAssertEqual(CodeHighlighter.languageID(forHint: "main.tf"), "hcl")
        XCTAssertEqual(CodeHighlighter.languageID(forHint: "nonsense-lang"), "plaintext")
    }

    /// Every extension the code catalog claims maps to a colouring language. Only lock files,
    /// `.env.*` suffixes (local, example, test, ...) and the go.mod/go.sum/go.work suffixes depend on
    /// the name (or the content) and fall back to plain text.
    func testEveryCatalogExtensionHasLanguage() throws {
        let plain: Set<String> = ["lock", "local", "example", "sample", "development", "production", "staging",
                                  "test", "dev", "prod", "ci", "qa", "stage", "uat", "e2e", "defaults", "docker",
                                  "preview", "vault", "keys", "mod", "sum", "work"]
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { dir.deleteLastPathComponent() }
        let yaml = try String(contentsOf: dir.appendingPathComponent("Catalog/code.yaml"), encoding: .utf8)
        var seen = 0
        for line in yaml.split(separator: "\n") where line.hasPrefix("    extensions: [") {
            for ext in line.dropFirst("    extensions: [".count).dropLast().split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !ext.isEmpty {
                seen += 1
                let id = CodeHighlighter.languageID(forFileName: "x.\(ext)")
                XCTAssertEqual(id == "plaintext", plain.contains(ext), ".\(ext) → \(id)")
            }
        }
        XCTAssertGreaterThan(seen, 130)
    }

    private func tokens(_ id: String, _ text: String) -> [(String, String)] {
        let utf8 = Array(text.utf8)
        return CodeLanguages.language(id).tokenize(text, registry: CodeLanguages.registry)
            .map { (String(decoding: utf8[$0.range], as: UTF8.self), $0.scope.description) }
    }

    /// Code after a string with an interpolation is code again, not string (goldens once froze this bug).
    func testInterpolationCloses() {
        let cases: [(String, String, String)] = [
            ("powershell", "Write-Host \"a $($f.Name) b\"\nif ($x) { }\n", "if"),
            ("powershell", "\"n $((Get-Item (Join-Path $a $b)).Length)\"\nif ($x) { }\n", "if"),
            ("julia", "println(\"a $(f(x)) b\")\nreturn 1\n", "return"),
            ("elixir", "IO.puts \"a #{inspect(%{b: 1})} c\"\nend\n", "end"),
            ("groovy", "println \"a ${b.c { it }} d\"\nreturn 1\n", "return"),
            ("hcl", "a = \"x-${var.b[\"k\"]}-y\"\nresource \"t\" \"n\" {}\n", "resource"),
        ]
        for (id, text, word) in cases {
            let hit = tokens(id, text).first { $0.0 == word }
            XCTAssertTrue(hit?.1.hasPrefix("keyword") == true || hit?.1.hasPrefix("storage") == true, "\(id): \(tokens(id, text))")
        }
    }

    /// Comments, directives and placeholders of the grammars added for system types and dotfiles.
    func testSystemGrammarScopes() {
        XCTAssertEqual(scope("pascal", "program A;\n{ brace comment }\nbegin end.\n", of: "brace")?.hasPrefix("comment"), true, "\(tokens("pascal", "program A;\n{ brace comment }\nbegin end.\n"))")
        XCTAssertEqual(scope("pascal", "(* paren comment *)\n", of: "paren")?.hasPrefix("comment"), true)
        XCTAssertEqual(scope("pascal", "{$IFDEF X}\n", of: "{$IFDEF X}")?.hasPrefix("comment"), false)
        XCTAssertEqual(scope("ada", "-- note\nprocedure P is begin null; end P;\n", of: "note")?.hasPrefix("comment"), true)
        XCTAssertEqual(scope("applescript", "(* block *)\n-- line\n", of: "block")?.hasPrefix("comment"), true)
        XCTAssertEqual(scope("vim", "\" a comment\nset nu\n", of: "a comment")?.hasPrefix("comment"), true)
        XCTAssertEqual(scope("vim", "let x = \"str\"\n", of: "str")?.hasPrefix("string"), true)
        XCTAssertEqual(scope("conf", "$if mode=emacs\nset bell-style none\n$endif\n", of: "$if")?.hasPrefix("meta.preprocessor"), true,
                       "\(tokens("conf", "$if mode=emacs\n"))")
        XCTAssertEqual(scope("pgn", "1. e4 {best by test} e5 1-0\n", of: "best")?.hasPrefix("comment"), true)
        XCTAssertEqual(scope("m3u", "#EXTM3U\n#EXTINF:10,Title\n", of: "#EXTINF")?.hasPrefix("keyword"), true)
    }

    /// Scope of the first token that is exactly `text`, or of the token around it.
    private func scope(_ id: String, _ source: String, of text: String) -> String? {
        let t = tokens(id, source)
        return (t.first { $0.0 == text } ?? t.first { $0.0.contains(text) })?.1
    }

    /// An apostrophe in plain text is a character; the lines below it keep their colours.
    func testYAMLPlainScalars() {
        func key(_ source: String, _ name: String, _ id: String = "yaml", line: UInt = #line) {
            XCTAssertEqual(scope(id, source, of: name), "support.type.property-name", "\(source) → \(tokens(id, source))", line: line)
        }
        key("description: Don't run this twice\nnext: 1\n", "next")
        key("- it's\n- name: x\n", "name")
        key("a: say \"hi\nnext: 1\n", "next")
        key("run: |\n  echo \"it's\n\n  'open\nnext: 1\n", "next")
        key("steps:\n  - run: |\n      echo 'x\n    env: 1\n", "env")
        key("steps:\n  - |\n    it's\n  - name: 1\n", "name")
        key("a: [it's, b]\nnext: 1\n", "next")
        key("a: [it's, \"b]\"\n  , c]\nnext: 1\n", "next")
        key("a: [never closed\nnext: 1\n", "next")
        key("a: {b: it's}\nnext: 1\n", "next")
        key("a: \"two\n  lines: x\"\nnext: 1\n", "next")
        key("a: 'it''s'\nnext: 1\n", "next")
        key("text: more\n  don't stop\nnext: 1\n", "next")
        key("name: {{ x }}'s thing\nnext: 1\n", "next", "jinja+yaml")
        key("name: \"{{ x }}\"\nnext: 1\n", "next", "jinja+yaml")
        key("name: {{ .Values.a | quote }} don't\nnext: 1\n", "next", "gotmpl+yaml")
        // Values: strings, numbers and constants only as whole values.
        XCTAssertEqual(scope("yaml", "a: \"x y\"\n", of: "x y"), "string")
        XCTAssertEqual(scope("yaml", "a: &b 'x y'\n", of: "x y"), "string")
        XCTAssertEqual(scope("yaml", "a: 12 # c\n", of: "12"), "constant.numeric")
        XCTAssertEqual(scope("yaml", "a: yes\n", of: "yes"), "constant.language")
        XCTAssertEqual(scope("yaml", "- true\n", of: "true"), "constant.language")
        XCTAssertEqual(scope("yaml", "a: [1, no]\n", of: "no"), "constant.language")
        XCTAssertNil(scope("yaml", "a: yes we can 12\n", of: "yes"))
        XCTAssertEqual(scope("yaml", "a: b # it's\n", of: "it's"), "comment.line")
        XCTAssertNil(scope("yaml", "a: b#c\n", of: "b#c"))
    }

    /// A backslash before the closing quote is a character where the language has no such escape.
    func testBackslashAtTheEndOfAString() {
        let cases: [(String, String, String)] = [
            ("powershell", "$p = \"C:\\tools\\\"\nif ($x) { }\n", "if"),
            ("powershell", "$p = 'C:\\tools\\'; if ($x) { }\n", "if"),
            ("powershell", "$t = @\"\nsay \"hi\n\"@\nif ($x) { }\n", "if"),
            ("powershell", "$t = @'\nit's\n'@\nif ($x) { }\n", "if"),
            ("vb", "Dim p = \"C:\\tools\\\"\nIf x Then\n", "If"),
            ("vb", "Dim p = \"open\nIf x Then\n", "If"),
            ("fortran", "print *, \"C:\\x\\\"\nif (x) then\n", "if"),
            ("matlab", "p = \"C:\\x\\\"\nif x\n", "if"),
        ]
        for (id, text, word) in cases {
            let hit = tokens(id, text).last { $0.0 == word }
            XCTAssertTrue(hit?.1.hasPrefix("keyword") == true, "\(id): \(text) → \(tokens(id, text))")
        }
        XCTAssertEqual(scope("powershell", "\"a `\" b\" + 1\n", of: "1"), "constant.numeric")
    }

    func testLockfileGrammars() {
        let gems = "GEM\n  remote: https://x.invalid/\n  specs:\n    rack (3.1.8)\n      rake (~> 13.0)\n"
        XCTAssertEqual(scope("gemlock", gems, of: "GEM"), "keyword")
        XCTAssertEqual(scope("gemlock", gems, of: "rack"), "support.type.property-name")
        XCTAssertEqual(scope("gemlock", gems, of: "3.1.8"), "constant.numeric")
        XCTAssertEqual(scope("gemlock", gems, of: "~>"), "keyword.operator")
        let yarn = "\"@a/b@^1\", c@2:\n  version \"1.0.0\"\n  dependencies:\n    d \"^1\"\n"
        XCTAssertEqual(scope("yarnlock", yarn, of: "c@2"), "support.type.property-name")
        XCTAssertEqual(scope("yarnlock", yarn, of: "1.0.0"), "string")
    }

    func testPerlElementAndJustRecipeNames() {
        XCTAssertTrue(tokens("perl", "$seen{$line}++;\n").contains { $0.0 == "$line" })
        XCTAssertTrue(tokens("perl", "${name};\n").contains { $0.0 == "${name}" })
        let just = tokens("just", "test target=\"all\":\n    cargo test\n\nflag := \"a\"\n")
        XCTAssertTrue(just.contains { $0.0 == "test" && $0.1.hasPrefix("entity.name.function") }, "\(just)")
        XCTAssertFalse(just.contains { $0.0 == "flag" && $0.1.hasPrefix("entity.name.function") }, "\(just)")
    }
}
