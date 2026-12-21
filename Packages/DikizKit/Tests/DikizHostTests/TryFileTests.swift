import AppKit
import Core
import RenderKit
import SwiftUI
import TypeCatalog
import WebKit
import XCTest
@testable import DikizHost

final class RenderPlanTests: XCTestCase {
    func testPlansFollowTheCatalog() throws {
        let s = SharedSettings()
        let swift = RenderPlan.make(for: fixture("files/sample.swift"), settings: s)
        XCTAssertEqual(swift.entryID, Catalog.entry(forExtension: "swift")?.id)
        XCTAssertEqual(swift.preview.rawValue, Catalog.entry(forExtension: "swift")?.preview)
        XCTAssertEqual(swift.thumbnail?.rawValue, Catalog.entry(forExtension: "swift")?.thumbnail)
        XCTAssertTrue(swift.previewEnabled)
        XCTAssertEqual(swift.fileSize, Int64(try Data(contentsOf: fixture("files/sample.swift")).count))

        let docker = RenderPlan.make(for: fixture("files/Dockerfile"), settings: s)
        XCTAssertEqual(docker.entryID, Catalog.entry(for: fixture("files/Dockerfile"))?.id)
        XCTAssertEqual(docker.contentType, "public.data")
        XCTAssertEqual(docker.preview, .plainPreview, "Quick Look picks by type, not by the catalog's file name")
        XCTAssertEqual(docker.previewReach, .dikiz)
        XCTAssertFalse(docker.thumbnailReachable, "public.data never reaches a thumbnail extension")
        XCTAssertTrue(swift.thumbnailReachable)

        let unknown = RenderPlan.make(for: fixture("files/sample.zzqq"), settings: s)
        XCTAssertNil(unknown.entryID)
        XCTAssertNil(unknown.routedPreview, "Quick Look would not call us for an unknown extension")
        XCTAssertEqual(unknown.preview, .plainPreview)
        XCTAssertEqual(unknown.thumbnail, .plainThumbnail)
        XCTAssertEqual(unknown.previewReach, .notSent)
        XCTAssertFalse(unknown.thumbnailReachable)

        let folder = RenderPlan.make(for: fixture("files/folder"), settings: s)
        XCTAssertTrue(folder.isDirectory)
        XCTAssertEqual(folder.preview, .folderPreview)
        XCTAssertNil(folder.thumbnail)
    }

    func testPlansForTypesAppleKeepsOrNobodyClaims() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func plan(_ name: String) throws -> RenderPlan {
            let url = dir.appendingPathComponent(name)
            try Data("x\n".utf8).write(to: url)
            return RenderPlan.make(for: url, settings: SharedSettings())
        }
        for name in [".env", ".gitignore", "CHANGELOG"] {
            let p = try plan(name)
            XCTAssertEqual(p.preview, .plainPreview, name)
            XCTAssertEqual(p.previewReach, .dikiz, name)
        }
        XCTAssertEqual(try plan("a.txt").previewReach, .appleKeeps)
        XCTAssertEqual(try plan("README").previewReach, .appleKeeps)
        XCTAssertEqual(try plan("a.csv").previewReach, .appleKeeps)
        XCTAssertEqual(try plan("a.csv").preview, .dataPreview, "rendered here anyway")
        XCTAssertEqual(try plan("a.pdf").previewReach, .notSent)

