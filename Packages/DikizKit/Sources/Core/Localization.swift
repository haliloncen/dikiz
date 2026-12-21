import Foundation

/// The languages Dikiz speaks: the website's twenty (site/src/i18n/locales.mjs), as Apple's lproj codes, in the site's
/// order. English is the source language; every other language falls back to English, key by key.
///
/// The list lives here once: `scripts/gen-catalog` writes it into every Info.plist (`CFBundleLocalizations`), the host
/// app has an lproj folder per code, every module has a `Resources/l10n/<code>.strings` table per code, and
/// `LanguageListTests` keeps them equal.
public enum AppLanguages {
    public static let all: [String] = [
        "en", "tr", "id", "cs", "de", "es", "fr", "it", "nl", "pl", "pt-BR", "sv", "vi", "ru", "uk", "hi", "ko", "ja", "zh-Hans", "zh-Hant",
    ]
    /// A test-only language: English about 40 % longer with accented letters, every placeholder kept (`Pseudo`). Never
    /// chosen from the user's languages.
    public static let pseudo = "pseudo"
    /// The languages without English, the ones translators fill.
    public static var translated: [String] { all.filter { $0 != "en" } }
}

/// The language Dikiz's own words are shown in, for the host app's panes and every preview and thumbnail: the first of
/// the user's preferred languages Dikiz speaks (as `Bundle` matches them: "pt-PT" → pt-BR, "zh-HK" → zh-Hant, "fi" →
/// English), unless a test or a tool pins one.
///
/// Precedence: the task's language (`scoped`, tests that run languages side by side) → a module's own pin (`forced`
/// argument, the modules' old `forcedLanguage`/`languageOverride` switches) → the process-wide pin (`forced`) → the
/// user's languages.
public enum UILanguage {
    /// The language of the current task (`UILanguage.$scoped.withValue("de") { … }`); nil outside such a scope.
    @TaskLocal public static var scoped: String?
    /// Pins every module's language for the whole process (tools); nil: the user's languages.
    nonisolated(unsafe) public static var forced: String?

    /// The user's languages matched against `AppLanguages.all`, once per process.
    public static let preferred: String = resolve(Locale.preferredLanguages)

    /// The language now, with a module's own pin (nil: none).
    public static func current(forced moduleForced: String?) -> String {
        if let scoped { return normalise(scoped) }
        if let moduleForced { return normalise(moduleForced) }
        if let forced { return normalise(forced) }
        return preferred
    }

    /// The language now, without a module's pin.
    public static var current: String { current(forced: nil) }

    /// The first of `preferences` Dikiz speaks, as Bundle matches lproj folders; English when none is.
    public static func resolve(_ preferences: [String]) -> String {
        Bundle.preferredLocalizations(from: AppLanguages.all, forPreferences: preferences).first ?? "en"
    }

    /// A language code as a test or a tool writes it ("tr-TR", "en-GB", "pseudo") → one of `AppLanguages.all` or pseudo.
    public static func normalise(_ code: String) -> String {
        if code == AppLanguages.pseudo || AppLanguages.all.contains(code) { return code }
        return resolve([code])
    }

    /// The locale for numbers, sizes and dates shown in `language`: the language's own conventions (Turkish writes
    /// "1,5" and "%42"), not the Mac's region, so the words and the numbers agree. English keeps en_US, Turkish tr_TR
    /// (the formats the golden files were made with); the pseudo language counts as English.
    public static func locale(_ language: String) -> Locale {
        switch language {
        case "en", AppLanguages.pseudo: Locale(identifier: "en_US")
        case "tr": Locale(identifier: "tr_TR")
        case "pt-BR": Locale(identifier: "pt_BR")
        default: Locale(identifier: language)
        }
    }

    /// `Task.detached` that keeps the current task's language (`scoped`): a detached task does not inherit task-locals, so
    /// the words a preview makes off the main actor would otherwise ignore a test's language. Outside a scope it is
    /// `Task.detached`.
    @discardableResult
    public static func detached<T: Sendable>(priority: TaskPriority? = nil,
                                             operation: @escaping @Sendable () async throws -> T) -> Task<T, Error> {
        let language = scoped
        return Task.detached(priority: priority) { try await $scoped.withValue(language) { try await operation() } }
    }

