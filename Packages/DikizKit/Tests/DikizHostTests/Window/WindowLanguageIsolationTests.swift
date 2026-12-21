import AppKit
import Testing
@testable import DikizHost

/// Two window tests side by side, in two languages: each window keeps its own words while the other test turns the run
/// loop. The language is the task's own (`L10n.scoped`), but SwiftUI brings every open window up to date inside
/// whichever task turns the main run loop (`WindowTest.settle`), so a window left waiting for an update would be drawn
/// in the other test's language. `SpeaksTrait` takes the window turn (`WindowTurn`), so the second part starts only when
/// the first has finished.
///
/// The test plays both tests' parts, each through `SpeaksTrait` as their suites do; the suite itself has no language.
@MainActor @Suite struct WindowLanguageIsolationTests {
    /// What the two parts share: the English window while its test runs, and whether the Turkish part has finished.
    @MainActor final class Exchange {
        var english: SettingsWindowView?
        var englishDone = false
        var turkishDone = false
    }

    /// Every word the pane shows or reads out: its texts and its controls' names.
    static func words(_ view: SettingsWindowView) -> Set<String> {
        Set(view.textFramesForTesting().keys).union(WindowTest.paneControls(view).map(\.label)).filter { !$0.isEmpty }
    }

    /// The window's strings in `code` (`Str`, the app's strings files).
    static func strings(_ code: String) throws -> Set<String> {
        try Languages.speaking(code) { Set(Str.allCases.map { L10n.text($0) }) }
    }

    /// The English part opens its window and waits, as a test waits for a tool; meanwhile the Turkish part asks the
    /// English window for another section (an update that waits for the next turn of the run loop) and opens its own
    /// window, which turns the run loop. Afterwards each window has only its own language's words.
    @Test func twoWindowsInTwoLanguagesKeepTheirWords() async throws {
        let test = try #require(Test.current)
        let english = try Self.strings("en"), turkish = try Self.strings("tr")
        let onlyEnglish = english.subtracting(turkish), onlyTurkish = turkish.subtracting(english)
        let exchange = Exchange()

        async let englishPart: Void = SpeaksTrait.english.provideScope(for: test, testCase: nil) { @MainActor in
            defer { exchange.englishDone = true }
            let (view, window) = WindowTest.window(.general)
            defer { window.close() }
            exchange.english = view
            defer { exchange.english = nil }
            // Waits as a test waits for its tools: up to 2 s for the other part to finish.
            for _ in 0 ..< 80 where !exchange.turkishDone { try await Task.sleep(nanoseconds: 25_000_000) }
            WindowTest.settle(view)
            let words = Self.words(view)
            #expect(words.intersection(onlyEnglish).count >= 5, "the English window shows English: \(words.sorted())")
            #expect(words.intersection(onlyTurkish).isEmpty, "the English window shows Turkish words: \(words.intersection(onlyTurkish).sorted())")
        }
        async let turkishPart: Void = SpeaksTrait.turkish.provideScope(for: test, testCase: nil) { @MainActor in
            defer { exchange.turkishDone = true }
            // Side by side, the English window is open by now; one at a time, its test is over.
            for _ in 0 ..< 80 where exchange.english == nil && !exchange.englishDone { try await Task.sleep(nanoseconds: 25_000_000) }
            exchange.english?.show(.about)
            let (view, window) = WindowTest.window(.general)
            defer { window.close() }
            let words = Self.words(view)
            #expect(words.intersection(onlyTurkish).count >= 5, "the Turkish window shows Turkish: \(words.sorted())")
            #expect(words.intersection(onlyEnglish).isEmpty, "the Turkish window shows English words: \(words.intersection(onlyEnglish).sorted())")
        }
        _ = try await (englishPart, turkishPart)
    }
}
