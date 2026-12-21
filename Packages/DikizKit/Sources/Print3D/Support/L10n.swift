import Core
import Foundation

/// User-visible strings of the Print3D previews: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`UILanguage`).
enum L10n {
    /// Tests pin a language ("en", "tr", any of `AppLanguages.all`); nil: the user's.
    nonisolated(unsafe) static var forcedLanguage: String?

    /// Old switch of the tests: true pins Turkish, false English.
    static var isTurkish: Bool {
        get { language == "tr" }
        set { forcedLanguage = newValue ? "tr" : "en" }
    }

    static let table = StringTable(module: "Print3D", bundle: .module)
    static var language: String { UILanguage.current(forced: forcedLanguage) }
    static var locale: Locale { UILanguage.locale(language) }

    /// `english` in the shown language (English when it has no translation yet).
    static func t(_ english: String) -> String { table.text(english, language: language) }
}
