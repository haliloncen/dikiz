import Foundation
import SecretSniff
import SwiftHighlight
import TextCore

/// Language registry and detection for Dikiz: SwiftHighlight's 33 built-ins plus our own
/// grammars. Detection order: exact file name → template compound → extension (with content
/// sniffing for ambiguous ones) → first line (shebang, `<?xml`) → JSON/YAML shape → plain text.
public enum CodeLanguages {
    /// Our own grammars, registered after the built-ins so they win extension ties. `yaml` takes
    /// the place of the built-in one.
    static let ownGrammars: [Grammar] = [
        GodotGrammars.gdscript, GodotGrammars.resource,
        ShaderGrammars.glsl, ShaderGrammars.gdshader, ShaderGrammars.hlsl, ShaderGrammars.metal, ShaderGrammars.wgsl,
        ConfigGrammars.hcl, ConfigGrammars.conf, ConfigGrammars.dotenv, ConfigGrammars.log, ConfigGrammars.ignore,
        ConfigGrammars.gomod, ConfigGrammars.cmake, ConfigGrammars.justfile,
        WebGrammars.vue, WebGrammars.svelte, WebGrammars.astro, WebGrammars.prisma,
        LongTailGrammars.haskell, LongTailGrammars.elixir, LongTailGrammars.erlang, LongTailGrammars.ocaml,
        LongTailGrammars.clojure, LongTailGrammars.julia, LongTailGrammars.rLang, LongTailGrammars.fsharp,
        LongTailGrammars.nix, LongTailGrammars.powershell, LongTailGrammars.batch, LongTailGrammars.assembly,
        LongTailGrammars.fortran, LongTailGrammars.visualBasic, LongTailGrammars.scala, LongTailGrammars.groovy,
        LongTailGrammars.zig, LongTailGrammars.perl, LongTailGrammars.matlab,
        DocGrammars.latex, DocGrammars.bibtex, DocGrammars.openscad,
        DataGrammars.yaml, DataGrammars.yarnLock, DataGrammars.gemLock,
        SystemGrammars.pascal, SystemGrammars.ada, SystemGrammars.applescript, SystemGrammars.pkl, SystemGrammars.dylan,
        SystemGrammars.vim, SystemGrammars.gosum, SystemGrammars.pgn, SystemGrammars.m3u, SystemGrammars.xcconfig,
        SystemGrammars.xcfilelist, SystemGrammars.symbolList, SystemGrammars.modulemap,
    ]

    /// Registry with built-ins and our grammars. Template grammars are added on first use.
    public static let registry: LanguageRegistry = {
        let r = LanguageRegistry(includingBuiltins: true)
        for g in ownGrammars {
            do { try r.register(g) } catch { DikizHighlightLog.grammarFailed(g.id, error) }
        }
        return r
    }()

    private static let templateLock = NSLock()

    /// Language for an id/alias/extension, or plain text.
    public static func language(_ id: String) -> Language {
        if id.contains("+") { return templateLanguage(id) ?? .plainText }
        return registry.language(named: id) ?? .plainText
    }

    static func templateLanguage(_ id: String) -> Language? {
        let parts = id.split(separator: "+", maxSplits: 1).map(String.init)
        guard parts.count == 2, let kind = WebGrammars.TemplateKind(rawValue: parts[0]) else { return nil }
        templateLock.lock(); defer { templateLock.unlock() }
        if let existing = registry.language(named: id) { return existing }
        let base = registry.language(named: parts[1]) != nil ? parts[1] : "plaintext"
        return try? registry.register(WebGrammars.template(kind, base: base))
    }

    /// Languages whose minified files are broken into lines.
    static let prettyFlavours: [String: CodePretty.Flavour] = [
        "javascript": .javascript, "typescript": .javascript, "tsx": .javascript, "css": .css, "scss": .scss,
    ]

    // MARK: Detection

