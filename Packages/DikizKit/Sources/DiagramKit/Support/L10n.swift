import Core
import Foundation

/// User-visible strings of DiagramKit: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`UILanguage`); tests pin one.
enum L10n {
    /// Tests set this to "en", "tr" or another of `AppLanguages.all`; nil = the user's languages.
    nonisolated(unsafe) static var forcedLanguage: String?

    static let table = StringTable(module: "DiagramKit", bundle: .module)
    static var language: String { UILanguage.current(forced: forcedLanguage) }
    static var isTurkish: Bool { language == "tr" }

    static func t(_ en: String) -> String { table.text(en, language: language) }

    static func f(_ en: String, _ args: CVarArg...) -> String {
        String(format: t(en), locale: UILanguage.locale(language), arguments: args)
    }

    /// A plural key ("%d pages") for `count`, in the language's own plural form.
    static func n(_ count: Int, _ key: String) -> String {
        String(format: table.pluralForm(key, count: count, language: language), locale: UILanguage.locale(language), count)
    }

    /// Locale of numbers and dates: matches the language of our own strings even when the host
    /// bundle does not speak it (system formatters would then answer in English). English keeps
    /// the Mac's region.
    static var locale: Locale { language == "en" ? .current : UILanguage.locale(language) }

    /// "1.2 MB" in the UI language, with Finder's capital "KB".
    static func bytes(_ n: Int64, locale: Locale = L10n.locale) -> String {
        n.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale)).replacingOccurrences(of: "kB", with: "KB")
    }
}
