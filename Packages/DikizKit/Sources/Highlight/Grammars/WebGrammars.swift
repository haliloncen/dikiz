import SwiftHighlight

/// Vue / Svelte / Astro single-file components, template languages layered over a base
/// language, and Prisma schemas.
enum WebGrammars {
    /// HTML grammar extended with `<script lang="ts">`, `<style lang="scss">` and the
    /// component's expression syntax.
    static func component(name: String, id: String, ext: String, expressions: [Rule], frontmatter: Bool) -> Grammar {
        var g = Grammar.builtin("html")!
        g.name = name
        g.id = id
        g.aliases = [ext]
        g.fileExtensions = [ext]
        g.fileNames = []
        g.firstLinePattern = nil
        var front: [Rule] = []
        if frontmatter {
            front.append(.embed(#"^---[ \t]*$"#, language: "typescript", end: #"^---[ \t]*$"#,
                                scope: .punctuation, endScope: .punctuation))
        }
        let scripts: [Rule] = [
            .embed(#"(?i)(<)(script)\b([^>]*\blang=["'](?:ts|typescript)["'][^>]*)(>)"#, language: "typescript",
                   end: #"(?i)(?=</script)"#, captures: [1: .punctuation, 2: .tag, 3: .tagAttribute, 4: .punctuation]),
            .embed(#"(?i)(<)(script)\b([^>]*)(>)"#, language: "javascript", end: #"(?i)(?=</script)"#,
                   captures: [1: .punctuation, 2: .tag, 3: .tagAttribute, 4: .punctuation]),
            .embed(#"(?i)(<)(style)\b([^>]*\blang=["'](?:scss|sass|less)["'][^>]*)(>)"#, language: "scss",
                   end: #"(?i)(?=</style)"#, captures: [1: .punctuation, 2: .tag, 3: .tagAttribute, 4: .punctuation]),
            .embed(#"(?i)(<)(style)\b([^>]*)(>)"#, language: "css", end: #"(?i)(?=</style)"#,
                   captures: [1: .punctuation, 2: .tag, 3: .tagAttribute, 4: .punctuation]),
        ]
        g.states["root"]?.rules.insert(contentsOf: front + scripts + expressions, at: 0)
        return g
    }

    static let vue = component(name: "Vue", id: "vue", ext: "vue", expressions: [
        .embed(#"\{\{"#, language: "javascript", end: #"\}\}"#, scope: .interpolation, endScope: .interpolation),
    ], frontmatter: false)

    static let svelte = component(name: "Svelte", id: "svelte", ext: "svelte", expressions: [
        .match(#"\{[#:/@](?:if|else|each|await|then|catch|key|html|debug|const|render|snippet)\b"#, .keywordControl),
        .embed(#"\{"#, language: "javascript", end: #"\}"#, scope: .interpolation, endScope: .interpolation),
    ], frontmatter: false)

    static let astro = component(name: "Astro", id: "astro", ext: "astro", expressions: [
        .embed(#"\{"#, language: "tsx", end: #"\}"#, scope: .interpolation, endScope: .interpolation),
    ], frontmatter: true)

    // MARK: Templates

    enum TemplateKind: String, CaseIterable, Sendable {
        case jinja, gotmpl, handlebars, erb, ejs

        var name: String {
            switch self {
            case .jinja: return "Jinja"
            case .gotmpl: return "Go template"
            case .handlebars: return "Handlebars"
            case .erb: return "ERB"
            case .ejs: return "EJS"
            }
        }

        /// Lookahead that ends the base language at the next template delimiter.
        var openLookahead: String {
            switch self {
            case .jinja: return #"(?=\{[{%#])"#
            case .gotmpl, .handlebars: return #"(?=\{\{)"#
            case .erb, .ejs: return #"(?=<%)"#
            }
        }

        /// Extension → (kind, default base language).
        static func forExtension(_ ext: String) -> (TemplateKind, String)? {
            switch ext {
            case "j2", "jinja", "jinja2", "njk", "nunjucks": return (.jinja, ext == "j2" ? "plaintext" : "html")
            case "twig", "liquid", "djhtml": return (.jinja, "html")
            case "tpl", "gotmpl", "gohtml", "tmpl": return (.gotmpl, ext == "gohtml" ? "html" : "plaintext")
            case "hbs", "handlebars", "mustache": return (.handlebars, "html")
            case "erb", "rhtml": return (.erb, "html")
            case "ejs": return (.ejs, "html")
            default: return nil
            }
        }
    }

    static let jinjaWords = ["if", "elif", "else", "endif", "for", "endfor", "in", "set", "endset", "block", "endblock",
                             "extends", "include", "import", "from", "as", "macro", "endmacro", "call", "endcall",
                             "filter", "endfilter", "with", "endwith", "raw", "endraw", "autoescape", "endautoescape",
                             "not", "and", "or", "is", "recursive", "assign", "capture", "endcapture", "unless",
                             "endunless", "case", "when", "endcase", "comment", "endcomment", "break", "continue",
                             "cycle", "tablerow", "endtablerow", "render", "spaceless", "endspaceless", "apply", "endapply",
                             "embed", "endembed", "trans", "endtrans", "do"]
    static let goWords = ["if", "else", "end", "range", "with", "define", "template", "block", "break", "continue",
                          "and", "or", "not", "eq", "ne", "lt", "le", "gt", "ge", "len", "index", "print", "printf",
                          "println", "include", "tpl", "required", "default", "quote", "squote", "toYaml", "toJson",
                          "fromYaml", "indent", "nindent", "trim", "upper", "lower", "b64enc", "b64dec", "dict",
                          "list", "lookup", "hasKey", "empty", "coalesce", "ternary", "trunc", "trimSuffix",
                          "replace", "semverCompare", "contains", "hasPrefix", "hasSuffix", "toString", "int",
                          "sha256sum", "uuidv4", "randAlphaNum", "get", "set", "merge", "keys", "values", "until",
                          "splitList", "join", "kindIs", "typeOf", "fail"]

    static func exprRules(_ words: [String]) -> [Rule] {
        [
            .push("\"", "tString"),
            .push("'", "tSingle"),
            .push("`", "tRaw"),
            .match(#"\$[A-Za-z_]\w*|\$"#, .variable),
            .match(#"(?<![\w)\]])\.[A-Za-z_][\w.]*"#, .property),
            .match(#"\|[ \t]*([A-Za-z_]\w*)"#, captures: [1: .functionCall]),
            .words(words, .keyword),
            .words(["true", "false", "none", "None", "nil", "null", "True", "False", "loop", "super", "this"], .constant),
            GK.number,
            GK.functionCall,
        ]
    }

    static let templateStrings: [String: GrammarState] = [
        "tString": GK.string(close: "\"", escape: #"\\."#),
        "tSingle": GK.string(close: "'", escape: #"\\."#),
        "tRaw": GK.string(close: "`", escape: nil, singleLine: false),
    ]

    /// A template grammar for `kind` over `base` (registered as `<kind>+<base>`).
    static func template(_ kind: TemplateKind, base: String) -> Grammar {
        var root: [Rule]
        var states = templateStrings
        switch kind {
        case .jinja:
            root = [
                .push(#"\{#"#, "tComment"),
                .push(#"\{%-?[ \t]*(raw)[ \t]*-?%\}"#, "tRawBlock", scope: .interpolation, captures: [1: .keyword]),
                .push(#"\{%-?"#, "tStmt", scope: .interpolation),
                .push(#"\{\{-?"#, "tExpr", scope: .interpolation),
            ]
            states["tComment"] = GrammarState(scope: .commentBlock, rules: [.pop(#"#\}"#)])
            states["tRawBlock"] = GrammarState(rules: [.pop(#"\{%-?[ \t]*endraw[ \t]*-?%\}"#, scope: .interpolation)])
            states["tStmt"] = GrammarState(rules: [.pop(#"-?%\}"#, scope: .interpolation)] + exprRules(jinjaWords))
            states["tExpr"] = GrammarState(rules: [.pop(#"-?\}\}"#, scope: .interpolation)] + exprRules(jinjaWords))
        case .gotmpl:
            root = [
                .push(#"\{\{-?[ \t]*/\*"#, "tComment", scope: .commentBlock),
                .push(#"\{\{-?"#, "tExpr", scope: .interpolation),
            ]
            states["tComment"] = GrammarState(scope: .commentBlock, rules: [.pop(#"\*/[ \t]*-?\}\}"#)])
            states["tExpr"] = GrammarState(rules: [.pop(#"-?\}\}"#, scope: .interpolation)] + exprRules(goWords))
        case .handlebars:
            root = [
                .push(#"\{\{!--"#, "tLongComment"),
                .push(#"\{\{!"#, "tComment"),
                .push(#"\{\{\{"#, "tTriple", scope: .interpolation),
                .push(#"\{\{~?[#/^>&]?"#, "tExpr", scope: .interpolation),
            ]
            states["tLongComment"] = GrammarState(scope: .commentBlock, rules: [.pop(#"--\}\}"#)])
            states["tComment"] = GrammarState(scope: .commentBlock, rules: [.pop(#"\}\}"#)])
            let hbs = ["if", "else", "unless", "each", "with", "lookup", "log", "as", "this", "partial-block", "inline"]
            states["tTriple"] = GrammarState(rules: [.pop(#"\}\}\}"#, scope: .interpolation)] + exprRules(hbs))
            states["tExpr"] = GrammarState(rules: [.pop(#"~?\}\}"#, scope: .interpolation)] + exprRules(hbs))
        case .erb, .ejs:
            let lang = kind == .erb ? "ruby" : "javascript"
            root = [
                .push(#"<%#"#, "tComment"),
                .embed(#"<%[=\-_]?"#, language: lang, end: #"[-_]?%>"#, scope: .interpolation, endScope: .interpolation),
            ]
            states["tComment"] = GrammarState(scope: .commentBlock, rules: [.pop(#"%>"#)])
        }
        if base != "plaintext" {
            root.append(.embed("", language: base, end: kind.openLookahead))
        }
        states["root"] = GrammarState(rules: root)
        return Grammar(name: "\(kind.name) (\(base))", id: "\(kind.rawValue)+\(base)", states: states)
    }

    // MARK: Prisma

    static let prisma = GK.make(GK.Spec(
        name: "Prisma", id: "prisma", extensions: ["prisma"],
        lineComment: ["///", "//"],
        declarations: ["model", "enum", "datasource", "generator", "type", "view"],
        constants: ["true", "false", "null"],
        types: ["String", "Int", "BigInt", "Float", "Decimal", "Boolean", "DateTime", "Json", "Bytes", "Unsupported"],
        builtins: ["autoincrement", "now", "uuid", "cuid", "env", "dbgenerated", "sequence", "ulid", "nanoid"],
        preRules: [
            .match(#"@@?[A-Za-z_][\w.]*"#, .attribute),
            .match(#"\b(model|enum|type|view|datasource|generator)[ \t]+([A-Za-z_]\w*)"#,
                   captures: [1: .keywordDeclaration, 2: .type]),
            .match(#"^[ \t]+([A-Za-z_]\w*)(?=[ \t]+[A-Za-z_])"#, captures: [1: .property]),
            .match(#"^[ \t]*([A-Za-z_]\w*)[ \t]*(=)"#, captures: [1: .key, 2: .operator]),
        ]
    ))
}