    /// Exact file names (case-sensitive first, then lower-cased).
    static let fileNames: [String: String] = [
        "Dockerfile": "dockerfile", "Containerfile": "dockerfile", "Makefile": "makefile", "makefile": "makefile",
        "GNUmakefile": "makefile", "BSDmakefile": "makefile", "Justfile": "just", "justfile": "just", ".justfile": "just",
        "CMakeLists.txt": "cmake", "Jenkinsfile": "groovy", "Vagrantfile": "ruby", "Gemfile": "ruby", "Rakefile": "ruby",
        "Podfile": "ruby", "Brewfile": "ruby", "Fastfile": "ruby", "Appfile": "ruby", "Guardfile": "ruby",
        "Dangerfile": "ruby", "Matchfile": "ruby", "Pluginfile": "ruby", "Caddyfile": "conf", "Procfile": "yaml",
        // fastlane and other Ruby DSL files
        "Gymfile": "ruby", "Snapfile": "ruby", "Scanfile": "ruby", "Deliverfile": "ruby", "Precheckfile": "ruby",
        "Screengrabfile": "ruby", "Berksfile": "ruby", "Capfile": "ruby", "Thorfile": "ruby", "Puppetfile": "ruby",
        "Steepfile": "ruby", "Hanamifile": "ruby", ".pryrc": "ruby", ".irbrc": "ruby", "config.ru": "ruby",
        "Earthfile": "dockerfile", "Cartfile": "conf", "Cartfile.private": "conf", "Cartfile.resolved": "conf",
        "APKBUILD": "shell", ".cshrc": "shell", ".tcshrc": "shell", ".swiftformat": "shell",
        ".vimrc": "vim", "_vimrc": "vim", ".gvimrc": "vim", "_gvimrc": "vim", ".exrc": "vim", ".ideavimrc": "vim",
        ".inputrc": "conf", "inputrc": "conf", ".editrc": "conf", ".wgetrc": "conf", ".curlrc": "conf",
        ".screenrc": "conf", ".gemrc": "yaml", ".condarc": "yaml", ".yamllint": "yaml", ".psqlrc": "sql",
        "Pipfile": "toml", "Tiltfile": "python", "Snakefile": "python", "BUILD": "python", "BUILD.bazel": "python",
        "WORKSPACE": "python", "WORKSPACE.bazel": "python", "MODULE.bazel": "python", "go.mod": "gomod",
        "go.work": "gomod", "go.sum": "gosum", "go.work.sum": "gosum", "CODEOWNERS": "gitignore", "sdkconfig": "conf",
        "sdkconfig.defaults": "conf",
        "project.godot": "godot-resource", "export_presets.cfg": "godot-resource", "override.cfg": "godot-resource",
        ".bashrc": "shell", ".bash_profile": "shell", ".bash_login": "shell", ".bash_logout": "shell",
        ".bash_aliases": "shell", ".profile": "shell", ".zshrc": "shell", ".zshenv": "shell", ".zprofile": "shell",
        ".zlogin": "shell", ".zlogout": "shell", ".envrc": "shell", ".xinitrc": "shell", "PKGBUILD": "shell",
        ".gitconfig": "ini", ".gitmodules": "ini", ".editorconfig": "ini", ".npmrc": "ini", ".yarnrc": "yaml",
        ".pylintrc": "ini", ".flake8": "ini", "setup.cfg": "ini", "tox.ini": "ini", ".gitignore": "gitignore",
        ".dockerignore": "gitignore", ".npmignore": "gitignore", ".helmignore": "gitignore", ".gdignore": "gitignore",
        ".gitattributes": "gitignore", ".prettierignore": "gitignore", ".eslintignore": "gitignore",
        ".babelrc": "json", ".eslintrc": "json", ".prettierrc": "json", ".swcrc": "json", "Package.resolved": "json",
        ".clang-format": "yaml", ".clang-tidy": "yaml", ".swiftlint.yml": "yaml", "yarn.lock": "yarnlock",
        "Cargo.lock": "toml", "uv.lock": "toml", "poetry.lock": "toml", "Gopkg.lock": "toml", "pdm.lock": "toml",
        "Podfile.lock": "yaml", "pubspec.lock": "yaml", "composer.lock": "json", "flake.lock": "json",
        "deno.lock": "json", "bun.lock": "json", "Pipfile.lock": "json", "mix.lock": "elixir", "Gemfile.lock": "gemlock", "gems.locked": "gemlock",
        "nginx.conf": "conf", ".htaccess": "conf", "ssh_config": "conf", "sshd_config": "conf",
    ]

