import Core
import Foundation

/// User-visible strings of the code preview: English text as the key, the translations in
/// `Resources/l10n/<language>.strings` (`StringTable`, Core). The language follows the user's
/// preferred languages (`UILanguage`).
enum L10n {
    /// Tests pin a language ("en", "tr", any of `AppLanguages.all`); nil: the user's.
    nonisolated(unsafe) static var forcedLanguage: String?

    /// Old switch of the tests: true pins Turkish, false English.
    static var turkish: Bool {
        get { language == "tr" }
        set { forcedLanguage = newValue ? "tr" : "en" }
    }

    static let table = StringTable(module: "Highlight", bundle: .module)
    static var language: String { UILanguage.current(forced: forcedLanguage) }
    static var locale: Locale { UILanguage.locale(language) }

    static func t(_ key: String) -> String { table.text(key, language: language) }
    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: t(key), locale: locale, arguments: args) }

    static func lines(_ n: Int) -> String { count(n, false, "%@ lines") }
    static func showingFirst(_ shown: Int64, of total: Int64) -> String {
        f("Showing first %@ of %@", "\(mb(shown))", "\(mb(total))")
    }
    static func showingLast(_ shown: Int64, of total: Int64) -> String {
        f("Showing last %@ of %@", "\(mb(shown))", "\(mb(total))")
    }
    static var prettyPrinted: String { t("Pretty-printed (minified source)") }
    static var minified: String { t("minified") }
    static func wrapped(_ n: Int) -> String { count(n, false, "%@ long lines wrapped") }
    static var colouringVisibleOnly: String { t("Large file: colouring follows scrolling") }
    static var valuesHidden: String { t("Values hidden") }
    static var showValues: String { t("Show values") }
    static var hideValues: String { t("Hide values") }
    static var foldAll: String { t("Fold all") }
    static var unfoldAll: String { t("Unfold all") }
    static var foldHint: String { t("Click an arrow to fold or unfold a block. Option-click includes the blocks inside it.") }
    static func foldedLines(_ first: Int, _ last: Int) -> String { f("Lines %1$@ to %2$@", fmt(first), fmt(last)) }
    static func keys(_ n: Int) -> String { count(n, false, "%@ keys") }
    /// `partial`: only a part of the file was read, so there are more.
    static func records(_ n: Int, partial: Bool = false) -> String { count(n, partial, "%@ records") }
    static func showingRecords(_ n: Int) -> String { count(n, false, "Showing first %@ records") }
    static func checkedFirst(_ n: Int) -> String { f("first %@ checked", "\(fmt(n))") }
    static func invalid(_ n: Int) -> String { f("%@ invalid", "\(fmt(n))") }
    static func packages(_ n: Int, partial: Bool = false) -> String { count(n, partial, "%@ packages") }
    static func sources(_ n: Int, partial: Bool = false) -> String { count(n, partial, "%@ sources") }
    static func files(_ n: Int, partial: Bool = false) -> String { count(n, partial, "%@ files") }
    static func documents(_ n: Int) -> String { count(n, false, "%@ documents") }
    static func nodes(_ n: Int, partial: Bool = false) -> String { count(n, partial, "%@ nodes") }
    static func entries(_ n: Int, partial: Bool = false) -> String { count(n, partial, "%@ entries") }
    static func sections(_ n: Int, partial: Bool = false) -> String { count(n, partial, "%@ sections") }
    static func parameters(_ n: Int) -> String { count(n, false, "%@ parameters") }
    static var binaryTitle: String { t("Binary file") }
    static var binarySubtitle: String { t("Not shown as text.") }
    static var videoTitle: String { t("MPEG-2 transport stream") }
    static var videoSubtitle: String { t("Video file, not TypeScript. Open it in a video player.") }
    static var size: String { t("Size") }
    static var kind: String { t("Kind") }
    static var streams: String { t("Streams") }
    static var packets: String { t("Packets") }
    static var file: String { t("File") }
    static var summary: String { t("Summary") }
    static var outline: String { t("Outline") }
    static var sceneTree: String { t("Scene tree") }
    static var externalResources: String { t("External resources") }
    static var bibliography: String { t("Bibliography") }
    static var customizer: String { t("Customizer parameters") }
    static var sourcesTitle: String { t("Sources") }
    static var changedFiles: String { t("Changed files") }
    static var kinds: String { t("Resources") }
    static var connections: String { t("connections") }
    static var subResources: String { t("sub-resources") }
    static var noUID: String { t("no uid") }

    /// A plural key ("%@ lines") with the number in the language's digits; `partial` adds a "+" (more than counted).
    private static func count(_ n: Int, _ partial: Bool, _ key: String) -> String {
        let form = table.pluralForm(key, count: partial && n == 1 ? 2 : n, language: language)
        return String(format: form, locale: locale, fmt(n) + (partial ? "+" : ""))
    }

    static func fmt(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = locale
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func mb(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
