import SwiftHighlight

/// Languages SwiftHighlight does not ship. Each one is a compact keyword-level grammar written
/// for this project (no third-party grammar files are copied).
enum LongTailGrammars {
    static let haskell = GK.make(GK.Spec(
        name: "Haskell", id: "haskell", aliases: ["hs"], extensions: ["hs", "lhs", "hsc"],
        lineComment: ["--(?![!#$%&*+./<=>?@\\\\^|~:])"], block: (#"\{-"#, #"-\}"#), nestedBlock: true, charLiteral: true,
        control: ["if", "then", "else", "case", "of", "do", "let", "in", "where", "mdo", "rec", "proc"],
        declarations: ["module", "import", "qualified", "as", "hiding", "data", "type", "newtype", "class", "instance",
                       "deriving", "family", "forall", "default", "foreign", "pattern"],
        operators: ["infixl", "infixr", "infix"],
        constants: ["True", "False", "Nothing", "Just", "Left", "Right", "otherwise", "undefined"],
        preRules: [.match(#"\{-#.*?#-\}"#, .preprocessor), .match(#"::|->|<-|=>|\\"#, .operator)]
    ))

    static let elixir = GK.make(GK.Spec(
        name: "Elixir", id: "elixir", aliases: ["ex", "exs"], extensions: ["ex", "exs", "heex", "leex"],
        fileNames: ["mix.lock"],
        lineComment: ["#"], singleQuoteString: true, tripleQuotes: true, interpolation: #"#\{"#,
        control: ["do", "end", "fn", "case", "cond", "with", "if", "unless", "else", "when", "receive", "try", "catch",
                  "rescue", "after", "raise", "throw", "for", "in"],
        declarations: ["def", "defp", "defmodule", "defmacro", "defmacrop", "defstruct", "defprotocol", "defimpl",
                       "defguard", "defdelegate", "defexception", "defoverridable", "import", "alias", "require", "use",
                       "quote", "unquote"],
        operators: ["and", "or", "not"],
        constants: ["true", "false", "nil"],
        preRules: [
            .match(#"(?<![\w:]):[A-Za-z_]\w*[?!]?"#, .constantOther),
            .match(#"\b[a-z_]\w*:(?=[ \t])"#, .key),
            .match(#"~[a-zA-Z](?:/[^/]*/|\|[^|]*\||"[^"]*"|\([^)]*\)|\[[^\]]*\]|\{[^}]*\})[a-zA-Z]*"#, .stringRegex),
            .match(#"@[a-z_]\w*"#, .attribute),
            .match(#"\|>|->|<-|=>|\\\\"#, .operator),
        ]
    ))

    static let erlang = GK.make(GK.Spec(
        name: "Erlang", id: "erlang", aliases: ["erl"], extensions: ["erl", "hrl", "escript"],
        fileNames: ["rebar.config"],
        lineComment: ["%"],
        control: ["case", "of", "if", "end", "receive", "after", "when", "try", "catch", "begin", "fun", "maybe", "else"],
        operators: ["and", "andalso", "or", "orelse", "not", "xor", "band", "bor", "bxor", "bnot", "bsl", "bsr", "div", "rem"],
        constants: ["true", "false", "undefined", "ok", "error"],
        preRules: [
            .match(#"^-[a-z_]+"#, .preprocessor),
            .match(#"'(?:[^'\\]|\\.)*'"#, .constantOther),
            .match(#"\?[A-Za-z_]\w*"#, .preprocessor),
            .match(#"\$\\?."#, .character),
            .match(#"->|<-|=>|::|\|\|"#, .operator),
        ],
        capitalizedTypes: false
    ))

    static let ocaml = GK.make(GK.Spec(
        name: "OCaml", id: "ocaml", aliases: ["ml"], extensions: ["ml", "mli", "mll", "mly"],
        fileNames: ["dune", "dune-project"],
        block: (#"\(\*"#, #"\*\)"#), nestedBlock: true, charLiteral: true,
        control: ["if", "then", "else", "match", "with", "function", "fun", "try", "raise", "while", "for", "to",
                  "downto", "do", "done", "begin", "end", "when", "as", "in", "assert", "lazy"],
        declarations: ["let", "rec", "and", "type", "module", "struct", "sig", "functor", "open", "include", "val",
                       "external", "exception", "class", "object", "method", "inherit", "constraint", "virtual",
                       "private", "mutable", "of", "new", "initializer", "nonrec"],
        operators: ["mod", "land", "lor", "lxor", "lsl", "lsr", "asr", "or", "not"],
        constants: ["true", "false", "None", "Some", "unit"],
        preRules: [.match(#"->|<-|::|:=|\|>"#, .operator), .match(#"'[a-z_]\w*\b(?!')"#, .typeBuiltin)]
    ))

    static let clojure = GK.make(GK.Spec(
        name: "Clojure", id: "clojure", aliases: ["clj", "cljs", "edn"], extensions: ["clj", "cljs", "cljc", "edn", "bb"],
        fileNames: ["project.clj", "deps.edn", "bb.edn"],
        lineComment: [";"],
        control: ["if", "if-not", "when", "when-not", "cond", "condp", "case", "do", "loop", "recur", "let", "letfn",
                  "fn", "try", "catch", "finally", "throw", "and", "or", "for", "doseq", "dotimes", "while", "->", "->>",
                  "some->", "as->", "binding"],
        declarations: ["def", "defn", "defn-", "defmacro", "defmulti", "defmethod", "defprotocol", "defrecord",
                       "deftype", "defonce", "ns", "require", "import", "use", "declare"],
        constants: ["true", "false", "nil"],
        preRules: [
            .match(#"(?<![\w-]):[\w./*+!?<>=-]+"#, .constantOther),
            .match(#"\\(?:newline|space|tab|[A-Za-z])"#, .character),
            .match(#"#"(?:[^"\\]|\\.)*""#, .stringRegex),
            .match(#"(?<=\()[A-Za-z*+!?<>=/-][\w*+!?<>=/.-]*"#, .functionCall),
        ],
        capitalizedTypes: false,
        identifier: #"[A-Za-z_*+!?<>=-][\w*+!?<>=-]*"#,
        wordCharacters: #"\w*+!?<>=-"#
    ))

    static let julia = GK.make(GK.Spec(
        name: "Julia", id: "julia", aliases: ["jl"], extensions: ["jl"],
        firstLine: #"^#!.*\bjulia\b"#,
        lineComment: ["#(?!=)"], block: ("#=", "=#"), nestedBlock: true, charLiteral: true, tripleQuotes: true,
        interpolation: #"\$\("#,
        control: ["if", "elseif", "else", "end", "for", "while", "begin", "let", "return", "break", "continue", "try",
                  "catch", "finally", "do", "in", "isa", "where"],
        declarations: ["function", "macro", "module", "baremodule", "struct", "mutable", "abstract", "primitive", "type",
                       "const", "local", "global", "using", "import", "export", "quote"],
        constants: ["true", "false", "nothing", "missing", "Inf", "NaN", "pi"],
        preRules: [.match(#"@[A-Za-z_]\w*"#, .attribute), .match(#"(?<![\w)\]])::?[A-Za-z_]\w*"#, .typeBuiltin)]
    ))

    static let rLang = GK.make(GK.Spec(
        name: "R", id: "r", aliases: ["rlang", "rscript"], extensions: ["r", "rprofile"],
        fileNames: [".Rprofile"], firstLine: #"^#!.*\bRscript\b"#,
        lineComment: ["#"], singleQuoteString: true, backtickString: true,
        control: ["if", "else", "for", "while", "repeat", "break", "next", "return", "in", "switch"],
        declarations: ["function", "library", "require", "source"],
        constants: ["TRUE", "FALSE", "NULL", "NA", "NA_integer_", "NA_real_", "NA_character_", "Inf", "NaN", "T", "F"],
        preRules: [.match(#"<<-|->>|<-|->|%[^%]*%|\|>"#, .operator)],
        capitalizedTypes: false
    ))

    static let fsharp = GK.make(GK.Spec(
        name: "F#", id: "fsharp", aliases: ["fs", "fsx", "f#"], extensions: ["fsx", "fsi", "fsscript"],
        lineComment: ["//"], block: (#"\(\*(?!\))"#, #"\*\)"#), nestedBlock: true, charLiteral: true, tripleQuotes: true,
        control: ["if", "then", "else", "elif", "match", "with", "function", "fun", "for", "to", "downto", "while", "do",
                  "done", "yield", "return", "try", "finally", "raise", "when", "in", "use", "async", "task", "seq"],
        declarations: ["let", "rec", "and", "type", "module", "namespace", "open", "member", "val", "new", "of",
                       "interface", "abstract", "override", "default", "inherit", "exception", "struct", "class", "end",
                       "static", "mutable", "inline", "private", "internal", "public", "extern", "delegate"],
        operators: ["not", "upcast", "downcast", "null"],
        constants: ["true", "false", "None", "Some", "Ok", "Error"],
        preRules: [.match(#"\[<[^>]*>\]"#, .attribute), .match(#"->|<-|\|>|<\||>>|<<|::|:="#, .operator),
                   .match(#"^[ \t]*#(?:if|else|endif|load|r|nowarn|light)\b.*"#, .preprocessor)]
    ))

    static let nix = Grammar(
        name: "Nix", id: "nix", aliases: ["nixos"], fileExtensions: ["nix"], fileNames: ["flake.nix"],
        states: GK.merge([
            "root": GrammarState(rules: [
                .match(#"#.*"#, .commentLine),
                .push(#"/\*"#, "blockComment"),
                .push("''", "indented", scope: .string),
                .push("\"", "string"),
                .words(["let", "in", "with", "rec", "inherit", "if", "then", "else", "assert", "or", "import"], .keyword),
                .words(["true", "false", "null"], .constant),
                .words(["builtins", "derivation", "abort", "throw", "map", "toString", "fetchTarball", "fetchGit",
                        "baseNameOf", "dirOf", "removeAttrs", "isNull"], .functionBuiltin),
                .match(#"[a-z][a-z0-9+.-]*://[^\s;]+"#, .link),
                .match(#"(?:\.{0,2}|~)/[\w./+-]+|<[\w./+-]+>"#, .stringSpecial),
                .match(#"([A-Za-z_][\w'-]*(?:\.[A-Za-z_"][\w'"-]*)*)[ \t]*(=)(?!=)"#, captures: [1: .key, 2: .operator]),
                GK.number,
                .match(#"\+\+|//|->|==|!=|&&|\|\||\?"#, .operator),
            ]),
            "string": GrammarState(scope: .string, rules: [
                .push(#"\$\{"#, "interp", scope: .interpolation), .match(#"\\."#, .escape), .pop("\""),
            ]),
            "indented": GrammarState(scope: .string, rules: [
                .match(#"''(?:\$|'|\\.)"#, .escape), .push(#"\$\{"#, "interp", scope: .interpolation), .pop("''"),
            ]),
        ], GK.blockCommentStates, GK.interpolation("interp"))
    )

    static let powershell = GK.make(GK.Spec(
        name: "PowerShell", id: "powershell", aliases: ["ps1", "pwsh", "posh"], extensions: ["ps1", "psm1", "psd1"],
        lineComment: ["#"], block: ("<#", "#>"), doubleEscape: "`.", singleEscape: "''", singleQuoteString: true, interpolation: #"\$\("#,
        control: ["if", "elseif", "else", "switch", "foreach", "for", "while", "do", "until", "break", "continue",
                  "return", "try", "catch", "finally", "throw", "trap", "exit", "in"],
        declarations: ["function", "filter", "workflow", "param", "begin", "process", "end", "class", "enum", "using",
                       "configuration", "dynamicparam"],
        constants: ["$true", "$false", "$null"],
        caseInsensitive: true,
        preRules: [
            // Here-strings: quotes inside are text; the closing mark stands at the line start.
            .push(#"@"[ \t]*$"#, "hereDouble"),
            .push(#"@'[ \t]*$"#, "hereSingle"),
            .match(#"\$(?:true|false|null)\b"#, .constant),
            .match(#"\$(?:[A-Za-z_]\w*:)?[A-Za-z_]\w*|\$\{[^}]*\}"#, .variable),
            .match(#"\b[A-Z][a-z]+-[A-Z][A-Za-z]+\b"#, .functionCall),
            .match(#"(?<![\w-])-(?:eq|ne|gt|ge|lt|le|like|notlike|match|notmatch|contains|notcontains|in|notin|replace|and|or|not|xor|band|bor|is|isnot|as|split|join|f)\b"#, .keywordOperator),
            .match(#"(?<=[ \t])-[A-Za-z][\w]*"#, .tagAttribute),
            .match(#"\[[A-Za-z][\w.]*(?:\[\])?\]"#, .typeBuiltin),
        ],
        capitalizedTypes: false,
        extraStates: [
            "hereDouble": GK.string(close: #"^"@"#, escape: "`.", singleLine: false,
                                    extra: [.push(#"\$\("#, "interp", scope: .interpolation),
                                            .match(#"\$(?:[A-Za-z_]\w*:)?[A-Za-z_]\w*|\$\{[^}]*\}"#, .variable)]),
            "hereSingle": GK.string(close: "^'@", escape: nil, singleLine: false),
        ]
    ))

    static let batch = Grammar(
        name: "Batch", id: "batch", aliases: ["bat", "cmd", "dosbatch"], fileExtensions: ["bat", "cmd"],
        states: [
            "root": GrammarState(rules: [
                .match(#"(?i)^[ \t]*@?rem\b.*"#, .commentLine),
                .match(#"^[ \t]*::.*"#, .commentLine),
                .match(#"^[ \t]*:[A-Za-z_]\w*"#, .label),
                .match(#"%~?[0-9*]|%[A-Za-z_][\w]*(?::[^%]*)?%|![A-Za-z_]\w*!|%%[A-Za-z]"#, .variable),
                .match(#"(?i)\b(?:echo|set|setlocal|endlocal|if|else|goto|call|exit|for|in|do|not|exist|defined|errorlevel|shift|pushd|popd|cd|chdir|md|mkdir|rd|del|copy|xcopy|move|ren|start|title|pause|cls|choice|equ|neq|lss|leq|gtr|geq)\b"#, .keyword),
                .match(#"^[ \t]*@"#, .keywordOperator),
                .push("\"", "string"),
                GK.number,
            ]),
            "string": GrammarState(scope: .string, popAtLineEnd: true, rules: [
                .match(#"%[A-Za-z_][\w]*%|![A-Za-z_]\w*!"#, .variable), .pop("\""),
            ]),
        ]
    )

    static let assembly = Grammar(
        name: "Assembly", id: "asm", aliases: ["assembly", "nasm", "gas", "s"], fileExtensions: ["asm", "s", "nasm", "inc"],
        states: [
            "root": GrammarState(rules: [
                .match(#"[;@].*"#, .commentLine),
                .match(#"(?<=^|[ \t])#(?![ \t]*\d).*"#, .commentLine),
                .match(#"//.*"#, .commentLine),
                .match(#"^[ \t]*[A-Za-z_.$][\w.$]*:"#, .label),
                .match(#"^[ \t]*\.[A-Za-z_]\w*"#, .preprocessor),
                .match(#"^[ \t]*%[A-Za-z_]\w*"#, .preprocessor),
                .match(#"^[ \t]*([A-Za-z][\w.]*)"#, captures: [1: .keyword]),
                .match(#"(?i)\b(?:[re]?[abcd]x|[abcd][hl]|[re]?[sd]i|[re]?[sb]p|r\d{1,2}[dwb]?|[xw]\d{1,2}|[xyz]mm\d{1,2}|sp|lr|pc|fp|xzr|wzr|cpsr|[sdqv]\d{1,2})\b"#, .variableBuiltin),
                .match(#"#?-?(?:0x\h+|0b[01]+|\d+)\b|\$-?\d+"#, .number),
                .push("\"", "string"),
            ]),
            "string": GK.string(close: "\"", escape: #"\\."#),
        ]
    )

    static let fortran = GK.make(GK.Spec(
        name: "Fortran", id: "fortran", aliases: ["f90", "f95", "f03", "f08"], extensions: ["f90", "f95", "f03", "f08", "f", "for", "f77"],
        lineComment: ["!"], doubleEscape: nil, doubleSingleLine: true, singleEscape: nil, singleQuoteString: true,
        control: ["if", "then", "else", "elseif", "endif", "do", "enddo", "while", "select", "case", "default", "where",
                  "forall", "cycle", "exit", "return", "stop", "goto", "continue", "call", "concurrent"],
        declarations: ["program", "module", "submodule", "subroutine", "function", "end", "contains", "use", "implicit",
                       "none", "interface", "type", "class", "procedure", "block", "only", "result", "recursive",
                       "pure", "elemental", "allocatable", "pointer", "target", "intent", "in", "out", "inout",
                       "parameter", "dimension", "save", "public", "private", "optional", "allocate", "deallocate"],
        constants: [".true.", ".false."],
        types: ["integer", "real", "double", "precision", "complex", "character", "logical"],
        builtins: ["print", "write", "read", "open", "close", "size", "len", "sum", "abs", "sqrt", "allocated", "present"],
        caseInsensitive: true,
        preRules: [.match(#"(?i)\.(?:true|false|and|or|not|eq|ne|lt|le|gt|ge|eqv|neqv)\."#, .keywordOperator)],
        capitalizedTypes: false
    ))

    static let visualBasic = GK.make(GK.Spec(
        name: "Visual Basic", id: "vb", aliases: ["vbnet", "vbs", "vba"], extensions: ["vb", "vbs", "bas", "cls.vb"],
        lineComment: ["'", "(?i)\\brem\\b"], doubleEscape: nil, doubleSingleLine: true,
        control: ["if", "then", "else", "elseif", "end", "select", "case", "for", "each", "to", "step", "next", "while",
                  "wend", "do", "loop", "until", "exit", "return", "goto", "try", "catch", "finally", "throw", "with",
                  "using", "in"],
        declarations: ["sub", "function", "dim", "const", "class", "module", "structure", "interface", "enum", "property",
                       "namespace", "imports", "inherits", "implements", "as", "new", "redim", "preserve", "let", "set",
                       "get", "byval", "byref", "optional", "paramarray", "event", "delegate", "declare", "lib"],
        modifiers: ["public", "private", "protected", "friend", "shared", "static", "readonly", "overrides",
                    "overridable", "mustoverride", "notinheritable", "partial", "shadows", "withevents"],
        operators: ["and", "or", "not", "xor", "andalso", "orelse", "mod", "is", "isnot", "like", "typeof"],
        constants: ["true", "false", "nothing", "me", "mybase", "null", "empty"],
        types: ["integer", "long", "short", "byte", "single", "double", "decimal", "string", "boolean", "date", "object",
                "char", "variant", "currency"],
        caseInsensitive: true,
        preRules: [.match(#"^[ \t]*#(?:if|else|elseif|end if|region|end region|const)\b.*"#, .preprocessor)]
    ))

    static let scala = GK.make(GK.Spec(
        name: "Scala", id: "scala", aliases: ["sc", "sbt"], extensions: ["scala", "sc", "sbt", "mill"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#), nestedBlock: true, charLiteral: true, tripleQuotes: true,
        interpolation: #"\$\{"#,
        control: ["if", "then", "else", "match", "case", "for", "yield", "while", "do", "try", "catch", "finally",
                  "throw", "return", "end"],
        declarations: ["def", "val", "var", "lazy", "object", "class", "trait", "enum", "type", "extends", "with",
                       "import", "package", "given", "using", "extension", "export", "new", "this", "super"],
        modifiers: ["private", "protected", "override", "abstract", "final", "sealed", "implicit", "inline", "opaque",
                    "transparent", "open", "infix"],
        constants: ["true", "false", "null", "None", "Some", "Nil", "Unit"],
        preRules: [.match(#"@[A-Za-z_]\w*"#, .attribute), .match(#"\$[A-Za-z_]\w*"#, .variable),
                   .match(#"=>|<-|->|<:|>:|::"#, .operator)]
    ))

    static let groovy = GK.make(GK.Spec(
        name: "Groovy", id: "groovy", aliases: ["gradle", "jenkinsfile", "gvy"], extensions: ["groovy", "gradle", "gvy", "gy", "gsh"],
        fileNames: ["Jenkinsfile"], firstLine: #"^#!.*\bgroovy\b"#,
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#), singleQuoteString: true, tripleQuotes: true,
        interpolation: #"\$\{"#,
        control: ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "try",
                  "catch", "finally", "throw", "in", "assert"],
        declarations: ["def", "var", "class", "interface", "enum", "trait", "extends", "implements", "import", "package",
                       "new", "this", "super", "as", "record"],
        modifiers: ["public", "private", "protected", "static", "final", "abstract", "synchronized", "transient",
                    "volatile", "native", "strictfp", "default"],
        constants: ["true", "false", "null", "it"],
        types: ["void", "boolean", "byte", "char", "short", "int", "long", "float", "double", "String", "Object", "Map", "List"],
        preRules: [.match(#"@[A-Za-z_]\w*"#, .attribute), .match(#"\$[A-Za-z_]\w*"#, .variable)]
    ))

    static let zig = GK.make(GK.Spec(
        name: "Zig", id: "zig", extensions: ["zig", "zon"],
        lineComment: ["//"], charLiteral: true,
        control: ["if", "else", "while", "for", "switch", "break", "continue", "return", "defer", "errdefer", "try",
                  "catch", "orelse", "unreachable", "suspend", "resume", "nosuspend", "await", "async"],
        declarations: ["const", "var", "fn", "pub", "struct", "enum", "union", "error", "opaque", "test", "comptime",
                       "inline", "noinline", "export", "extern", "usingnamespace", "threadlocal", "packed", "align",
                       "allowzero", "volatile", "noalias", "callconv", "linksection", "anytype", "anyframe"],
        operators: ["and", "or"],
        constants: ["true", "false", "null", "undefined"],
        types: ["u8", "u16", "u32", "u64", "u128", "usize", "i8", "i16", "i32", "i64", "i128", "isize", "f16", "f32",
                "f64", "f80", "f128", "bool", "void", "noreturn", "type", "anyerror", "comptime_int", "comptime_float",
                "c_int", "c_uint", "c_long", "c_char"],
        preRules: [.match(#"@[A-Za-z_]\w*"#, .functionBuiltin), .match(#"\\\\.*"#, .string)]
    ))

    static let perl = GK.make(GK.Spec(
        name: "Perl", id: "perl", aliases: ["pl", "pm"], extensions: ["pl", "pm", "t", "pod", "psgi"],
        firstLine: #"^#!.*\bperl\b"#,
        lineComment: ["#"], singleQuoteString: true, interpolation: #"\$\{"#,
        control: ["if", "elsif", "else", "unless", "while", "until", "for", "foreach", "last", "next", "redo", "return",
                  "goto", "do", "eval", "die", "warn"],
        declarations: ["my", "our", "local", "sub", "package", "use", "no", "require", "BEGIN", "END", "state"],
        operators: ["and", "or", "not", "eq", "ne", "lt", "gt", "le", "ge", "cmp", "x"],
        builtins: ["print", "printf", "say", "chomp", "split", "join", "push", "pop", "shift", "unshift", "keys",
                   "values", "exists", "delete", "defined", "ref", "bless", "open", "close", "scalar", "map", "grep",
                   "sort", "length", "substr", "sprintf", "lc", "uc"],
        preRules: [
            .push(#"^=[A-Za-z]\w*"#, "pod", scope: .commentBlock),
            .match(#"[$@%](?:\{[A-Za-z_][\w:]*\}|[A-Za-z_][\w:]*)|\$[0-9&`'+!@/\\,;.]"#, .variable),
            .match(#"(?<![\w$])(?:m|qr|s|tr|y)?/(?:[^/\\\n]|\\.)+/[a-z]*"#, .stringRegex),
        ],
        capitalizedTypes: false,
        extraStates: ["pod": GrammarState(scope: .commentBlock, rules: [.pop(#"^=cut\b.*"#)])]
    ))

    static let matlab = GK.make(GK.Spec(
        name: "MATLAB", id: "matlab", aliases: ["octave"], extensions: [],
        lineComment: ["%"], block: (#"^[ \t]*%\{[ \t]*$"#, #"^[ \t]*%\}[ \t]*$"#),
        doubleEscape: nil, doubleSingleLine: true, singleEscape: nil, singleQuoteString: true,
        control: ["if", "elseif", "else", "end", "for", "while", "switch", "case", "otherwise", "try", "catch", "break",
                  "continue", "return", "parfor", "spmd"],
        declarations: ["function", "global", "persistent", "classdef", "properties", "methods", "events", "enumeration"],
        constants: ["true", "false", "pi", "eps", "Inf", "NaN", "inf", "nan"],
        builtins: ["disp", "fprintf", "sprintf", "zeros", "ones", "size", "length", "numel", "plot", "figure", "hold",
                   "xlabel", "ylabel", "title", "linspace", "rand", "randn", "sum", "mean", "max", "min", "abs", "sqrt"],
        capitalizedTypes: false
    ))
}
