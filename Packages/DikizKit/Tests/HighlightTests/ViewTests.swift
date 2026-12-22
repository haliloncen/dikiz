import AppKit
import Core
import RenderKit
import TextCore
import XCTest
@testable import Highlight

@MainActor
final class ViewTests: XCTestCase {
    override func setUp() async throws { L10n.turkish = false }

    private func input(_ url: URL, settings: SharedSettings = SharedSettings()) -> PreviewInput {
        PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: settings)
    }

    private func codeView(_ url: URL, settings: SharedSettings = SharedSettings()) async throws -> CodePreviewView {
        let view = try await CodePreview.makeView(for: input(url, settings: settings))
        return try XCTUnwrap(view as? CodePreviewView, "\(type(of: view))")
    }

    /// Every fixture renders offscreen with text, colours and TextKit 2 still active.
    func testEveryFixtureRenders() async throws {
        for name in allFixtures {
            let view = try await codeView(fixture(name))
            view.colourAllNow()
            XCTAssertNotNil(view.textView.textLayoutManager, "\(name): fell back to TextKit 1")
            let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 640, height: 400)), name)
            XCTAssertGreaterThan(png.count, 2_000, name)
            if fixtureLanguages[name] != "plaintext" {
                let s = view.textView.textStorage!
                var colours = Set<NSColor>()
                s.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: s.length)) { v, _, _ in
                    if let c = v as? NSColor { colours.insert(c) }
                }
                XCTAssertGreaterThan(colours.count, 1, "\(name) has no colours")
            }
        }
    }

    /// Image goldens for a few representative previews (light and dark).
    func testGoldenPreviews() async throws {
        for name in ["sample.swift", "main.tscn", "change.diff", "app.env", "server.out", "sample.css", "feature.patch", "workflow.yaml", "wg0.conf", "app.min.js"] {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = try await codeView(fixture(name))
                view.colourAllNow()
                let png = try XCTUnwrap(Offscreen.png(of: view, size: CGSize(width: 800, height: 500), appearance: NSAppearance(named: appearance)))
                if let diff = Golden.checkImage(png, golden: goldenURL("preview-\(name)-\(suffix).png")) { XCTFail("\(name) \(suffix): \(diff)") }
            }
        }
    }

    func testEnvRevealControl() async throws {
        let view = try await codeView(fixture("app.env"))
        XCTAssertFalse(view.textView.string.contains("fake-password"))
        view.toggleEnvValuesForTesting()
        XCTAssertTrue(view.textView.string.contains("fake-password"))
        view.toggleEnvValuesForTesting()
        XCTAssertFalse(view.textView.string.contains("fake-password"))
    }

    func testWireGuardRevealControl() async throws {
        let view = try await codeView(fixture("wg0.conf"))
        XCTAssertTrue(view.hasRevealControl)
        // The header: chips (the emphasised ones in the accent tone), then Fold all and Show values.
        XCTAssertEqual(view.header.chips.first, HeaderChip("Config", tone: .accent, toolTip: "Config"))
        XCTAssertEqual(view.header.chips.filter { $0.tone == .accent }.map(\.text), ["Config", "WireGuard", "Values hidden"])
        XCTAssertEqual((view.header.accessories.last as? InlineControl)?.title, "Show values")
        XCTAssertFalse(view.textView.string.contains("PrivateKey = ZmFr"))
        view.toggleEnvValuesForTesting()
        XCTAssertTrue(view.textView.string.contains("PrivateKey = ZmFr"))
        view.toggleEnvValuesForTesting()
        XCTAssertFalse(view.textView.string.contains("PrivateKey = ZmFr"))
        XCTAssertEqual((view.header.accessories.last as? InlineControl)?.title, "Show values")
        let plain = try await codeView(fixture("nginx.conf"))
        XCTAssertFalse(plain.hasRevealControl)
        XCTAssertEqual(plain.header.accessories.compactMap { ($0 as? InlineControl)?.title }, ["Fold all"])
    }

    /// What is copied from a style sheet is the file's own text.
    func testCopiedCSSHasNoExtraCharacters() async throws {
        let view = try await codeView(fixture("sample.css"))
        view.textView.selectAll(nil)
        let board = NSPasteboard(name: NSPasteboard.Name("dikiz-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertTrue(view.textView.writeSelection(to: board, types: view.textView.writablePasteboardTypes))
        XCTAssertEqual(board.string(forType: .string), try String(contentsOf: fixture("sample.css"), encoding: .utf8))
    }

    /// A cut log opens at its end and stays there while the panel is resized, until the user scrolls.
    func testLogStaysAtItsEnd() async throws {
        let dir = try tempDirectory()
        let url = try write((0..<200_000).map { "2026-12-19 10:00:00 INFO line \($0)\n" }.joined(), "big.log", in: dir)
        let view = try await codeView(url)
        func atEnd(_ size: NSSize) -> Bool {
            view.frame = NSRect(origin: .zero, size: size)
            view.layoutSubtreeIfNeeded()
            let visible = view.scrollView.contentView.bounds
            let last = (view.textView.string as NSString).range(of: "line 199999")
            guard let tlm = view.textView.textLayoutManager, let tcs = view.textView.textContentStorage, last.length > 0,
                  let place = tcs.location(tlm.documentRange.location, offsetBy: last.location),
                  let fragment = tlm.textLayoutFragment(for: place) else { return false }
            return visible.contains(CGPoint(x: 1, y: fragment.layoutFragmentFrame.maxY + view.textView.textContainerOrigin.y - 1))
                && visible.maxY >= view.textView.frame.maxY - 1
        }
        for size in [NSSize(width: 900, height: 700), NSSize(width: 900, height: 500), NSSize(width: 260, height: 340), NSSize(width: 1200, height: 900)] {
            XCTAssertTrue(atEnd(size), "\(size): \(view.scrollView.contentView.bounds) of \(view.textView.frame)")
        }
        XCTAssertTrue(view.followsEnd)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: view.scrollView)
        view.textView.scroll(NSPoint(x: 0, y: 1_000))
        view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.followsEnd)
        XCTAssertLessThan(view.scrollView.contentView.bounds.minY, 2_000)
    }

    func testCardsForSecretBinaryAndVideo() async throws {
        let dir = try tempDirectory()
        let pem = try write("-----BEGIN PRIVATE KEY-----\nMIIfakefake0123456789FAKEfakefake0123456789FAKEfakefake012345678\n-----END PRIVATE KEY-----\n", "key.txt", in: dir)
        let secretView = try await CodePreview.makeView(for: input(pem))
        XCTAssertTrue(secretView is CardView)
        let video = dir.appendingPathComponent("clip.ts")
        try syntheticTransportStream(packets: 40).write(to: video)
        let videoView = try await CodePreview.makeView(for: input(video))
        XCTAssertTrue(videoView is CardView)
        let binary = dir.appendingPathComponent("a.c")
        try Data([0x7F, 0x45, 0x4C, 0x46, 0, 0, 0, 0, 1, 2, 3]).write(to: binary)
        let binaryView = try await CodePreview.makeView(for: input(binary))
        XCTAssertTrue(binaryView is CardView)
    }

    func testEmptyFile() async throws {
        let dir = try tempDirectory()
        let url = try write("", "empty.py", in: dir)
        let view = try await codeView(url)
        XCTAssertEqual(view.textView.string, "")
        XCTAssertNotNil(Offscreen.png(of: view))
    }

    func testForcedThemesAndHiddenLineNumbers() async throws {
        var s = SharedSettings()
        s.theme = .dark
        s.showLineNumbers = false
        s.codeFontSize = 18
        let view = try await codeView(fixture("sample.py"), settings: s)
        XCTAssertEqual(view.appearance?.name, .darkAqua)
        XCTAssertFalse(view.showsLineNumbers)
        let attrs = view.textView.textStorage!.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual((attrs[.font] as? NSFont)?.pointSize, 18)
    }

    /// A 3 MB file colours only what is visible, and scrolling colours new regions.
    func testLazyColouringOfLargeFile() async throws {
        let dir = try tempDirectory()
        let line = "func compute(_ x: Int) -> String { return \"value \\(x)\" } // line\n"
        let url = try write(String(repeating: line, count: 3 * 1_048_576 / line.utf8.count), "big.swift", in: dir)
        let view = try await codeView(url)
        XCTAssertEqual(view.document.colourMode, .visibleOnly)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.isFullyColoured)
        let end = view.textView.string.utf16.count - 2
        view.textView.scrollRangeToVisible(NSRange(location: end, length: 1))
        view.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(5)
        var coloured = false
        while Date() < deadline, !coloured {
            try await Task.sleep(nanoseconds: 50_000_000)
            view.scrollView.contentView.needsLayout = true
            let c = view.textView.textStorage!.attribute(.foregroundColor, at: end - 10, effectiveRange: nil) as? NSColor
            let base = view.palette.baseAttributes[.foregroundColor] as? NSColor
            coloured = c != nil && c !== base
        }
        XCTAssertTrue(coloured, "the end of the file was not coloured after scrolling")
    }
}