    @discardableResult
    public static func detached<T: Sendable>(priority: TaskPriority? = nil,
                                             operation: @escaping @Sendable () async -> T) -> Task<T, Never> {
        let language = scoped
        return Task.detached(priority: priority) { await $scoped.withValue(language) { await operation() } }
    }

    /// Text upper-cased by the rules of `language` (Turkish "i" → "İ").
    public static func uppercased(_ text: String, language: String) -> String {
        text.uppercased(with: language == AppLanguages.pseudo ? Locale(identifier: "en_US") : locale(language))
    }
}

/// CLDR plural categories for whole numbers, for the twenty languages (https://cldr.unicode.org, plurals.xml).
public enum PluralCategory: String, CaseIterable, Sendable {
    case zero, one, two, few, many, other

    /// The category of `n` in `language`.
    public static func of(_ n: Int, language: String) -> PluralCategory {
        let a = n.magnitude
        let mod10 = a % 10, mod100 = a % 100
        switch language {
        case "ja", "ko", "zh-Hans", "zh-Hant", "id", "vi":
            return .other
        case "fr", "pt-BR":
            if a <= 1 { return .one }
            return a % 1_000_000 == 0 ? .many : .other
        case "es", "it":
            if a == 1 { return .one }
            return a != 0 && a % 1_000_000 == 0 ? .many : .other
        case "hi":
            return a <= 1 ? .one : .other
        case "cs":
            if a == 1 { return .one }
            return (2 ... 4).contains(a) ? .few : .other
        case "pl":
            if a == 1 { return .one }
            if (2 ... 4).contains(mod10) && !(12 ... 14).contains(mod100) { return .few }
            return .many
        case "ru", "uk":
            if mod10 == 1 && mod100 != 11 { return .one }
            if (2 ... 4).contains(mod10) && !(12 ... 14).contains(mod100) { return .few }
            return .many
        default:  // en, tr, de, nl, sv and the pseudo language
            return a == 1 ? .one : .other
        }
    }

    /// The categories a translator writes for `language` (whole numbers and, for Czech, Polish, Russian and Ukrainian,
    /// the `other` form CLDR keeps for fractions).
    public static func needed(by language: String) -> [PluralCategory] {
        switch language {
        case "ja", "ko", "zh-Hans", "zh-Hant", "id", "vi": [.other]
        case "fr", "pt-BR", "es", "it": [.one, .many, .other]
        case "cs", "pl", "ru", "uk": [.one, .few, .many, .other]
        default: [.one, .other]
        }
    }
}

/// The test-only pseudo language: English with accented letters and about 40 % longer ("Géñérál ~~"), every printf
/// placeholder (`%@`, `%d`, `%1$@`, `%.1f`, `%%`) kept. Room for the longest real languages (German and Russian run about
/// 30 % longer than English) is tested on every surface with it.
public enum Pseudo {
    public static let stretch: Double = 1.4

    public static func text(_ english: String) -> String {
        guard !english.isEmpty else { return english }
        var out = ""
        var letters = 0
        var i = english.startIndex
        while i < english.endIndex {
            if english[i] == "%", let end = placeholderEnd(english, from: i) {
                out += english[i ..< end]
                i = end
                continue
            }
            let c = english[i]
            if c.isLetter { letters += 1 }
            out.append(accents[c] ?? c)
            i = english.index(after: i)
        }
        // The settings window's pseudo language before the twenty (English, a space, tildes for the rest of 40 %): the
        // same widths, so its budgets hold; the accents add the marks' height.
        return out + " " + String(repeating: "~", count: max(1, Int((Double(english.count) * (stretch - 1)).rounded()) - 1))
    }

