import AppKit
@testable import AppexSupport
import Core
import RenderKit
import XCTest

/// A preview appex as Quick Look drives it, without Quick Look: the base class with a factory that returns a plain view
/// (or fails), and settings that the test gives, never the App Group of the Mac it runs on.
final class FixedPreviewController: DikizPreviewController {
    override var appex: Appex { .plainPreview }
    var settings = SharedSettings()
    var failure: (any Error)?
    /// Every content view the factory made, in order.
    private(set) var made: [NSView] = []

    override func loadSettings() -> SharedSettings { settings }

    override func makeContent(for input: PreviewInput) async throws -> NSView {
        if let failure { throw failure }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        made.append(view)
        return view
    }
}

private struct FactoryFailed: Error {}

/// `DikizPreviewController.show`, the one place where every preview appex installs its content: the content goes in a
/// `PreviewComposition` over the whole preview, a new request replaces it, the bar follows its switch and the pinned
/// theme, and a factory that fails changes nothing.
@MainActor
final class DikizPreviewControllerTests: XCTestCase {
    private var folder: URL!
    private var file: URL!

    override func setUp() {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppexSupportTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("notes.txt")
        try? Data(repeating: 0x61, count: 1500).write(to: file)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// What Quick Look gets back from one request.
    private func prepare(_ controller: FixedPreviewController) async -> (any Error)? {
        let url = file!
        return await withCheckedContinuation { done in
            controller.preparePreviewOfFile(at: url) { error in done.resume(returning: error) }
        }
    }

    private func composition(of controller: FixedPreviewController, file: StaticString = #filePath, line: UInt = #line) throws -> PreviewComposition {
        XCTAssertEqual(controller.view.subviews.count, 1, "exactly one view over the preview", file: file, line: line)
        return try XCTUnwrap(controller.view.subviews.first as? PreviewComposition, file: file, line: line)
    }

    func testTheContentSitsOverTheBarAndANewRequestReplacesIt() async throws {
        let controller = FixedPreviewController()
        XCTAssertEqual(controller.view.bounds.size, CGSize(width: 800, height: 600))
        let answer = await prepare(controller)
        XCTAssertNil(answer)
        let first = try composition(of: controller)
        XCTAssertEqual(first.frame, controller.view.bounds)
        XCTAssertTrue(first.content === controller.made.last)
        XCTAssertTrue(first.isFooterShown, "on by default, and 800 × 600 is large enough")
        XCTAssertEqual(first.footer?.frame, NSRect(x: 0, y: 0, width: 800, height: PreviewFooter.height))
        XCTAssertEqual(first.content.frame, NSRect(x: 0, y: PreviewFooter.height, width: 800, height: 600 - PreviewFooter.height),
                       "the bar takes its height from the content, never covers it")
        XCTAssertEqual(first.footer?.facts.last, PreviewFooter.size(of: file), "the bar of this file")
        XCTAssertEqual(first.footer?.brand, Brand.displayName)

        let again = await prepare(controller)
        XCTAssertNil(again)
        let second = try composition(of: controller)
        XCTAssertFalse(first === second)
        XCTAssertNil(first.superview, "the previous preview is gone")
        XCTAssertTrue(second.content === controller.made.last)
        XCTAssertEqual(controller.made.count, 2)
        XCTAssertEqual(second.frame, controller.view.bounds)

        // Quick Look resizes the panel: the composition follows the root view, and the bar goes in a small preview.
        controller.view.setFrameSize(NSSize(width: 1000, height: 700))
        XCTAssertEqual(second.frame, controller.view.bounds)
        XCTAssertEqual(second.content.frame.height, 700 - PreviewFooter.height)
        controller.view.setFrameSize(NSSize(width: 300, height: 400))
        XCTAssertEqual(second.frame, controller.view.bounds)
        XCTAssertFalse(second.isFooterShown, "narrower than the kit's narrow line")
        XCTAssertEqual(second.content.frame, controller.view.bounds)
    }

    func testTheBarFollowsItsSwitch() async throws {
        let controller = FixedPreviewController()
        controller.settings.showPreviewFooter = false
        let answer = await prepare(controller)
        XCTAssertNil(answer)
        let shown = try composition(of: controller)
        XCTAssertNil(shown.footer)
        XCTAssertFalse(shown.isFooterShown)
        XCTAssertEqual(shown.content.frame, controller.view.bounds, "no bar, the content has the whole preview")
    }

    /// A pinned theme pins the root view; the bar draws in it. Both themes, so one of them differs from the appearance
    /// this test runs in.
    func testAPinnedThemeReachesTheBar() async throws {
        for (theme, expected) in [(SharedSettings.Theme.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            let controller = FixedPreviewController()
            controller.settings.theme = theme
            let answer = await prepare(controller)
            XCTAssertNil(answer)
            let footer = try XCTUnwrap(try composition(of: controller).footer)
            XCTAssertEqual(footer.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), expected, "\(theme)")
        }
    }

    /// Quick Look falls back to its own preview; what was there stays as it was.
    func testAFailingFactoryChangesNothing() async throws {
        let controller = FixedPreviewController()
        controller.failure = FactoryFailed()
        let failed = await prepare(controller)
        XCTAssertTrue(failed is FactoryFailed)
        XCTAssertTrue(controller.view.subviews.isEmpty)

        controller.failure = nil
        let answer = await prepare(controller)
        XCTAssertNil(answer)
        let shown = try composition(of: controller)
        controller.failure = FactoryFailed()
        let failedAgain = await prepare(controller)
        XCTAssertTrue(failedAgain is FactoryFailed)
        XCTAssertTrue(try composition(of: controller) === shown)
        XCTAssertEqual(shown.frame, controller.view.bounds)
    }

    /// A family switched off in the app declines before the factory runs.
    func testASwitchedOffFamilyDeclines() async throws {
        let controller = FixedPreviewController()
        controller.settings.disabledFamilies = [Appex.plainPreview.family]
        let error = await prepare(controller)
        guard case DikizError.disabledInSettings(.plainPreview)? = error as? DikizError else {
            return XCTFail("declined with \(String(describing: error))")
        }
        XCTAssertTrue(controller.made.isEmpty)
        XCTAssertTrue(controller.view.subviews.isEmpty)
    }
}
