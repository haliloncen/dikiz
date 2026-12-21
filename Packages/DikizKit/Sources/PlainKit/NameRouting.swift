import Foundation

/// File-name rules of the catch-all: which files are ignore-pattern lists, the thumbnail badge
/// and the shebang interpreter. Grammars by name: `CodeLanguages.fileNames`. (Env names: `EnvMasking`.)
enum NameRouting {
    /// Ignore-pattern files and pattern/owner lists (coloured by `IgnoreColouring`).
    static let patternFiles: Set<String> = [
        ".gitignore", ".dockerignore", ".helmignore", ".gdignore", ".npmignore", ".eslintignore",
        ".prettierignore", ".stylelintignore", ".vscodeignore", ".gcloudignore", ".slugignore",
        ".cfignore", ".hgignore", ".bzrignore", ".ignore", ".rgignore", ".fdignore", ".stignore",
        ".gitattributes", "codeowners", ".codeowners", ".git-blame-ignore-revs",
        ".vercelignore", ".nowignore", ".funcignore", ".easignore", ".terraformignore",
    ]

    static func isPatternFile(_ fileName: String) -> Bool {
        patternFiles.contains(fileName.lowercased())
    }

    /// Path handed to the highlighter for grammar detection. File-name grammars live in one place,
    /// `Highlight.CodeLanguages.fileNames`, so PlainPreview and CodePreview colour a name alike
    /// (aliases here once gave Caddyfile shell colours and Justfile Makefile colours).
    static func grammarPath(for fileName: String) -> String { fileName }

    /// Interpreter of a `#!` line ("sh", "python3", "node"), `env` resolved.
    static func shebangInterpreter(_ firstLine: Substring) -> String? {
        guard firstLine.hasPrefix("#!") else { return nil }
        let parts = firstLine.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard var program = parts.first.map({ String($0.split(separator: "/").last ?? $0) }) else { return nil }
        if program == "env" {
            program = parts.dropFirst().first(where: { !$0.hasPrefix("-") && !$0.contains("=") }).map(String.init) ?? "env"
        }
        return program.isEmpty ? nil : program
    }

    /// Thumbnail badge: the extension, or the script language for `#!` files, else none.
    static func badge(fileName: String, firstLine: Substring) -> String? {
        let ext = (fileName as NSString).pathExtension
        if !ext.isEmpty, ext.count <= 6 { return ext.uppercased() }
        guard let program = shebangInterpreter(firstLine)?.lowercased() else { return nil }
        let map: [(String, String)] = [
            ("python", "PY"), ("ruby", "RB"), ("node", "JS"), ("deno", "TS"), ("bun", "JS"), ("perl", "PL"),
            ("php", "PHP"), ("lua", "LUA"), ("swift", "SWIFT"), ("zsh", "ZSH"), ("bash", "BASH"), ("fish", "FISH"),
            ("osascript", "AS"), ("sh", "SH"), ("ksh", "KSH"), ("dash", "SH"),
        ]
        for (prefix, badge) in map where program.hasPrefix(prefix) { return badge }
        return nil
    }
}
