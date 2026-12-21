import AppKit
import Core
import RenderKit
import XCTest
@testable import ContainerCore

@MainActor
final class ViewTests: XCTestCase {
    override func setUp() async throws {
        pinTimeZone()
        L10n.languageOverride = "en"
        L10n.timeZoneOverride = TimeZone(identifier: "UTC")
    }

    override func tearDown() async throws {
        L10n.languageOverride = nil
        L10n.timeZoneOverride = nil
    }

    private func input(_ url: URL) -> PreviewInput {
        PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: "archive", settings: SharedSettings())
    }

    private let size = CGSize(width: 800, height: 420)

    private func check(_ view: NSView, _ name: String, appearance: NSAppearance.Name = .aqua, file: StaticString = #filePath, line: UInt = #line) throws {
        let png = try XCTUnwrap(Offscreen.png(of: view, size: size, appearance: NSAppearance(named: appearance)), file: file, line: line)
        if let diff = Golden.checkImage(png, golden: golden(name + ".png")) { XCTFail("\(name): \(diff)", file: file, line: line) }
    }

    func testEveryFixtureRendersAView() async throws {
        for url in allFixtures() {
            let v = try await ArchivePreview.makeView(for: input(url))
            XCTAssertNotNil(Offscreen.png(of: v, size: CGSize(width: 640, height: 360)), url.lastPathComponent)
        }
    }

    func testUnreadableFileGivesACardInsteadOfThrowing() async throws {
        let v = try await ArchivePreview.makeView(for: input(URL(fileURLWithPath: "/nonexistent/x.zip")))
        XCTAssertNotNil(Offscreen.png(of: v, size: CGSize(width: 320, height: 200)))
    }

    func testPreviewGoldens() async throws {
        for (file, name) in [("project.zip", "zip"), ("hostile.zip", "hostile"), ("dikiz-demo_1.0-1_arm64.deb", "deb"),
                             ("readme.md.gz", "gz"), ("demo.cbz", "comic"), ("dikiz_demo-1.2.0-py3-none-any.whl", "whl"), ("hostile.tar", "tar")] {
            try check(try await ArchivePreview.makeView(for: input(fixture(file))), "preview-\(name)-light")
        }
        try check(try await ArchivePreview.makeView(for: input(fixture("project.zip"))), "preview-zip-dark", appearance: .darkAqua)
    }

    func testEntryPaneGoldens() throws {
        let doc = try ArchiveInspector.open(url: fixture("project.zip"))
        let nested = try ArchiveInspector.open(url: fixture("nested.zip"))
        let mixed = try ArchiveInspector.open(url: fixture("mixed.zip"))
        for (d, path, name) in [(doc, "project/README.md", "text"), (mixed, "img/photo.png", "image"),
                                (nested, "level1.tar.gz", "nested"), (mixed, "keys/id_ed25519", "secret")] {
            let v = ArchiveBrowserView(doc: d, settings: SharedSettings())
            let it = try XCTUnwrap(d.listing.items.first { $0.path == path })
            v.show(d.content(for: it), for: it)
            try check(v, "entry-\(name)-light")
        }
    }

    func testSelectingARowLoadsItsContent() async throws {
        let doc = try ArchiveInspector.open(url: fixture("nested.zip"))
        let v = ArchiveBrowserView(doc: doc, settings: SharedSettings())
        _ = Offscreen.png(of: v, size: size)
        let row = try XCTUnwrap((0..<v.outline.numberOfRows).first { (v.outline.item(atRow: $0) as? TreeNode)?.name == "outer.txt" })
        v.outline.selectRowIndexes([row], byExtendingSelection: false)
        XCTAssertEqual(v.selectedItem?.path, "outer.txt")
        let deadline = Date().addingTimeInterval(3)
        while v.findText() != "outer\n", Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(v.findText(), "outer\n")
    }

    func testModeStrings() {
        XCTAssertEqual(EntryViews.modeString(0o100755), "rwxr-xr-x")
        XCTAssertEqual(EntryViews.modeString(0o4755), "rwsr-xr-x")
        XCTAssertEqual(EntryViews.modeString(0o2644), "rw-r-Sr--")
        XCTAssertEqual(EntryViews.modeString(0o1777), "rwxrwxrwt")
    }

    func testTextStylerColoursTheHeadOfAnEntry() async throws {
        ArchivePreview.textStyler = { text, _, _, _ in NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.systemPink]) }
        defer { ArchivePreview.textStyler = nil }
        let line = "let x = 1\n"
        let text = String(repeating: line, count: EntryTextView.styledCharacters / line.utf16.count + 500)
        let v = EntryTextView(entryText(text), name: "a.swift", fontSize: 12)
        let storage = try XCTUnwrap(v.body.textView.textStorage)
        func colour(_ i: Int) -> NSColor? { storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor }
        XCTAssertEqual(colour(0), .textColor, "plain at once")
        let deadline = Date().addingTimeInterval(5)
        while colour(0) != .systemPink, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(colour(0), .systemPink)
        XCTAssertEqual(colour(storage.length - 1), .textColor, "beyond the cap stays plain")
        XCTAssertEqual(storage.string, text)
    }

    func testMacMetadataIsHiddenUntilAsked() async throws {
        let doc = try ArchiveInspector.open(url: fixture("project.zip"))
        let v = ArchiveBrowserView(doc: doc, settings: SharedSettings())
        XCTAssertEqual(v.metaCount, 3)
        XCTAssertEqual(v.root.children.map(\.name), ["project"])
        XCTAssertEqual(TreeNode.build(doc.listing.items, includeMeta: true).children.map(\.name), ["__MACOSX", "project"])
        // The switch at the right of the header line shows them.
        let toggle = try XCTUnwrap(v.metaSwitch)
        XCTAssertEqual(toggle.title, "Show macOS metadata (3)")
        XCTAssertFalse(toggle.isOn)
        toggle.toggle()
        let deadline = Date().addingTimeInterval(3)
        while v.root.children.count < 2, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(v.root.children.map(\.name), ["__MACOSX", "project"])
        _ = Offscreen.png(of: v, size: size)
        XCTAssertEqual(toggle.frame.maxX, v.bounds.width - 16, accuracy: 1, "accessory at the right end")
        XCTAssertNil(ArchiveBrowserView(doc: try ArchiveInspector.open(url: fixture("hostile.zip")), settings: SharedSettings()).metaSwitch)

        // Narrow previews put the details under the tree, so names and paths keep their width.
        _ = Offscreen.png(of: v, size: CGSize(width: 420, height: 400))
        XCTAssertTrue(v.detailsStacked)
        _ = Offscreen.png(of: v, size: size)
        XCTAssertFalse(v.detailsStacked)
    }

    /// The reader's previous / page / next / grid controls float in one cluster at the bottom; narrow
    /// previews keep previous, next and the way back to the grid. A preview too small for the cluster closes
    /// the reader (no dead end) and does not open it; Escape goes back too.
    func testComicReaderCluster() async throws {
        let doc = try ArchiveInspector.open(url: fixture("demo.cbz"))
        let pages = ComicBook.pages(of: doc)
        XCTAssertGreaterThan(pages.count, 1)
        let v = ComicView(doc: doc, pages: pages, thumbnails: [])
        v.showReader(at: 0)
        let reader = try XCTUnwrap(v.reader)
        _ = Offscreen.png(of: v, size: size)
        XCTAssertEqual(reader.cluster.presentation, .full)
        XCTAssertEqual(reader.counter.stringValue, "1 / \(pages.count)")
        XCTAssertFalse(reader.prev.isEnabled)
        XCTAssertTrue(reader.next.isEnabled)
        XCTAssertEqual([reader.prev, reader.next, reader.back].map(\.label), ["Previous page", "Next page", "Back to the page grid"])
        XCTAssertEqual(reader.cluster.chrome.accessibilityLabel(), "Page controls")
        XCTAssertFalse(reader.counter.isHidden)
        XCTAssertFalse(reader.back.isHidden)
        // The page keeps clear of the cluster.
        let capsule = reader.cluster.convert(reader.cluster.chrome.frame, to: reader)
        XCTAssertLessThanOrEqual(reader.image.frame.maxY, capsule.minY)
        XCTAssertEqual(reader.bounds.maxY - capsule.maxY, DikizStyle.Spacing.clusterInset, accuracy: 0.5)
        reader.next.performClick(nil)
        XCTAssertEqual(reader.index, 1)
        XCTAssertEqual(reader.counter.stringValue, "2 / \(pages.count)")
        XCTAssertTrue(reader.prev.isEnabled)
        reader.back.performClick(nil)
        XCTAssertNil(v.reader)

        v.showReader(at: 0)
        let narrow = try XCTUnwrap(v.reader)
        for width in [400.0, 260] { // Finder's preview column is about 260 to 320 wide
            _ = Offscreen.png(of: v, size: CGSize(width: width, height: 420))
            XCTAssertTrue(v.reader === narrow, "\(width)")
            XCTAssertEqual(narrow.cluster.presentation, .compact, "\(width)")
            XCTAssertTrue(narrow.counter.isHidden)
            XCTAssertFalse(narrow.back.isHidden, "\(width): the way back stays")
            XCTAssertFalse(narrow.prev.isHidden)
            XCTAssertFalse(narrow.next.isHidden)
            let compact = narrow.cluster.convert(narrow.cluster.chrome.frame, to: narrow)
            XCTAssertGreaterThanOrEqual(compact.minX, DikizStyle.Spacing.clusterInset, "\(width)")
            XCTAssertLessThanOrEqual(compact.maxX, narrow.bounds.width - DikizStyle.Spacing.clusterInset, "\(width)")
        }
        _ = Offscreen.png(of: v, size: CGSize(width: 240, height: 420))
        XCTAssertNil(v.reader, "too small for the controls: back to the grid")
        XCTAssertNil(narrow.superview)
        v.showReader(at: 0)
        XCTAssertNil(v.reader, "and the reader does not open there")

        _ = Offscreen.png(of: v, size: size)
        v.showReader(at: 1)
        let keyed = try XCTUnwrap(v.reader)
        keyed.cancelOperation(nil)
        XCTAssertNil(v.reader, "Escape goes back to the grid")
    }

    func testComicReaderGoldens() async throws {
        let doc = try ArchiveInspector.open(url: fixture("demo.cbz"))
        let v = ComicView(doc: doc, pages: ComicBook.pages(of: doc), thumbnails: [])
        v.showReader(at: 1)
        let reader = try XCTUnwrap(v.reader)
        await reader.loading?.value
        XCTAssertNotNil(reader.image.image)
        try check(v, "reader-light")
        try check(v, "reader-dark", appearance: .darkAqua)
    }

    /// Pages beyond the first ones get their thumbnails later: visible ones for zip, all of them in
    /// one pass for tar (which can only be read from the front).
    func testComicThumbnailsLoadInTheBackground() async throws {
        let cbz = try ArchiveInspector.open(url: fixture("demo.cbz"))
        let page = try cbz.read(try XCTUnwrap(ComicBook.pages(of: cbz).first), limit: 1 << 20).data
        let names = (1...60).map { String(format: "p%03d.png", $0) }
        for (file, data) in [("a.cbz", Make.zip(names.map { .init(name: $0, data: page) })), ("a.cbt", Make.tar(names.map { ($0, page) }))] {
            let doc = try ArchiveInspector.open(data: data, name: file, depth: 0)
            let pages = ComicBook.pages(of: doc)
            XCTAssertEqual(pages.count, 60, file)
            XCTAssertEqual(ComicView.firstThumbnails(doc, pages, deadline: Date().addingTimeInterval(2)).filter { $0 != nil }.count, 24, file)
            let v = ComicView(doc: doc, pages: pages, thumbnails: [])
            v.frame = CGRect(origin: .zero, size: size)
            v.layoutSubtreeIfNeeded()
            func wait(_ what: String, _ done: () -> Bool) async throws {
                let deadline = Date().addingTimeInterval(5)
                while !done(), Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
                XCTAssertTrue(done(), "\(file): \(what)")
            }
            try await wait("first tile") { v.tiles[0].image != nil }
            if doc.isSequential {
                try await wait("all tiles") { v.tiles.allSatisfy { $0.image != nil } }
            } else {
                XCTAssertNil(v.tiles[59].image, "not visible yet")
                v.tiles[59].scrollToVisible(v.tiles[59].bounds)
                try await wait("last tile") { v.tiles[59].image != nil }
            }
        }
    }

    func testThumbnailGoldens() throws {
        for (file, name) in [("demo.cbz", "cbz"), ("demo.cbr", "cbr"), ("demo.cb7", "cb7"), ("demo.cbt", "cbt"),
                             ("dikiz_demo-1.2.0-py3-none-any.whl", "whl"), ("Dikiz.Demo.2.0.1.nupkg", "nupkg"),
                             ("dikiz-demo-0.9.1.gem", "gem"), ("dikiz-demo-0.4.2.crate", "crate"), ("dikiz-demo-0.3.0.vsix", "vsix"),
                             ("dikiz-demo.xpi", "xpi"), ("dikiz-demo.crx", "crx"), ("dikiz-web.war", "war"),
                             ("dikiz-demo_1.0-1_arm64.deb", "deb"), ("dikiz-demo-1.0-1.aarch64.rpm", "rpm")] {
            let i = ThumbnailInput(url: fixture(file), maximumSize: CGSize(width: 128, height: 128), scale: 2, contentType: nil)
            let d = try XCTUnwrap(try ArchiveThumbnails.drawing(for: i), name)
            XCTAssertLessThanOrEqual(d.contextSize.height, 128)
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: d, scale: 2))
            if let diff = Golden.checkImage(png, golden: golden("thumb-\(name).png")) { XCTFail("\(name): \(diff)") }
        }
        // Plain archives keep their system icon (plan: no thumbnail in the first version).
        let zip = ThumbnailInput(url: fixture("project.zip"), maximumSize: CGSize(width: 128, height: 128), scale: 2, contentType: nil)
        XCTAssertNil(try ArchiveThumbnails.drawing(for: zip))
        // A comic that cannot be read gives no drawing instead of an error.
        let bad = ThumbnailInput(url: URL(fileURLWithPath: "/nonexistent.cbz"), maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil)
        XCTAssertNil(try ArchiveThumbnails.drawing(for: bad))
    }
}

func entryText(_ text: String, name: String = "a.txt") -> EntryText {
    EntryText(decoded: text, name: name, encoding: "UTF-8", shownBytes: text.utf8.count, totalBytes: nil, truncated: false)
}

extension NSView {
    /// Text of the first text view below this view (the detail pane).
    func findText() -> String? {
        if let t = self as? NSTextView { return t.string }
        for s in subviews { if let t = s.findText() { return t } }
        return nil
    }

    func firstDescendant<T: NSView>(_ type: T.Type) -> T? {
        if let t = self as? T { return t }
        for s in subviews { if let t = s.firstDescendant(type) { return t } }
        return nil
    }
}