    /// The end of a printf placeholder that starts at `start` ("%", "%%", "%1$@", "%lld", "%.1f"); nil when it is none.
    static func placeholderEnd(_ s: String, from start: String.Index) -> String.Index? {
        var i = s.index(after: start)
        guard i < s.endIndex else { return nil }
        if s[i] == "%" { return s.index(after: i) }
        let allowed = Set("0123456789$.-+ #'lhqLztj")
        while i < s.endIndex, allowed.contains(s[i]) { i = s.index(after: i) }
        guard i < s.endIndex, Set("@dDiuUxXoOfFeEgGcCsSpaA").contains(s[i]) else { return nil }
        return s.index(after: i)
    }

    static let accents: [Character: Character] = [
        // l10n-scan: off (the pseudo language's accented letters)
        "a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "c": "ç", "n": "ñ", "y": "ý", "s": "š", "z": "ž",
        "A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "C": "Ç", "N": "Ñ", "Y": "Ý", "S": "Š", "Z": "Ž",
        // l10n-scan: on
    ]
}

/// One module's words in every language: `Resources/l10n/<code>.strings` in the module's resource bundle (old-style
/// strings files, English text as the key). `en.strings` lists every key the module uses with its English text, and
/// a plural key's forms as `"<key>##one"`, `"<key>##other"`; another language's file holds what is translated so far.
/// A key a language lacks shows in English. The tables are read once per language and kept.
///
/// SwiftPM copies the modules' `Resources` folders as they are (no lproj processing), so this works the same in the
/// appexes, the app, the tools and the tests, whatever languages the main bundle declares.
public final class StringTable: @unchecked Sendable {
    public let module: String
    public let directory: URL?
    private let lock = NSLock()
    private var tables: [String: [String: String]] = [:]

    /// The module's tables in `bundle` (its `Bundle.module`).
    public convenience init(module: String, bundle: Bundle) {
        self.init(module: module, directory: bundle.url(forResource: "Resources/l10n", withExtension: nil))
    }

    public init(module: String, directory: URL?) {
        self.module = module
        self.directory = directory
    }

    /// The pairs of one language's file; empty when the file is missing or cannot be read.
    public func table(_ language: String) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = tables[language] { return cached }
        var read: [String: String] = [:]
        if let url = directory?.appendingPathComponent("\(language).strings"), let data = try? Data(contentsOf: url) {
            read = StringTable.parse(data) ?? [:]
        }
        tables[language] = read
        return read
    }

    /// An old-style strings file (or a property list of strings) → its pairs; nil when it is neither.
    public static func parse(_ data: Data) -> [String: String]? {
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x09 || $0 == 0x0D }) { return [:] }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String]
    }

    /// The English text of `key` (the key itself when `en.strings` does not list it). A plural key read as a plain one
    /// gives its `other` form.
    public func english(_ key: String) -> String {
        let en = table("en")
        return en[key] ?? en["\(key)##other"] ?? key
    }

    /// `key` in `language`: its translation, else English. The pseudo language stretches the English. A plural key read
    /// as a plain one gives its `other` form.
    public func text(_ key: String, language: String) -> String {
        if language == AppLanguages.pseudo { return Pseudo.text(english(key)) }
        if language != "en" {
            let own = table(language)
            if let value = own[key] ?? own["\(key)##other"], !value.isEmpty { return value }
        }
        return english(key)
    }

    /// The form of a plural key for `count` in `language`, not yet formatted: the language's own category, else its
    /// `other`, else English.
    public func pluralForm(_ key: String, count: Int, language: String) -> String {
        if language != "en" && language != AppLanguages.pseudo {
            let own = table(language)
            let category = PluralCategory.of(count, language: language)
            for k in ["\(key)##\(category.rawValue)", "\(key)##other"] {
                if let v = own[k], !v.isEmpty { return v }
            }
        }
        let en = table("en")
        let english = en["\(key)##\(PluralCategory.of(count, language: "en").rawValue)"] ?? en["\(key)##other"] ?? key
        return language == AppLanguages.pseudo ? Pseudo.text(english) : english
    }

    /// Whether `en.strings` has `key` (a plain key or a plural one).
    public func has(_ key: String) -> Bool {
        let en = table("en")
        return en[key] != nil || en["\(key)##other"] != nil
    }
}
