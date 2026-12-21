// The idea is Zembil 1.0.0's (https://github.com/haliloncen/zembil, tag v1.0.0): preview/Tests/SettingsKitTests,
// "<section>FitsTheFirstSize(language:)" for every shipped language and the pseudo one. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: one sweep over Dikiz's sections at the first size and the least, with generic checks (the column,
// overlaps, whole words) instead of per-section budgets; a language not yet translated fails first, with its count.
import AppKit
import Core
import Testing
@testable import DikizHost

/// Every section of the settings window in every language (the twenty and the pseudo one), at the size it opens at
/// (820 × 600) and the least (660 × 460): every control and every text inside the pane's column and under the title strip,
/// no two controls on top of each other, no text over a control, no word wider than its text (a cut word), and no label
/// (a button's or a switch's title, a caption: `fitsWhole`) that ends in "…" because its words do not fit. A language
/// that is not translated yet is not measured: it fails with the count of its missing strings, since English in its
/// place would pass for it.
@MainActor @Suite(.english) struct SettingsLanguageFitTests {
    static let sizes = [SettingsWindowMetrics.defaultSize, SettingsWindowMetrics.minimumSize]

    @Test(arguments: Languages.all) func everySectionFits(language code: String) throws {
        if code != AppLanguages.pseudo {
            let (count, note) = StringFiles.untranslatedNote(code)
            #expect(count == 0, "not measured: \(note)")
            if count > 0 { return }
        }
        var measured: [String] = []
        try Languages.speaking(code) {
            for section in SettingsWindowSection.allCases {
                for size in Self.sizes {
                    let (view, window) = WindowTest.window(section, size: size)
                    defer { window.close() }
                    let note = "\(code) \(section) at \(Int(size.width))×\(Int(size.height))"
                    let count = Self.expectFits(view, section: section, size: size, note)
                    measured.append("\(section) \(Int(size.width)) \(count)")
                }
            }
        }
        #expect(measured.count == SettingsWindowSection.allCases.count * Self.sizes.count, "\(measured)")
    }

    /// The checks for one section at one size; the number of controls and texts measured.
    static func expectFits(_ view: SettingsWindowView, section: SettingsWindowSection, size: CGSize, _ note: String) -> Int {
        let left = SettingsWindowMetrics.columnLeft(window: size.width, section: section)
        let column = SettingsWindowMetrics.contentWidth(window: size.width, section: section)
        let right = left + column
        let controls = WindowTest.paneControls(view)
        for (label, frame) in controls {
            #expect(frame.minX >= left - 1 && frame.maxX <= right + 1, "\(note): \(label) \(frame) in \(left)…\(right)")
            #expect(frame.minY >= SettingsWindowMetrics.titleBar - 0.5, "\(note): \(label) \(frame) under the title strip")
            #expect(frame.width > 0 && frame.height > 0, "\(note): \(label) \(frame)")
        }
        for (i, a) in controls.enumerated() {
            for b in controls[(i + 1)...] {
                let common = a.frame.intersection(b.frame)
                if a.frame.contains(b.frame) || b.frame.contains(a.frame) { continue } // a control inside its group
                #expect(common.isNull || common.width * common.height <= 1, "\(note): \(a.label) \(a.frame) on \(b.label) \(b.frame)")
            }
        }
        let texts = view.textFramesForTesting().filter { $0.key != section.title && !isLayoutKey($0.key) }
        for (words, frame) in texts {
            let shown = String(words.prefix(40))
            #expect(frame.minX >= left - 0.5 && frame.maxX <= right + 0.5, "\(note): \"\(shown)\" \(frame) in \(left)…\(right)")
            #expect(frame.minY >= SettingsWindowMetrics.titleBar - 0.5, "\(note): \"\(shown)\" \(frame) under the title strip")
            for (label, control) in controls where !control.contains(frame) {
                let common = frame.intersection(control)
                #expect(common.isNull || common.width * common.height <= 1, "\(note): \"\(shown)\" \(frame) over \(label) \(control)")
            }
            // The smallest size the panes write in (11 pt): a word wider than its text even there is cut.
            for word in words.split(whereSeparator: \.isWhitespace) where !word.isEmpty && !word.allSatisfy({ $0 == "~" }) { // not the pseudo padding
                let wide = WindowTest.measure(String(word), 11)
                #expect(wide <= frame.width + 0.5, "\(note): \"\(word)\" is \(wide) pt in a \(frame.width) pt text")
            }
        }
        let titles = view.titleFitsForTesting()
        for (words, fit) in titles {
            #expect(fit.frame.minX >= left - 0.5 && fit.frame.maxX <= right + 0.5, "\(note): \"\(words)\" \(fit.frame) in \(left)…\(right)")
            let needed = linesNeeded(words, fit)
            #expect(needed <= fit.lines, "\(note): \"\(words)\" needs \(needed) line(s) of \(fit.frame.width) pt even at \(Int(fit.minimumScale * 100))% of \(fit.size) pt, has \(fit.lines): it ends in \"…\"")
        }
        #expect(controls.count + texts.count > 0, "\(note): nothing measured")
        return controls.count + texts.count + titles.count
    }

    /// How many lines a label's words take in its frame's width, set as small as SwiftUI may make them
    /// (`size` × `minimumScale`); more than `lines` means SwiftUI cuts them with "…". Half a point of slack for rounding.
    static func linesNeeded(_ words: String, _ fit: TitleFit) -> Int {
        let font = NSFont.systemFont(ofSize: fit.size * fit.minimumScale, weight: fit.weight)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        if fit.lines == 1 {
            return ceil((words as NSString).size(withAttributes: attributes).width) <= ceil(fit.frame.width) + 0.5 ? 1 : 2
        }
        let box = (words as NSString).boundingRect(with: CGSize(width: fit.frame.width + 0.5, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin], attributes: attributes)
        return max(1, Int((box.height / NSLayoutManager().defaultLineHeight(for: font)).rounded()))
    }

    /// Frames the panes record by a key, not by their words (Try a File's stage and thumbnails).
    static func isLayoutKey(_ key: String) -> Bool {
        key == TryFileSection.stageKey || key == TryFileSection.thumbnailsKey
    }
}
