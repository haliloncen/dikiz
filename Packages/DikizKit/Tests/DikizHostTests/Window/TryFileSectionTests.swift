import AppKit
import Testing
@testable import DikizHost

/// Try a File in the settings window: the stage and the thumbnails fill the pane at
/// every size, the actions of both work panes are named controls inside their column, a file opened from Finder keeps the
/// window's size, and Choose File… begins a sheet. No window comes on screen, no panel is shown.
@MainActor @Suite(.english) struct TryFileSectionTests {
    /// Models with nothing of the user's and a Diagnostics scanner that reads nothing (no pluginkit).
    static func models() -> SettingsWindowModels { .inMemory(diagnostics: DiagnosticsSectionTests.noExtensions) }

    /// Models with `file` rendered in Try a File (the extensions' own code, in the test process).
    static func loaded(_ file: String = "files/sample.swift") async -> SettingsWindowModels {
        let models = models()
        await models.tryModel.load(fixture(file), settings: models.store.settings)
        return models
    }

    static func speaking(_ code: String, _ body: () async throws -> Void) async throws {
        let bundle = try #require(Languages.bundle(code), "no \(code) strings")
        try await L10n.$scoped.withValue(bundle) { try await body() }
    }

    /// The stage and the thumbnails inside the pane's column and above its lower edge, at the least size, the first one and
    /// a big one, in every language; the stage keeps its least height; the thumbnails stand beside the stage from a 600 pt
    /// column and under it below that. The hosted preview lies on the stage.
    @Test(arguments: Languages.all) func tryFileStageFillsThePane(language code: String) async throws {
        let models = await Self.loaded()
        try await Self.speaking(code) {
            for size in [CGSize(width: 660, height: 460), SettingsWindowMetrics.defaultSize, CGSize(width: 1600, height: 1000)] {
                let (view, window) = WindowTest.window(.tryFile, size: size, models: models)
                defer { window.close() }
                let note: Comment = "\(code) at \(Int(size.width))×\(Int(size.height))"
                let left = SettingsWindowMetrics.columnLeft(window: size.width, section: .tryFile)
                let column = SettingsWindowMetrics.contentWidth(window: size.width, section: .tryFile)
                let bottom = WindowTest.paneBottom(size.height)
                let frames = view.textFramesForTesting()
                let stage = try #require(frames[TryFileSection.stageKey], note)
                let thumbnails = try #require(frames[TryFileSection.thumbnailsKey], note)
                for (name, frame) in [("stage", stage), ("thumbnails", thumbnails)] {
                    #expect(frame.minX >= left - 0.5 && frame.maxX <= left + column + 0.5, "\(note): \(name) \(frame) in \(left)…\(left + column)")
                    #expect(frame.minY >= SettingsWindowMetrics.titleBar && frame.maxY <= bottom + 0.5, "\(note): \(name) \(frame) above \(bottom)")
                }
                #expect(stage.height >= TryFileSection.stageLeast - 0.5, "\(note): \(stage)")
                if column >= TryFileSection.besideFrom {
                    #expect(thumbnails.minX >= stage.maxX && thumbnails.minY < stage.maxY, "\(note): beside, \(stage) \(thumbnails)")
                } else {
                    #expect(thumbnails.minY >= stage.maxY, "\(note): under, \(stage) \(thumbnails)")
                }
                for (label, frame) in WindowTest.paneControls(view) {
                    #expect(frame.minX >= left - 1 && frame.maxX <= left + column + 1 && frame.maxY <= bottom + 0.5, "\(note): \(label) \(frame)")
                }
                let preview = try #require(view.blocks(in: view.host).first { $0 is StagePreviewView }, note)
                let shown = preview.convert(preview.bounds, to: view.host)
                #expect(stage.insetBy(dx: -1, dy: -1).contains(shown), "\(note): the preview \(shown) on the stage \(stage)")
            }
        }
    }

