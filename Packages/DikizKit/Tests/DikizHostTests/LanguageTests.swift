import Core
import Foundation
import Testing
@testable import DikizHost

/// Where Dikiz's words live, read from the source tree: the host app's `App/Sources/<code>.lproj/Localizable.strings`
/// (keys: `Str`'s case names) and every module's `Sources/<Module>/Resources/l10n/<code>.strings` (keys: the English
/// text; plural keys as `"<key>##<category>"`).
enum StringFiles {
    static let modulesDir = SourceTree.packageRoot.appendingPathComponent("Sources")

    /// The modules that have tables.
    static var modules: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: modulesDir.path)) ?? []
        return names.filter { FileManager.default.fileExists(atPath: tablesDir($0).path) }.sorted()
    }

    static func tablesDir(_ module: String) -> URL { modulesDir.appendingPathComponent("\(module)/Resources/l10n") }

    static func read(_ url: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return StringTable.parse(data)
    }

    static func module(_ module: String, _ code: String) -> [String: String]? {
        read(tablesDir(module).appendingPathComponent("\(code).strings"))
    }

    static func host(_ code: String) -> [String: String]? {
        read(SourceTree.appSources.appendingPathComponent("\(code).lproj/Localizable.strings"))
    }

    /// printf placeholders of a text, in order of their argument (`%1$@` and `%@` both count as one `@`).
    static func placeholders(_ s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?[-+ #0']*\d*(?:\.\d+)?(?:l|ll|h|q|z|t|j|L)?([@dDiuUxXoOfFeEgGcCsSpaA])"#)
        var positional: [(Int, String)] = []
        var next = 1
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            var index = next
            if let r = Range(m.range(at: 1), in: s), let n = Int(s[r]) { index = n } else { next += 1 }
            var kind = String(s[Range(m.range(at: 2), in: s)!])
            if "dDiuUxXoOc".contains(kind) { kind = "d" }
            if "fFeEgGaA".contains(kind) { kind = "f" }
            positional.append((index, kind))
        }
        return positional.sorted { $0.0 < $1.0 }.map { "\($0.0):\($0.1)" }
    }

    /// The keys a language must have for one module: the plain English keys, and for each plural key the categories
    /// the language uses (`PluralCategory.needed`).
    static func wanted(module: String, language code: String) -> [String] {
        let english = self.module(module, "en") ?? [:]
        var keys = Set<String>()
        for key in english.keys {
            if let r = key.range(of: "##") {
                let base = String(key[..<r.lowerBound])
                for category in PluralCategory.needed(by: code) { keys.insert("\(base)##\(category.rawValue)") }
            } else {
                keys.insert(key)
            }
        }
        return keys.sorted()
    }

    /// What a language has not translated yet: host strings and module keys without a value.
    static func untranslated(_ code: String) -> (host: [String], modules: [String: [String]], total: Int) {
        let host = Languages.untranslated(code)
        var modules: [String: [String]] = [:]
        var total = Str.allCases.count
        for module in Self.modules {
            let have = self.module(module, code) ?? [:]
            let wanted = self.wanted(module: module, language: code)
            total += wanted.count
            let missing = wanted.filter { (have[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            if !missing.isEmpty { modules[module] = missing }
        }
        return (host, modules, total)
    }

    /// "de: 2,104 of 2,301 strings not translated (host 352; MediaKit 146, …)", for a test's message.
    static func untranslatedNote(_ code: String) -> (count: Int, note: String) {
        let (host, modules, total) = untranslated(code)
        let count = host.count + modules.values.map(\.count).reduce(0, +)
        let parts = (host.isEmpty ? [] : ["host \(host.count)"]) + modules.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.count)" }
        return (count, "\(code): \(count) of \(total) strings not translated (\(parts.joined(separator: ", "))); fill them with scripts/l10n-merge.py")
    }
}

/// The language list is one: the website's twenty languages = `AppLanguages.all` = the host app's lproj folders = every
/// module's tables = `CFBundleLocalizations` of the app and every extension. And every file that exists is well formed.
@Suite struct LanguageListTests {
    /// site/src/i18n/locales.mjs's `ownNames`, in its order, as Apple's codes.
    @Test func theAppSpeaksTheSitesLanguages() throws {
        let url = SourceTree.repoRoot.appendingPathComponent("site/src/i18n/locales.mjs")
        let source = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(source.range(of: "const ownNames = {"))
        let end = try #require(source.range(of: "};", range: start.upperBound ..< source.endIndex))
        let block = String(source[start.upperBound ..< end.lowerBound])
        let re = try NSRegularExpression(pattern: #"(?:'([a-z-]+)'|\b([a-z]{2}))\s*:"#)
        let codes = re.matches(in: block, range: NSRange(block.startIndex..., in: block)).map { m -> String in
            let r = Range(m.range(at: 1), in: block) ?? Range(m.range(at: 2), in: block)!
            return String(block[r])
        }
        let apple = codes.map { code -> String in
            switch code {
            case "pt-br": "pt-BR"
            case "zh-hans": "zh-Hans"
            case "zh-hant": "zh-Hant"
            default: code
            }
        }
        #expect(apple == AppLanguages.all)
    }

    @Test func theHostAppHasAFolderPerLanguage() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: SourceTree.appSources.path)
        let folders = names.filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }
        #expect(Set(folders) == Set(AppLanguages.all))
        for code in AppLanguages.all {
            #expect(StringFiles.host(code) != nil, "App/Sources/\(code).lproj/Localizable.strings is missing or malformed")
        }
    }

    @Test func everyModuleHasATablePerLanguage() throws {
        let modules = StringFiles.modules
        #expect(modules.count >= 12, "\(modules)")
        for module in modules {
            let files = try FileManager.default.contentsOfDirectory(atPath: StringFiles.tablesDir(module).path).filter { !$0.hasPrefix(".") }
            #expect(Set(files) == Set(AppLanguages.all.map { "\($0).strings" }), "\(module): \(files.sorted())")
            for code in AppLanguages.all {
                #expect(StringFiles.module(module, code) != nil, "\(module)/\(code).strings is malformed")
            }
            let english = try #require(StringFiles.module(module, "en"))
            #expect(!english.isEmpty, "\(module): en.strings is empty")
            for (key, value) in english where key.contains("##") {
                let category = String(key[key.range(of: "##")!.upperBound...])
                #expect(["one", "other"].contains(category), "\(module): \(key) (English has one and other)")
                #expect(!value.isEmpty, "\(module): \(key)")
            }
        }
    }

    /// Every Info.plist scripts/gen-catalog writes lists the twenty languages: without them AppKit's own words in an
    /// extension, and a module's table chosen by the main bundle's languages, stay English.
    @Test func everyInfoPlistListsTheLanguages() throws {
        let dir = SourceTree.repoRoot.appendingPathComponent("Generated/Info")
        let names = try #require(try? FileManager.default.contentsOfDirectory(atPath: dir.path), "run scripts/gen-catalog first").filter { $0.hasSuffix(".plist") }
        #expect(names.count >= 17, "\(names)")
        for name in names {
            let data = try Data(contentsOf: dir.appendingPathComponent(name))
            let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], "\(name)")
            #expect(plist["CFBundleLocalizations"] as? [String] == AppLanguages.all, "\(name)")
        }
        let template = try String(contentsOf: SourceTree.repoRoot.appendingPathComponent("App/Info.plist"), encoding: .utf8)
        #expect(!template.contains("<key>CFBundleLocalizations</key>"), "the list is injected, not kept in the template")
    }

    /// What is translated says the same as English: the same placeholders (by argument and kind), no key English does
    /// not have, plural forms only of the categories the language uses.
    @Test(arguments: AppLanguages.translated) func translationsAreWellFormed(language code: String) throws {
        var problems: [String] = []
        let hostKeys = Set(Str.allCases.map(\.key))
        let english = Dictionary(uniqueKeysWithValues: Str.allCases.map { ($0.key, $0.rawValue) })
        for (key, value) in StringFiles.host(code) ?? [:] where !value.isEmpty {
            guard hostKeys.contains(key) else { problems.append("host: \(key) is not a key of Str"); continue }
            if StringFiles.placeholders(value) != StringFiles.placeholders(english[key]!) { problems.append("host: \(key) placeholders \(value)") }
        }
        let categories = Set(PluralCategory.needed(by: code).map(\.rawValue))
        for module in StringFiles.modules {
            let en = StringFiles.module(module, "en") ?? [:]
            for (key, value) in StringFiles.module(module, code) ?? [:] where !value.isEmpty {
                if let r = key.range(of: "##") {
                    let base = String(key[..<r.lowerBound]), category = String(key[r.upperBound...])
                    guard en["\(base)##other"] != nil else { problems.append("\(module): \(key) is not a plural key of en.strings"); continue }
                    if !categories.contains(category) { problems.append("\(module): \(key): \(code) has no \(category) form") }
                    // A form may leave the number out ("one file" for 1), never use other arguments.
                    let wanted = StringFiles.placeholders(en["\(base)##other"]!), got = StringFiles.placeholders(value)
                    if !(got == wanted || (Set(got).isSubset(of: Set(wanted)) && category != "other")) {
                        problems.append("\(module): \(key) placeholders \(value)")
                    }
                } else {
                    guard let source = en[key] else { problems.append("\(module): \(key) is not in en.strings"); continue }
                    if StringFiles.placeholders(value) != StringFiles.placeholders(source) { problems.append("\(module): \(key) placeholders \(value)") }
                }
            }
        }
        #expect(problems.isEmpty, "\(code): \(problems.count) problems: \(problems.prefix(12).joined(separator: " | "))")
    }
}