    /// Extensions whose language is ours or needs a fixed mapping (checked before the registry).
    static let extensions: [String: String] = [
        "gd": "gdscript", "tscn": "godot-resource", "tres": "godot-resource", "escn": "godot-resource",
        "godot": "godot-resource", "import": "godot-resource", "gdextension": "godot-resource", "uid": "godot-resource",
        "gdshader": "gdshader", "gdshaderinc": "gdshader", "glsl": "glsl", "vert": "glsl", "frag": "glsl", "comp": "glsl",
        "hlsl": "hlsl", "hlsli": "hlsl", "metal": "metal", "wgsl": "wgsl",
        "tf": "hcl", "tfvars": "hcl", "hcl": "hcl", "nomad": "hcl",
        "vue": "vue", "svelte": "svelte", "astro": "astro", "prisma": "prisma", "graphql": "graphql", "gql": "graphql",
        "hs": "haskell", "ex": "elixir", "exs": "elixir", "erl": "erlang", "hrl": "erlang", "ml": "ocaml", "mli": "ocaml",
        "clj": "clojure", "cljs": "clojure", "cljc": "clojure", "edn": "clojure", "jl": "julia", "fsx": "fsharp",
        "fsi": "fsharp", "nix": "nix", "ps1": "powershell", "psm1": "powershell", "psd1": "powershell", "bat": "batch",
        "cmd": "batch", "asm": "asm", "s": "asm", "f90": "fortran", "f95": "fortran", "f03": "fortran", "f08": "fortran",
        "vb": "vb", "vbs": "vb", "scala": "scala", "sc": "scala", "sbt": "scala", "groovy": "groovy", "gradle": "groovy",
        "zig": "zig", "pl": "perl", "pm": "perl", "cmake": "cmake", "just": "just",
        "tex": "latex", "sty": "latex", "cls": "latex", "ltx": "latex", "dtx": "latex", "bib": "bibtex", "scad": "openscad",
        "log": "log", "out": "log", "err": "log", "env": "dotenv", "conf": "conf",
        "cjs": "javascript", "mjs": "javascript", "jsx": "javascript", "cts": "typescript", "mts": "typescript",
        "ts": "typescript", "ino": "cpp", "map": "json", "jsonl": "json", "ndjson": "json", "jsonc": "json",
        "json5": "json", "geojson": "json", "webmanifest": "json", "kts": "kotlin", "pyi": "python", "pyw": "python",
        "command": "shell", "fish": "shell", "proto": "protobuf", "properties": "ini", "editorconfig": "ini",
        "xsd": "xml", "xsl": "xml", "xslt": "xml", "storyboard": "xml", "xib": "xml", "rss": "xml", "atom": "xml", "opml": "xml",
        "lock": "plaintext", "local": "plaintext", "example": "plaintext", "sample": "plaintext",
        "development": "plaintext", "production": "plaintext", "staging": "plaintext",
        // Suffixes claimed for `.env.<x>` and go.mod/go.sum/go.work: any file with them may arrive,
        // so the content decides (the names themselves are matched above).
        "test": "plaintext", "dev": "plaintext", "prod": "plaintext", "ci": "plaintext", "qa": "plaintext",
        "stage": "plaintext", "uat": "plaintext", "e2e": "plaintext", "defaults": "plaintext", "docker": "plaintext",
        "preview": "plaintext", "vault": "plaintext", "keys": "plaintext", "mod": "plaintext", "sum": "plaintext",
        "work": "plaintext",
        // Types macOS declares (missing-exact-utis): Quick Look asks a third-party extension only
        // for the exact identifier, so these are claimed one by one.
        "csh": "shell", "tcsh": "shell", "inl": "cpp", "i": "c", "ii": "cpp", "mi": "objective-c", "mii": "objective-c",
        "pch++": "cpp", "iig": "cpp", "defs": "c", "mig": "c", "tightbeam": "c",
        "l": "c", "lm": "objective-c", "lmm": "objective-c", "lpp": "cpp", "lxx": "cpp",
        "y": "c", "ym": "objective-c", "ymm": "objective-c", "ypp": "cpp", "yxx": "cpp", "yy": "cpp",
        "f": "fortran", "for": "fortran", "f77": "fortran", "nasm": "asm", "clp": "clojure", "lid": "conf",
        "geom": "glsl", "gsh": "glsl", "geometry": "glsl", "ctrl": "glsl", "eval": "glsl", "tesc": "glsl", "tese": "glsl",
        "storekit": "json", "uproject": "json", "uplugin": "json", "canvas": "json", "ips": "json", "synced": "json", // .synced and .game: see the content checks in languageID
        "crash": "log", "hang": "log", "spin": "log", "panic": "log", "gpurestart": "log", "shutdownstall": "log",
        "game": "pgn", "m3u8": "m3u",
    ]