    /// The twin of the old window's toolbar test: Try a File's and Diagnostics' actions are controls VoiceOver names,
    /// inside their column and under the title strip, at the least width, the first one and a wide one.
    @Test(arguments: Languages.all) func thePaneActionsAreInThePane(language code: String) async throws {
        let loaded = await Self.loaded()
        try await Self.speaking(code) {
            for width in [CGFloat(660), 820, 1180] {
                let size = CGSize(width: width, height: 600)
                for (section, labels) in [(SettingsWindowSection.tryFile, [Str.chooseFile, .renderAgain, .previewAppearance, .ignoreSwitches]),
                                          (.diagnostics, [.diagAllCatalog, .diagRescan, .diagCopy, .diagAssumeInstalled])] {
                    let (view, window) = WindowTest.window(section, size: size, models: section == .tryFile ? loaded : Self.models())
                    defer { window.close() }
                    let note: Comment = "\(code) \(section) at \(Int(width))"
                    let left = SettingsWindowMetrics.columnLeft(window: width, section: section)
                    let column = SettingsWindowMetrics.contentWidth(window: width, section: section)
                    for label in labels.map(L10n.text) {
                        let frame = try #require(WindowTest.control(label, in: view), "\(note): \(label)")
                        #expect(frame.minX >= left - 1 && frame.maxX <= left + column + 1, "\(note): \(label) \(frame) in \(left)…\(left + column)")
                        #expect(frame.minY >= SettingsWindowMetrics.titleBar - 0.5 && frame.maxY <= WindowTest.paneBottom(), "\(note): \(label) \(frame)")
                    }
                    // The buttons with words show them whole: never squeezed by the row (13 pt each side, a symbol and 6 pt).
                    for (key, symbol) in section == .tryFile ? [(Str.chooseFile, false)] : [(.diagRescan, true), (.diagCopy, true)] {
                        let label = L10n.text(key)
                        let frame = try #require(WindowTest.control(label, in: view), "\(note): \(label)")
                        let words = WindowTest.measure(label, 12.5, .medium) + 26 + (symbol ? 18 : 0)
                        #expect(frame.width >= words - 2, "\(note): \(label) is \(frame.width) wide, its words need \(words)")
                    }
                }
            }
        }
    }

    /// A file opened from Finder (the `.files` door) loads into Try a File without growing the window; its name is the
    /// strip's subtitle and the window's title names the section.
    @Test func anOpenedFileKeepsTheWindowSize() async throws {
        let link = SettingsWindowLink(models: Self.models())
        link.orderFront = { _, _ in }
        let controller = link.window()
        defer { controller.window.close() }
        controller.view.reduceMotionOverride = true
        let window = controller.window
        WindowTest.settle(controller.view)
        let size = window.frame.size, minimum = window.contentMinSize
        link.open(.files([fixture("files/sample.swift")]))
        for _ in 0 ..< 80 where controller.view.subtitle != "sample.swift" {
            try await Task.sleep(nanoseconds: 50_000_000)
            WindowTest.settle(controller.view)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        WindowTest.settle(controller.view)
        #expect(controller.view.section == .tryFile)
        #expect(controller.view.subtitle == "sample.swift", "the strip names the shown file")
        #expect(window.frame.size == size)
        #expect(window.contentMinSize == minimum)
        #expect(window.title == "Dikiz — " + SettingsWindowSection.tryFile.title)
        #expect(!window.isVisible, "nothing came on screen")
    }

    /// Choose File… asks the model's presenter with the section's own window (the app's begins the open panel as a sheet
    /// on it, never `runModal`): from the empty stage's tinted button, and from the row's once a file is shown.
    @Test func theChooserIsASheet() async throws {
        final class Asked {
            var windows: [NSWindow?] = []
            var answer: ((URL) -> Void)?
        }
        let asked = Asked()
        let models = Self.models()
        models.tryModel.openPanel = { window, done in
            asked.windows.append(window)
            asked.answer = done
        }
        let (view, window) = WindowTest.window(.tryFile, models: models)
        defer { window.close() }
        func press() throws {
            let buttons = view.focusOrder().filter { $0.accessibilityLabel() == L10n.text(.chooseFile) }
            #expect(buttons.count == 1, "one Choose File… at a time")
            guard let button = buttons.first else { throw NoChooseButton() }
            #expect(button.accessibilityPerformPress())
        }
        try press()
        #expect(asked.windows.count == 1 && asked.windows.first! === window)
        asked.answer?(fixture("files/sample.json"))
        for _ in 0 ..< 80 where models.tryModel.plan?.url.lastPathComponent != "sample.json" { try await Task.sleep(nanoseconds: 25_000_000) }
        #expect(models.tryModel.plan?.url.lastPathComponent == "sample.json")
        WindowTest.settle(view)
        try press()
        #expect(asked.windows.count == 2 && asked.windows.last! === window)

        let section = try String(contentsOf: SourceTree.hostSources.appendingPathComponent("Panes/TryFileSection.swift"), encoding: .utf8)
        #expect(!section.contains("runModal") && !section.contains("NSOpenPanel"), "the pane asks the model's presenter")
        let model = try String(contentsOf: SourceTree.hostSources.appendingPathComponent("TryFile.swift"), encoding: .utf8)
        let presenter = try #require(model.components(separatedBy: "static func openPanelSheet").dropFirst().first)
        let body = presenter.components(separatedBy: "\n    }\n").first ?? ""
        #expect(body.contains("beginSheetModal(for: window") && !body.contains("runModal"), "\(body)")
    }
}

/// Thrown when the pane shows no Choose File… button to press.
private struct NoChooseButton: Error {}
