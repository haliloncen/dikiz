import SwiftHighlight

/// YAML and the lock files that are neither YAML, TOML nor JSON.
enum DataGrammars {
    // MARK: YAML

    /// Replaces SwiftHighlight's YAML grammar. A quote opens a string only where a value starts;
    /// inside a plain scalar (`description: Don't run this twice`) it is a character like any
    /// other. Plain scalars are therefore matched as a whole, which also keeps numbers and `yes`
    /// inside prose uncoloured. Block scalars (`run: |`) are strings by indentation.
    static let yaml = Grammar(
        name: "YAML", id: "yaml", aliases: ["yml"], fileExtensions: ["yaml", "yml"],
        fileNames: [".clang-format", ".clang-tidy", ".swiftlint.yml", ".spi.yml"],
        firstLinePattern: #"^%YAML\b"#,
        states: [
            "root": GrammarState(rules: [
                comment,
                .match(#"^(?:---|\.\.\.)(?=[ \t]|$)"#, .punctuation),
                .match(#"^%[A-Za-z]+.*"#, .preprocessor),
                // key: |   (the text is indented deeper than the key; `- ` counts as two columns)
                .push(#"^([ \t]*)(- )"# + plainKey + #"[ \t]*(:)[ \t]+"# + properties + blockHeader, "itemBlock",
                      captures: [2: .listMarker, 3: .key, 4: .punctuation, 5: .typeBuiltin, 6: .keywordOperator, 7: .commentLine], delimiter: 1),
                .push(#"^([ \t]*)"# + plainKey + #"[ \t]*(:)[ \t]+"# + properties + blockHeader, "block",
                      captures: [2: .key, 3: .punctuation, 4: .typeBuiltin, 5: .keywordOperator, 6: .commentLine], delimiter: 1),
                .push(#"^([ \t]*)(-[ \t]+)"# + properties + blockHeader, "block",
                      captures: [2: .listMarker, 3: .typeBuiltin, 4: .keywordOperator, 5: .commentLine], delimiter: 1),
                .match(#"^([ \t]*)((?:-[ \t]+)*)("(?:[^"\\]|\\.)*"|'(?:[^']|'')*')[ \t]*(:)(?=[ \t]|$)"#,
                       captures: [2: .listMarker, 3: .key, 4: .punctuation]),
                .match(#"^([ \t]*)((?:-[ \t]+)*)"# + plainKey + #"[ \t]*(:)(?=[ \t]|$)"#,
                       captures: [2: .listMarker, 3: .key, 4: .punctuation]),
                .match(#"^[ \t]*(?:-[ \t]+)*-(?=[ \t]|$)"#, .listMarker),
                // After an anchor or tag the value itself starts: quotes open here too.
                .push(atValue + #"((?:[&!][^ \t,\[\]{}]*[ \t]+)+)(")"#, "double", captures: [1: .typeBuiltin, 2: .string]),
                .push(atValue + #"((?:[&!][^ \t,\[\]{}]*[ \t]+)+)(')"#, "single", captures: [1: .typeBuiltin, 2: .string]),
                .match(atValue + #"[&*][^ \t,\[\]{}]+"#, .variable),
                .match(atValue + #"!(?:<[^>]*>|[^ \t,\[\]{}]*)"#, .typeBuiltin),
                .push(atValue + "\"", "double"),
                .push(atValue + "'", "single"),
                .push(atValue + #"[\[{]"#, "flow", scope: .punctuation),
                .match(number + valueEnd, .number),
                .match(constant + valueEnd, .constant),
                // A plain scalar, or the rest of one after a template expression.
                .match(#"[^ \t#](?:[^#]|(?<=[^ \t])#)*"#),
            ]),
            "flow": GrammarState(rules: [
                comment,
                // A key at the margin: the bracket above was never closed.
                .pop(#"^(?=[A-Za-z_][A-Za-z0-9_.-]*:(?:[ \t]|$))"#),
                .push(#"[\[{]"#, "flow", scope: .punctuation),
                .pop(#"[\]}]"#, scope: .punctuation),
                .match(#"("(?:[^"\\]|\\.)*"|'(?:[^']|'')*')[ \t]*(:)"#, captures: [1: .key, 2: .punctuation]),
                .match(#"([^ \t,:#"'\[\]{}&*!](?:[^,:#\[\]{}]|:(?=[^ \t,\]}]))*)(:)(?=[ \t,\]}]|$)"#, captures: [1: .key, 2: .punctuation]),
                .push("\"", "double"),
                .push("'", "single"),
                .match(#"[&*][^ \t,\[\]{}]+"#, .variable),
                .match(#"!(?:<[^>]*>|[^ \t,\[\]{}]*)"#, .typeBuiltin),
                .match(number + flowEnd, .number),
                .match(constant + flowEnd, .constant),
                .match(#"[,:]"#, .punctuation),
                .match(#"[^ \t,:#"'\[\]{}](?:[^,#\[\]{}]|(?<=[^ \t])#)*"#),
            ]),
            "block": GrammarState(scope: .string, rules: [
                .match(#"^\k[ \t]+.*"#, .string),
                .pop(#"^(?=[ \t]*[^ \t])"#),
            ]),
            "itemBlock": GrammarState(scope: .string, rules: [
                .match(#"^\k[ \t]{3,}.*"#, .string),
                .pop(#"^(?=[ \t]*[^ \t])"#),
            ]),
            "double": GK.string(close: "\"", escape: #"\\(?:x\h{2}|u\h{4}|U\h{8}|.)"#, singleLine: false),
            "single": GK.string(close: "'", escape: "''", singleLine: false),
        ]
    )

    private static let comment: Rule = .match(#"(?<=^|[ \t])#.*"#, .commentLine)
    private static let plainKey = #"([^ \t#'"\-?:,\[\]{}&*!|>%@`](?:[^#]|(?<=[^ \t])#)*?|[\-?:][^ \t#](?:[^#]|(?<=[^ \t])#)*?|"(?:[^"\\]|\\.)*"|'(?:[^']|'')*')"#
    /// `&anchor` and `!tag` before a value.
    private static let properties = #"((?:[&!][^ \t]*[ \t]+)*)"#
    private static let blockHeader = #"([|>][0-9+-]{0,2})[ \t]*(#.*)?$"#
    /// Where a value may start: the start of a line, after `key:`, `-` or `?`, after a comma.
    private static let atValue = #"(?<=^[ \t]{0,60}|[:\-?,][ \t]{1,16})"#
    private static let valueEnd = #"(?=[ \t]*$|[ \t]+#)"#
    private static let flowEnd = #"(?=[ \t]*(?:[,\]}]|$)|[ \t]+#)"#
    private static let number = #"[-+]?(?:0x\h+|0o[0-7]+|\d[\d_]*(?:\.\d*)?(?:[eE][+-]?\d+)?|\.\d+|\.inf|\.Inf|\.INF|\.nan|\.NaN)"#
    private static let constant = #"(?:true|false|True|False|TRUE|FALSE|yes|no|Yes|No|YES|NO|on|off|On|Off|ON|OFF|null|Null|NULL|~)"#

    // MARK: Lock files

    /// Yarn 1: `"name@range", name@range:` blocks with `key "value"` lines. (Newer ones are YAML.)
    static let yarnLock = Grammar(
        name: "Yarn Lock", id: "yarnlock", aliases: ["yarn.lock"], fileNames: ["yarn.lock"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*#.*"#, .commentLine),
                .match(#"^([^ \t#].*)(:)$"#, captures: [1: .key, 2: .punctuation]),
                .match(#"^[ \t]+([A-Za-z]+)(:)$"#, captures: [1: .property, 2: .punctuation]),
                .match(#"^[ \t]+("[^"]*"|[^ \t"]+)(?=[ \t])"#, captures: [1: .property]),
                .match(#""(?:[^"\\]|\\.)*""#, .string),
                .match(#"(?:true|false)$"#, .constant),
                .match(#"[~^]?\d+(?:\.[\w-]+)+$"#, .number),
            ]),
        ]
    )

    /// Gemfile.lock: `GEM`, `PLATFORMS` sections, `  specs:` settings, gems with versions.
    static let gemLock = Grammar(
        name: "Gemfile Lock", id: "gemlock", aliases: ["gemfile.lock"], fileNames: ["Gemfile.lock", "gems.locked"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[A-Z][A-Z ]*$"#, .keyword),
                .match(#"^(  [a-z_]+)(:)"#, captures: [1: .property, 2: .punctuation]),
                // Resolved gems are indented by four, their dependencies by six.
                .match(#"^    ([A-Za-z0-9][\w.-]*)(?=[ \t]|$)"#, captures: [1: .key]),
                .match(#"^ {6}([A-Za-z0-9][\w.-]*)"#, captures: [1: .variable]),
                .match(#"^  ([A-Za-z0-9][\w.-]*)(!?)"#, captures: [1: .variable, 2: .keywordOperator]),
                .match(#"[a-z]+://[^ \t]+"#, .link),
                .match(#"~>|>=|<=|!=|[<>=]"#, .operator),
                .match(#"(?<![\w.])\d+(?:\.[\w-]+)*"#, .number),
            ]),
        ]
    )
}
