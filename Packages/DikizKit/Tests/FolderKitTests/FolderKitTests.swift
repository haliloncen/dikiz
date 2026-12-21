import AppKit
import Core
import RenderKit
import XCTest
@testable import FolderKit

func golden(_ name: String, file: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("Fixtures/golden/\(name)")
}

/// Builds a folder tree in the temporary directory with fixed sizes and dates (no fixtures
/// with hidden files, links or packages in git).
final class TempTree {
    let root: URL
    init(_ name: String = "Sample") throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("folderkit-\(UUID().uuidString)").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    static let date = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 00:00 UTC

    func file(_ path: String, bytes: Int, days: Double = 0) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Self.date.addingTimeInterval(days * 86_400)], ofItemAtPath: url.path)
    }
    /// Directory dates last: writing children changes them.
    func stampFolders() throws {
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])!
        for case let u as URL in e where (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            try FileManager.default.setAttributes([.modificationDate: Self.date], ofItemAtPath: u.path)
        }
    }
    static func sample() throws -> TempTree {
        let t = try TempTree()
        try t.file("notes.txt", bytes: 1200)
        try t.file("file10.txt", bytes: 10, days: 2)
        try t.file("file2.txt", bytes: 20, days: 1)
        try t.file("photo.png", bytes: 250_000, days: 3)
        try t.file("data.zzunknown", bytes: 5)
        try t.file("README", bytes: 300)
        try t.file(".hidden", bytes: 42)
        try t.file("Sources/a.swift", bytes: 1000)
        try t.file("Sources/deep/b.swift", bytes: 2000)
        try t.file("Çizimler/ışık.svg", bytes: 700)
        try t.file("Demo.app/Contents/Info.plist", bytes: 900)
        try FileManager.default.createSymbolicLink(atPath: t.root.appendingPathComponent("link-to-sources").path, withDestinationPath: "Sources")
        let stamp = timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0)
        XCTAssertEqual(lutimes(t.root.appendingPathComponent("link-to-sources").path, [stamp, stamp]), 0)
        try t.stampFolders()
        return t
    }
}

func input(_ url: URL) -> PreviewInput {
    PreviewInput(url: url, contentType: "public.folder", catalogEntryID: "folder", catalogFamily: "folder", settings: SharedSettings())
}

