import Core
import Foundation

/// User-visible strings of the media previews: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`UILanguage`); tests pin one.
public enum L10n {
    /// Tests force a language ("en", "tr", any of `AppLanguages.all`) so golden output is stable.
    nonisolated(unsafe) public static var forcedLanguage: String?

    static let table = StringTable(module: "MediaKit", bundle: .module)

    public static var language: String { UILanguage.current(forced: forcedLanguage) }
    public static var isTurkish: Bool { language == "tr" }
    static var locale: Locale { UILanguage.locale(language) }
    /// The decimal mark of the shown language ("," in Turkish and German).
    static var decimalSeparator: String { locale.decimalSeparator ?? "." }

    /// `key` in the shown language (English when it has no translation yet).
    static func t(_ key: String) -> String { table.text(key, language: language) }

    /// A format key with `%@`/`%d` arguments.
    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: locale, arguments: args)
    }

    /// A plural key ("%d notes") for `count`, in the language's own plural form.
    static func n(_ count: Int, _ key: String) -> String {
        String(format: table.pluralForm(key, count: count, language: language), locale: locale, count)
    }
}
