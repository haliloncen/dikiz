import Core
import Foundation

/// User-visible strings of the Data family: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`UILanguage`); tests pin one.
public enum DataL10n {
    /// Tests pin the language ("en", "tr", any of `AppLanguages.all`) so golden outputs do not depend on the machine.
    nonisolated(unsafe) public static var languageOverride: String?

    static let table = StringTable(module: "DataKit", bundle: .module)

    public static var language: String { UILanguage.current(forced: languageOverride) }
    public static var isTurkish: Bool { language == "tr" }
    /// Numbers, dates and sizes in the shown language's style.
    public static var locale: Locale { UILanguage.locale(language) }

    /// Localised string for an English key (English when the language has no translation yet).
    public static func string(_ english: String) -> String { table.text(english, language: language) }

    /// Localised format string with `%@` (sequential) or `%1$@` (positional) arguments. A plural key ("%@ rows")
    /// takes its form from the first argument, the count.
    public static func format(_ english: String, _ args: [String]) -> String {
        if table.has(english) && table.table("en")[english] == nil, let first = args.first {
            let count = Int(first.filter(\.isNumber)) ?? 2
            return fill(table.pluralForm(english, count: count, language: language), args)
        }
        return fill(string(english), args)
    }

    /// Substitutes `%@`, `%n$@` and `%%` in `template`.
    public static func fill(_ template: String, _ args: [String]) -> String {
        var out = ""
        var next = 0
        let chars = Array(template)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            guard c == "%", i + 1 < chars.count else { out.append(c); i += 1; continue }
            let n = chars[i + 1]
            if n == "@" {
                out += next < args.count ? args[next] : ""
                next += 1
                i += 2
            } else if n == "%" {
                out.append("%")
                i += 2
            } else if n.isNumber, i + 3 < chars.count, chars[i + 2] == "$", chars[i + 3] == "@",
                      let index = n.wholeNumberValue {
                out += index - 1 < args.count && index >= 1 ? args[index - 1] : ""
                i += 4
            } else {
                out.append(c)
                i += 1
            }
        }
        return out
    }
}

/// Short aliases used across DataKit.
@inline(__always) func L(_ english: String) -> String { DataL10n.string(english) }
@inline(__always) func LF(_ english: String, _ args: String...) -> String { DataL10n.format(english, args) }