    /// The part of `text` `languageID` needs as `content`: the first KB, or the first 16 KB for
    /// `.tmpl` (a template's first delimiter may come after a licence or comment header).
    public static func contentHead(_ text: String, fileName: String) -> String {
        let tmpl = fileName.lowercased().hasSuffix(".tmpl")
        return String(text.prefix(tmpl ? ContentSniff.templateScanLength : 1_024))
    }

    /// Language id for a file. `content` (the first KB, see `contentHead`) resolves ambiguous
    /// extensions (.m, .r, .fs, .pl, .cfg, .h, .tmpl) and extensionless files (shebangs).
    public static func languageID(forFileName name: String, content: String? = nil) -> String {
        let lower = name.lowercased()
        if lower == "yarn.lock", let content, content.contains("__metadata:") { return "yaml" } // Yarn 2 and later
        if let id = fileNames[name] ?? fileNames.first(where: { $0.key.lowercased() == lower })?.value { return id }
        if lower.hasPrefix("dockerfile") || lower.hasSuffix(".dockerfile") || lower.hasPrefix("containerfile") { return "dockerfile" }
        if let env = EnvMasking.dialect(forFileName: name) { return env == .shell ? "shell" : "dotenv" }
        let parts = lower.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let ext = parts.count > 1 ? parts.last! : ""
        // `.tmpl` is used by every template engine (and by plain %-format files): decide by content.
        if ext == "tmpl" { return tmplLanguage(parts: parts, content: content) }
        // Templates: values.yaml.j2 → jinja over YAML; _helpers.tpl → Go template.
        if let (kind, fallback) = WebGrammars.TemplateKind.forExtension(ext) {
            var base = fallback
            if parts.count > 2 {
                let inner = parts[parts.count - 2]
                let innerID = languageID(forFileName: "x.\(inner)")
                if innerID != "plaintext" { base = innerID }
            }
            if kind == .gotmpl, base == "plaintext", let content, content.contains("apiVersion:") || content.contains("kind:") {
                base = "yaml"
            }
            if base.contains("+") { base = "plaintext" }
            return "\(kind.rawValue)+\(base)"
        }
        if lower.hasSuffix(".d.ts") { return "typescript" }
        if lower.hasSuffix("cmakelists.txt") { return "cmake" }
        switch ext {
        case "m":
            if let content, ContentSniff.mLooksLikeMATLAB(content) { return "matlab" }
            return "objective-c"
        case "h":
            if let content, content.contains("@interface") || content.contains("@protocol") || content.contains("#import") { return "objective-c" }
            if let content, content.contains("class ") || content.contains("namespace ") || content.contains("template<") || content.contains("template <") { return "cpp" }
            return "c"
        case "r":
            if let content, ContentSniff.rLooksLikeRez(content) { return "c" }
            return "r"
        case "fs":
            if let content, ContentSniff.fsLooksLikeGLSL(content) { return "glsl" }
            return "fsharp"
        case "pl":
            if let content, ContentSniff.plLooksLikeProlog(content) { return "plaintext" }
            return "perl"
        case "cfg":
            if let content, ContentSniff.cfgLooksLikeTOML(content) { return "toml" }
            return "ini"
        case "pch":
            // Prefix headers: Objective-C in Apple projects, else C/C++ like `.h`.
            if let content, content.contains("class ") || content.contains("namespace ") { return "cpp" }
            if let content, !(content.contains("#import") || content.contains("@")) { return "c" }
            return "objective-c"
        case "cl":
            // OpenCL (public.opencl-source) or Common Lisp.
            if let content, ContentSniff.looksLikeLisp(content) { return "clojure" }
            return "c"
        case "ll":
            // Lex for C++ (public.lex-source) or LLVM IR.
            if let content, ContentSniff.looksLikeLLVMIR(content) { return "asm" }
            return "cpp"
        case "synced":
            // Crash logs synced from a device keep their own form: JSON (.ips.synced) or a text report (.crash.synced).
            if let content, sniff(content) != "json" { return "log" }
            return "json"
        case "game":
            // Chess.app saves an XML property list; a PGN file renamed to .game stays PGN.
            if let content, sniff(content) == "xml" || content.contains("<plist") { return "xml" }
            return "pgn"
        case "gs":
            // GLSL geometry shader (org.khronos.glsl.geometry-shader) or Google Apps Script.
            if let content, !content.contains("#version"), content.contains("function ") { return "javascript" }
            return "glsl"
        default: break
        }
        if let id = extensions[ext] {
            if id == "plaintext", let content { return sniff(content) ?? "plaintext" }
            return id
        }
        if !ext.isEmpty, let lang = registry.language(forPath: lower) { return lang.id }
        if let content, let id = sniff(content) { return id }
        return "plaintext"
    }