final class FolderListingTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    func testListsMetadataWithoutFollowingLinks() throws {
        let t = try TempTree.sample()
        let l = try FolderLister.list(path: t.root.path, deadline: Date().addingTimeInterval(5))
        XCTAssertEqual(l.totalCount, 11)
        XCTAssertFalse(l.isTruncated)
        let byName = Dictionary(uniqueKeysWithValues: l.entries.map { ($0.name, $0) })
        XCTAssertEqual(byName["photo.png"]?.size, 250_000)
        XCTAssertEqual(byName["photo.png"]?.kind, .file)
        XCTAssertEqual(byName["Sources"]?.kind, .folder)
        XCTAssertEqual(byName["link-to-sources"]?.kind, .symlink)
        XCTAssertEqual(byName[".hidden"]?.hidden, true)
        XCTAssertEqual(byName["notes.txt"]?.hidden, false)
        XCTAssertEqual(byName["notes.txt"]?.modified, TempTree.date)
        XCTAssertNotNil(byName["Çizimler"])
    }

    func testHiddenFlagAndColonNames() throws {
        let t = try TempTree()
        try t.file("flagged.txt", bytes: 1)
        XCTAssertEqual(chflags(t.root.appendingPathComponent("flagged.txt").path, UInt32(UF_HIDDEN)), 0)
        let l = try FolderLister.list(path: t.root.path, deadline: Date().addingTimeInterval(5))
        XCTAssertEqual(l.entries.first?.hidden, true)
        XCTAssertEqual(FolderEntry(name: "a:b", kind: .file, size: 0, modified: nil, hidden: false, dataless: false).displayName, "a/b")
    }

    func testErrors() throws {
        let t = try TempTree()
        try t.file("x.txt", bytes: 1)
        let soon = Date().addingTimeInterval(1)
        XCTAssertThrowsError(try FolderLister.list(path: t.root.appendingPathComponent("x.txt").path, deadline: soon)) {
            XCTAssertEqual($0 as? FolderError, .notAFolder)
        }
        XCTAssertThrowsError(try FolderLister.list(path: "/nonexistent-dikiz", deadline: soon)) {
            XCTAssertEqual($0 as? FolderError, .unreadable(ENOENT))
        }
        let locked = t.root.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertThrowsError(try FolderLister.list(path: locked.path, deadline: soon)) {
            XCTAssertEqual($0 as? FolderError, .unreadable(EACCES))
        }
        XCTAssertFalse(FolderSizer.measure(path: t.root.path, deadline: soon).complete) // lower bound
    }

    func testRecursiveSizes() throws {
        let t = try TempTree.sample()
        let s = FolderSizer.measure(path: t.root.appendingPathComponent("Sources").path, deadline: Date().addingTimeInterval(5))
        XCTAssertEqual(s, FolderSize(bytes: 3000, files: 2, complete: true))
        let all = FolderSizer.measure(path: t.root.path, deadline: Date().addingTimeInterval(5))
        XCTAssertEqual(all.bytes, 1200 + 10 + 20 + 250_000 + 5 + 300 + 42 + 3000 + 700 + 900) // the link adds nothing
        let cancelled = CancelFlag(); cancelled.cancel()
        XCTAssertTrue(cancelled.isCancelled)
    }

    func testPrivacyProtectedFoldersAreNotRecursed() {
        let home = "/Users/someone"
        for p in ["/", "/Users", "/Users/someone", "/Users/someone/", "/Users/someone/Library", "/Users/someone/Library/Containers",
                  "/Users/someone/Library/Containers/app.x", "/Users/someone/Library/Mobile Documents/x"] {
            XCTAssertFalse(FolderSizer.mayRecurse(into: p, home: home), p)
        }
        for p in ["/Users/someone/Projects", "/Users/someone2", "/Applications", "/Users/someone/Library/Fonts", "/Users/someone/Documents/a"] {
            XCTAssertTrue(FolderSizer.mayRecurse(into: p, home: home), p)
        }
    }

    func testCapAndDeadline() throws {
        let t = try TempTree()
        for i in 0..<600 { try Data().write(to: t.root.appendingPathComponent("f\(i)")) }
        let capped = try FolderLister.list(path: t.root.path, limit: 100, deadline: Date().addingTimeInterval(5))
        XCTAssertEqual(capped.entries.count, 100)
        XCTAssertEqual(capped.totalCount, 600)
        XCTAssertTrue(capped.isTruncated)
        let late = try FolderLister.list(path: t.root.path, deadline: .distantPast)
        XCTAssertLessThan(late.entries.count, 600)
        XCTAssertTrue(late.isTruncated)
    }

    /// Odd names and structures: 200+ generated trees, no crash, each well under 1 s.
    func testFuzzNames() throws {
        let t = try TempTree()
        var rng = SystemRandomNumberGenerator()
        let alphabet = Array("ab .:-_%@ıİğ日本🙂\u{200F}\u{0301}\n\t\\\"'")
        for i in 0..<220 {
            let dir = t.root.appendingPathComponent("case\(i)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for _ in 0..<Int.random(in: 0...6, using: &rng) {
                let name = String((0..<Int.random(in: 1...40, using: &rng)).map { _ in alphabet.randomElement(using: &rng)! })
                let path = dir.path + "/" + name
                switch Int.random(in: 0...3, using: &rng) {
                case 0: mkdir(path, 0o755)
                case 1: symlink(name, path)   // self-referencing link
                case 2: mkfifo(path, 0o644)
                default: FileManager.default.createFile(atPath: path, contents: Data(count: 3))
                }
            }
            let start = Date()
            let l = try FolderLister.list(path: dir.path, deadline: start.addingTimeInterval(1))
            _ = FolderSizer.measure(path: dir.path, deadline: start.addingTimeInterval(1))
            XCTAssertFalse(l.isTruncated)
            XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
        }
    }

    func testTurkishStrings() {
        let turkish = L10n.table.table("tr")
        XCTAssertFalse(turkish.isEmpty)
        for (key, en) in L10n.table.table("en") {
            let tr = turkish[key] ?? ""
            XCTAssertFalse(tr.isEmpty, key)
            XCTAssertEqual(en.components(separatedBy: "%").count, tr.components(separatedBy: "%").count, en)
        }
        let us = Locale(identifier: "en_US")
        XCTAssertEqual([0, 629, 1200, 250_000].map { L10n.bytes($0, locale: us) }, ["0 bytes", "629 bytes", "1 KB", "250 KB"])
        L10n.forcedLanguage = "tr"
        XCTAssertEqual(L10n.bytes(629), "629 bayt")
        XCTAssertEqual(L10n.f("Showing %d of %d items", 5, 9), "9 öğenin 5 tanesi gösteriliyor")
    }
}

