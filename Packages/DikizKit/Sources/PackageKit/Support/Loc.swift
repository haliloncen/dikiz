import Core
import Foundation

/// UI strings of the package previews: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`UILanguage`); tests pin English with `Loc.forcedLanguage = "en"`.
public enum Loc {
    nonisolated(unsafe) public static var forcedLanguage: String?

    static let table = StringTable(module: "PackageKit", bundle: .module)
    static var language: String { UILanguage.current(forced: forcedLanguage) }
    static var isTurkish: Bool { language == "tr" }
    static var locale: Locale { UILanguage.locale(language) }

    static func more(_ n: Int) -> String { self.n(n, "… and %d more") }

    /// A plural key ("%d files") for `count`, in the language's own plural form.
    static func n(_ count: Int, _ key: String) -> String {
        String(format: table.pluralForm(key, count: count, language: language), locale: locale, count)
    }

    static func yesNo(_ b: Bool) -> String { b ? L("yes") : L("no") }
}

/// Localised UI string (English key).
func L(_ key: String) -> String { Loc.table.text(key, language: Loc.language) }