    /// `name.py.tmpl`, `script.tmpl`: the base language comes from the inner extension, else from
    /// the content (shebang, Python, JSON/XML/YAML shape); the template engine from its delimiters.
    /// Without delimiters the base language alone is returned (a Python `%(name)s` template is Python).
    static func tmplLanguage(parts: [String], content: String?) -> String {
        var base = "plaintext"
        if parts.count > 2 {
            let inner = languageID(forFileName: "x.\(parts[parts.count - 2])", content: content)
            if inner != "plaintext", !inner.contains("+") { base = inner }
        }
        guard let content else { return "gotmpl+\(base)" }
        if base == "plaintext" {
            if ContentSniff.looksLikePython(content) { base = "python" }
            else if let sniffed = sniff(content), !sniffed.contains("+") { base = sniffed }
        }
        guard let kind = ContentSniff.templateEngine(content) else { return base }
        let engine: WebGrammars.TemplateKind
        switch kind {
        case .jinja: engine = .jinja
        case .go: engine = .gotmpl
        case .handlebars: engine = .handlebars
        case .erb: engine = .erb
        }
        if engine == .gotmpl, base == "plaintext", content.contains("apiVersion:") || content.contains("kind:") { base = "yaml" }
        return "\(engine.rawValue)+\(base)"
    }

    /// First-line and shape sniffing.
    static func sniff(_ content: String) -> String? {
        let head = String(content.prefix(1_024))
        if let lang = registry.language(forContent: head), lang.id != "plaintext" { return lang.id }
        if head.hasPrefix("#!") {
            let first = head.prefix { $0 != "\n" }
            if first.contains("perl") { return "perl" }
            if first.contains("Rscript") { return "r" }
            if first.contains("julia") { return "julia" }
            if first.contains("pwsh") { return "powershell" }
            if first.contains("groovy") { return "groovy" }
            if first.contains("elixir") { return "elixir" }
            return "shell"
        }
        let trimmed = head.drop { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" || $0 == "\u{FEFF}" }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[{") || trimmed.hasPrefix("[\n") || trimmed.hasPrefix("[ ") { return "json" }
        if trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<!DOCTYPE") || trimmed.hasPrefix("<svg") { return "xml" }
        if trimmed.hasPrefix("---\n") || trimmed.hasPrefix("%YAML") { return "yaml" }
        if trimmed.hasPrefix("diff --git ") || trimmed.hasPrefix("--- ") || trimmed.hasPrefix("Index: ") { return "diff" }
        return nil
    }

    /// Display name ("TypeScript", "Godot Resource", "Jinja (yaml)").
    public static func displayName(_ id: String) -> String {
        if id == "plaintext" { return "Plain Text" }
        return language(id).name
    }
}

/// Minimal logging hook for grammar compile failures (never logs file content).
enum DikizHighlightLog {
    static func grammarFailed(_ id: String, _ error: Error) {
        #if DEBUG
        FileHandle.standardError.write(Data("Highlight: grammar \(id) failed: \(error)\n".utf8))
        #endif
    }
}