        // A symbolic link is judged by what it points to.
        let link = dir.appendingPathComponent("link.swift")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture("files/sample.swift"))
        let linked = RenderPlan.make(for: link, settings: SharedSettings())
        XCTAssertEqual(linked.contentType, "public.swift-source")
        XCTAssertEqual(linked.previewReach, .dikiz)
    }

    /// An extension Dikiz imports is dyn.* until the app is registered, then it gets thumbnails.
    func testImportedExtensionsCountAsReachable() {
        let go = ImportedType(identifier: "org.golang.golang", extensions: ["go"], conformsTo: ["public.source-code"])
        let claims = DikizClaims(extensions: PredictorTests.dikiz, imports: [go], oracle: PredictorTests.oracle)
        let dyn = DynUTI.identifier(forFilenameExtension: "go")
        XCTAssertTrue(claims.thumbnailReachable(forType: dyn, extension: "go"))
        XCTAssertEqual(claims.preview(forType: dyn), .codePreview)
        XCTAssertFalse(claims.thumbnailReachable(forType: DynUTI.identifier(forFilenameExtension: "zzqq"), extension: "zzqq"))
        XCTAssertNil(claims.preview(forType: "com.adobe.pdf"))
    }

    func testFamilySwitchesAreHonoured() {
        var s = SharedSettings()
        s.disabledFamilies = ["code", "text"]
        let plan = RenderPlan.make(for: fixture("files/sample.swift"), settings: s)
        if plan.preview == .codePreview { XCTAssertFalse(plan.previewEnabled) }
        if plan.thumbnail == .textThumbnail { XCTAssertFalse(plan.thumbnailEnabled) }
        s.disabledFamilies = []
        s.plainThumbnailsEnabled = false
        XCTAssertFalse(RenderPlan.make(for: fixture("files/sample.zzqq"), settings: s).thumbnailEnabled)
    }

    func testEveryAppexIsDispatched() async throws {
        let url = fixture("files/sample.swift")
        for appex in Appex.allCases where appex.kind == .preview {
            let input = PreviewInput(url: url, contentType: "public.swift-source", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())
            do { _ = try await RenderRouter.previewView(appex: appex, input: input) }
            catch let e as RenderRouter.RouteError { XCTFail("\(appex): \(e)") }
            catch { /* a renderer may decline this file; routing is what is tested */ }
        }
        for appex in Appex.allCases where appex.kind == .thumbnail {
            for family in [nil, "markdown", "design", "ebook", "package"] as [String?] {
                let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 128, height: 128), scale: 2, contentType: nil)
                do { _ = try RenderRouter.thumbnail(appex: appex, input: input, family: family) }
                catch let e as RenderRouter.RouteError { XCTFail("\(appex): \(e)") }
                catch {}
            }
        }
        let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil)
        XCTAssertThrowsError(try RenderRouter.thumbnail(appex: .codePreview, input: input, family: nil))
    }

    func testPlanningIsCheap() {
        let url = fixture("files/sample.md")
        let ms = medianMs(runs: 9) { _ = RenderPlan.make(for: url, settings: SharedSettings()) }
        print("render plan median \(String(format: "%.2f", ms)) ms")
        XCTAssertLessThan(ms, 5)
    }
}

@MainActor
final class TryFileModelTests: XCTestCase {
    override func setUp() { _ = NSApplication.shared }

