import Core
import Foundation

/// User-visible strings of the design and ebook previews: English text as the key, the translations
/// in `Resources/l10n/<language>.strings` (`StringTable`, Core). Chosen from the user's preferred
/// languages (`UILanguage`); tests pin `languageOverride = "en"`.
public enum L10n {
    nonisolated(unsafe) public static var languageOverride: String?

    static let table = StringTable(module: "DesignKit", bundle: .module)

    public static var language: String { UILanguage.current(forced: languageOverride) }
    public static var isTurkish: Bool { language == "tr" }

    /// Localised text for an English key.
    public static func t(_ key: String) -> String { table.text(key, language: language) }

    /// Localised format string with `%@`/`%d` arguments.
    public static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: locale, arguments: args)
    }

    /// A plural key ("%d rows") for `count`, in the language's own plural form.
    public static func n(_ count: Int, _ key: String) -> String {
        String(format: table.pluralForm(key, count: count, language: language), locale: locale, count)
    }

    /// Locale of the interface language. Use it instead of `Locale.current`, which follows the
    /// region: an English panel on a Turkish Mac would mix "bayt" and "SLİDES" into its text.
    public static var locale: Locale { UILanguage.locale(language) }

    /// "2026-12-19T10:20:30.5" → "2026-12-19 10:20". UTC times ("…Z") are converted to the Mac's
    /// time zone; times with another offset keep the author's clock. Unknown text stays as it is.
    public static func shortDate(_ s: String, timeZone: TimeZone = .current) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 10 else { return t }
        guard t.count >= 16, t[t.index(t.startIndex, offsetBy: 10)] == "T" else { return String(t.prefix(10)) }
        if t.hasSuffix("Z") {
            let seconds = t.count >= 19 ? String(t.prefix(19)) : String(t.prefix(16)) + ":00"
            if let d = ISO8601DateFormatter().date(from: seconds + "Z") {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"
                return f.string(from: d)
            }
        }
        return t.prefix(10) + " " + t[t.index(t.startIndex, offsetBy: 11)..<t.index(t.startIndex, offsetBy: 16)]
    }

}
