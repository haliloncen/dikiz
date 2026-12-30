import Foundation
import TextCore

/// The one masking entry point for text that a viewer or a thumbnail turns into pixels (plan
/// §3.6; owner rule 2026-12-19: secret masking has no exceptions). CodePreview, PlainPreview,
/// both text thumbnails (TextThumbnail's code page, PlainThumbnail) and archive entries call
/// `mask` with the file name and the language Highlight gives it, so the same file is masked
/// the same way everywhere; "Try a File" and `dikiz-render` reach them through `RenderRouter`.
/// DataKit's views (tables, HAR, profiles, plists) use the same name and value rules
/// (`SecretNames`, `SecretValues`).
///
/// One format per file, chosen in this order; every one ends with `CredentialMasking` (tokens,
/// URL passwords, and sensitive assignments where the language has them):
/// 1. env names, templates included (`EnvMasking`; `.envrc` also gets the shell rules);
/// 2. WireGuard / OpenVPN keys by content (`VPNConfig`);
/// 3. files the `env` catalog entry claims by suffix (`app.prod`);
/// 4. YAML / JSON / TOML / INI keys (`ConfigMasking`);
/// 5. XML: property lists, configuration profiles, `<password>` elements (`XMLMasking`);
/// 6. Markdown: front matter as YAML, fenced code by its info string, prose and tables (`MarkdownMasking`);
/// 7. everything else (`CredentialMasking` alone: shell startup files, plain text, logs, code).
/// The same name rules everywhere: `SecretNames.isSensitiveVariable` for variables and
/// assignments, `SecretNames.isSensitiveKey` for keys of structured data and names in code.
/// Files that hold nothing but a secret (keys, kubeconfigs, netrc, AWS credentials) never get here:
/// `SecretSniff.check*` shows the secret card instead.
public enum TextMasking {
    public enum Format: Equatable, Sendable {
        case env(EnvMasking.Dialect)
        case vpn(VPNConfig.Kind)
        /// `envLike`: mostly `KEY=value` lines, masked like `.env`; otherwise like `.envrc`.
        case envSuffix(envLike: Bool)
        case config(ConfigMasking.Reason)
        case xml
        case credentials
    }

    public enum Form: Sendable {
        /// What a preview shows.
        case preview
        /// What a thumbnail draws: env files show their live assignments only (`KEY=••••••`).
        case thumbnail
        /// Archive entries: nothing can reveal a value there, so every env file gets the strict
        /// `.env` rules (fails closed), `.envrc` included.
        case strict
    }

    public struct Result: Equatable, Sendable {
        public var text: String
        public var format: Format
        /// Values replaced by the mask. 0 only for env and VPN files that have nothing to hide
        /// (they are still reported: the preview names their format).
        public var maskedValues: Int
        /// Live assignments of an env file.
        public var keys = 0
    }

    /// Languages whose files are checked for VPN keys.
    public static let vpnLanguages: Set<String> = ["conf", "ini", "toml", "plaintext"]

    /// Languages with `NAME=value` assignments: there, sensitive names hide their values too
    /// (`CredentialMasking.Mode.assignments`; plain text, logs and conf files `.text`).
    public static let assignmentLanguages: Set<String> = [
        "shell", "powershell", "batch", "plaintext", "log", "conf", "ini", "toml", "properties", "dotenv", "dockerfile",
        "makefile", "just", "hcl", "nginx", "apache",
    ]

    /// Prose-like languages: `name = value` lines run to their end, one-word labels count only
    /// for strong names (`CredentialMasking.Mode.text`).
    static let textLanguages: Set<String> = ["plaintext", "log", "conf"]

    /// Structured data whose keys `ConfigMasking` / `XMLMasking` read (`CredentialMasking.Mode.data`).
    static let dataLanguages: Set<String> = ["yaml", "json", "xml", "plist"]
    /// Lock files and style sheets: token formats only. Every other language is source code
    /// (`CredentialMasking.Mode.code`).
    static let formatLanguages: Set<String> = ["gosum", "gomod", "yarnlock", "gemlock", "css", "scss", "less", "sass"]

    static let markdownLanguages: Set<String> = ["markdown", "mdx", "rmarkdown"]
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdx", "rmd", "qmd"]

    /// The `CredentialMasking` mode for a language.
    public static func mode(forLanguage lang: String) -> CredentialMasking.Mode {
        if textLanguages.contains(lang) { return .text }
        if assignmentLanguages.contains(lang) { return .assignments }
        if dataLanguages.contains(lang) { return .data }
        if formatLanguages.contains(lang) || markdownLanguages.contains(lang) { return .formats }
        return .code
    }