    /// Every fixture is valid, so every preview must show; a decline or a failure is a regression.
    func testRendersPreviewAndThumbnailForEachFixture() async throws {
        let thumbnails = ["sample.swift": true, "sample.md": true, "sample.json": true, "sample.yaml": true, "Dockerfile": true,
                          "notes": true, "sample.zzqq": true, "folder": false]
        for (name, hasThumbnail) in thumbnails.sorted(by: { $0.key < $1.key }) {
            let model = TryFileModel()
            await model.load(fixture("files/\(name)"), settings: SharedSettings())
            let plan = try XCTUnwrap(model.plan, name)
            if case .shown(let view) = model.preview {
                XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 480, height: 320)), name)
            } else { XCTFail("\(name): preview is \(model.preview)") }
            XCTAssertNotNil(model.previewMs, name)
            if hasThumbnail {
                if case .shown(let image, _) = model.thumbnail { XCTAssertGreaterThan(image.size.width, 0, name) }
                else { XCTFail("\(name): thumbnail is \(model.thumbnail)") }
            } else {
                XCTAssertNil(plan.thumbnail, name)
                if case .none = model.thumbnail {} else { XCTFail("\(name): no thumbnail appex, but \(model.thumbnail)") }
            }
            print("try \(name): preview=\(plan.preview.rawValue) \(model.previewMs ?? -1) ms, thumbnail=\(plan.thumbnail?.rawValue ?? "-") \(model.thumbnailMs ?? -1) ms")
        }
    }

    func testRefreshRendersOnlyWhenSettingsChanged() async throws {
        var s = SharedSettings()
        let model = TryFileModel()
        XCTAssertNil(model.refresh(settings: s), "no file yet")
        await model.load(fixture("files/sample.swift"), settings: s)
        guard case .shown(let first) = model.preview else { return XCTFail("no preview") }
        XCTAssertNil(model.refresh(settings: s), "nothing changed")

        s.maskEnvValues.toggle()
        let task = try XCTUnwrap(model.refresh(settings: s))
        if case .rendering = model.preview {} else { XCTFail("the old view must be gone before the new one is ready") }
        await task.value
        guard case .shown(let second) = model.preview else { return XCTFail("no preview") }
        XCTAssertFalse(first === second)
    }

    /// The preview here is the one Quick Look shows: the content over the Dikiz bar, which follows its switch in General
    /// (switching it renders again) and the pinned theme, as in the appex (AppexSupportTests).
    func testThePreviewHasTheDikizBarAsInQuickLook() async throws {
        var s = SharedSettings()
        let model = TryFileModel()
        await model.load(fixture("files/sample.swift"), settings: s)
        guard case .shown(let on) = model.preview, let withBar = on as? PreviewComposition else { return XCTFail("no composition") }
        XCTAssertNotNil(withBar.footer)
        XCTAssertNil(withBar.appearance, "the system theme: the bar follows the window")
        XCTAssertEqual(withBar.footer?.facts.last, PreviewFooter.size(of: fixture("files/sample.swift")))

        s.showPreviewFooter = false
        await model.refresh(settings: s)?.value
        guard case .shown(let off) = model.preview, let withoutBar = off as? PreviewComposition else { return XCTFail("no composition") }
        XCTAssertFalse(withBar === withoutBar, "the switch renders again")
        XCTAssertNil(withoutBar.footer)

        s.showPreviewFooter = true
        s.theme = .light
        await model.refresh(settings: s)?.value
        guard case .shown(let light) = model.preview else { return XCTFail("no preview") }
        XCTAssertEqual(light.appearance?.name, .aqua)
        model.appearance = .dark
        await model.refresh(settings: s)?.value
        guard case .shown(let dark) = model.preview else { return XCTFail("no preview") }
        XCTAssertEqual(dark.appearance?.name, .darkAqua, "the picker here wins over General, for the bar too")
    }

    /// Renderers choose colours from settings.theme, so the picker has to change that.
    func testAppearancePickerOverridesTheTheme() async throws {
        var s = SharedSettings()
        s.theme = .light
        XCTAssertEqual(TryFileModel.Appearance.dark.applied(to: s).theme, .dark)
        XCTAssertEqual(TryFileModel.Appearance.light.applied(to: SharedSettings()).theme, .light)
        XCTAssertEqual(TryFileModel.Appearance.fromSettings.applied(to: s), s)

        let model = TryFileModel()
        await model.load(fixture("files/sample.swift"), settings: s)
        guard case .shown(let before) = model.preview else { return XCTFail("no preview") }
        model.appearance = .dark
        await model.refresh(settings: s)?.value
        guard case .shown(let after) = model.preview else { return XCTFail("no preview") }
        XCTAssertFalse(before === after, "rendered again with the dark theme")
        XCTAssertNil(model.refresh(settings: s))
    }

    /// WKWebView registers for file drags; hosted in the pane it must not take the next drop.
    func testHostedPreviewsDoNotTakeDrops() {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertFalse(web.registeredDraggedTypes.isEmpty, "the reason PreviewContainerView exists")
        let wrapper = NSView(frame: web.frame)
        wrapper.addSubview(web)
        let container = PreviewContainerView(frame: web.frame)
        container.show(wrapper)
        let window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = container
        XCTAssertTrue(web.registeredDraggedTypes.isEmpty)
        container.show(NSTextField(labelWithString: "next"))
        XCTAssertEqual(container.subviews.count, 1, "the previous preview is removed")
    }

    func testFamilySwitchAndOverride() async throws {
        var s = SharedSettings()
        s.disabledFamilies = Set(Appex.allCases.map(\.family))
        let model = TryFileModel()
        await model.load(fixture("files/sample.swift"), settings: s)
        if case .disabled = model.preview {} else { XCTFail("preview should be off") }
        if case .disabled = model.thumbnail {} else { XCTFail("thumbnail should be off") }
        model.ignoreSwitches = true
        await model.render(settings: s)
        if case .disabled = model.preview { XCTFail("override renders anyway") }
        model.clear()
        XCTAssertNil(model.plan)
    }

    func testMissingAndGarbageFilesDoNotHang() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("try-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var rng = SeededRNG(seed: 7)
        let seeds = try ["sample.swift", "sample.md", "sample.json"].map { try Data(contentsOf: fixture("files/\($0)")) }
        var worst = 0.0
        for i in 0..<30 {
            let ext = ["swift", "md", "json", "yaml", "zzqq", ""][i % 6]
            let url = dir.appendingPathComponent("g\(i)" + (ext.isEmpty ? "" : ".\(ext)"))
            try mutate(seeds[i % 3], rng: &rng).write(to: url)
            let model = TryFileModel()
            let t = Date()
            await model.load(url, settings: SharedSettings())
            worst = max(worst, Date().timeIntervalSince(t))
        }
        let model = TryFileModel()
        await model.load(dir.appendingPathComponent("does-not-exist.swift"), settings: SharedSettings())
        XCTAssertNotNil(model.plan)
        print("garbage files: worst \(Int(worst * 1000)) ms")
        XCTAssertLessThan(worst, Limits.previewFirstContentBudget)
    }
}