/// Every language has every string: the host app's and every module's (the plural forms its grammar uses). Until the
/// translators' files are merged (scripts/l10n-merge.py), this fails for each language not yet done, with the count.
@Suite struct TranslationCoverageTests {
    @Test(arguments: AppLanguages.translated) func everyStringIsTranslated(language code: String) {
        let (count, note) = StringFiles.untranslatedNote(code)
        #expect(count == 0, "\(note)")
    }
}

/// scripts/l10n-scan.py --check: no user-facing literal outside the string tables (Turkish letters, UI places, text not
/// reviewed), and every lookup's key in its module's en.strings.
@Suite struct LiteralScanTests {
    static func scan(root: URL) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", SourceTree.repoRoot.appendingPathComponent("scripts/l10n-scan.py").path, "--root", root.path, "--check"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    @Test func noLiteralOutsideTheTables() throws {
        let (status, output) = try Self.scan(root: SourceTree.repoRoot)
        #expect(status == 0, "\(output.suffix(4_000))")
        #expect(output.contains("l10n scan: OK"), "\(output.suffix(400))")
    }

    /// The gate bites: a label in a view, Turkish in code and a lookup without its key each fail it.
    @Test func theScanCatchesNewWords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-l10n-scan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let module = root.appendingPathComponent("Packages/DikizKit/Sources/Sample")
        try FileManager.default.createDirectory(at: module.appendingPathComponent("Resources/l10n"), withIntermediateDirectories: true)
        try #"/* Sample */ "Size" = "Size";"#.write(to: module.appendingPathComponent("Resources/l10n/en.strings"), atomically: true, encoding: .utf8)
        let cases = [
            ("ui", #"import SwiftUI\nstruct V: View { var body: some View { Text("Open the file") } }"#),
            ("tr", #"let title = "Dosyayı aç""#),
            ("key", #"enum L10n { static func t(_ k: String) -> String { k } }\nlet s = L10n.t("Colour depth")"#),
        ]
        for (reason, code) in cases {
            try code.replacingOccurrences(of: #"\n"#, with: "\n").write(to: module.appendingPathComponent("Sample.swift"), atomically: true, encoding: .utf8)
            let (status, output) = try Self.scan(root: root)
            #expect(status == 1, "\(reason): \(output)")
            #expect(output.contains("FAILED"), "\(reason): \(output)")
        }
        try #"enum L10n { static func t(_ k: String) -> String { k } }\nlet s = L10n.t("Size")"#.replacingOccurrences(of: #"\n"#, with: "\n")
            .write(to: module.appendingPathComponent("Sample.swift"), atomically: true, encoding: .utf8)
        let (status, output) = try Self.scan(root: root)
        #expect(status == 0, "\(output)")
    }
}
