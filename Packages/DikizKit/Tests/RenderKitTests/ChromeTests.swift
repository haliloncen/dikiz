import AppKit
import XCTest
@testable import RenderKit

/// The ground of a preview page.
private final class PageGround: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

/// A canvas stand-in: a gradient, so the translucent painted fill has something to show through it.
private final class TestCanvas: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSGradient(starting: NSColor(white: dark ? 0.10 : 1, alpha: 1), ending: NSColor(calibratedRed: 0.35, green: 0.55, blue: dark ? 0.5 : 0.9, alpha: 1))?
            .draw(in: bounds, angle: 20)
    }
}

final class ChromeTests: XCTestCase {
    private static let goldens = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/golden")
    private static let looks: [(name: String, appearance: NSAppearance?)] = [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))]

    override func tearDown() {
        unsetenv(ChromeEnvironment.overrideVariable)
        ChromeEnvironment.contrastOverride = nil
        super.tearDown()
    }

    @MainActor
    private func checkGolden(_ name: String, size: CGSize, file: StaticString = #filePath, line: UInt = #line, make: () -> NSView) throws {
        for look in Self.looks {
            let png = try XCTUnwrap(Offscreen.png(of: make(), size: size, appearance: look.appearance), file: file, line: line)
            let url = Self.goldens.appendingPathComponent("\(name)-\(look.name).png")
            XCTAssertNil(Golden.checkImage(png, golden: url), "\(name)-\(look.name)", file: file, line: line)
        }
    }

    // MARK: Mode

    /// macOS 26 is the floor: glass live, also under Reduce Transparency (the system frosts its own glass
    /// there), painted offscreen; the override always wins.
    func testResolverMatrix() {
        XCTAssertEqual(ChromeMode.allCases, [.glass, .solid, .painted])
        // Reduce Transparency is not an input: the system frosts its own glass there.
        for offscreen in [true, false] {
            let expected: ChromeMode = offscreen ? .painted : .glass
            XCTAssertEqual(ChromeEnvironment.resolve(offscreen: offscreen, override: nil), expected, "offscreen=\(offscreen)")
            for mode in ChromeMode.allCases { // the override always wins
                XCTAssertEqual(ChromeEnvironment.resolve(offscreen: offscreen, override: mode), mode)
            }
        }
    }

    func testOverrideSources() throws {
        // An absolute path keeps the throwaway suite in a temporary folder: a named suite would leave an empty plist in
        // ~/Library/Preferences on every run, because cfprefsd writes it after `removePersistentDomain` returns.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-tests-chrome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = dir.appendingPathComponent("works.halil.dikiz.tests.chrome").path
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        XCTAssertNil(ChromeEnvironment.override(variable: nil, defaults: defaults))
        defaults.set("solid", forKey: ChromeEnvironment.overrideDefaultsKey)
        XCTAssertEqual(ChromeEnvironment.override(variable: nil, defaults: defaults), .solid)
        XCTAssertEqual(ChromeEnvironment.override(variable: "painted", defaults: defaults), .painted, "the variable comes first")
        XCTAssertEqual(ChromeEnvironment.override(variable: "nonsense", defaults: defaults), .solid)
        defaults.set("material", forKey: ChromeEnvironment.overrideDefaultsKey)
        XCTAssertNil(ChromeEnvironment.override(variable: nil, defaults: defaults), "the retired macOS 15 mode, left on a Mac, is ignored")
        XCTAssertNil(ChromeEnvironment.override(variable: "material", defaults: nil))
        defaults.set("nonsense", forKey: ChromeEnvironment.overrideDefaultsKey)
        XCTAssertNil(ChromeEnvironment.override(variable: "", defaults: defaults))
        setenv(ChromeEnvironment.overrideVariable, "painted", 1)
        XCTAssertEqual(ChromeEnvironment.override(), .painted)
    }

    @MainActor
    func testOffscreenFlagIsSetOnlyWhileRendering() {
        final class Probe: NSView {
            var seen: [ChromeMode] = []
            override func draw(_ dirtyRect: NSRect) { seen.append(ChromeEnvironment.current) }
        }
        let probe = Probe(frame: .zero)
        XCTAssertFalse(ChromeEnvironment.isOffscreen)
        _ = Offscreen.png(of: probe, size: CGSize(width: 20, height: 20))
        XCTAssertEqual(probe.seen, [.painted])
        XCTAssertFalse(ChromeEnvironment.isOffscreen)
        ChromeEnvironment.isOffscreen = true // dikiz-render keeps it on
        defer { ChromeEnvironment.isOffscreen = false }
        _ = Offscreen.png(of: probe, size: CGSize(width: 20, height: 20))
        XCTAssertTrue(ChromeEnvironment.isOffscreen)
    }

    /// Every mode gets its own backing, with the content in it and the capsule's corners; the glass gets the
    /// settings window's rim over it, the other modes none.
    @MainActor
    func testFloatingChromeBackings() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: .borderless, backing: .buffered, defer: true) // never shown
        let root = try XCTUnwrap(window.contentView)
        let content = NSView()
        let chrome = FloatingChrome(content: content)
        root.addSubview(chrome)
        chrome.frame = NSRect(x: 20, y: 12, width: 300, height: 36)
        for mode in ChromeMode.allCases {
            setenv(ChromeEnvironment.overrideVariable, mode.rawValue, 1)
            NotificationCenter.default.post(name: ChromeEnvironment.didChange, object: nil)
            root.layoutSubtreeIfNeeded()
            XCTAssertEqual(chrome.mode, mode)
            XCTAssertTrue(content.isDescendant(of: chrome), "\(mode)")
            XCTAssertEqual(content.convert(content.bounds, to: chrome), chrome.bounds, "\(mode)")
            switch chrome.mode {
            case .glass:
                let glass = try XCTUnwrap(chrome.backing as? NSGlassEffectView)
                XCTAssertTrue(glass.contentView === content, "the content belongs in the glass, not behind it")
                XCTAssertEqual(glass.cornerRadius, 18)
                XCTAssertEqual(glass.style, .regular)
                XCTAssertNil(glass.tintColor)
                let rim = try XCTUnwrap(chrome.rim, "the glass carries the rim")
                XCTAssertTrue(chrome.subviews.last === rim, "the rim lies over the glass and its content")
                XCTAssertEqual(rim.frame, chrome.bounds)
                XCTAssertEqual(rim.shape, .capsule)
                XCTAssertNil(rim.hitTest(NSPoint(x: rim.bounds.midX, y: rim.bounds.midY)), "clicks go through the rim")
            case .solid, .painted:
                XCTAssertFalse(chrome.backing is NSVisualEffectView)
                XCTAssertEqual(chrome.backing.frame, chrome.bounds.insetBy(dx: -Painted.shadowMargin, dy: -Painted.shadowMargin))
                XCTAssertNil(chrome.rim, "\(mode): the drawn surfaces have no rim (goldens unchanged)")
            }
            XCTAssertEqual(chrome.subviews.filter { $0 !== content && $0 !== chrome.rim }.count, 1, "the old backing is gone")
            XCTAssertEqual(chrome.subviews.filter { $0 is GlassRimView }.count, chrome.mode == .glass ? 1 : 0, "the old rim is gone")
        }
    }

    // MARK: Tokens

    func testTextOnChromeIsReadable() throws {
        let accents: [NSColor] = [.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name)), context = DikizStyle.Context(appearance)
            let page = context.resolve(.windowBackgroundColor)
            func over(_ top: NSColor, _ bottom: NSColor) -> NSColor { DikizStyle.composite(context.resolve(top), over: bottom) }
            for contrast in [false, true] {
                ChromeEnvironment.contrastOverride = contrast
                for tone in DikizStyle.Tone.allCases {
                    for tint in [DikizStyle.chip(tone, for: appearance), DikizStyle.banner(tone, for: appearance)] {
                        let fill = over(tint.fill, page)
                        XCTAssertGreaterThanOrEqual(DikizStyle.contrastRatio(over(tint.text, fill), fill), 4.5, "\(tone) \(name.rawValue) contrast=\(contrast)")
                    }
                }
                XCTAssertGreaterThanOrEqual(DikizStyle.contrastRatio(over(DikizStyle.textSecondary, page), page), 4.5)
                // The Dikiz bar (`PreviewFooter`): the app's name and the facts in `textSecondary` on its own opaque ground.
                let footer = context.resolve(DikizStyle.footerFill)
                XCTAssertEqual(footer.alphaComponent, 1, "the bar's ground is opaque")
                XCTAssertGreaterThanOrEqual(DikizStyle.contrastRatio(over(DikizStyle.textSecondary, footer), footer), 4.5,
                                            "footer \(name.rawValue) contrast=\(contrast)")
            }
            ChromeEnvironment.contrastOverride = nil
            for accent in accents.map(context.resolve) {
                let fill = over(accent.withAlphaComponent(0.14), page)
                let text = DikizStyle.accentText(accent, fillAlpha: 0.14, dark: context.dark)
                XCTAssertGreaterThanOrEqual(DikizStyle.contrastRatio(text, fill), 4.5, "accent \(accent) \(name.rawValue)")
            }
        }
    }

    /// The settings window's text over its wash, with the desktop behind it as bad as it gets: pure white and
    /// pure black, the blur counted as no help (it only averages the desktop) and the system material's own tint
    /// left out; with no sheen and with the sheen where content starts (`Wash.contentTop` in the shortest
    /// window); on the bare wash, in a slot and in a box (`DikizStyle.paneGrounds`); light and dark, with and
    /// without Increase Contrast. Design spec §4.1: body text at least 7:1. Spec §3.5 / P8: secondary and
    /// warning text at least 4.5:1, and the label colour itself (7:1) under Increase Contrast, where warnings
    /// keep 7:1 too. A glass button's label is checked on the drawn stand-in. The numbers are in
    /// docs/architecture.md.
    func testWashKeepsBodyTextAtSevenToOne() throws {
        var worst: [String: CGFloat] = [:]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name)), context = DikizStyle.Context(appearance)
            for contrast in [false, true] {
                let wash = DikizStyle.wash(for: appearance, reduceTransparency: false, contrast: contrast)
                XCTAssertLessThan(wash.fill.alphaComponent, 1, "the desktop shows through")
                let pane = DikizStyle.pane(for: appearance, contrast: contrast)
                let grounds = DikizStyle.paneGrounds(for: appearance, contrast: contrast)
                XCTAssertEqual(grounds.count, 12)
                ChromeEnvironment.contrastOverride = contrast
                let label = context.resolve(.labelColor)
                ChromeEnvironment.contrastOverride = nil
                let painted = DikizStyle.painted(for: appearance, contrast: contrast)
                let floors: [(String, NSColor, [NSColor], CGFloat)] = [
                    ("body", label, grounds, 7),
                    ("secondary", pane.secondaryText, grounds, contrast ? 7 : 4.5),
                    ("warning", pane.warningText, grounds, contrast ? 7 : 4.5),
                    ("glass button label", label, grounds.map { DikizStyle.composite(painted.fill, over: $0) }, 7),
                ]
                for (role, text, under, floor) in floors {
                    let ratio = DikizStyle.worstContrast(text, over: under)
                    let key = "\(name == .darkAqua ? "dark" : "light")\(contrast ? "+IC" : "") \(role)"
                    worst[key] = ratio
                    XCTAssertGreaterThanOrEqual(ratio, floor, key)
                }
                if contrast { XCTAssertEqual(pane.secondaryText, label, "no tertiary-like greys under Increase Contrast") }
            }
        }
        print("worst contrast over a white or black desktop: \(worst.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.2f", $0.value))" })")
    }

    /// The dark wash is derived, not picked: 0.84 is the least opacity on a 0.01 grid at which body text keeps
    /// 7:1 on the bare wash over a white desktop under the sheen (the spec's 0.80 gives 6.3:1 there). Light
    /// keeps the spec's 0.82, well above its least (0.70).
    func testWashIsTheLeastThatKeepsSevenToOne() throws {
        let appearance = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let label = DikizStyle.Context(appearance, contrast: false).resolve(.labelColor)
        let sheen = DikizStyle.wash(for: appearance, reduceTransparency: false, contrast: false).sheenAtContent
        func worstBody(_ alpha: CGFloat) -> CGFloat {
            [NSColor.white, .black].flatMap { desktop in [0, sheen].map { s in
                DikizStyle.composite(DikizStyle.white(1, s), over: DikizStyle.composite(DikizStyle.white(0.115, alpha), over: desktop))
            } }.map { DikizStyle.contrastRatio(DikizStyle.composite(label, over: $0), $0) }.min()!
        }
        XCTAssertGreaterThanOrEqual(worstBody(DikizStyle.washAlphaDark), 7)
        XCTAssertLessThan(worstBody(DikizStyle.washAlphaDark - 0.01), 7, "a lower wash would do: lower it")
        XCTAssertLessThan(worstBody(0.80), 7, "the spec's 0.80 misses 7:1 in this model")
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        XCTAssertEqual(DikizStyle.wash(for: light, reduceTransparency: false, contrast: false).fill.alphaComponent, 0.82, accuracy: 0.001)
    }

    func testIncreaseContrastStrengthensTheTokens() throws {
        let appearance = try XCTUnwrap(NSAppearance(named: .darkAqua))
        func alpha(_ colour: NSColor) -> CGFloat { DikizStyle.Context(appearance).resolve(colour).alphaComponent }
        let tokens = { [DikizStyle.edge, DikizStyle.fillQuiet, DikizStyle.fillHover, DikizStyle.fillPressed, DikizStyle.groupSeparator].map(alpha) }
        ChromeEnvironment.contrastOverride = false
        let normal = tokens()
        XCTAssertEqual(normal.map { ($0 * 100).rounded() }, [16, 4, 8, 14, 15])
        XCTAssertEqual(DikizStyle.edgeWidth(for: appearance), 0.5)
        // 0.84: the least that keeps body text at 7:1 (spec §4.1; the spec's 0.80 does not,
        // testWashIsTheLeastThatKeepsSevenToOne).
        XCTAssertEqual(DikizStyle.wash(for: appearance, reduceTransparency: false).fill.alphaComponent, 0.84, accuracy: 0.001)
        ChromeEnvironment.contrastOverride = true
        XCTAssertEqual(tokens().map { ($0 * 100).rounded() }, [55, 8, 14, 22, 45])
        XCTAssertEqual(DikizStyle.edgeWidth(for: appearance), 1)
        XCTAssertNotNil(DikizStyle.chip(.warning, for: appearance).edge)
        XCTAssertEqual(DikizStyle.wash(for: appearance, reduceTransparency: false).fill.alphaComponent, 0.95, accuracy: 0.001)
        XCTAssertEqual(DikizStyle.wash(for: appearance, reduceTransparency: true).fill.alphaComponent, 1)
    }

    // MARK: Cluster

    /// Layer picker, exposure slider and value: a cluster with every kind of item.
    @MainActor
    private func sampleCluster() -> (host: NSView, cluster: FloatingCluster) {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 240)), canvas = TestCanvas(frame: host.bounds)
        canvas.autoresizingMask = [.width, .height]
        host.addSubview(canvas)
        let previous = ClusterButton(symbol: "chevron.left", label: "Previous")
        previous.isEnabled = false
        let page = ClusterButton(title: "Wires", label: "Page 1")
        page.isSelected = true
        let cluster = FloatingCluster(label: "Sample controls", items: [
            .secondary(previous), .secondary(page),
            .secondary(ClusterPullDown(items: ["Beauty", "Depth"], label: "Layer", title: { "Layer \($0 + 1) of 2" })),
            .separator,
            .primary(ClusterSlider(value: 1.5, in: -8...8, label: "Exposure")),
            .secondary(ClusterLabel("+1.5 EV", reserving: "+8.0 EV")),
        ])
        cluster.install(over: canvas)
        return (host, cluster)
    }

    @MainActor
    func testClusterGoldens() throws {
        try checkGolden("cluster-full", size: CGSize(width: 600, height: 240)) { self.sampleCluster().host }
        try checkGolden("cluster-compact", size: CGSize(width: 400, height: 240)) { self.sampleCluster().host }
        try checkGolden("cluster-round", size: CGSize(width: 300, height: 200)) {
            let canvas = TestCanvas(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            FloatingCluster(round: ClusterButton(symbol: "play.fill", label: "Play")).install(in: canvas)
            return canvas
        }
    }

    @MainActor
    func testNarrowWidthRules() {
        let (host, cluster) = sampleCluster()
        var changes: [FloatingCluster.Presentation] = []
        cluster.onPresentationChange = { changes.append($0) }
        func shown(_ width: CGFloat, _ height: CGFloat = 300) -> [Bool] {
            host.frame.size = CGSize(width: width, height: height)
            host.layoutSubtreeIfNeeded()
            return cluster.items.map { !$0.view.isHidden }
        }
        XCTAssertEqual(shown(600), [true, true, true, true, true, true])
        XCTAssertEqual(cluster.presentation, .full)
        XCTAssertEqual(cluster.chrome.frame.midX, 300, accuracy: 1)
        XCTAssertEqual(cluster.chrome.frame.minY, 12)
        XCTAssertEqual(cluster.chrome.frame.height, 36)
        XCTAssertEqual(cluster.canvasInset, 56)

        XCTAssertEqual(shown(400), [false, false, false, false, true, false], "only the slider; no separator without a neighbour")
        XCTAssertEqual(cluster.presentation, .compact)
        XCTAssertLessThanOrEqual(cluster.chrome.frame.width, 400 - 24)

        _ = shown(240)
        XCTAssertEqual(cluster.presentation, .hidden)
        XCTAssertTrue(cluster.chrome.isHidden)
        XCTAssertEqual(cluster.canvasInset, 0)
        _ = shown(600, 190)
        XCTAssertEqual(cluster.presentation, .hidden, "too low")
        _ = shown(1200)
        XCTAssertEqual(cluster.presentation, .full)
        XCTAssertLessThanOrEqual(cluster.chrome.frame.width, 560)
        XCTAssertEqual(changes, [.compact, .hidden, .full])
        XCTAssertFalse(cluster.needsLayout, "switching forms must not ask for layout for ever")

        XCTAssertEqual(FloatingCluster.presentation(for: CGSize(width: 420, height: 200)), .full)
        XCTAssertEqual(FloatingCluster.presentation(for: CGSize(width: 419, height: 200)), .compact)
        XCTAssertEqual(FloatingCluster.presentation(for: CGSize(width: 260, height: 200)), .compact)
        XCTAssertEqual(FloatingCluster.canvasInset(for: CGSize(width: 259, height: 400)), 0)
    }

    /// A long title gives way first; if that is not enough, the cluster becomes compact above 420 too.
    @MainActor
    func testClusterThatDoesNotFit() {
        let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 300))
        let menu = ClusterPullDown(items: [String(repeating: "very long layer name ", count: 8)], label: "Layer")
        let slider = ClusterSlider(value: 0, in: 0...1, label: "Exposure", preferredWidth: 400)
        let cluster = FloatingCluster(label: "x", items: [.secondary(menu), .separator, .primary(slider)])
        cluster.install(in: canvas)
        canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(cluster.presentation, .full)
        XCTAssertLessThanOrEqual(cluster.chrome.frame.width, 460 - 24)
        XCTAssertGreaterThanOrEqual(slider.frame.width, DikizStyle.Size.sliderMinWidth)
        XCTAssertLessThanOrEqual(slider.frame.maxX, cluster.chrome.bounds.width)

        let wide = (0..<6).map { FloatingCluster.Item.secondary(ClusterButton(title: "Quite a long page title \($0)", label: "p")) }
        let pick = ClusterPullDown(items: ["a"], label: "Pages", title: { _ in "Page 1 of 6" })
        pick.compactTitleForSelection = { "\($0 + 1) / 6" }
        cluster.items = wide + [.compactOnly(pick)]
        canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(cluster.presentation, .compact)
        XCTAssertEqual(pick.shownTitle, "1 / 6")
        XCTAssertFalse(pick.isHidden)
        XCTAssertNil(slider.superview, "replaced items leave the cluster")
        XCTAssertFalse(cluster.needsLayout)
    }

    @MainActor
    func testClusterFollowsItsCanvasAndItsItems() {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400)), canvas = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 370))
        host.addSubview(canvas)
        var presses = 0
        let button = ClusterButton(symbol: "chevron.right", title: "Next", label: "Next") { presses += 1 }
        let label = ClusterLabel("3 / 24")
        let cluster = FloatingCluster(label: "Pages", items: [.secondary(label), .primary(button)])
        cluster.install(over: canvas)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.subviews.last === cluster)
        XCTAssertEqual(cluster.frame, canvas.frame)

        canvas.frame = NSRect(x: 100, y: 0, width: 500, height: 300)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(cluster.frame, canvas.frame)
        XCTAssertEqual(cluster.chrome.frame.midX, 250, accuracy: 1)

        let before = cluster.chrome.frame.width
        label.stringValue = "3 / 24 of a much longer text"
        XCTAssertTrue(cluster.needsLayout)
        cluster.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(cluster.chrome.frame.width, before + 40)

        // Clicks: the capsule keeps its own, everything else goes to the canvas.
        let inButton = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: host)
        XCTAssertTrue(host.hitTest(inButton) === button)
        XCTAssertTrue(host.hitTest(NSPoint(x: 150, y: 250)) === canvas)
        button.performClick(nil)
        XCTAssertEqual(presses, 1)

        cluster.setShown(false, animated: false)
        XCTAssertTrue(cluster.chrome.isHidden)
        XCTAssertEqual(cluster.canvasInset, 0)
        cluster.setShown(true, animated: false)
        XCTAssertFalse(cluster.chrome.isHidden)
    }

    @MainActor
    func testControlsReportTheUsersChoice() throws {
        var picked: [Int] = []
        let menu = ClusterPullDown(items: ["Plate", "Plate", "Third"], selection: 1, label: "Plate") { picked.append($0) }
        XCTAssertEqual(menu.numberOfItems, 4, "equal names stay separate entries")
        XCTAssertEqual(menu.menu?.items.map(\.state), [.off, .off, .on, .off])
        let third = try XCTUnwrap(menu.menu?.items.last)
        _ = menu.perform(third.action, with: third)
        menu.choose(2) // chosen already
        menu.choose(9)
        XCTAssertEqual(picked, [2])
        XCTAssertEqual(menu.shownTitle, "Third")
        menu.selection = 0
        XCTAssertEqual(picked, [2], "setting it is not a choice")

        var values: [Double] = []
        let slider = ClusterSlider(value: 3, in: 1...180, label: "Layer") { values.append($0) }
        slider.valueDescription = { "Layer \(Int($0)) of 180" }
        slider.change(to: 42)
        slider.value = 7
        XCTAssertEqual(values, [42])
        XCTAssertEqual(slider.slider.accessibilityValueDescription(), "Layer 7 of 180")
        XCTAssertEqual(slider.slider.accessibilityLabel(), "Layer")

        var states: [Bool] = []
        let toggle = HeaderSwitch(title: "Hidden files", isOn: false) { states.append($0) }
        toggle.toggle()
        toggle.isOn = false
        XCTAssertEqual(states, [true])
        XCTAssertEqual(toggle.control.accessibilityLabel(), "Hidden files")
    }

    /// In a window everything is layer-backed; the controls must still draw themselves, and the pointer
    /// must reach the hover fill.
    @MainActor
    func testControlsDrawThemselvesWhenLayerBacked() throws {
        let button = ClusterButton(symbol: "play.fill", label: "Play"), menu = ClusterPullDown(items: ["a"], label: "Pages")
        for control in [button, menu] as [NSControl] {
            control.wantsLayer = true
            XCTAssertFalse(control.wantsUpdateLayer)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView?.addSubview(button)
        button.frame = NSRect(x: 10, y: 10, width: 40, height: 28)
        button.updateTrackingAreas()
        let owner = try XCTUnwrap(button.trackingAreas.first?.owner as? NSObject)
        XCTAssertTrue(owner.responds(to: Selector(("mouseEntered:"))))
        XCTAssertTrue(owner.responds(to: Selector(("mouseExited:"))))
    }

    // MARK: Header

    @MainActor
    private func sampleHeader(density: PreviewHeader.Density = .regular) -> PreviewHeader {
        if density == .compact { return PreviewHeader(facts: "UTF-8 · LF · 12 KB · showing the first 2,000 of 48,120 lines", density: .compact) }
        let header = PreviewHeader(title: "inventory.sqlite", facts: "4 tables · 1.2 MB",
                                   chips: [HeaderChip("SQLite 3", tone: .accent), HeaderChip("UTF-8"), HeaderChip("WAL", tone: .warning), HeaderChip("damaged", tone: .danger),
                                           HeaderChip("note", tone: .info)],
                                   banners: [HeaderBanner("Changes in the write-ahead log are not shown."),
                                             HeaderBanner("This text is long enough to need a second line in a window of this width, so the box has to grow with it and the rest moves down by as much.", tone: .warning)],
                                   accessories: [HeaderSwitch(title: "Hidden files", isOn: true), InlineControl(title: "Show values")])
        return header
    }

    /// Header on top, page below, both styles of layout.
    @MainActor
    private func page(with header: PreviewHeader) -> NSView {
        let root = PageGround(frame: NSRect(x: 0, y: 0, width: 900, height: 500)), body = TestCanvas()
        for v in [header, body] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor), header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            body.topAnchor.constraint(equalTo: header.bottomAnchor), body.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: root.leadingAnchor), body.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        return root
    }

    @MainActor
    func testHeaderGoldens() throws {
        try checkGolden("header", size: CGSize(width: 760, height: 160)) { self.page(with: self.sampleHeader()) }
        try checkGolden("header-compact", size: CGSize(width: 500, height: 60)) { self.page(with: self.sampleHeader(density: .compact)) }
    }

    @MainActor
    func testHeaderHeightFollowsItsContent() {
        XCTAssertEqual(PreviewHeader(title: "a", facts: "b").height(forWidth: 500), 30)
        XCTAssertEqual(PreviewHeader(facts: "b", density: .compact).height(forWidth: 500), 24)
        // Auto Layout gets the height for the real width in one pass, also after banners wrap differently.
        let header = sampleHeader(), root = page(with: header)
        for width: CGFloat in [900, 300, 600] {
            root.frame.size.width = width
            root.layoutSubtreeIfNeeded()
            XCTAssertEqual(header.frame.width, width)
            XCTAssertEqual(header.frame.height, header.height(forWidth: width), "width \(width)")
            XCTAssertEqual(header.frame.maxY, root.bounds.height, "stays at the top")
            let last = header.bannerViews.last!
            XCTAssertLessThanOrEqual(last.frame.maxY, header.bounds.height - 1)
        }
        XCTAssertGreaterThan(header.height(forWidth: 300), header.height(forWidth: 900))
        header.banners = []
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(header.frame.height, header.height(forWidth: 600))
        XCTAssertLessThan(header.frame.height, 40)
    }

    @MainActor
    func testHeaderGivesWayInOrder() {
        let header = PreviewHeader(title: "title", facts: "some facts that are rather long", chips: (1...6).map { HeaderChip("chip number \($0)") })
        let button = InlineControl(title: "Show values")
        header.accessories = [button]
        func layout(_ width: CGFloat) -> Int {
            header.frame = NSRect(x: 0, y: 0, width: width, height: header.height(forWidth: width))
            header.layoutSubtreeIfNeeded()
            return header.chipViews.filter { !$0.isHidden }.count
        }
        XCTAssertEqual(layout(1200), 6)
        let some = layout(560)
        XCTAssertTrue((1...5).contains(some), "\(some)")
        XCTAssertEqual(layout(230), 0)
        XCTAssertGreaterThan(header.titleField.frame.width, 20)
        XCTAssertLessThanOrEqual(header.factsField.frame.maxX, button.frame.minX)
        XCTAssertEqual(button.frame.maxX, 220, accuracy: 0.5)
        let used = header.subviews.filter { !$0.isHidden && $0 !== button }.map(\.frame.maxX).max() ?? 0
        button.isHidden = true
        header.layoutSubtreeIfNeeded()
        let now = header.subviews.filter { !$0.isHidden }.map(\.frame.maxX).max() ?? 0
        XCTAssertGreaterThan(now, used + 40, "a hidden accessory takes no room")
        XCTAssertEqual(header.titleField.frame.width, header.titleField.naturalSize.width, "the title is not cut while facts can give way")
        XCTAssertEqual(header.titleField.toolTip, "title")
    }

    @MainActor
    func testSegmentRail() throws {
        try checkGolden("segment-rail", size: CGSize(width: 420, height: 36)) {
            let ground = PageGround(frame: NSRect(x: 0, y: 0, width: 420, height: 36))
            let rail = SegmentRail(titles: ["Summary", "Orders 2026", "Customers", "Returns", "Archive 2025"], selection: 1, label: "Sheets")
            rail.frame = ground.bounds.insetBy(dx: 10, dy: 6)
            rail.autoresizingMask = [.width, .height]
            ground.addSubview(rail)
            return ground
        }
        let widths: [CGFloat] = [50, 50, 50, 50]
        XCTAssertEqual(SegmentRail.visibleTabs(widths: widths, gap: 2, room: 206, selection: 0, overflowWidth: 40), 0..<4)
        XCTAssertEqual(SegmentRail.visibleTabs(widths: widths, gap: 2, room: 150, selection: 0, overflowWidth: 40), 0..<2)
        XCTAssertEqual(SegmentRail.visibleTabs(widths: widths, gap: 2, room: 150, selection: 3, overflowWidth: 40), 2..<4)
        XCTAssertEqual(SegmentRail.visibleTabs(widths: widths, gap: 2, room: 10, selection: 2, overflowWidth: 40), 2..<3)
        var picked: [Int] = []
        let rail = SegmentRail(titles: ["A", "B"], label: "Sheets", onSelect: { picked.append($0) })
        rail.choose(1)
        rail.choose(1)
        rail.selection = 0
        XCTAssertEqual(picked, [1])
    }

    /// Live (glass mode) the chosen tab is the settings window's lens: a white glaze capsule with the rim and a
    /// soft shadow, its label in the label colour. Offscreen (every golden) and in the solid mode it stays the
    /// accent capsule. The label keeps 4.5:1 on the lens's paler bottom over the track, light and dark, with and
    /// without Increase Contrast.
    @MainActor
    func testSegmentRailMarksWithTheLensLive() throws {
        let rail = SegmentRail(titles: ["Summary", "Orders 2026", "Customers"], selection: 1, label: "Sheets")
        XCTAssertTrue(rail.marksWithLens)
        ChromeEnvironment.isOffscreen = true
        XCTAssertFalse(rail.marksWithLens, "offscreen: the accent capsule, so goldens stay as they are")
        ChromeEnvironment.isOffscreen = false
        XCTAssertTrue(rail.marksWithLens)
        setenv(ChromeEnvironment.overrideVariable, ChromeMode.solid.rawValue, 1)
        NotificationCenter.default.post(name: ChromeEnvironment.didChange, object: nil)
        XCTAssertFalse(rail.marksWithLens, "solid: the accent capsule")
        unsetenv(ChromeEnvironment.overrideVariable)
        NotificationCenter.default.post(name: ChromeEnvironment.didChange, object: nil)
        XCTAssertTrue(rail.marksWithLens)

        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            for contrast in [false, true] {
                ChromeEnvironment.contrastOverride = contrast
                let context = DikizStyle.Context(appearance)
                let page = context.resolve(.windowBackgroundColor)
                let track = DikizStyle.composite(context.resolve(DikizStyle.fillQuiet), over: page)
                let lens = DikizStyle.composite(NSColor(white: 1, alpha: GlassRim.lensGlaze(dark: context.dark) * 0.82), over: track)
                let label = DikizStyle.composite(context.resolve(.labelColor), over: lens)
                XCTAssertGreaterThanOrEqual(DikizStyle.contrastRatio(label, lens), 4.5, "\(name.rawValue) contrast=\(contrast)")
            }
            ChromeEnvironment.contrastOverride = nil
            // A live picture for review (not a golden): the lens, rim and shadow drawn by hand.
            let ground = PageGround(frame: NSRect(x: 0, y: 0, width: 420, height: 36))
            ground.appearance = appearance
            let live = SegmentRail(titles: ["Summary", "Orders 2026", "Customers", "Returns"], selection: 1, label: "Sheets")
            live.frame = ground.bounds.insetBy(dx: 10, dy: 6)
            ground.addSubview(live)
            ground.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(ground.bitmapImageRepForCachingDisplay(in: ground.bounds))
            ground.cacheDisplay(in: ground.bounds, to: rep)
            Self.saveLive(rep, "segment-rail-lens-\(name == .darkAqua ? "dark" : "light").png")
        }
    }

    /// The settings window's rim on the preview clusters' glass (Zembil's `Rim`): light from the top left, only
    /// along the edge, 1.5 pt under Increase Contrast.
    @MainActor
    func testGlassRimLightsTheTopLeft() throws {
        XCTAssertEqual(GlassRim.lineWidth(contrast: false), 1)
        XCTAssertEqual(GlassRim.lineWidth(contrast: true), 1.5)
        XCTAssertTrue(GlassRim.stops(dark: true).black.isEmpty, "no dark band in dark")
        let size = CGSize(width: 300, height: 36)
        for dark in [false, true] {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            GlassRim.stroke(.capsule, in: NSRect(origin: .zero, size: size), dark: dark, contrast: false, strength: 1, flipped: false)
            NSGraphicsContext.restoreGraphicsState()
            func alpha(_ x: CGFloat, fromTop y: CGFloat) -> CGFloat { rep.colorAt(x: Int(x * 2), y: Int(y * 2))?.alphaComponent ?? 0 }
            XCTAssertGreaterThan(alpha(30, fromTop: 0.5), alpha(180, fromTop: 0.5) + 0.2, "dark=\(dark): brightest at the top left")
            XCTAssertEqual(alpha(150, fromTop: 18), 0, "dark=\(dark): nothing inside the capsule")
            XCTAssertEqual(alpha(150, fromTop: 3), 0, "dark=\(dark): a 1 pt line")
        }
    }

    /// Pictures for review, not goldens: the live (glass mode) look drawn offscreen, where the glass itself is blank.
    static func saveLive(_ rep: NSBitmapImageRep, _ name: String) {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-chrome-live")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: out.appendingPathComponent(name)) }
    }

    // MARK: Card

    @MainActor
    func testCardGoldens() throws {
        try checkGolden("card-error", size: CGSize(width: 640, height: 400)) {
            let ground = PageGround(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
            let card = CardView(title: "broken-model.3mf", subtitle: "This file is damaged or not in the expected format.",
                     rows: [.init("Type", "3D Manufacturing Format"), .init("Size", "1.4 MB"),
                            .init("Reason", "the central directory of the archive ends before its last entry, at byte 1,402,113")], kind: .error)
            card.frame = ground.bounds
            card.autoresizingMask = [.width, .height]
            ground.addSubview(card)
            return ground
        }
    }

    @MainActor
    func testTallCardStartsAtTheTop() {
        let card = CardView(title: "t", rows: (0..<60).map { .init("key \($0)", "value") }, kind: .withheld)
        card.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.subviews.map(\.frame.minY).min(), 24)
        XCTAssertGreaterThanOrEqual(card.subviews.map(\.frame.minX).min() ?? 0, 24)
    }

    // MARK: Gate

    /// Every macOS 26 glass entry point this gate knows: SwiftUI and AppKit glass, glass buttons, tinted
    /// prominence, morphing, background extension and concentric shapes, toolbar spacers.
    static let glassAPI = #"glassEffect|NSGlassEffect|GlassEffectContainer|buttonStyle\(\s*\.glass|\.glassProminent|bezelStyle\s*=\s*\.glass|tintProminence|\bGlass\.(regular|clear|identity)|backgroundExtensionEffect|ConcentricRectangle|containerConcentric|ToolbarSpacer|sharedBackgroundVisibility"#

    /// Files outside the chrome folders that may use one entry point. None since the legacy Try a File toolbar went
    /// (step R): the settings window's panes have no toolbar.
    static let glassAllowList: [String: [String]] = [:]

    /// The glass API stays in the two chrome folders.
    func testGlassAPIOnlyInTheChromeFolders() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let app = sources.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let pattern = try NSRegularExpression(pattern: Self.glassAPI)
        var seen = 0
        for root in [sources, app.appendingPathComponent("App"), app.appendingPathComponent("Extensions")] {
            for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) ?? .init() where url.pathExtension == "swift" {
                seen += 1
                if url.path.contains("/RenderKit/Chrome/") || url.path.contains("/DikizHost/Chrome/") { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                let allowed = Self.glassAllowList.first { url.path.hasSuffix("/" + $0.key) }?.value ?? []
                for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let found = (text as NSString).substring(with: match.range)
                    XCTAssertTrue(allowed.contains(found), "\(url.path): \(found)")
                }
            }
        }
        XCTAssertGreaterThan(seen, 100)
    }

    /// The gate's pattern catches the spellings a later edit could use.
    func testGlassGateCatchesEveryEntryPoint() throws {
        let pattern = try NSRegularExpression(pattern: Self.glassAPI)
        let samples = [".glassEffect(.regular, in: .capsule)", "NSGlassEffectView()", "GlassEffectContainer(spacing: 8)", ".buttonStyle(.glass)",
                       ".buttonStyle( .glass)", ".buttonStyle(.glassProminent)", "b.bezelStyle=.glass", "b.bezelStyle = .glass",
                       "b.tintProminence = .primary", "Glass.regular.tint(.red)", "Glass.clear", ".glassEffectID(\"a\", in: ns)",
                       ".backgroundExtensionEffect()", "ConcentricRectangle()", ".rect(corner: .containerConcentric)",
                       "ToolbarSpacer(.fixed)", ".sharedBackgroundVisibility(.hidden)"]
        for sample in samples {
            XCTAssertNotNil(pattern.firstMatch(in: sample, range: NSRange(sample.startIndex..., in: sample)), sample)
        }
        for plain in [".buttonStyle(.bordered)", "bezelStyle = .push", "let glassy = 1", "Glassware"] {
            XCTAssertNil(pattern.firstMatch(in: plain, range: NSRange(plain.startIndex..., in: plain)), plain)
        }
    }
}
