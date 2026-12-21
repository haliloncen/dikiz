import SwiftHighlight

/// LaTeX, BibTeX and OpenSCAD (own grammars; OpenSCAD's GPL sources are not used).
enum DocGrammars {
    static let latex = Grammar(
        name: "LaTeX", id: "latex", aliases: ["tex", "sty", "cls", "ltx"],
        fileExtensions: ["tex", "sty", "cls", "ltx", "dtx", "ins", "bbx", "cbx"],
        states: [
            "root": GrammarState(rules: [
                .match(#"(?<!\\)%.*"#, .commentLine),
                .match(#"(\\(?:begin|end))(\{)([A-Za-z*]+)(\})"#, captures: [1: .keywordControl, 2: .punctuation, 3: .type, 4: .punctuation]),
                .match(#"(\\(?:part|chapter|section|subsection|subsubsection|paragraph|subparagraph)\*?)(\{)([^}]*)(\})"#,
                       captures: [1: .keywordDeclaration, 2: .punctuation, 3: .heading, 4: .punctuation]),
                .match(#"(\\(?:documentclass|usepackage|RequirePackage|input|include|includegraphics|bibliography|addbibresource))(\[[^\]]*\])?(\{)([^}]*)(\})"#,
                       captures: [1: .keywordDeclaration, 2: .tagAttribute, 3: .punctuation, 4: .string, 5: .punctuation]),
                .match(#"(\\(?:cite[a-z]*|ref|eqref|label|autoref|cref|Cref|pageref))(\{)([^}]*)(\})"#,
                       captures: [1: .keyword, 2: .punctuation, 3: .constantOther, 4: .punctuation]),
                .push(#"\$\$"#, "displayMath", scope: .punctuation),
                .push(#"\\\["#, "bracketMath", scope: .punctuation),
                .push(#"\\\("#, "parenMath", scope: .punctuation),
                .push(#"\$"#, "inlineMath", scope: .punctuation),
                .match(#"\\(?:[A-Za-z@]+\*?|.)"#, .keyword),
                .match(#"[{}\[\]]"#, .punctuation),
                .match(#"&|~|\\\\"#, .operator),
            ]),
            "displayMath": GrammarState(scope: .stringSpecial, rules: [.pop(#"\$\$"#, scope: .punctuation), .match(#"\\[A-Za-z]+"#, .functionCall)]),
            "bracketMath": GrammarState(scope: .stringSpecial, rules: [.pop(#"\\\]"#, scope: .punctuation), .match(#"\\[A-Za-z]+"#, .functionCall)]),
            "parenMath": GrammarState(scope: .stringSpecial, rules: [.pop(#"\\\)"#, scope: .punctuation), .match(#"\\[A-Za-z]+"#, .functionCall)]),
            "inlineMath": GrammarState(scope: .stringSpecial, popAtLineEnd: true, rules: [
                .match(#"\\\$"#, .escape), .pop(#"\$"#, scope: .punctuation), .match(#"\\[A-Za-z]+"#, .functionCall),
            ]),
        ]
    )

    static let bibtex = Grammar(
        name: "BibTeX", id: "bibtex", aliases: ["bib", "biblatex"],
        fileExtensions: ["bib"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*%.*"#, .commentLine),
                .match(#"(@[A-Za-z]+)[ \t]*(\{)[ \t]*([^,\s]+)(,)"#, captures: [1: .keywordDeclaration, 2: .punctuation, 3: .label, 4: .punctuation]),
                .match(#"@[A-Za-z]+"#, .keywordDeclaration),
                .match(#"^[ \t]*([A-Za-z_][\w-]*)[ \t]*(=)"#, captures: [1: .key, 2: .operator]),
                .push(#"\{"#, "braced", scope: .string),
                .push("\"", "string"),
                GK.number,
            ]),
            "braced": GrammarState(scope: .string, rules: [.push(#"\{"#, "braced"), .pop(#"\}"#)]),
            "string": GrammarState(scope: .string, rules: [.match(#"\\."#, .escape), .pop("\"")]),
        ]
    )

    static let openscad = GK.make(GK.Spec(
        name: "OpenSCAD", id: "openscad", aliases: ["scad"], extensions: ["scad"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#),
        control: ["if", "else", "for", "let", "each", "intersection_for", "assert", "echo"],
        declarations: ["module", "function", "include", "use"],
        constants: ["true", "false", "undef", "PI"],
        builtins: ["cube", "sphere", "cylinder", "polyhedron", "square", "circle", "polygon", "text", "translate",
                   "rotate", "scale", "resize", "mirror", "multmatrix", "color", "offset", "hull", "minkowski",
                   "union", "difference", "intersection", "linear_extrude", "rotate_extrude", "surface",
                   "projection", "render", "children", "import", "len", "concat", "lookup", "str", "chr", "ord",
                   "search", "version", "parent_module", "abs", "sign", "sin", "cos", "tan", "asin", "acos", "atan",
                   "atan2", "floor", "round", "ceil", "ln", "log", "pow", "sqrt", "exp", "min", "max", "norm", "cross",
                   "is_undef", "is_bool", "is_num", "is_string", "is_list", "is_function", "roof"],
        preRules: [
            .match(#"\$(?:fn|fa|fs|t|preview|vpr|vpt|vpd|vpf|children|parent_modules)\b"#, .variableBuiltin),
            .match(#"(include|use)[ \t]*(<[^>]*>)"#, captures: [1: .keywordDeclaration, 2: .string]),
            .match(#"\b(module|function)[ \t]+([A-Za-z_]\w*)"#, captures: [1: .keywordDeclaration, 2: .function]),
            .match(#"[#%!*](?=[ \t]*[A-Za-z_])"#, .keywordOperator),
        ],
        capitalizedTypes: false
    ))
}