final class FolderViewTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    @MainActor
    func makeSample(_ t: TempTree, showHidden: Bool = false) throws -> FolderView {
        let l = try FolderLister.list(path: t.root.path, deadline: Date().addingTimeInterval(5))
        return FolderView(path: t.root.path, listing: l, sizes: FolderPreview.firstSizes(l, in: t.root.path, budget: 5), recursionAllowed: true,
                          showHidden: showHidden, format: FolderFormat(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!))
    }

    @MainActor
    func testRowsSortingAndHiddenToggle() throws {
        let t = try TempTree.sample()
        let v = try makeSample(t)
        let names = { v.visibleRoots.map(\.entry.name) }
        XCTAssertEqual(names(), ["Çizimler", "data.zzunknown", "Demo.app", "file2.txt", "file10.txt", "link-to-sources", "notes.txt", "photo.png", "README", "Sources"])
        XCTAssertTrue(v.summary.hasPrefix("10 items · 2 folders, 8 files · "), v.summary)
        XCTAssertFalse(v.summary.contains("at least"), v.summary)
        // Regular files, the link, and the files inside Sources, Çizimler and Demo.app.
        XCTAssertTrue(v.summary.hasSuffix(" in 11 files"), v.summary)
        XCTAssertFalse(v.hiddenSwitch.isHidden)
        XCTAssertEqual(v.hiddenSwitch.title, "Show hidden files (1)")
        XCTAssertTrue(v.header.accessories.first === v.hiddenSwitch, "the switch sits in the header's accessory slot")
        XCTAssertEqual(v.header.title, "Sample")
        v.hiddenSwitch.toggle()
        XCTAssertTrue(names().contains(".hidden"))
        XCTAssertTrue(v.summary.hasPrefix("11 items"))
        XCTAssertEqual(v.header.facts, v.summary)
        v.hiddenSwitch.toggle()
        XCTAssertFalse(names().contains(".hidden"))
        v.sort(by: .size, ascending: false)
        XCTAssertEqual(Array(names().prefix(3)), ["photo.png", "Sources", "notes.txt"])
        v.sort(by: .date, ascending: false)
        XCTAssertEqual(names().first, "photo.png")
        v.sort(by: .name, ascending: false)
        XCTAssertEqual(names().first, "Sources")
        let app = try XCTUnwrap(v.nodes.first { $0.entry.name == "Demo.app" })
        XCTAssertTrue(app.isPackage)
        XCTAssertFalse(app.isExpandable)
        XCTAssertFalse(try XCTUnwrap(v.nodes.first { $0.entry.name == "link-to-sources" }).isExpandable)
    }

    /// Names, dates and structure (kind texts and byte units follow the system language).
    @MainActor
    func testListingGolden() throws {
        let t = try TempTree.sample()
        let v = try makeSample(t, showHidden: true)
        let text = v.visibleRoots.map { n in
            let bytes = n.isDirectory ? n.size?.bytes ?? -1 : n.entry.size
            return "\(n.entry.name)\t\(n.entry.kind.rawValue)\(n.isPackage ? "/package" : "")\t\(bytes)\t\(v.text(for: n, .date).replacingOccurrences(of: "\u{202F}", with: " "))"
        }.joined(separator: "\n") + "\n"
        XCTAssertNil(Golden.checkText(text, golden: golden("sample.listing.txt")))
    }

    @MainActor
    func testPreviewRendersAndExpands() async throws {
        let t = try TempTree.sample()
        let made = try await FolderPreview.makeView(for: input(t.root))
        let v = try XCTUnwrap(made as? FolderView)
        let size = CGSize(width: 820, height: 460)
        let png = try XCTUnwrap(Offscreen.png(of: v, size: size))
        let sources = try XCTUnwrap(v.nodes.first { $0.entry.name == "Sources" })
        v.expand(sources)
        let start = Date()
        while (sources.children == nil || !v.isSettled) && Date().timeIntervalSince(start) < 10 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(sources.children?.map(\.entry.name).sorted(), ["a.swift", "deep"])
        XCTAssertEqual(sources.children?.first { $0.entry.name == "deep" }?.size, FolderSize(bytes: 2000, files: 1, complete: true))
        let expanded = try XCTUnwrap(Offscreen.png(of: v, size: size))
        XCTAssertNotEqual(png, expanded)
        let dark = try XCTUnwrap(Offscreen.png(of: v, size: size, appearance: NSAppearance(named: .darkAqua)))
        XCTAssertEqual(v.header.frame.minY, 0)
        XCTAssertEqual(v.header.frame.height, DikizStyle.Size.headerHeight, accuracy: 6, "one header line")
        XCTAssertEqual(v.hiddenSwitch.frame.maxX, size.width - DikizStyle.Spacing.headerPaddingX, accuracy: 0.5, "the switch ends the line")
        XCTAssertTrue(v.hiddenSwitch.showsTitle)
        if let dir = ProcessInfo.processInfo.environment["DIKIZ_DIAGRAM_DUMP"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("folder.png"))
            try expanded.write(to: URL(fileURLWithPath: dir).appendingPathComponent("folder-expanded.png"))
            try dark.write(to: URL(fileURLWithPath: dir).appendingPathComponent("folder-dark.png"))
        }
    }

    /// At 420 wide (and in Turkish, whose label is longer) the totals stay readable: the switch takes at most
    /// 45% of the line and its text gives way first.
    @MainActor
    func testNarrowHeaderKeepsTheTotals() async throws {
        for language in ["en", "tr"] {
            L10n.forcedLanguage = language
            let t = try TempTree.sample()
            let made = try await FolderPreview.makeView(for: input(t.root))
            let v = try XCTUnwrap(made as? FolderView)
            for width in [420.0, 300] {
                _ = try XCTUnwrap(Offscreen.png(of: v, size: CGSize(width: width, height: 400)))
                let line = width - 2 * DikizStyle.Spacing.headerPaddingX
                XCTAssertGreaterThanOrEqual(v.header.factsField.frame.width, 60, "\(language) \(width)")
                XCTAssertLessThanOrEqual(v.hiddenSwitch.frame.width, line * 0.45 + 0.5, "\(language) \(width)")
                XCTAssertFalse(v.hiddenSwitch.isHidden)
                XCTAssertLessThanOrEqual(v.header.factsField.frame.maxX, v.hiddenSwitch.frame.minX, "\(language) \(width)")
            }
        }
    }

    @MainActor
    func testEmptyUnreadableAndNonFolders() async throws {
        let t = try TempTree("Empty")
        let empty = try await FolderPreview.makeView(for: input(t.root))
        XCTAssertEqual((empty as? FolderView)?.summary, "0 items")
        XCTAssertNotNil(Offscreen.png(of: empty, size: CGSize(width: 320, height: 200)))
        try t.file("x.bin", bytes: 1)
        let file = try await FolderPreview.makeView(for: input(t.root.appendingPathComponent("x.bin")))
        XCTAssertEqual((file as? CardView)?.kind, .error)
        let missing = try await FolderPreview.makeView(for: input(t.root.appendingPathComponent("gone")))
        XCTAssertEqual((missing as? CardView)?.kind, .error)
        XCTAssertTrue((empty as? FolderView)?.hiddenSwitch.isHidden == true, "no hidden files, no switch")
    }

    /// More items than rows: the header counts the folder, not the rows, and sizes are lower bounds.
    @MainActor
    func testSummaryOfCutListing() throws {
        let t = try TempTree()
        for i in 0..<30 { try t.file("f\(i)", bytes: 100) }
        for i in 0..<5 { try t.file(".h\(i)", bytes: 100) }
        try t.file("a/x", bytes: 1000)
        let format = FolderFormat(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
        func view(_ l: FolderListing, hidden: Bool = false) -> FolderView {
            FolderView(path: t.root.path, listing: l, sizes: FolderPreview.firstSizes(l, in: t.root.path, budget: 5), recursionAllowed: true,
                       showHidden: hidden, format: format)
        }
        var l = try FolderLister.list(path: t.root.path, limit: 10, deadline: Date().addingTimeInterval(5))
        XCTAssertEqual(l.entries.count, 10) // 5 hidden, the folder, 4 files
        XCTAssertEqual(view(l).summary, "31 items · at least 1 KB in 5 files · Showing 10 of 36 items")
        XCTAssertTrue(view(l, hidden: true).summary.hasPrefix("36 items · at least "))
        l.countComplete = false
        XCTAssertEqual(view(l).summary, "at least 31 items · at least 1 KB in 5 files · Showing the first 10 items")
    }

    /// Leaving the window stops the sizing; coming back finishes it.
    @MainActor
    func testSizingResumesInANewWindow() async throws {
        let t = try TempTree.sample()
        let l = try FolderLister.list(path: t.root.path, deadline: Date().addingTimeInterval(5))
        let v = FolderView(path: t.root.path, listing: l, sizes: [:], recursionAllowed: true)
        func settle() async throws {
            let start = Date()
            while !v.isSettled && Date().timeIntervalSince(start) < 10 { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertTrue(v.isSettled)
        }
        func window() -> NSWindow { // never shown
            let w = NSWindow(contentRect: v.bounds, styleMask: [.titled], backing: .buffered, defer: true)
            w.isReleasedWhenClosed = false
            return w
        }
        let first = window(), second = window()
        first.contentView?.addSubview(v)
        v.startSizing()
        XCTAssertFalse(v.isSettled)
        v.removeFromSuperview()
        try await settle()
        XCTAssertTrue(v.nodes.contains { $0.isDirectory && $0.size == nil })
        XCTAssertFalse(v.summary.contains("calculating"), v.summary)
        second.contentView?.addSubview(v)
        XCTAssertFalse(v.isSettled)
        try await settle()
        XCTAssertFalse(v.nodes.contains { $0.isDirectory && $0.size == nil })
        XCTAssertFalse(v.summary.contains("at least"), v.summary)
        v.removeFromSuperview()
    }

    /// 20,000 files plus 200 subfolders: first content inside the 5 s budget (median of 5 warm runs).
    @MainActor
    func testLargeFolderPerformance() async throws {
        let t = try TempTree("Large")
        for i in 0..<20_000 { XCTAssertTrue(FileManager.default.createFile(atPath: t.root.path + "/file-\(i).txt", contents: nil)) }
        for d in 0..<200 {
            let dir = t.root.path + "/dir-\(d)"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for i in 0..<20 { FileManager.default.createFile(atPath: dir + "/\(i).bin", contents: Data(count: 10)) }
        }
        var times: [Double] = []
        for run in 0..<6 {
            let start = Date()
            let view = try await FolderPreview.makeView(for: input(t.root))
            XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 820, height: 560)))
            if run > 0 { times.append(Date().timeIntervalSince(start) * 1000) }
            XCTAssertTrue(try XCTUnwrap(view as? FolderView).summary.contains("Showing 10000 of 20200 items") ||
                          (view as! FolderView).summary.contains("Showing 10,000 of 20,200 items"), (view as! FolderView).summary)
        }
        let small = try TempTree.sample()
        var smallTimes: [Double] = []
        for run in 0..<8 {
            let start = Date()
            let view = try await FolderPreview.makeView(for: input(small.root))
            XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 820, height: 560)))
            if run > 0 { smallTimes.append(Date().timeIntervalSince(start) * 1000) }
        }
        times.sort(); smallTimes.sort()
        print("FOLDER-PERF large_20200_items_first_content_ms=\(Int(times[times.count / 2])) small_11_items_ms=\(Int(smallTimes[smallTimes.count / 2]))")
        XCTAssertLessThan(times[times.count / 2], Limits.previewFirstContentBudget * 1000)
    }
}
