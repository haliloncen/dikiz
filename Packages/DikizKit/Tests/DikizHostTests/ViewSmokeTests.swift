import AppKit
import Core
import RenderKit
import SwiftUI
import XCTest
@testable import DikizHost

/// The models behind the panes, and the window's sections over real models: a change made in one section reaches the
/// others when they are shown again, and showing them writes no setting. (The pictures of every section in every look,
/// and their sizes, are the window's tests: `SettingsWindowDikizTests`, `…SectionTests`.)
@MainActor
final class ViewSmokeTests: XCTestCase {
    override func setUp() { _ = NSApplication.shared }

    /// Diagnostics that reads nothing of this Mac: no extension installed (pluginkit is not asked) and the predictor
    /// tests' fixed type tree instead of this Mac's type database, so an app installed here (an older Dikiz build that
    /// claims the same types, say) cannot change the answers.
    static func diagnostics() -> DiagnosticsModel {
        DiagnosticsModel(scanner: ExtensionInventory.noneInstalled, oracle: PredictorTests.oracle)
    }

    /// Distinct colours in a sparse sample: a blank render has 1.
    func colourCount(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: 7) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 7) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255))
            }
        }
        return seen.count
    }

    /// Diagnostics answers each query of a list (commas, spaces and semicolons between them), and the whole catalog.
    func testDiagnosticsQueriesAndTheWholeCatalog() async throws {
        let store = SettingsStore(defaults: TempDefaults().defaults)
        let diag = Self.diagnostics()
        diag.query = "md, swift yaml;zzqq"
        await diag.check(settings: store.settings)
        let report = try XCTUnwrap(diag.report)
        XCTAssertEqual(report.rows.map(\.facts.query), ["md", "swift", "yaml", "zzqq"])
        await diag.showAllCatalog(settings: store.settings)
        XCTAssertEqual(diag.report?.rows.count, TypeFacts.catalogQueries().count)
    }

    /// A native preview really paints: the hosted code preview of a Swift file draws its text.
    func testTheHostedPreviewPaints() async throws {
        let store = SettingsStore(defaults: TempDefaults().defaults)
        let model = TryFileModel()
        await model.load(fixture("files/sample.swift"), settings: store.settings)
        guard case .shown(let view) = model.preview else { return XCTFail("no preview") }
        XCTAssertGreaterThan(try colours(hosting: view), 2, "the hosted code preview paints text")
    }

    /// `view` in the stage's container, in a window that is never ordered in: the colours it draws.
    func colours(hosting view: NSView) throws -> Int {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let container = PreviewContainerView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        window.contentView = container
        container.show(view)
        container.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return colourCount(rep)
    }

    /// Settings change in General and Families while the other sections are not shown; coming back must not show the
    /// old result. Showing every section writes no setting.
    func testSectionsRefreshAfterSettingsChangedElsewhere() async throws {
        let tmp = TempDefaults()
        let store = SettingsStore(defaults: tmp.defaults)
        let model = TryFileModel(), diag = Self.diagnostics()
        await model.load(fixture("files/sample.swift"), settings: store.settings)
        diag.query = "swift"
        await diag.check(settings: store.settings)
        guard case .shown(let before) = model.preview else { return XCTFail("no preview") }
        XCTAssertEqual(diag.report?.rows.first?.previewStatus, .ours)

        let models = SettingsWindowModels(store: store, maintenance: .inert(), tryModel: model, diagnostics: diag, notices: nil)
        let (view, window) = WindowTest.window(.families, models: models)
        defer { window.close() }
        func settle(_ done: @MainActor () -> Bool) async {
            for _ in 0 ..< 100 where !done() { try? await Task.sleep(nanoseconds: 50_000_000) }
        }
        func show(_ section: SettingsWindowSection) async {
            view.section = section
            WindowTest.settle(view)
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        for section in SettingsWindowSection.allCases { await show(section) }
        XCTAssertEqual(SharedSettings.load(from: tmp.defaults), SharedSettings(), "showing the sections writes no setting")

        await show(.tryFile)
        if case .shown(let v) = model.preview { XCTAssertTrue(v === before, "nothing changed, nothing rendered") } else { XCTFail("rendered again") }

        await show(.families)
        store.update { $0.codeFontSize = 20 }
        store.setFamily("code", enabled: false)
        await show(.tryFile)
        await settle { if case .disabled = model.preview { return true } else { return false } }
        if case .disabled = model.preview {} else { XCTFail("still shows the preview from before Code was switched off") }
        XCTAssertEqual(model.plan?.previewEnabled, false)

        await show(.diagnostics)
        await settle { diag.report?.rows.first?.previewStatus == .off }
        XCTAssertEqual(diag.report?.rows.first?.previewStatus, .off)
    }

    /// A slow full-catalog run must not replace the answer to a later, quicker question.
    func testLatestDiagnosticsQueryWins() async throws {
        let diag = Self.diagnostics()
        let s = SharedSettings()
        diag.query = "md"
        await diag.check(settings: s)
        let slow = Task { await diag.showAllCatalog(settings: s) }
        while diag.queries.count == 1 { await Task.yield() }
        diag.query = "md"
        await diag.check(settings: s)
        XCTAssertEqual(diag.report?.rows.map(\.facts.query), ["md"])
        XCTAssertFalse(diag.isWorking)
        await slow.value
        XCTAssertEqual(diag.report?.rows.map(\.facts.query), ["md"], "the older run came in late")
        XCTAssertFalse(diag.isWorking)
    }

    func testSystemSettingsLink() {
        XCTAssertEqual(SystemSettingsLink.quickLookExtensions.scheme, "x-apple.systempreferences")
        XCTAssertEqual(URLComponents(url: SystemSettingsLink.quickLookExtensions, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                       "com.apple.quicklook.preview")
    }

    /// Choices are segments or lists, never a stock pop-up button (design spec §4.4).
    func testNoMenuPickersInTheHost() throws {
        let walker = try XCTUnwrap(FileManager.default.enumerator(atPath: SourceTree.hostSources.path))
        var offenders: [String] = []
        while let rel = walker.nextObject() as? String {
            guard rel.hasSuffix(".swift") else { continue }
            let text = try String(contentsOf: SourceTree.hostSources.appendingPathComponent(rel), encoding: .utf8)
            if text.contains(".pickerStyle(.menu)") || text.contains("MenuPickerStyle") { offenders.append(rel) }
        }
        XCTAssertEqual(offenders, [], "choices are segmented or lists, never pop-up buttons (design spec §4.4)")
    }
}
