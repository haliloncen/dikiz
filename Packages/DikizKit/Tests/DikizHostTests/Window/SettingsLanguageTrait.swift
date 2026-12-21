// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsLanguageTrait.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: Dikiz's strings (App/Sources/<code>.lproj for the window, the modules' Resources/l10n tables for
// the previews) and the pseudo language of Core's `Pseudo`, through `L10n.scoped` (a task-local bundle) and
// `UILanguage.scoped` (a task-local language) instead of LocaleKit's LanguageScope; the window turn (`WindowTurn`): one
// window test at a time.
import Core
import Foundation
import Testing
@testable import DikizHost

/// Runs a test, or every test of a suite, with the window's words in one language: one of the twenty from the app's
/// strings files, or the pseudo language (English made about 40 % longer, placeholders kept) for room. The bundle and the
/// modules' language are the task's own (`L10n.scoped`, `UILanguage.scoped`), but that alone does not keep suites apart:
/// SwiftUI updates every open window inside the task that turns the run loop (`WindowTest.settle`), so a window would
/// take the language of whichever test turned it. So the trait also takes the window turn (`WindowTurn`): the tests that
/// speak a language run one at a time, each test and each argument, and no other test's window is open while one turns
/// the run loop.
struct SpeaksTrait: TestTrait, SuiteTrait, TestScoping {
    let code: String

    var isRecursive: Bool { true }

    func provideScope(for _: Test, testCase _: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        let bundle = try #require(Languages.bundle(code), "no \(code) strings")
        try await WindowTurn.take {
            try await L10n.$scoped.withValue(bundle) {
                try await UILanguage.$scoped.withValue(code) { try await function() }
            }
        }
    }
}

extension Trait where Self == SpeaksTrait {
    static var turkish: Self { SpeaksTrait(code: "tr") }
    static var english: Self { SpeaksTrait(code: "en") }
    static var pseudo: Self { SpeaksTrait(code: "pseudo") }
}

/// The window's languages for the tests: the twenty Dikiz ships (`AppLanguages.all`) and pseudo.
enum Languages {
    static let shipped = AppLanguages.all
    static let all = AppLanguages.all + [AppLanguages.pseudo]

    static func bundle(_ code: String) -> Bundle? {
        code == AppLanguages.pseudo ? pseudo : Bundle(url: SourceTree.appSources.appendingPathComponent("\(code).lproj"))
    }

    /// Runs `body` in a language (`L10n.scoped` for the window, `UILanguage.scoped` for the previews).
    static func speaking<T>(_ code: String, _ body: () throws -> T) throws -> T {
        let bundle = try #require(Self.bundle(code), "no \(code) strings")
        return try L10n.$scoped.withValue(bundle) { try UILanguage.$scoped.withValue(code) { try body() } }
    }

    /// The host strings `code` has not translated yet (keys of `Str` without a value in its lproj).
    static func untranslated(_ code: String) -> [String] {
        guard code != "en", code != AppLanguages.pseudo else { return [] }
        let url = SourceTree.appSources.appendingPathComponent("\(code).lproj/Localizable.strings")
        let table = (try? Data(contentsOf: url)).flatMap(StringTable.parse) ?? [:]
        return Str.allCases.map(\.key).filter { (table[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// English made about 40 % longer, every placeholder kept (`Pseudo`, Core): a temporary `pseudo.lproj`, made once.
    static let pseudo: Bundle? = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-pseudo-\(UUID().uuidString)/pseudo.lproj")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lines = Str.allCases.map { s -> String in
            let escaped = Pseudo.text(s.rawValue).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(s.key)\" = \"\(escaped)\";"
        }
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        return Bundle(url: dir)
    }()
}
