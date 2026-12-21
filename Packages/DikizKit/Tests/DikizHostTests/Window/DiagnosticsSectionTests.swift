import AppKit
import Testing
@testable import DikizHost

/// Diagnostics in the settings window: the rows drawn by Dikiz stand in the column at
/// every width, with Preview and Thumbnails side by side from a 520 pt column, and the search field takes Return, Escape,
/// Tab and ⌘F. Diagnostics scans nothing of this Mac: no extension is installed, Dikiz is assumed to be.
@MainActor @Suite(.english) struct DiagnosticsSectionTests {
    /// No installed extension (no pluginkit run): the report predicts what Dikiz would answer once installed.
    static let noExtensions: @Sendable () -> ExtensionInventory = {
        ExtensionInventory.build(pluginKitOutput: "", extensionKitAppexes: []) { _ in nil }
    }

    /// Models whose report is built before the window is made, so that every window measures the same page.
    static func reported() async -> SettingsWindowModels {
        let models = SettingsWindowModels.inMemory(diagnostics: noExtensions)
        await models.diagnostics.scan(settings: models.store.settings)
        return models
    }

    /// The twin of the old window's table test: every row the page shows, and its two cells, inside the column, clear of a
    /// legacy scroller, at the least width, the first one and a wide one, in every language; the cells side by side from a
    /// 520 pt column, one under the other below it.
    @Test(arguments: Languages.all) func diagnosticsRowsStandInTheColumn(language code: String) async throws {
        let models = await Self.reported()
        let report = try #require(models.diagnostics.report)
        #expect(report.rows.count > 20, "the whole catalog is checked")
        try Languages.speaking(code) {
            for width in [CGFloat(660), 820, 1180] {
                for scrollers in [NSScroller.Style.overlay, .legacy] {
                    let (view, window) = WindowTest.window(.diagnostics, size: CGSize(width: width, height: 600), scrollers: scrollers, models: models)
                    defer { window.close() }
                    let note: Comment = "\(code) \(scrollers) at \(Int(width))"
                    let left = SettingsWindowMetrics.columnLeft(window: width, section: .diagnostics)
                    let column = SettingsWindowMetrics.contentWidth(window: width, section: .diagnostics)
                    let right = view.legacyScrollerFrameForTesting.map { $0.minX - 8 } ?? left + column
                    // The page at rest, then scrolled down to the rows (they are drawn as they come into sight).
                    var frames = view.textFramesForTesting()
                    let page = try #require(view.paneScrollViewForTesting, note)
                    page.contentView.scroll(to: CGPoint(x: 0, y: 700))
                    page.reflectScrolledClipView(page.contentView)
                    WindowTest.settle(view)
                    frames.merge(view.textFramesForTesting().map { ($0.key, $0.value) }, uniquingKeysWith: { _, now in now })
                    let rows = frames.filter { $0.key.hasPrefix("diagnostics.row.") }
                    #expect(rows.count >= 2, "\(note): \(rows.count) rows shown")
                    for (key, frame) in rows {
                        #expect(frame.minX >= left - 0.5 && frame.maxX <= min(left + column, right) + 0.5, "\(note): \(key) \(frame) in \(left)…\(left + column)")
                    }
                    for row in report.rows {
                        guard let preview = frames[DiagnosticsRows.cellKey(row.facts.query, .preview)],
                              let thumbnail = frames[DiagnosticsRows.cellKey(row.facts.query, .thumbnail)] else { continue }
                        for cell in [preview, thumbnail] {
                            #expect(cell.minX >= left && cell.maxX <= left + column, "\(note): \(row.facts.query) \(cell)")
                        }
                        if column >= DiagnosticsRows.twoCells {
                            #expect(preview.maxX <= thumbnail.minX && abs(preview.minY - thumbnail.minY) <= 0.5, "\(note): \(row.facts.query) side by side")
                        } else {
                            #expect(preview.maxY <= thumbnail.minY, "\(note): \(row.facts.query) one under the other")
                        }
                    }
                    for (label, frame) in WindowTest.paneControls(view) {
                        #expect(frame.minX >= left - 1 && frame.maxX <= min(left + column, right) + 1, "\(note): \(label) \(frame)")
                    }
                    let search = try #require(view.blocks(in: view.host).first { $0 is SearchFieldBlock }, note)
                    let field = search.convert(search.bounds, to: view.host)
                    #expect(field.minX >= left && field.maxX <= left + column && field.width >= DiagnosticsSection.searchLeast - 30, "\(note): \(field)")
                }
            }
        }
    }

