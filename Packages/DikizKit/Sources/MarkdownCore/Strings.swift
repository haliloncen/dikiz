import Core
import Foundation

/// User-visible strings of the Markdown family: the keys are `Key`'s case names, the English text and the translations
/// are in `Resources/l10n/<language>.strings` (`StringTable`, Core).
public enum MDStrings {
    public enum Key: String, CaseIterable {
        case loading, imageUnavailable, remoteImageBlocked, frontmatter, invalidFrontmatter
        case truncated, diagramFailed, mathFailed, notebook, cellsCount, outputOmitted
        case htmlOutputSanitised, widgetOutput, feedItems, outlineItems, emptyDocument
        case manualPage, webArchive, scriptsRemoved, secretTitle, secretSubtitle, tooLarge
        case notRoff, attachment, embed, untitled, mermaidDiagram, mermaidSource, binaryFile
        case doccStep, doccMinutes, doccAssessments
    }

    /// Tests pin a language ("en", "tr", any of `AppLanguages.all`); nil: the user's.
    nonisolated(unsafe) public static var forcedLanguage: String?

    static let table = StringTable(module: "MarkdownCore", bundle: .module)

    /// Language used for UI strings: the first of the user's preferred languages Dikiz speaks (`UILanguage`).
    public static var language: String {
        get { UILanguage.current(forced: forcedLanguage) }
        set { forcedLanguage = newValue }
    }

    /// The English text of `key` (the source; translators work from it).
    public static func english(_ key: Key) -> String { table.english(key.rawValue) }

    public static func text(_ key: Key, language: String? = nil) -> String {
        table.text(key.rawValue, language: UILanguage.normalise(language ?? self.language))
    }

    /// A key with `%@`/`%d` arguments. The plural keys (`cellsCount`, `feedItems`, `outlineItems`, `doccMinutes`) take
    /// their form from the first argument, the count.
    public static func format(_ key: Key, _ args: CVarArg..., language: String? = nil) -> String {
        let lang = UILanguage.normalise(language ?? self.language)
        if table.table("en")[key.rawValue] == nil, let n = args.first as? Int {
            return String(format: table.pluralForm(key.rawValue, count: n, language: lang), locale: UILanguage.locale(lang), arguments: args)
        }
        return String(format: text(key, language: lang), locale: UILanguage.locale(lang), arguments: args)
    }

    /// "1.5 MB" style size, independent of the user's locale for stable golden output.
    public static func byteCount(_ n: Int64) -> String {
        if n < 1024 { return "\(n) B" }
        if n < 1024 * 1024 { return String(format: "%.0f KB", Double(n) / 1024) }
        return String(format: "%.1f MB", Double(n) / 1_048_576)
    }
}
