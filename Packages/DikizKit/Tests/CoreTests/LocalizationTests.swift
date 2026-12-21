import XCTest
@testable import Core

/// The shared language runtime: the twenty languages, how the user's languages are matched, CLDR plural forms, the
/// pseudo language and the string tables.
final class LocalizationTests: XCTestCase {
    func testTheTwentyLanguages() {
        XCTAssertEqual(AppLanguages.all.count, 20)
        XCTAssertEqual(Set(AppLanguages.all).count, 20)
        XCTAssertEqual(AppLanguages.all.first, "en")
        XCTAssertEqual(AppLanguages.translated.count, 19)
        XCTAssertFalse(AppLanguages.all.contains(AppLanguages.pseudo))
    }

    func testTheUsersLanguagesAreMatchedLikeBundleDoes() {
        XCTAssertEqual(UILanguage.resolve(["tr-TR"]), "tr")
        XCTAssertEqual(UILanguage.resolve(["de-AT", "en"]), "de")
        XCTAssertEqual(UILanguage.resolve(["pt-PT"]), "pt-BR")
        XCTAssertEqual(UILanguage.resolve(["zh-HK"]), "zh-Hant")
        XCTAssertEqual(UILanguage.resolve(["zh-Hans-CN"]), "zh-Hans")
        XCTAssertEqual(UILanguage.resolve(["fi"]), "en")
        XCTAssertEqual(UILanguage.resolve(["fi", "sv"]), "sv")
        XCTAssertEqual(UILanguage.resolve([]), "en")
        XCTAssertEqual(UILanguage.normalise("pseudo"), "pseudo")
        XCTAssertEqual(UILanguage.normalise("en-GB"), "en")
        XCTAssertEqual(UILanguage.normalise("ja"), "ja")
    }

    func testTheLanguageOfATaskWinsOverEveryPin() async {
        XCTAssertEqual(UILanguage.current(forced: "tr"), "tr")
        UILanguage.$scoped.withValue("de") {
            XCTAssertEqual(UILanguage.current(forced: "tr"), "de")
            XCTAssertEqual(UILanguage.current, "de")
        }
        // A detached task keeps the language of the task that started it.
        let inside = await UILanguage.$scoped.withValue("ja") { await UILanguage.detached { UILanguage.current }.value }
        XCTAssertEqual(inside, "ja")
    }

    func testPluralCategories() {
        func forms(_ language: String, _ numbers: [Int]) -> [String] { numbers.map { PluralCategory.of($0, language: language).rawValue } }
        XCTAssertEqual(forms("en", [0, 1, 2, 11]), ["other", "one", "other", "other"])
        XCTAssertEqual(forms("tr", [0, 1, 2]), ["other", "one", "other"])
        XCTAssertEqual(forms("fr", [0, 1, 2, 1_000_000]), ["one", "one", "other", "many"])
        XCTAssertEqual(forms("pt-BR", [0, 1, 2]), ["one", "one", "other"])
        XCTAssertEqual(forms("es", [0, 1, 2, 2_000_000]), ["other", "one", "other", "many"])
        XCTAssertEqual(forms("cs", [1, 2, 4, 5, 22]), ["one", "few", "few", "other", "other"])
        XCTAssertEqual(forms("pl", [1, 2, 5, 12, 22, 25, 101]), ["one", "few", "many", "many", "few", "many", "many"])
        XCTAssertEqual(forms("ru", [1, 2, 5, 11, 21, 22, 111]), ["one", "few", "many", "many", "one", "few", "many"])
        XCTAssertEqual(forms("uk", [1, 3, 7, 31]), ["one", "few", "many", "one"])
        XCTAssertEqual(forms("hi", [0, 1, 2]), ["one", "one", "other"])
        for language in ["ja", "ko", "zh-Hans", "zh-Hant", "id", "vi"] { XCTAssertEqual(forms(language, [0, 1, 2]), ["other", "other", "other"]) }
        // Every category a language uses for some number is one its translators are asked for.
        for language in AppLanguages.all {
            let needed = Set(PluralCategory.needed(by: language))
            XCTAssertTrue(needed.contains(.other), language)
            for n in [0, 1, 2, 3, 5, 11, 12, 21, 22, 25, 101, 1_000_000] {
                XCTAssertTrue(needed.contains(PluralCategory.of(n, language: language)), "\(language) \(n)")
            }
        }
    }