    /// The question's short answer, the search field and the actions stand in the first screen, unscrolled, above the fade
    /// at the lower edge, at the first size and the least one, in every language: the long explanation is folded under
    /// More. At the first size the first result is in sight too.
    @Test(arguments: Languages.all) func diagnosticsFirstScreen(language code: String) async throws {
        let models = await Self.reported()
        let report = try #require(models.diagnostics.report)
        let first = try #require(report.rows.first)
        try Languages.speaking(code) {
            for size in [SettingsWindowMetrics.defaultSize, SettingsWindowMetrics.minimumSize] {
                let (view, window) = WindowTest.window(.diagnostics, size: size, models: models)
                defer { window.close() }
                let note: Comment = "\(code) at \(Int(size.width))×\(Int(size.height))"
                let fold = WindowTest.paneBottom(size.height) - SettingsWindowMetrics.fade
                let texts = view.textFramesForTesting()
                let summary = try #require(texts[L10n.text(.diagSummary)], note)
                #expect(texts[L10n.text(.diagExplain)] == nil, "\(note): the explanation is folded")
                let search = try #require(view.blocks(in: view.host).first { $0 is SearchFieldBlock }, note)
                let field = search.convert(search.bounds, to: view.host)
                let controls = WindowTest.paneControls(view)
                let actions = try [Str.diagAllCatalog, .diagRescan, .diagCopy, .diagAssumeInstalled].map { key in
                    try #require(controls.first { $0.label == L10n.text(key) }, "\(note): \(key)").frame
                }
                print("Diagnostics \(note): summary \(summary.maxY), field \(field.maxY), actions \(actions.map(\.maxY).max() ?? 0), fold \(fold)")
                #expect(summary.maxY < field.minY, note)
                #expect(field.maxY <= fold, "\(note): the search field \(field) under \(fold)")
                for frame in actions { #expect(frame.maxY <= fold, "\(note): \(frame) under \(fold)") }
                if size == SettingsWindowMetrics.defaultSize {
                    let row = try #require(texts[DiagnosticsRows.rowKey(first.facts.query)], "\(note): the first result is drawn")
                    #expect(row.minY + 20 <= fold, "\(note): the first result \(row) under \(fold)")
                }
            }
        }
    }

    /// ⌘F puts the keyboard in the search field; typing sets the query and Return checks it; Tab goes on to All Catalog
    /// Types; Escape clears the words (a held key's repeats do nothing), then leaves the field; with another section shown
    /// ⌘F is nobody's.
    @Test func searchFieldTakesReturnEscAndCommandF() async throws {
        let models = SettingsWindowModels.inMemory(diagnostics: Self.noExtensions)
        let (view, window) = WindowTest.window(.diagnostics, models: models)
        defer { window.close() }
        let block = try #require(view.blocks(in: view.host).compactMap { $0 as? SearchFieldBlock }.first)
        let field = block.field
        #expect(field.accessibilityLabel() == L10n.text(.diagPlaceholder))
        #expect(field.currentEditor() == nil)

        #expect(view.performKeyEquivalent(with: try WindowTest.key("f", 3)))
        let editor = try #require(field.currentEditor() as? NSTextView, "⌘F: the field has the keyboard")
        editor.insertText("md", replacementRange: editor.selectedRange())
        #expect(models.diagnostics.query == "md" && field.stringValue == "md")

        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        for _ in 0 ..< 200 where models.diagnostics.report?.rows.map(\.facts.query) != ["md"] || models.diagnostics.isWorking {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(models.diagnostics.report?.rows.map(\.facts.query) == ["md"], "Return checked the query")
        #expect(field.currentEditor() != nil, "and the keyboard stayed in the field")

        let saved = KeyboardFocus.currentEvent
        defer { KeyboardFocus.currentEvent = saved }
        let held = try WindowTest.key("\u{1B}", 53, [], isARepeat: true)
        KeyboardFocus.currentEvent = { held }
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(field.stringValue == "md", "a held Escape's repeats do nothing")
        let pressed = try WindowTest.key("\u{1B}", 53, [])
        KeyboardFocus.currentEvent = { pressed }
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(field.stringValue.isEmpty && models.diagnostics.query.isEmpty, "the first Escape clears")
        #expect(field.currentEditor() != nil, "and keeps the keyboard")
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(field.currentEditor() == nil, "the next one leaves the field")
        #expect(window.isVisible == false)

        // Tab from the field: the stop that reads next, All Catalog Types beside it.
        #expect(view.performKeyEquivalent(with: try WindowTest.key("f", 3)))
        let again = try #require(field.currentEditor() as? NSTextView)
        again.doCommand(by: #selector(NSResponder.insertTab(_:)))
        let next = try #require(window.firstResponder as? PointerSurfaceView, "Tab left the field")
        #expect(next.accessibilityLabel() == L10n.text(.diagAllCatalog))

        view.show(.general)
        WindowTest.settle(view)
        #expect(!view.performKeyEquivalent(with: try WindowTest.key("f", 3)), "General has no search field")
    }
}
