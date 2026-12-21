import SwiftHighlight

/// Languages macOS declares a type for (public.pascal-source, public.ada-source,
/// com.apple.applescript.text, public.pkl-source, ...) and small formats shown by name (Vim
/// script, go.sum, PGN, M3U, Xcode configs and file lists, module maps, symbol lists).
/// Compact keyword-level grammars written for this project; no third-party grammar is copied.
enum SystemGrammars {
    // MARK: Pascal / Delphi

    static let pascal = GK.make(GK.Spec(
        name: "Pascal", id: "pascal", aliases: ["delphi", "objectpascal", "freepascal", "pas"],
        extensions: ["pas", "pp", "dpr", "lpr", "dpk"],
        lineComment: ["//"], doubleQuote: false, singleEscape: nil, singleQuoteString: true,
        control: ["begin", "end", "if", "then", "else", "case", "of", "for", "to", "downto", "do", "while", "repeat",
                  "until", "with", "try", "except", "finally", "raise", "goto", "exit", "break", "continue", "on"],
        declarations: ["program", "unit", "uses", "interface", "implementation", "initialization", "finalization",
                       "procedure", "function", "constructor", "destructor", "type", "var", "const", "label", "record",
                       "class", "object", "array", "set", "file", "packed", "property", "inherited", "resourcestring",
                       "threadvar", "library", "exports", "out"],
        modifiers: ["virtual", "override", "abstract", "overload", "reintroduce", "static", "private", "protected",
                    "public", "published", "strict", "forward", "external", "cdecl", "stdcall", "inline", "dynamic"],
        operators: ["and", "or", "not", "xor", "div", "mod", "shl", "shr", "in", "is", "as"],
        constants: ["true", "false", "nil", "self", "result"],
        types: ["integer", "cardinal", "shortint", "smallint", "longint", "int64", "byte", "word", "longword",
                "boolean", "char", "widechar", "ansichar", "string", "ansistring", "widestring", "real", "single",
                "double", "extended", "currency", "pointer", "variant"],
        caseInsensitive: true,
        preRules: [
            .match(#"\{\$[^}]*\}"#, .preprocessor),
            .push(#"\{"#, "braceComment"),
            .push(#"\(\*"#, "parenComment"),
            .match(#"#\$?\h+"#, .character),
            .match(#"\$\h+"#, .number),
            .match(#":=|<>|<=|>=|\.\."#, .operator),
        ],
        extraStates: [
            "braceComment": GrammarState(scope: .commentBlock, rules: [.pop(#"\}"#)]),
            "parenComment": GrammarState(scope: .commentBlock, rules: [.pop(#"\*\)"#)]),
        ]
    ))

    // MARK: Ada

    static let ada = GK.make(GK.Spec(
        name: "Ada", id: "ada", aliases: ["adb", "ads", "spark"], extensions: ["ada", "adb", "ads"],
        lineComment: ["--"], doubleEscape: nil, charLiteral: true,
        control: ["if", "then", "else", "elsif", "end", "loop", "while", "for", "reverse", "case", "when", "others",
                  "return", "exit", "goto", "begin", "declare", "select", "accept", "delay", "abort", "raise",
                  "terminate", "requeue", "do", "until", "exception"],
        declarations: ["procedure", "function", "package", "body", "is", "type", "subtype", "record", "new", "with",
                       "use", "renames", "task", "protected", "entry", "generic", "private", "limited", "tagged",
                       "abstract", "interface", "overriding", "constant", "access", "array", "of", "range", "digits",
                       "delta", "aliased", "separate", "synchronized", "parallel", "pragma", "in", "out", "all"],
        operators: ["and", "or", "xor", "not", "abs", "rem", "mod"],
        constants: ["true", "false", "null"],
        types: ["integer", "natural", "positive", "float", "long_float", "boolean", "character", "string",
                "wide_string", "duration"],
        caseInsensitive: true,
        preRules: [.match(#"(?<=[\w)])'[A-Za-z_]\w*"#, .attribute), .match(#":=|=>|\.\.|<>|/="#, .operator)],
        capitalizedTypes: false
    ))

    // MARK: AppleScript

    static let applescript = GK.make(GK.Spec(
        name: "AppleScript", id: "applescript", aliases: ["osascript", "scpt"], extensions: ["applescript", "scpt"],
        lineComment: ["--", "#"], block: (#"\(\*"#, #"\*\)"#), nestedBlock: true,
        control: ["if", "then", "else", "end", "repeat", "while", "until", "times", "exit", "return", "try", "error",
                  "tell", "considering", "ignoring", "using", "timeout", "transaction", "continue"],
        declarations: ["on", "to", "set", "copy", "put", "get", "global", "local", "property", "script", "given",
                       "returning", "of", "in", "my", "its", "me", "from", "with", "without", "by"],
        operators: ["and", "or", "not", "is", "equal", "equals", "contains", "contain", "does", "starts", "ends",
                    "begins", "div", "mod", "as", "a", "an", "the", "than", "greater", "less", "into", "every",
                    "whose", "where", "some", "first", "last", "front", "back"],
        constants: ["true", "false", "missing", "value", "null", "pi", "space", "tab", "linefeed", "quote", "yes",
                    "no", "ask", "current", "application"],
        builtins: ["display", "dialog", "alert", "notification", "say", "beep", "delay", "activate", "quit", "launch",
                   "run", "open", "close", "count", "make", "delete", "duplicate", "exists", "move", "print", "save",
                   "do", "shell", "log", "offset", "random", "number", "round", "choose", "info", "path", "load",
                   "store", "summarize", "keystroke", "click"],
        caseInsensitive: true,
        preRules: [.match(#"«(?:(?!»).)*»"#, .constantOther), .match(#"\|[^|\n]*\|"#, .variable), .match(#"¬"#, .operator)],
        capitalizedTypes: false
    ))

    // MARK: Pkl

    static let pkl = GK.make(GK.Spec(
        name: "Pkl", id: "pkl", aliases: ["pcf"], extensions: ["pkl", "pcf"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#), tripleQuotes: true, interpolation: #"\\\("#,
        control: ["if", "else", "when", "for", "in", "is", "as", "let", "throw", "trace", "read", "import"],
        declarations: ["module", "amends", "extends", "class", "typealias", "function", "local", "hidden", "fixed",
                       "const", "abstract", "open", "external", "new"],
        constants: ["true", "false", "null", "this", "outer", "super", "nothing", "unknown", "NaN", "Infinity"],
        types: ["Int", "Float", "Boolean", "String", "Duration", "DataSize", "Listing", "Mapping", "Map", "List",
                "Set", "Dynamic", "Any", "Pair", "Regex", "Int8", "Int16", "Int32", "UInt", "UInt8", "UInt16",
                "UInt32", "Number", "Typed", "Null", "Collection"],
        preRules: [.match(#"@[A-Za-z_]\w*"#, .attribute), .match(#"->|\?\?|\|>|\.\.\."#, .operator)]
    ))

    // MARK: Dylan

    static let dylan = GK.make(GK.Spec(
        name: "Dylan", id: "dylan", aliases: ["dlyan"], extensions: ["dylan", "dlyan"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#), nestedBlock: true, charLiteral: true,
        control: ["if", "else", "elseif", "end", "unless", "case", "select", "for", "while", "until", "block",
                  "begin", "cleanup", "exception", "finally", "otherwise", "from", "to", "below", "above", "by", "in"],
        declarations: ["define", "method", "function", "class", "generic", "constant", "variable", "module", "library",
                       "let", "local", "slot", "macro", "domain", "use", "export", "import", "create", "sealed",
                       "open", "abstract", "concrete", "primary", "free", "inline", "instance", "required", "keyword"],
        preRules: [.match(#"<[\w-]+>"#, .type), .match(#"#[tf]\b|#(?:next|rest|key|all-keys)\b"#, .constant),
                   .match(#"^[A-Za-z][\w-]*:(?=[ \t])"#, .key)],
        capitalizedTypes: false
    ))

    // MARK: Vim script

    static let vim = Grammar(
        name: "Vim Script", id: "vim", aliases: ["vimscript", "viml", "vimrc", "nvim"],
        fileExtensions: ["vim"],
        fileNames: [".vimrc", "_vimrc", ".gvimrc", "_gvimrc", ".exrc", ".ideavimrc", "vimrc", "gvimrc"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*".*"#, .commentLine),
                .match(#"(?<=[ \t])"[^"\n]*$"#, .commentLine),
                .push("'", "single"),
                .push("\"", "double"),
                .match(#"<[A-Za-z][\w-]*>"#, .constantOther),
                .match(#"\b[gswlabtv]:[A-Za-z_][\w#]*|&(?:[lg]:)?[a-z]+|@[a-z"]"#, .variable),
                .words(["if", "else", "elseif", "endif", "for", "endfor", "while", "endwhile", "try", "catch",
                        "finally", "endtry", "return", "break", "continue", "in"], .keywordControl),
                .words(["function", "endfunction", "func", "endfunc", "let", "unlet", "const", "call", "execute",
                        "exe", "def", "enddef", "var"], .keywordDeclaration),
                .words(["set", "setlocal", "setglobal", "se", "syntax", "syn", "filetype", "colorscheme", "highlight",
                        "hi", "autocmd", "au", "augroup", "map", "nmap", "vmap", "imap", "xmap", "omap", "cmap",
                        "noremap", "nnoremap", "vnoremap", "inoremap", "xnoremap", "onoremap", "cnoremap",
                        "tnoremap", "unmap", "command", "source", "runtime", "packadd", "Plug", "plugin", "indent",
                        "abbreviate", "iabbrev", "cabbrev", "nohlsearch", "echo", "echom", "normal", "silent",
                        "redraw", "sign", "lua", "python3"], .keyword),
                .words(["on", "off", "enable", "END"], .constant),
                .match(#"\b([a-z]+)(?=[+^-]?=)"#, captures: [1: .property]),
                GK.number,
                GK.functionCall,
            ]),
            "single": GrammarState(scope: .string, popAtLineEnd: true, rules: [.match("''", .escape), .pop("'")]),
            "double": GK.string(close: "\""),
        ]
    )

    // MARK: go.sum

    static let gosum = Grammar(
        name: "Go Checksums", id: "gosum", aliases: ["go.sum"],
        fileExtensions: [],
        fileNames: ["go.sum", "go.work.sum"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[^\s]+"#, .namespace),
                .match(#"\bv\d+\.\d+\.\d+[\w.+-]*"#, .number),
                .match(#"/go\.mod\b"#, .keyword),
                .match(#"\bh\d+:[A-Za-z0-9+/=]+"#, .string),
            ]),
        ]
    )

    // MARK: PGN (chess games)

    static let pgn = Grammar(
        name: "PGN (chess)", id: "pgn", aliases: ["chess"],
        fileExtensions: ["pgn"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*(\[)([A-Za-z0-9_]+)"#, captures: [1: .punctuation, 2: .key]),
                .match(#"\]"#, .punctuation),
                .push("\"", "string"),
                .push(#"\{"#, "comment"),
                .match(#"^%.*|;.*"#, .commentLine),
                .match(#"(?<![\w.])\d+\.(?:\.\.)?"#, .number),
                .match(#"(?:1-0|0-1|1/2-1/2)(?![\w-])|(?<=[ \t])\*(?=[ \t]*$)"#, .constant),
                .match(#"\$\d+"#, .attribute),
                .match(#"O-O(?:-O)?[+#]?|[KQRBN][a-h]?[1-8]?x?[a-h][1-8][+#]?|[a-h](?:x[a-h])?[1-8](?:=[QRBN])?[+#]?"#, .keyword),
                .match(#"[!?]{1,2}"#, .operator),
                .match(#"[()]"#, .punctuation),
            ]),
            "string": GK.string(close: "\""),
            "comment": GrammarState(scope: .commentBlock, rules: [.pop(#"\}"#)]),
        ]
    )

    // MARK: M3U / HLS playlists

    static let m3u = Grammar(
        name: "M3U Playlist", id: "m3u", aliases: ["m3u8", "hls"],
        fileExtensions: ["m3u", "m3u8"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^(#EXT[\w-]*)(:?)"#, captures: [1: .keyword, 2: .operator]),
                .match(#"^#.*"#, .commentLine),
                .match(#"([A-Z][A-Z0-9-]*)(=)"#, captures: [1: .key, 2: .operator]),
                .push("\"", "string"),
                .match(#"\b[a-z][a-z0-9+.-]*://[^\s",]+"#, .link),
                .match(#"(?<![\w./-])-?\d+(?:\.\d+)?(?![\w./-])"#, .number),
            ]),
            "string": GK.string(close: "\"", escape: nil),
        ]
    )

    // MARK: Xcode build settings (.xcconfig)

    static let xcconfig = Grammar(
        name: "Xcode Config", id: "xcconfig", aliases: ["xcode-config"],
        fileExtensions: ["xcconfig"],
        states: [
            "root": GrammarState(rules: [
                .match(#"//.*"#, .commentLine),
                .match(#"^[ \t]*(#include\??)"#, captures: [1: .preprocessor]),
                .match(#"^[ \t]*([A-Za-z_]\w*)(?=(?:\[[^\]]*\])*[ \t]*=)"#, captures: [1: .key]),
                .match(#"\[[^\]=]+=[^\]]*\]"#, .attribute),
                .match(#"="#, .operator),
                .match(#"\$\([^)]*\)|\$\{[^}]*\}|\$[A-Za-z_]\w*"#, .variable),
                .push("\"", "string"),
                .match(#"\b(?:YES|NO)\b"#, .constant),
                GK.number,
            ]),
            "string": GK.string(close: "\""),
        ]
    )

    // MARK: Xcode file lists (.xcfilelist)

    static let xcfilelist = Grammar(
        name: "Xcode File List", id: "xcfilelist", aliases: ["filelist"],
        fileExtensions: ["xcfilelist"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*#.*"#, .commentLine),
                .match(#"\$\([^)]*\)|\$\{[^}]*\}|\$[A-Za-z_]\w*"#, .variable),
                .match(#"[*?]"#, .operator),
                .match(#"(?<=/)[^/\n]+\.[A-Za-z0-9]+$"#, .string),
            ]),
        ]
    )

    // MARK: Symbol export lists (.exp)

    static let symbolList = Grammar(
        name: "Symbol List", id: "symbols", aliases: ["exp", "exports-list"],
        fileExtensions: ["exp"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*#.*"#, .commentLine),
                .match(#"[*?]"#, .operator),
                .match(#"^[ \t]*[_$A-Za-z][\w$.:]*"#, .function),
            ]),
        ]
    )

    // MARK: Clang module maps

    static let modulemap = GK.make(GK.Spec(
        name: "Module Map", id: "modulemap", aliases: ["clang-modulemap"], extensions: ["modulemap"],
        fileNames: ["module.modulemap", "module.private.modulemap", "module.map"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#),
        declarations: ["module", "framework", "explicit", "extern", "header", "umbrella", "exclude", "private",
                       "textual", "export", "export_as", "link", "requires", "use", "config_macros", "conflict"],
        preRules: [.match(#"\[(?:system|extern_c|no_undeclared_includes|exhaustive)\]"#, .attribute), .match(#"\*"#, .operator)],
        capitalizedTypes: false
    ))
}