/// Property lists: TextThumbnail draws the masked XML text (build 5 found Apple's thumbnail showing a
/// LaunchAgent's API_TOKEN and DB_PASSWORD). Whether Quick Look hands .plist to Dikiz is measured after install.
final class PlistThumbnailRouteTests: XCTestCase {
    func testLaunchAgentPlistGetsAMaskedTextThumbnail() throws {
        XCTAssertEqual(Catalog.entry(forExtension: "plist")?.thumbnail, "TextThumbnail")
        XCTAssertEqual(Catalog.entry(forExtension: "entitlements")?.thumbnail, "TextThumbnail")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plist-route-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let agent: [String: Any] = ["Label": "works.halil.example.agent",
                                    "EnvironmentVariables": ["API_TOKEN": "FAKEapiTOKEN0123456789abcdefXYZ", "DB_PASSWORD": "FAKEdbPASS0001"]]
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let url = dir.appendingPathComponent("agent-\(format.rawValue).plist")
            try PropertyListSerialization.data(fromPropertyList: agent, format: format, options: 0).write(to: url)
            let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil)
            let drawing = try XCTUnwrap(try RenderRouter.thumbnail(appex: .textThumbnail, input: input, family: "data"), "\(format)")
            XCTAssertEqual(drawing.badge, "PLIST")
            let png = try XCTUnwrap(ThumbnailCanvas.png(of: drawing, scale: 1))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
            // Text was drawn: the page holds dark pixels, not only white and the border.
            var dark = 0
            for y in stride(from: 8, to: rep.pixelsHigh - 8, by: 2) {
                for x in stride(from: 8, to: rep.pixelsWide - 8, by: 2) where (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.6 { dark += 1 }
            }
            XCTAssertGreaterThan(dark, 50, "\(format)")
        }
    }
}