    /// Suffixes the `env` catalog entry claims for `.env.<x>` names (dyn ids, preview only). A dyn
    /// claim takes EVERY file with the suffix (`app.prod`, `config.ci`, `prod.keys`, `app.sample`), so
    /// a file whose name is not an env file is masked by content. The template words (`example`,
    /// `sample`, `defaults`) are masked too, like `.env.example`.
    public static let envClaimSuffixes: Set<String> = [
        "local", "development", "production", "staging", "test", "dev", "prod", "ci", "qa", "stage", "uat", "e2e",
        "docker", "preview", "vault", "keys", "example", "sample", "defaults",
    ]

    /// The text with every secret value masked, or nil when there is nothing to hide (and the file
    /// is no env or VPN file). `languageID` is the Highlight language for the file
    /// (`CodeLanguages.languageID`); without it a rough one is taken from the name.
    public static func mask(_ text: String, fileName: String, languageID: String? = nil, form: Form = .preview) -> Result? {
        if let lines = LineBreaks(text) {
            guard var result = mask(lines.text, fileName: fileName, languageID: languageID, form: form) else { return nil }
            result.text = lines.restored(result.text)
            return result
        }
        if let names = TurkishNames(text) {
            guard var result = mask(names.text, fileName: fileName, languageID: languageID, form: form) else { return nil }
            result.text = TurkishNames.restored(result.text)
            return result
        }
        let lang = languageID ?? fallbackLanguage(fileName: fileName)
        let mode = mode(forLanguage: lang)
        func finish(_ text: String, _ format: Format, _ count: Int, keys: Int = 0) -> Result {
            let rest = CredentialMasking.mask(text, mode: mode, language: lang)
            return Result(text: rest.text, format: format, maskedValues: count + rest.maskedValues, keys: keys)
        }

        if let dialect = EnvMasking.dialect(forFileName: fileName) {
            let masked = EnvMasking.mask(text, dialect: form == .strict ? .dotenv : dialect)
            // The env masker hides every value and fails closed. An `.envrc` is shell code: its
            // commands (`op signin --password x`, `sshpass -p x`) get the shell rules on top (the
            // thumbnail shows its assignments only).
            guard form != .thumbnail, dialect == .shell else {
                let shown = form == .thumbnail ? EnvMasking.keysOnly(text, dialect: dialect) : masked.text
                return Result(text: shown, format: .env(dialect), maskedValues: masked.maskedValues, keys: masked.keys)
            }
            let rest = CredentialMasking.mask(masked.text, mode: .assignments, language: "shell")
            return Result(text: rest.text, format: .env(dialect), maskedValues: masked.maskedValues + rest.maskedValues, keys: masked.keys)
        }
        if vpnLanguages.contains(lang), let vpn = VPNConfig.masked(text) {
            // The VPN masker knows every key of the format; tokens and URL passwords on top.
            let rest = CredentialMasking.mask(vpn.text, mode: .formats)
            return Result(text: rest.text, format: .vpn(vpn.kind), maskedValues: vpn.count + rest.maskedValues)
        }
        if let suffix = suffixEnvMask(text, fileName: fileName, languageID: lang) {
            return finish(suffix.result.text, .envSuffix(envLike: suffix.envLike), suffix.result.maskedValues, keys: suffix.envLike ? suffix.result.keys : 0)
        }
        if let config = ConfigMasking.mask(text, fileName: fileName, languageID: lang) {
            return finish(config.text, .config(config.reason), config.maskedValues)
        }
        if lang == "xml" || lang == "plist" || (lang == "plaintext" && XMLMasking.isXML(text)),
           XMLMasking.mayHoldSecrets(text), let xml = XMLMasking.mask(text) {
            return finish(xml.text, .xml, xml.count)
        }
        if markdownLanguages.contains(lang) || (lang == "plaintext" && markdownExtensions.contains((fileName as NSString).pathExtension.lowercased())) {
            let md = MarkdownMasking.mask(text)
            return md.maskedValues > 0 ? Result(text: md.text, format: .credentials, maskedValues: md.maskedValues) : nil
        }
        let rest = CredentialMasking.mask(text, mode: mode, language: lang)
        return rest.maskedValues > 0 ? Result(text: rest.text, format: .credentials, maskedValues: rest.maskedValues) : nil
    }

