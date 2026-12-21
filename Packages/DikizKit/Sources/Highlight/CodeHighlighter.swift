import AppKit
import SwiftHighlight
import TextCore

/// Public colouring API for every module (Markdown code blocks, Plain's sniffed scripts, ...).
/// Built on SwiftHighlight 1.0.0 (MIT) plus Dikiz's own grammars (`CodeLanguages`).
public enum CodeHighlighter {
    /// Language id for a file name ("Dockerfile" → "dockerfile", "Justfile" → "just",
    /// ".zshrc" → "shell", "values.yaml.j2" → "jinja+yaml", "a.gd" → "gdscript").
    /// `content` (the first KB is enough) resolves shebangs and ambiguous extensions.
    public static func languageID(forFileName name: String, content: String? = nil) -> String {
        CodeLanguages.languageID(forFileName: name, content: content)
    }

    /// Language id for a path; nil when nothing better than plain text is known.
    public static func languageID(forPath path: String?, content: String? = nil) -> String? {
        let name = path.map { ($0 as NSString).lastPathComponent } ?? ""
        let id = CodeLanguages.languageID(forFileName: name, content: content.map { CodeLanguages.contentHead($0, fileName: name) })
        return id == "plaintext" ? nil : id
    }

    /// Resolves a hint: a language id or alias ("ts", "gdscript", "c++"), a Markdown fence label,
    /// an extension or a file name ("Dockerfile", "main.tf"). Unknown hints give plain text.
    public static func languageID(forHint hint: String?, content: String? = nil) -> String {
        guard let hint, !hint.isEmpty else {
            return content.flatMap { CodeLanguages.sniff($0) } ?? "plaintext"
        }
        if hint.contains("+") { return hint }
        if let lang = CodeLanguages.registry.language(named: hint) { return lang.id }
        return CodeLanguages.languageID(forFileName: hint.contains(".") || hint.first?.isUppercase == true ? hint : "x.\(hint)",
                                        content: content)
    }

    /// Coloured text. `dark` picks the dark palette; nil gives colours that follow the
    /// appearance of the view showing them (dynamic NSColors).
    public static func render(text: String, languageHint: String?, dark: Bool? = nil, fontSize: CGFloat = 12) -> NSAttributedString {
        let id = languageID(forHint: languageHint, content: String(text.prefix(1_024)))
        let mode: CodePalette.Mode = dark.map { $0 ? .dark : .light } ?? .adaptive
        let colourer = Colourer(text: text as NSString, language: CodeLanguages.language(id),
                                palette: CodePalette(mode: mode, fontSize: fontSize))
        return colourer.attributedString()
    }

    /// Coloured attributed string for a file path (kept for older callers).
    public static func attributed(_ text: String, path: String?, fontSize: CGFloat = 12, dark: Bool = false) -> NSAttributedString {
        let name = path.map { ($0 as NSString).lastPathComponent } ?? ""
        let id = CodeLanguages.languageID(forFileName: name, content: CodeLanguages.contentHead(text, fileName: name))
        let colourer = Colourer(text: text as NSString, language: CodeLanguages.language(id),
                                palette: CodePalette(mode: dark ? .dark : .light, fontSize: fontSize))
        return colourer.attributedString()
    }

    /// Human name of a language id ("Godot Resource").
    public static func displayName(forLanguageID id: String) -> String { CodeLanguages.displayName(id) }

    /// Every language id the highlighter knows (built-ins and Dikiz grammars).
    public static var languageIDs: [String] { CodeLanguages.registry.languages.map(\.id) }
}