    func testThePseudoLanguageIsLongerAndKeepsItsPlaceholders() {
        for english in ["General", "Show %@ of %d items", "%1$@ in %2$@", "Size: %.1f MB (%%)", "Open the file in another app"] {
            let pseudo = Pseudo.text(english)
            XCTAssertGreaterThanOrEqual(Double(pseudo.count), Double(english.count) * 1.3, pseudo)
            XCTAssertTrue(pseudo.hasSuffix("~") && pseudo != english, pseudo)
            func placeholders(_ s: String) -> [String] {
                let re = try! NSRegularExpression(pattern: #"%(?:\d+\$)?[-+ #0']*\d*(?:\.\d+)?(?:l|ll|h|q|z|t|j|L)?[@dDiuUxXoOfFeEgGcCsSpaA%]"#)
                return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }
            }
            XCTAssertEqual(placeholders(pseudo), placeholders(english), pseudo)
        }
        XCTAssertEqual(Pseudo.text(""), "")
        XCTAssertEqual(UILanguage.locale(AppLanguages.pseudo).identifier, "en_US")
    }

    func testTablesFallBackToEnglishKeyByKey() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-l10n-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"""
        /* source */
        "Size" = "Size";
        "Tracks [section]" = "Tracks";
        "%d files##one" = "%d file";
        "%d files##other" = "%d files";
        "say \"hi\"" = "say \"hi\"\n";
        """#.write(to: dir.appendingPathComponent("en.strings"), atomically: true, encoding: .utf8)
        try #"""
        "Size" = "Boyut";
        "%d files##one" = "%d dosya";
        "%d files##other" = "%d dosya";
        """#.write(to: dir.appendingPathComponent("tr.strings"), atomically: true, encoding: .utf8)
        try #"""
        "%d files##one" = "%d soubor";
        "%d files##few" = "%d soubory";
        "%d files##other" = "%d souborů";
        "Size" = "";
        """#.write(to: dir.appendingPathComponent("cs.strings"), atomically: true, encoding: .utf8)
        let table = StringTable(module: "Test", directory: dir)
        XCTAssertEqual(table.text("Size", language: "tr"), "Boyut")
        XCTAssertEqual(table.text("Size", language: "cs"), "Size", "an empty translation shows English")
        XCTAssertEqual(table.text("Size", language: "de"), "Size", "a language without a table shows English")
        XCTAssertEqual(table.text("Tracks [section]", language: "tr"), "Tracks")
        XCTAssertEqual(table.text("Unknown", language: "tr"), "Unknown")
        XCTAssertEqual(table.text("say \"hi\"", language: "en"), "say \"hi\"\n")
        XCTAssertEqual(table.text("%d files", language: "en"), "%d files", "a plural key read plainly is its other form")
        XCTAssertEqual(table.pluralForm("%d files", count: 1, language: "en"), "%d file")
        XCTAssertEqual(table.pluralForm("%d files", count: 3, language: "tr"), "%d dosya")
        XCTAssertEqual(table.pluralForm("%d files", count: 3, language: "cs"), "%d soubory")
        XCTAssertEqual(table.pluralForm("%d files", count: 7, language: "cs"), "%d souborů")
        XCTAssertEqual(table.pluralForm("%d files", count: 1, language: "de"), "%d file")
        XCTAssertTrue(table.has("Size"))
        XCTAssertTrue(table.has("%d files"))
        XCTAssertFalse(table.has("Unknown"))
        XCTAssertEqual(table.text("Size", language: "pseudo"), "Šížé ~")
    }
}
