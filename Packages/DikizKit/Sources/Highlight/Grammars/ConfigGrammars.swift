import SwiftHighlight

/// HCL/Terraform, generic `.conf`, `.env`, logs, ignore files, go.mod, CMake, Justfile.
enum ConfigGrammars {
    // MARK: HCL / Terraform (written from scratch; the MPL-licensed HashiCorp grammar is not used)

    static let hcl = Grammar(
        name: "HCL", id: "hcl", aliases: ["terraform", "tf", "tfvars", "nomad", "packer"],
        fileExtensions: ["tf", "tfvars", "hcl", "nomad", "tftest.hcl", "pkr.hcl"],
        fileNames: [".terraformrc", "terraform.rc"],
        states: GK.merge([
            "root": GrammarState(rules: GK.rules([
                .match(#"#.*"#, .commentLine),
                .match(#"//.*"#, .commentLine),
                .push(#"/\*"#, "blockComment"),
                .push(#"<<-?([A-Za-z_]\w*)"#, "heredoc", scope: .stringSpecial, delimiter: 1),
                .match(#"^[ \t]*(resource|data|variable|output|module|provider|locals|terraform|moved|import|check|removed|backend|required_providers|dynamic|lifecycle|provisioner|connection|job|group|task|service|source|build|locals|ephemeral)\b"#,
                       captures: [1: .keywordDeclaration]),
                .match(#"^[ \t]*([A-Za-z_][\w-]*)[ \t]*(=)(?!=)"#, captures: [1: .key, 2: .operator]),
                .match(#"^[ \t]*([A-Za-z_][\w-]*)(?=[ \t]*(?:"[^"]*"[ \t]*)*\{)"#, captures: [1: .type]),
                .push("\"", "string"),
                .words(["for", "in", "if", "else", "endif", "endfor"], .keywordControl),
                .words(["true", "false", "null"], .constant),
                .match(#"\b(var|local|module|data|each|count|path|terraform|self)\.(?=[A-Za-z_])"#, captures: [1: .variableBuiltin]),
                GK.number,
                .match(#"=>|==|!=|<=|>=|&&|\|\||[?:!]"#, .operator),
                GK.functionCall,
                GK.property,
            ])),
            "string": GrammarState(scope: .string, rules: [
                .push(#"[$%]\{"#, "interp", scope: .interpolation),
                .match(#"\\(?:u\h{4}|U\h{8}|.)"#, .escape),
                .pop("\""),
            ]),
            "heredoc": GrammarState(scope: .string, rules: [
                .pop(#"^[ \t]*\k$"#, scope: .stringSpecial),
                .push(#"[$%]\{"#, "interp", scope: .interpolation),
            ]),
        ], GK.blockCommentStates, GK.interpolation("interp"))
    )

    // MARK: Generic .conf (nginx, Caddy, sshd, WireGuard, systemd-like)

    static let conf = Grammar(
        name: "Config", id: "conf", aliases: ["nginx", "caddyfile", "apacheconf", "sshconfig"],
        fileExtensions: ["conf", "cnf", "rc"],
        fileNames: ["Caddyfile", "nginx.conf", "ssh_config", "sshd_config", "httpd.conf", ".htaccess", "sdkconfig"],
        states: [
            "root": GrammarState(rules: [
                .match(#"•+"#, .masked),
                .match(#"(?<=^|[ \t])[#;].*"#, .commentLine),
                // readline (.inputrc) conditionals and includes
                .match(#"^[ \t]*\$(?:if|else|endif|include)\b"#, .preprocessor),
                .match(#"^[ \t]*(\[)([^\]]*)(\])"#, captures: [1: .punctuation, 2: .type, 3: .punctuation]),
                .match(#"^[ \t]*([A-Za-z_][\w.-]*)[ \t]*(=|:)(?![/=])"#, captures: [1: .key, 2: .operator]),
                .match(#"^[ \t]*([A-Za-z_][\w.-]*)(?=[ \t]|$)"#, captures: [1: .keyword]),
                .push("\"", "double"),
                .push("'", "single"),
                .match(#"\$\{[^}]*\}|\$[A-Za-z_]\w*|%\{[^}]*\}"#, .variable),
                .match(#"\b\d{1,3}(?:\.\d{1,3}){3}(?:/\d+)?\b"#, .constantOther),
                .match(#"(?<![\w.])[-+]?\d+(?:\.\d+)?[kKmMgGsShHdD]?(?![\w.])"#, .number),
                .match(#"(?i)(?<![\w.-])(?:on|off|yes|no|true|false|none)(?![\w.-])"#, .constant),
                .match(#"[{};]"#, .punctuation),
            ]),
            "double": GK.string(close: "\"", escape: #"\\."#),
            "single": GK.string(close: "'", escape: nil),
        ]
    )

    // MARK: .env

    static let dotenv = Grammar(
        name: "Environment", id: "dotenv", aliases: ["env", "envrc"],
        fileExtensions: ["env"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*#.*"#, .commentLine),
                .match(#"(?<=[ \t])#.*"#, .commentLine),
                .match(#"^[ \t]*(export)[ \t]+"#, captures: [1: .keywordDeclaration]),
                .match(#"([A-Za-z_][\w.-]*)[ \t]*(=)"#, captures: [1: .key, 2: .operator]),
                .match(#"•+"#, .masked),
                .push("\"", "double"),
                .push("'", "single"),
                .match(#"\$\{[^}]*\}|\$[A-Za-z_]\w*"#, .variable),
                .match(#"(?<![\w.])\d+(?:\.\d+)?(?![\w.])"#, .number),
                .match(#"(?i)(?<![\w.])(?:true|false|yes|no)(?![\w.])"#, .constant),
            ]),
            "double": GrammarState(scope: .string, rules: [
                .match(#"•+"#, .masked),
                .match(#"\$\{[^}]*\}|\$[A-Za-z_]\w*"#, .variable),
                .match(#"\\."#, .escape),
                .pop("\""),
            ]),
            "single": GrammarState(scope: .string, rules: [.match(#"•+"#, .masked), .pop("'")]),
        ]
    )

    // MARK: Logs

    static let log = Grammar(
        name: "Log", id: "log", aliases: ["logfile", "out", "err"],
        fileExtensions: ["log", "out", "err"],
        states: [
            "root": GrammarState(rules: [
                .match(#"\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2})?(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?)?"#, .logTime),
                .match(#"^[A-Z][a-z]{2}[ \t]+\d{1,2}[ \t]+\d{2}:\d{2}:\d{2}"#, .logTime),
                .match(#"\b\d{2}:\d{2}:\d{2}(?:[.,]\d+)?\b"#, .logTime),
                .match(#"\b(?:ERROR|ERR|FATAL|CRITICAL|CRIT|PANIC|SEVERE|EMERG|EMERGENCY|ALERT|FAIL|FAILED|FAILURE|Error|Fatal|Exception|Traceback|panic)\b"#, .logError),
                .match(#"\b(?:WARN|WARNING|Warning|DEPRECATED|Deprecated)\b"#, .logWarning),
                .match(#"\b(?:INFO|NOTICE|Info|OK|SUCCESS|PASS|PASSED)\b"#, .logInfo),
                .match(#"\b(?:DEBUG|TRACE|VERBOSE|FINE|FINER|FINEST|Debug|Trace)\b"#, .logDebug),
                .match(#"\b[a-z][a-z0-9+.-]*://[^\s"'<>)\]]+"#, .link),
                .match(#"\b\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\b"#, .constantOther),
                .match(#"\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b"#, .constantOther),
                .match(#"\b0x\h+\b"#, .number),
                .match(#""(?:[^"\\]|\\.)*""#, .string),
                .match(#"(?<![\w.])-?\d+(?:\.\d+)?(?:ms|s|MB|KB|GB|%)?(?![\w.])"#, .number),
                .match(#"^[ \t]+at[ \t].*"#, .commentLine),
            ]),
        ]
    )

    // MARK: Ignore files

    static let ignore = Grammar(
        name: "Ignore List", id: "gitignore", aliases: ["ignore", "dockerignore", "codeowners"],
        fileExtensions: ["gitignore", "dockerignore", "npmignore", "helmignore", "gdignore", "eslintignore", "prettierignore"],
        fileNames: [".gitignore", ".dockerignore", ".npmignore", ".helmignore", ".gdignore", ".eslintignore",
                    ".prettierignore", ".gitattributes", "CODEOWNERS"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*#.*"#, .commentLine),
                .match(#"^!"#, .keywordOperator),
                .match(#"@[\w/-]+"#, .variable),
                .match(#"\*\*|\*|\?"#, .keywordOperator),
                .match(#"\[[^\]]*\]"#, .constantOther),
                .match(#"(?<=[ \t])[\w-]+(?==)"#, .key),
            ]),
        ]
    )

    // MARK: go.mod / go.work

    static let gomod = Grammar(
        name: "Go Module", id: "gomod", aliases: ["go.mod", "gowork"],
        fileExtensions: [],
        fileNames: ["go.mod", "go.work"],
        states: [
            "root": GrammarState(rules: [
                .match(#"//.*"#, .commentLine),
                .words(["module", "go", "toolchain", "require", "replace", "exclude", "retract", "use", "godebug", "tool"], .keyword),
                .match(#"\bv\d+\.\d+\.\d+[\w.+-]*"#, .number),
                .match(#"=>"#, .operator),
                .push("\"", "string"),
                .match(#"[\w.-]+\.[a-z]{2,}(?:/[\w.~-]+)*"#, .namespace),
            ]),
            "string": GK.string(close: "\""),
        ]
    )

    // MARK: CMake

    static let cmake = Grammar(
        name: "CMake", id: "cmake", aliases: ["cmakelists"],
        fileExtensions: ["cmake"],
        fileNames: ["CMakeLists.txt"],
        states: [
            "root": GrammarState(rules: [
                .push(#"#\[(=*)\["#, "bracketComment", scope: .commentBlock, delimiter: 1),
                .match(#"#.*"#, .commentLine),
                .match(#"^[ \t]*([A-Za-z_]\w*)(?=[ \t]*\()"#, captures: [1: .functionCall]),
                .match(#"\$(?:ENV|CACHE)?\{[^}]*\}|\$<[^>]*>"#, .variable),
                .push("\"", "string"),
                .match(#"\b(?:PUBLIC|PRIVATE|INTERFACE|REQUIRED|COMPONENTS|CACHE|FORCE|PARENT_SCOPE|STATIC|SHARED|MODULE|OBJECT|IMPORTED|ALIAS|DESTINATION|TARGETS|FILES|DIRECTORY|VERSION|LANGUAGES|ON|OFF|TRUE|FALSE|AND|OR|NOT|STREQUAL|EQUAL|LESS|GREATER|MATCHES|DEFINED|EXISTS|IF|ELSE|ENDIF|STRING|BOOL|PATH|FILEPATH|INTERNAL)\b"#, .constant),
                GK.number,
            ]),
            "bracketComment": GrammarState(scope: .commentBlock, rules: [.pop(#"\]\k\]"#)]),
            "string": GrammarState(scope: .string, rules: [
                .match(#"\$\{[^}]*\}"#, .variable),
                .match(#"\\."#, .escape),
                .pop("\""),
            ]),
        ]
    )

    // MARK: Justfile

    static let justfile = Grammar(
        name: "Justfile", id: "just", aliases: ["justfile"],
        fileExtensions: ["just"],
        fileNames: ["Justfile", "justfile", ".justfile"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*#.*"#, .commentLine),
                .match(#"^(set|alias|export|import|mod)\b"#, captures: [1: .keywordDeclaration]),
                .match(#"^([A-Za-z_][\w-]*)[ \t]*(:=)"#, captures: [1: .variable, 2: .operator]),
                .match(#"^(\[[^\]]*\])"#, captures: [1: .attribute]),
                .match(#"^(@?[A-Za-z_][\w-]*)(?=:(?!=)|[ \t][^:]*:(?!=))"#, captures: [1: .function]),
                .push(#"\{\{"#, "interp", scope: .interpolation),
                .push("\"", "string"),
                .push("'", "single"),
                .words(["if", "else"], .keywordControl),
                GK.number,
            ]),
            "interp": GrammarState(rules: [.pop(#"\}\}"#, scope: .interpolation), GK.functionCall,
                                            .push("\"", "string"), .push("'", "single")]),
            "string": GK.string(close: "\"", escape: #"\\."#),
            "single": GK.string(close: "'", escape: nil),
        ]
    )
}
