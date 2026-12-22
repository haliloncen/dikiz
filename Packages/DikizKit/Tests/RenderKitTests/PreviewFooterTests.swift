import AppKit
import Core
import UniformTypeIdentifiers
import XCTest
@testable import RenderKit

/// A canvas stand-in for a module's content: a gradient that shows where the content ends.
private final class ContentCanvas: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSGradient(starting: NSColor(white: dark ? 0.10 : 1, alpha: 1), ending: NSColor(calibratedRed: 0.35, green: 0.55, blue: dark ? 0.5 : 0.9, alpha: 1))?
            .draw(in: bounds, angle: 20)
    }
}

/// The Dikiz bar (`PreviewFooter`) and the view every preview is shown in (`PreviewComposition`).
final class PreviewFooterTests: XCTestCase {
    private static let goldens = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/golden")
    private static let looks: [(name: String, appearance: NSAppearance?)] = [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))]

    override func tearDown() {
        ChromeEnvironment.contrastOverride = nil
        L10n.forcedLanguage = nil
        super.tearDown()
    }

    @MainActor
    private func footer(_ facts: [String] = ["Swift Source", "4 KB"]) -> PreviewFooter {
        PreviewFooter(brand: Brand.displayName, facts: facts, label: PreviewFooter.label(brand: Brand.displayName, facts: facts))
    }

    /// A module's content with a floating cluster over its canvas, as the 3MF and G-code previews have it.
    @MainActor
    private func sampleContent() -> (content: NSView, cluster: FloatingCluster) {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 300)), canvas = ContentCanvas(frame: content.bounds)
        canvas.autoresizingMask = [.width, .height]
        content.addSubview(canvas)
        let cluster = FloatingCluster(label: "Plate controls", items: [
            .primary(ClusterPullDown(items: ["Plate 1", "Plate 2"], label: "Plate", title: { "Plate \($0 + 1) of 2" })),
        ])
        cluster.install(over: canvas)
        return (content, cluster)
    }

    // MARK: The bar

    /// The bar as every preview has it, in light and dark (goldens added with the bar, 2026-12-21).
    @MainActor
    func testFooterGoldens() throws {
        for look in Self.looks {
            let png = try XCTUnwrap(Offscreen.png(of: footer(), size: CGSize(width: 520, height: PreviewFooter.height), appearance: look.appearance))
            XCTAssertNil(Golden.checkImage(png, golden: Self.goldens.appendingPathComponent("footer-\(look.name).png")), look.name)
        }
    }

    /// A preview with its cluster and the bar: the cluster stays on the content, above the bar.
    @MainActor
    func testCompositionGoldens() throws {
        for look in Self.looks {
            let root = PreviewComposition(content: sampleContent().content, footer: footer(["3D Manufacturing Format", "7 KB"]))
            let png = try XCTUnwrap(Offscreen.png(of: root, size: CGSize(width: 600, height: 300), appearance: look.appearance))
            XCTAssertNil(Golden.checkImage(png, golden: Self.goldens.appendingPathComponent("composition-\(look.name).png")), look.name)
        }
    }

    /// The facts give way from the left: the first one is cut at its tail, then only the last one (the size) stays, then
    /// none; the app's name and icon stay, and nothing overlaps.
    @MainActor
    func testFooterGivesWayInOrder() throws {
        let bar = footer(["Web Open Font Format 2.0 font", "12 KB"])
        let font = DikizStyle.Font.secondary, pad = DikizStyle.Spacing.headerPaddingX
        let brandEnd = bar.parts(forWidth: 900).brand.maxX
        func width(forRoom room: CGFloat) -> CGFloat { (room + brandEnd + DikizStyle.Spacing.headerItem + pad).rounded(.up) }
        let all = PreviewFooter.width("Web Open Font Format 2.0 font · 12 KB", font)
        let tail = PreviewFooter.width(" · 12 KB", font)

        let whole = bar.parts(forWidth: width(forRoom: all))
        XCTAssertEqual(whole.factsText, "Web Open Font Format 2.0 font · 12 KB")
        let cut = bar.parts(forWidth: width(forRoom: all - 40))
        XCTAssertTrue(cut.factsText.hasSuffix("… · 12 KB") && cut.factsText.hasPrefix("Web Open"), cut.factsText)
        let last = bar.parts(forWidth: width(forRoom: tail + PreviewFooter.leastFact - 2))
        XCTAssertEqual(last.factsText, "12 KB")
        let none = bar.parts(forWidth: width(forRoom: 10))
        XCTAssertNil(none.facts)

        for w in [900, width(forRoom: all), width(forRoom: all - 40), width(forRoom: tail + PreviewFooter.leastFact - 2), PreviewComposition.minimumWidth] {
            let parts = bar.parts(forWidth: w)
            let note = "width \(w)"
            XCTAssertEqual(parts.icon, NSRect(x: pad, y: 4, width: DikizStyle.Size.footerIcon, height: DikizStyle.Size.footerIcon), note)
            XCTAssertEqual(parts.brand.width, PreviewFooter.width(Brand.displayName, DikizStyle.Font.footerBrand), note)
            XCTAssertGreaterThan(parts.brand.minX, parts.icon.maxX, note)
            guard let facts = parts.facts else { return XCTFail(note) }
            XCTAssertEqual(facts.maxX, w - pad, accuracy: 0.5, note)
            XCTAssertGreaterThanOrEqual(facts.minX, parts.brand.maxX + DikizStyle.Spacing.headerItem - 0.5, note)
            XCTAssertLessThanOrEqual(PreviewFooter.width(parts.factsText, font), facts.width + 0.5, "\(note): \(parts.factsText)")
            XCTAssertTrue(parts.factsText.hasSuffix("12 KB"), note)
            for rect in [parts.icon, parts.brand, facts] {
                XCTAssertTrue(rect.minY >= 0 && rect.maxY <= PreviewFooter.height - 1, "\(note): \(rect) leaves the bar or covers its hairline")
            }
        }
    }

    /// VoiceOver finds one element that says everything; the tooltip says the same.
    @MainActor
    func testFooterIsOneAccessibilityElement() {
        L10n.forcedLanguage = "en"
        let bar = footer()
        XCTAssertTrue(bar.isAccessibilityElement())
        XCTAssertEqual(bar.accessibilityRole(), .staticText)
        XCTAssertEqual(bar.accessibilityLabel(), "Previewed by Dikiz, Swift Source, 4 KB")
        XCTAssertEqual(bar.toolTip, bar.accessibilityLabel())
        XCTAssertTrue(bar.subviews.isEmpty, "nothing else in the bar for VoiceOver to stop at")
        L10n.forcedLanguage = "tr"
        XCTAssertEqual(PreviewFooter.label(brand: Brand.displayName, facts: ["Swift kaynağı", "4 KB"]), "Dikiz ile önizleniyor, Swift kaynağı, 4 KB")
    }

    /// The bar's words in every language and the pseudo one (English 40 % longer): VoiceOver's text keeps the app's name
    /// untranslated and the facts, and at the narrowest width the bar is shown at, a long kind gives way to the size, which
    /// stays whole and clear of the name.
    @MainActor
    func testFooterInEveryLanguage() throws {
        for code in AppLanguages.all + [AppLanguages.pseudo] {
            L10n.forcedLanguage = code
            let kind = L10n.f("%@ file", "GCODE"), size = L10n.bytes(987_654_321)
            XCTAssertTrue(kind.contains("GCODE") && !size.isEmpty, code)
            let label = PreviewFooter.label(brand: Brand.displayName, facts: [kind, size])
            XCTAssertTrue(label.contains(Brand.displayName) && label.hasSuffix(", \(kind), \(size)"), "\(code): \(label)")
            if code != "en" { XCTAssertNotEqual(L10n.t("Previewed by %@"), "Previewed by %@", "\(code) is not translated") }
            let bar = footer(["\(kind) (\(kind))", size])
            let parts = bar.parts(forWidth: PreviewComposition.minimumWidth)
            let facts = try XCTUnwrap(parts.facts, code)
            XCTAssertTrue(parts.factsText.hasSuffix(size), "\(code): \(parts.factsText)")
            XCTAssertGreaterThanOrEqual(facts.minX, parts.brand.maxX + DikizStyle.Spacing.headerItem - 0.5, code)
        }
    }

    /// The bar follows the preview's appearance (a pinned theme sets one) and Increase Contrast: it redraws on both, and
    /// draws its own ground.
    @MainActor
    func testFooterFollowsAppearanceAndContrast() throws {
        let bar = footer()
        bar.appearance = NSAppearance(named: .aqua) // not the Mac's, which may be dark already
        // In a window that is never ordered in: the bar is layer-backed there, as in Quick Look, and its layer says what
        // needs drawing.
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 520, height: PreviewFooter.height), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = bar
        // A Mac that is dark already would see no change below.
        bar.appearance = NSAppearance(named: .aqua)
        window.displayIfNeeded()
        let layer = try XCTUnwrap(bar.layer)
        layer.displayIfNeeded()
        XCTAssertFalse(layer.needsDisplay())
        NotificationCenter.default.post(name: ChromeEnvironment.didChange, object: nil)
        XCTAssertTrue(layer.needsDisplay(), "Increase Contrast or the chrome mode changed")
        layer.displayIfNeeded()
        bar.appearance = NSAppearance(named: .darkAqua)
        XCTAssertTrue(layer.needsDisplay(), "the appearance changed")
        window.contentView = nil
        window.close()

        func pixel(_ png: Data, x: Int, y: Int) throws -> NSColor {
            let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
            let scale = rep.pixelsWide / 520
            return try XCTUnwrap(rep.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB))
        }
        var grounds: [String: NSColor] = [:]
        for contrast in [false, true] {
            ChromeEnvironment.contrastOverride = contrast
            for look in Self.looks {
                let appearance = try XCTUnwrap(look.appearance)
                let png = try XCTUnwrap(Offscreen.png(of: bar, size: bar.frame.size, appearance: appearance))
                let drawn = try pixel(png, x: 260, y: 18), wanted = DikizStyle.Context(appearance).resolve(DikizStyle.footerFill)
                XCTAssertEqual(drawn.redComponent, wanted.redComponent, accuracy: 0.02, "\(look.name) contrast=\(contrast)")
                grounds["\(look.name)\(contrast)"] = drawn
            }
        }
        XCTAssertLessThan(grounds["darkfalse"]!.redComponent, grounds["lightfalse"]!.redComponent)
        XCTAssertLessThan(grounds["lighttrue"]!.redComponent, grounds["lightfalse"]!.redComponent, "a stronger grey under Increase Contrast")
    }

    // MARK: The file's facts

    func testFactsOfAFile() throws {
        L10n.forcedLanguage = "en"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-footer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // A type the system does not know: its extension.
        let unknown = dir.appendingPathComponent("toolpath.dikizfootertest")
        try Data(count: 4_200).write(to: unknown)
        let dyn = try XCTUnwrap(DikizLog.contentTypeIdentifier(of: unknown))
        XCTAssertTrue(dyn.hasPrefix("dyn."), dyn)
        XCTAssertEqual(PreviewFooter.facts(for: unknown, contentType: dyn), ["DIKIZFOOTERTEST file", L10n.bytes(4_200)])

        // A type the system knows: its own description, the one Finder shows.
        let swift = dir.appendingPathComponent("Weather.swift")
        try Data("let x = 1\n".utf8).write(to: swift)
        let described = try XCTUnwrap(UTType.swiftSource.localizedDescription)
        XCTAssertEqual(PreviewFooter.kind(of: swift, contentType: UTType.swiftSource.identifier)?.lowercased(), described.lowercased())
        XCTAssertEqual(PreviewFooter.facts(for: swift, contentType: UTType.swiftSource.identifier).count, 2)

        // A folder has no size; generic data without an extension says nothing but its size.
        XCTAssertNil(PreviewFooter.size(of: dir))
        XCTAssertEqual(PreviewFooter.facts(for: dir, contentType: UTType.folder.identifier).count, 1)
        let plain = dir.appendingPathComponent("Dockerfile")
        try Data("FROM scratch\n".utf8).write(to: plain)
        XCTAssertNil(PreviewFooter.kind(of: plain, contentType: UTType.data.identifier))
        XCTAssertEqual(PreviewFooter.facts(for: plain, contentType: UTType.data.identifier), [L10n.bytes(13)])

        // English keeps the Mac's region for the decimal sign, never the region's words for "bytes" (seen: "331 bayt" on
        // a Mac set to Turkey, in an English bar).
        for region in ["tr_TR", "de_DE", "fr_FR", "en_US", "ja_JP"] {
            let english = L10n.english(in: Locale(identifier: region))
            XCTAssertEqual(L10n.bytes(13, locale: english), "13 bytes", region)
            XCTAssertEqual(english.region, Locale(identifier: region).region, region)
        }
        XCTAssertEqual(L10n.bytes(1_500_000, locale: L10n.english(in: Locale(identifier: "tr_TR"))), "1,5 MB")
        XCTAssertEqual(L10n.bytes(1_500_000, locale: L10n.english(in: Locale(identifier: "en_US"))), "1.5 MB")

        // Turkish: the kind's first letter by Turkish rules, the size in Turkish.
        L10n.forcedLanguage = "tr"
        XCTAssertEqual(PreviewFooter.kind(of: unknown, contentType: dyn), "DIKIZFOOTERTEST dosyası")
        XCTAssertEqual(PreviewFooter.size(of: unknown), "4 KB")
    }

    // MARK: The composition

    /// The bar takes its 22 pt under the content, never over it: the content (and the cluster in it) ends above the bar.
    /// Small previews have no bar and the content takes everything; every resize decides again.
    @MainActor
    func testCompositionKeepsTheBarUnderTheContent() throws {
        let (content, cluster) = sampleContent()
        let root = PreviewComposition(content: content, footer: footer())
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        root.frame = host.bounds
        root.autoresizingMask = [.width, .height]  // as DikizPreviewController.show has it
        host.addSubview(root)
        let bar = try XCTUnwrap(root.footer)
        let cases: [(CGSize, Bool)] = [
            (CGSize(width: 900, height: 700), true),
            (CGSize(width: 300, height: 400), false),        // Finder's column and gallery panes, Get Info
            (CGSize(width: PreviewComposition.minimumWidth - 1, height: 700), false),
            (CGSize(width: PreviewComposition.minimumWidth, height: PreviewComposition.minimumHeight), true),
            (CGSize(width: 900, height: PreviewComposition.minimumHeight - 1), false),
            (CGSize(width: 1200, height: 330), true),
        ]
        for (size, shown) in cases {
            host.setFrameSize(size)
            host.layoutSubtreeIfNeeded()
            let note = "\(size)"
            XCTAssertEqual(root.isFooterShown, shown, note)
            XCTAssertEqual(bar.isHidden, !shown, note)
            let barHeight = shown ? PreviewFooter.height : 0
            XCTAssertEqual(content.frame, NSRect(x: 0, y: barHeight, width: size.width, height: size.height - barHeight), note)
            if shown { XCTAssertEqual(bar.frame, NSRect(x: 0, y: 0, width: size.width, height: PreviewFooter.height), note) }
            if cluster.presentation != .hidden {
                let capsule = cluster.chrome.convert(cluster.chrome.bounds, to: root)
                XCTAssertGreaterThanOrEqual(capsule.minY, barHeight + DikizStyle.Spacing.clusterInset - 0.5, "\(note): the cluster stays above the bar")
            }
        }
        XCTAssertEqual(PreviewComposition.minimumHeight, FloatingCluster.minimumHeight + PreviewFooter.height)
        // Wherever the bar shows, the content keeps the height a cluster needs.
        XCTAssertTrue(PreviewComposition.showsFooter(in: CGSize(width: 600, height: PreviewComposition.minimumHeight)))
        XCTAssertNotEqual(FloatingCluster.presentation(for: CGSize(width: 600, height: PreviewComposition.minimumHeight - PreviewFooter.height)), .hidden)
    }

    /// The setting decides whether there is a bar at all; the bar of a file carries its facts.
    @MainActor
    func testCompositionFollowsTheSetting() throws {
        L10n.forcedLanguage = "en"
        let url = URL(fileURLWithPath: "/nonexistent/plate.dikizfootertest")
        var settings = SharedSettings()
        XCTAssertTrue(settings.showPreviewFooter, "on by default")
        let on = PreviewComposition(content: NSView(), input: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: settings))
        let bar = try XCTUnwrap(on.footer)
        XCTAssertEqual(bar.brand, Brand.displayName)
        XCTAssertEqual(bar.facts, ["DIKIZFOOTERTEST file"])
        XCTAssertEqual(bar.accessibilityLabel(), "Previewed by Dikiz, DIKIZFOOTERTEST file")

        settings.showPreviewFooter = false
        let content = NSView()
        let off = PreviewComposition(content: content, input: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: settings))
        XCTAssertNil(off.footer)
        off.setFrameSize(NSSize(width: 900, height: 700))
        XCTAssertFalse(off.isFooterShown)
        XCTAssertEqual(content.frame, off.bounds)
    }
}
