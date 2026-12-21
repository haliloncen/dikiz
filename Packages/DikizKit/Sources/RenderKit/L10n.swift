import Core
import Foundation

/// User-visible strings of RenderKit (the Dikiz bar, `PreviewFooter`): English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's preferred languages
/// (`UILanguage`); tests pin one. The kit's other views take their words from the calling module.
enum L10n {
    /// Tests set this to one of `AppLanguages.all`; nil = the user's languages.
    nonisolated(unsafe) static var forcedLanguage: String?

    static let table = StringTable(module: "RenderKit", bundle: .module)
    static var language: String { UILanguage.current(forced: forcedLanguage) }

    static func t(_ en: String) -> String { table.text(en, language: language) }

    static func f(_ en: String, _ args: CVarArg...) -> String {
        String(format: t(en), locale: UILanguage.locale(language), arguments: args)
    }

    /// Locale of numbers: matches the language of our own strings. English keeps the Mac's region (its decimal comma or
    /// point) but not the region's language: the words of a size ("331 bytes") are English as the rest of the bar,
    /// also on a Mac whose region is Turkey or Germany.
    static var locale: Locale { language == "en" ? english(in: .current) : UILanguage.locale(language) }

    /// `base` with English as its language and its region kept.
    static func english(in base: Locale) -> Locale {
        var components = Locale.Components(locale: base)
        components.languageComponents = Locale.Language.Components(languageCode: .english, region: base.region)
        return Locale(components: components)
    }

    /// "1.2 MB" in the UI language: Finder's decimal file sizes (`ByteCountFormatter`'s file style, which has no
    /// locale of its own), with Finder's capital "KB".
    static func bytes(_ n: Int64, locale: Locale = L10n.locale) -> String {
        n.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale)).replacingOccurrences(of: "kB", with: "KB")
    }
}