    /// A short piece of file text that a header, a summary row or a control shows on its own (an
    /// archive or gzip comment, a package description, an EXR `comments` attribute, a plate name):
    /// the plain text rules of `mask`, so tokens, URL passwords and sensitive assignments are hidden.
    public static func label(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        return mask(text, fileName: "", languageID: "plaintext")?.text ?? text
    }

    /// `app.prod`, `config.ci`, `prod.keys`: an env-suffix file whose name is not an env file and
    /// whose content is no structured language (plain text or shell). Mostly `KEY=value` lines:
    /// masked like `.env` (fails closed: lines that are not understood are hidden too). Otherwise
    /// (prose, test data): masked like `.envrc`, so assignments (`key = value`, `KEY: value`,
    /// `export X=`) and long tokens are hidden and the rest stays readable. nil when nothing is hidden.
    static func suffixEnvMask(_ text: String, fileName: String, languageID lang: String) -> (result: EnvMasking.Result, envLike: Bool)? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard envClaimSuffixes.contains(ext), lang == "plaintext" || lang == "shell" else { return nil }
        let dotenv = EnvMasking.mask(text, dialect: .dotenv)
        // Lines that are neither blank nor comments.
        var lines = 0, atLineStart = true
        for b in text.utf8 {
            if b == 10 || b == 13 { atLineStart = true }
            else if atLineStart, b != 32, b != 9 { atLineStart = false; if b != 35 { lines += 1 } }
        }
        let envLike = lang == "plaintext" && dotenv.keys > 0 && dotenv.keys * 2 >= lines
        let result = envLike ? dotenv : EnvMasking.mask(text, dialect: .shell)
        return result.maskedValues > 0 ? (result, envLike) : nil
    }

    /// Shell startup files whatever their extension says (`config.fish`, `.zshrc`, `.profile`).
    static let shellStartupNames: Set<String> = [
        ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout", ".bashrc", ".bash_profile", ".bash_login", ".bash_logout",
        ".bash_aliases", ".profile", ".kshrc", ".mkshrc", ".cshrc", ".tcshrc", ".login", ".logout", ".xprofile", ".xinitrc",
        "config.fish", "fish_variables", ".pam_environment", "environment",
    ]

    /// A language for callers that have none (archive entries): shell startup files and shell
    /// scripts, structured config, XML, plain text; any other extension counts as source code.
    static func fallbackLanguage(fileName: String) -> String {
        let name = (fileName as NSString).lastPathComponent.lowercased()
        if shellStartupNames.contains(name) { return "shell" }
        switch (name as NSString).pathExtension {
        case "sh", "bash", "zsh", "ksh", "fish", "csh", "tcsh", "command": return "shell"
        case "yaml", "yml": return "yaml"
        case "json": return "json"
        case "toml": return "toml"
        case "ini", "cfg", "properties", "gitconfig", "npmrc": return "ini"
        case "conf": return "conf"
        case "xml", "plist", "mobileconfig": return "xml"
        case "log", "out", "err": return "log"
        case "md", "markdown", "mdx": return "markdown"
        case "", "txt", "text", "csv", "tsv": return "plaintext"
        default: return "code"
        }
    }

    // MARK: - Hex dumps

    /// What a hex dump may show of `bytes` (a binary, or a text file with NUL bytes).
    public enum HexMask: Equatable, Sendable {
        /// Nothing to hide.
        case none
        /// Byte ranges to hide in the hex and the ASCII column.
        case ranges([Range<Int>])
        /// A structured secret (env, YAML / JSON keys, VPN keys, property list): show no bytes.
        case secret
    }

    /// The dump's ASCII column through the same rules as text: printable ASCII stays, every
    /// other byte counts as a line break, so offsets are those of `bytes`. Credentials in running
    /// text (`.text` rules) are hidden byte for byte; a format that only `TextMasking` can read
    /// (env files, structured keys, property lists) hides the whole dump.
    public static func hexMask(_ bytes: [UInt8], fileName: String) -> HexMask {
        guard !bytes.isEmpty else { return .none }
        let projected = bytes.map { $0 >= 0x20 && $0 < 0x7F ? $0 : 10 }
        if let whole = mask(String(decoding: projected, as: UTF8.self), fileName: fileName, form: .strict), whole.maskedValues > 0 {
            guard whole.format == .credentials else { return .secret }
        }
        let hidden = CredentialMasking.ranges(in: projected, mode: .text)
        return hidden.isEmpty ? .none : .ranges(hidden)
    }
}
