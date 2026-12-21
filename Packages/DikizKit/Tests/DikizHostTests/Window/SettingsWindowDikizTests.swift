import AppKit
import SwiftUI
import Testing
@testable import DikizHost

/// Dikiz's own rules for the window: its sizes, the fixed sidebar, the column,
/// the look's contrast, the see-through window, General's budgets, every section in every look, and the panes' controls.
@MainActor @Suite(.english) struct SettingsWindowDikizTests {
    // MARK: the window

    @Test func theWindowOpensAt820x600AndStopsAt660x460() {
        #expect(SettingsWindowMetrics.defaultSize == CGSize(width: 820, height: 600))
        #expect(SettingsWindowMetrics.minimumSize == CGSize(width: 660, height: 460))
        let controller = SettingsWindowController(view: SettingsWindowView(models: .inMemory()))
        defer { controller.window.close() }
        #expect(controller.window.contentRect(forFrameRect: controller.window.frame).size == SettingsWindowMetrics.defaultSize)
        #expect(controller.window.contentMinSize == SettingsWindowMetrics.minimumSize)
    }

    /// The sidebar's card is 214 pt at every width from 660 to 1600, its list where it always is; there is no split view
    /// and nothing that collapses it.
    @Test func theSidebarIsFixed() throws {
        for width in stride(from: CGFloat(660), through: 1600, by: 188) {
            let (view, window) = WindowTest.window(.general, size: CGSize(width: width, height: 600))
            defer { window.close() }
            let sidebar = try #require(view.focusOrder().first { $0.surface.voice.role == .tabGroup })
            let frame = sidebar.convert(sidebar.bounds, to: view.host)
            #expect(abs(frame.minX - (SettingsWindowMetrics.inset + SidebarMetrics.padding)) <= 0.5 && abs(frame.width - SidebarMetrics.listWidth) <= 0.5, "\(width): \(frame)")
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap { all($0) } }
            #expect(!all(view).contains { $0 is NSSplitView }, "\(width)")
            #expect(SettingsWindowMetrics.sidebar == 214)
        }
        let controller = SettingsWindowController(view: SettingsWindowView(models: .inMemory()))
        defer { controller.window.close() }
        #expect(controller.window.toolbar?.items.isEmpty == true, "no toolbar item, so no sidebar toggle")
    }

    /// The setting panes keep a column of at most 780 pt, centred; the work panes use the whole pane.
    @Test func theColumnIsCentredAndAtMost780() {
        for width in [CGFloat(660), 820, 1180, 1600, 2400] {
            let pane = width - SettingsWindowMetrics.sidebar - 2 * SettingsWindowMetrics.panePadding
            for section in SettingsWindowSection.allCases {
                let column = SettingsWindowMetrics.contentWidth(window: width, section: section)
                let left = SettingsWindowMetrics.columnLeft(window: width, section: section)
                switch section {
                case .general, .families, .about: #expect(column == min(780, pane), "\(section) at \(width)")
                case .tryFile, .diagnostics: #expect(column == pane, "\(section) at \(width)")
                }
                #expect(abs((left - SettingsWindowMetrics.paneLeading) - (width - left - column)) <= 1, "\(section) at \(width): centred")
            }
        }
    }

    // MARK: the look

    /// The colour text takes on the wash where the content starts (52 + 10 pt in a 460 pt window, with the sheen), over a
    /// pure white and a pure black desktop with the blur counted as no help.
    static func ground(_ look: Look, desktop: UInt32) -> (Double, Double, Double) {
        func channels(_ hex: UInt32) -> (Double, Double, Double) { (Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255) }
        let wash = channels(look.base.background), under = channels(desktop)
        let a = look.washOpacity
        var c = (a * wash.0 + (1 - a) * under.0, a * wash.1 + (1 - a) * under.1, a * wash.2 + (1 - a) * under.2)
        let top: CGFloat = SettingsWindowMetrics.titleBar + SettingsWindowMetrics.pageTop
        let sheen = look.sheen * max(0, 1 - Double(top / (460 * Look.sheenExtent)))
        c = (sheen + (1 - sheen) * c.0, sheen + (1 - sheen) * c.1, sheen + (1 - sheen) * c.2)
        return c
    }

    static func ratio(text opacity: Double, white: Bool, on ground: (Double, Double, Double)) -> Double {
        let ink = white ? 1.0 : 0.0
        let t = (opacity * ink + (1 - opacity) * ground.0, opacity * ink + (1 - opacity) * ground.1, opacity * ink + (1 - opacity) * ground.2)
        return Contrast.ratio(Contrast.luminance(red: t.0, green: t.1, blue: t.2), Contrast.luminance(red: ground.0, green: ground.1, blue: ground.2))
    }

    /// label ≥ 7:1, label2 and label3 ≥ 4.5:1, every tier ≥ 7:1 under Increase Contrast, warning ≥ 4.5:1.
    @Test func everyTextTierReadsOnTheWash() {
        for dark in [true, false] {
            for contrast in [false, true] {
                let look = Look(base: .house(dark: dark), increasedContrast: contrast)
                let label = dark ? 0.95 : 0.88
                for desktop: UInt32 in [0xFFFFFF, 0x000000] {
                    let ground = Self.ground(look, desktop: desktop)
                    let note: Comment = "\(dark ? "dark" : "light")\(contrast ? " IC" : "") over \(String(desktop, radix: 16))"
                    let tiers = [("label", label), ("label2", look.label2Opacity), ("label3", look.label3Opacity)]
                    for (name, opacity) in tiers {
                        let r = Self.ratio(text: opacity, white: dark, on: ground)
                        let floor = contrast || name == "label" ? 7.0 : 4.5
                        #expect(r >= floor, "\(note): \(name) \(r)")
                    }
                    let warning = look.warningColor.usingColorSpace(.sRGB)!
                    let w = Contrast.luminance(red: warning.redComponent, green: warning.greenComponent, blue: warning.blueComponent)
                    let g = Contrast.luminance(red: ground.0, green: ground.1, blue: ground.2)
                    #expect(Contrast.ratio(w, g) >= 4.5, "\(note): warning \(Contrast.ratio(w, g))")
                }
            }
        }
    }

    /// The accent for each choice in System Settings › Appearance (blue, purple, pink, red, orange, yellow, green,
    /// graphite; multicolour is blue) as `NSColor.controlAccentColor` resolves it under aqua and under darkAqua (the
    /// high-contrast appearances give the same). Measured on macOS 27.3 in a scratch process with `-AppleAccentColor
    /// -1 … 6` in its argument domain, so the user's own choice was not touched.
    static let accentsLight: [UInt32] = [0x007AFF, 0x953D96, 0xF74F9E, 0xE0383E, 0xF7821B, 0xFFC726, 0x62BA46, 0x989898]
    static let accentsDark: [UInt32] = [0x007AFF, 0xA550A7, 0xF74F9E, 0xFF5257, 0xF7821B, 0xFFC600, 0x62BA46, 0x8C8C8C]
    /// Every colour of a coarse sRGB grid (0x00, 0x33 … 0xFF in each channel): whatever accent comes in.
    static let grid: [UInt32] = {
        let steps: [UInt32] = [0x00, 0x33, 0x66, 0x99, 0xCC, 0xFF]
        return steps.flatMap { r in steps.flatMap { g in steps.map { b in r << 16 | g << 8 | b } } }
    }()
    static func hex(_ v: UInt32) -> String { String(format: "%06X", v) }

    /// The system's eight accents, light and dark, lifted where they need it, read at 3:1 on the house background in
    /// both looks (fills and lines: the lens, a track, a ring).
    @Test func theAccentReadsOnTheHouse() {
        for dark in [true, false] {
            for accent in Self.accentsLight + Self.accentsDark {
                let look = Look(base: .house(dark: dark), systemAccent: accent)
                let r = Contrast.ratio(Contrast.luminance(look.accentHex), Contrast.luminance(look.base.background))
                #expect(r >= 3, "\(dark ? "dark" : "light") \(Self.hex(accent)) → \(Self.hex(look.accentHex)): \(r)")
            }
        }
    }

    /// The prominent button's white words read at 4.5:1 on its fill, 7:1 under Increase Contrast, hovered or not, in both
    /// looks, for every accent macOS gives (light and dark) and every colour of the grid. (The 3:1 accent left white
    /// words at 1.6:1 on yellow and 2.4:1 on green in dark.)
    @Test func theProminentButtonsWordsRead() {
        #expect(Look.prominentInk == 0xFFFFFF)
        for dark in [true, false] {
            for contrast in [false, true] {
                let floor = contrast ? 7.0 : 4.5
                for accent in Self.accentsLight + Self.accentsDark + Self.grid {
                    let look = Look(base: .house(dark: dark), increasedContrast: contrast, systemAccent: accent)
                    for hovered in [false, true] {
                        let fill = look.prominentFillHex(hovered: hovered)
                        let r = Contrast.ratio(1, Contrast.luminance(fill))
                        #expect(r >= floor, "\(dark ? "dark" : "light")\(contrast ? " IC" : "")\(hovered ? " hovered" : "") \(Self.hex(accent)) → \(Self.hex(fill)): \(r)")
                    }
                }
            }
        }
        // The default blue moves one small step (#007AFF → #0071EC, about 6 ΔE).
        let blue = Look(base: .light).prominentFillHex(hovered: false)
        #expect(SettingsWindowLayoutTests.deltaE(blue, Look.blue) < 8, "\(Self.hex(blue))")
    }

    /// The prominent button draws that fill, with white words on it: the yellow accent (deepened the most), both looks.
    @Test(arguments: [false, true]) func theProminentButtonDrawsItsFill(dark: Bool) throws {
        let look = Look(base: .house(dark: dark), systemAccent: Self.accentsDark[5])
        let button = GlassButton(title: "Choose File", prominent: true, showsTitle: true) {}
        let root = button.padding(20).background(Color(hex: look.base.background)).environment(\.look, look)
        let (rep, _) = try SettingsWindowLayoutTests.render(root, size: CGSize(width: 160, height: 70))
        func pixel(_ x: CGFloat, _ y: CGFloat) -> (Int, Int, Int) {
            let c = rep.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB) ?? .black
            return (Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
        }
        // The button stands at x 20, y 20, 30 high; its words start 13 pt in.
        let want = look.prominentFillHex(hovered: false)
        let fill = pixel(27, 35)
        let note: Comment = "\(dark ? "dark" : "light"): \(fill) for \(Self.hex(want))"
        #expect(abs(fill.0 - Int(want >> 16 & 0xFF)) <= 3 && abs(fill.1 - Int(want >> 8 & 0xFF)) <= 3 && abs(fill.2 - Int(want & 0xFF)) <= 3, note)
        var brightest = 0
        for y in stride(from: CGFloat(27), through: 43, by: 0.5) {
            for x in stride(from: CGFloat(33), through: 80, by: 0.5) {
                let p = pixel(x, y)
                brightest = max(brightest, min(p.0, p.1, p.2))
            }
        }
        #expect(brightest >= 248, "\(note): the words' brightest pixel \(brightest)")
    }

    /// Words in the accent, green or red (tags, a family's name, a status) read at 4.5:1, 7:1 under Increase Contrast, on
    /// every ground they stand on: the text tiers' grounds (`ground`, with and without the sheen), and those under a
    /// capsule's fill (a tag) and a well's (a result list). For every accent macOS gives and every colour of the grid.
    @Test func wordsInAColourRead() {
        for dark in [true, false] {
            for contrast in [false, true] {
                let floor = contrast ? 7.0 : 4.5
                let house = Look(base: .house(dark: dark), increasedContrast: contrast)
                var grounds: [(Double, Double, Double)] = []
                for desktop: UInt32 in [0xFFFFFF, 0x000000] {
                    let sheened = Self.ground(house, desktop: desktop)
                    let a = house.washOpacity
                    let wash = (Double(house.base.background >> 16 & 0xFF) / 255, Double(house.base.background >> 8 & 0xFF) / 255, Double(house.base.background & 0xFF) / 255)
                    let under = Double(desktop & 0xFF) / 255
                    let unsheened = (a * wash.0 + (1 - a) * under, a * wash.1 + (1 - a) * under, a * wash.2 + (1 - a) * under)
                    for g in [sheened, unsheened] {
                        // A capsule: white 10 % in dark, black 5 % in light; a well: black 24 % in dark, 7 % in light.
                        let capsule = dark ? (0.10, 1.0) : (0.05, 0.0), well = (dark ? 0.24 : 0.07, 0.0)
                        func over(_ ink: (Double, Double)) -> (Double, Double, Double) {
                            (ink.0 * ink.1 + (1 - ink.0) * g.0, ink.0 * ink.1 + (1 - ink.0) * g.1, ink.0 * ink.1 + (1 - ink.0) * g.2)
                        }
                        grounds += [g, over(capsule), over(well)]
                    }
                }
                let tones = (Self.accentsLight + Self.accentsDark + Self.grid).map { ("accent", $0) } + [("green", Look.green(dark: dark)), ("red", Look.red(dark: dark))]
                for (name, tone) in tones {
                    let look = Look(base: .house(dark: dark), increasedContrast: contrast, systemAccent: name == "accent" ? tone : Look.blue)
                    let words = look.liftedText(tone)
                    let worst = grounds.map { Contrast.ratio(Contrast.luminance(words), Contrast.luminance(red: $0.0, green: $0.1, blue: $0.2)) }.min() ?? 0
                    #expect(worst >= floor, "\(dark ? "dark" : "light")\(contrast ? " IC" : "") \(name) \(Self.hex(tone)) → \(Self.hex(words)): \(worst)")
                }
            }
        }
    }

    /// The window is see-through: not opaque, a clear background, the behind-window blur under the content; the wash is
    /// opaque under Reduce Transparency. It stays so after title changes, an appearance change and Reduce Transparency
    /// toggled.
    @Test func theWindowIsSeeThrough() throws {
        let view = SettingsWindowView(models: .inMemory())
        WindowTest.pinLook(view)
        let controller = SettingsWindowController(view: view)
        let window = controller.window
        defer { window.close() }
        func check(_ note: Comment) throws {
            #expect(!window.isOpaque && window.backgroundColor == .clear, note)
            let glass = try #require(window.contentView as? NSVisualEffectView, note)
            #expect(glass.blendingMode == .behindWindow && glass.state == .active, note)
        }
        try check("at first")
        for i in 0 ..< 12 { view.section = SettingsWindowSection.allCases[i % 5] }
        WindowTest.settle(view)
        try check("after 12 title changes")
        window.appearance = NSAppearance(named: .aqua)
        WindowTest.settle(view)
        window.appearance = NSAppearance(named: .darkAqua)
        WindowTest.settle(view)
        try check("after an appearance change")
        for _ in 0 ..< 5 {
            view.reduceTransparencyOverride = true
            WindowTest.settle(view)
            view.reduceTransparencyOverride = false
            WindowTest.settle(view)
        }
        try check("after Reduce Transparency toggled")
        #expect(Look(reducedTransparency: true).washOpacity == 1)
        #expect(Look(base: .light).washOpacity < 1 && Look(base: .dark).washOpacity < 1)
    }

    /// A window resized live lays General out as a window made at that size does.
    @Test func liveResizeLaysThePaneOutInTheSameFrame() {
        let (view, window) = WindowTest.window(.general)
        defer { window.close() }
        for width in [CGFloat(660), 1180, 900, 820] {
            let size = CGSize(width: width, height: 600)
            window.setContentSize(size)
            view.setFrameSize(size)
            WindowTest.settle(view)
            let (fresh, other) = WindowTest.window(.general, size: size)
            defer { other.close() }
            let resized = WindowTest.paneControls(view), made = WindowTest.paneControls(fresh)
            #expect(resized.map(\.label) == made.map(\.label), "\(width)")
            for ((label, a), (_, b)) in zip(resized, made) {
                #expect(abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5 && abs(a.width - b.width) <= 0.5, "\(width): \(label) \(a) vs \(b)")
            }
        }
    }

    // MARK: General

    /// At 820 × 600 the Theme segments, the font size row and the prominent button stand above the bottom fade.
    @Test(arguments: Languages.all) func generalFirstScreen(language code: String) throws {
        try Languages.speaking(code) {
            let (view, window) = WindowTest.window(.general)
            defer { window.close() }
            let line = WindowTest.paneBottom() - SettingsWindowMetrics.fade
            for label in [L10n.text(.themeLabel), L10n.text(.fontSizeLabel), L10n.text(.openSystemSettings)] {
                let frame = try #require(WindowTest.control(label, in: view), "\(code): \(label)")
                #expect(frame.maxY <= line, "\(code): \(label) \(frame) under \(line)")
            }
        }
    }

    /// Every control inside the column and under the title strip at 660, 820 and 1180, in every language; two columns from
    /// 520 pt.
    @Test(arguments: Languages.all) func generalStandsInThePane(language code: String) throws {
        try Languages.speaking(code) {
            for width in [CGFloat(660), 820, 1180] {
                let (view, window) = WindowTest.window(.general, size: CGSize(width: width, height: 600))
                defer { window.close() }
                let left = SettingsWindowMetrics.columnLeft(window: width), column = SettingsWindowMetrics.contentWidth(window: width)
                let controls = WindowTest.paneControls(view)
                #expect(controls.count >= 9, "\(code) at \(width)")
                for (label, frame) in controls {
                    #expect(frame.minX >= left - 1 && frame.maxX <= left + column + 1, "\(code) at \(width): \(label) \(frame) in \(left)…\(left + column)")
                    #expect(frame.minY >= SettingsWindowMetrics.titleBar - 0.5, "\(code) at \(width): \(label) \(frame)")
                }
                let button = try #require(WindowTest.control(L10n.text(.openSystemSettings), in: view))
                let split = column >= SettingsWindowMetrics.twoColumns
                #expect((button.minX > left + column / 2 - 1) == split, "\(code) at \(width): \(button)")
            }
        }
    }

    // MARK: every section

    /// Every section draws offscreen in dark, light, Increase Contrast and Reduce Transparency: the pane's own rectangle
    /// (the column under the title strip; not the sidebar, whose five tiles alone have many colours) has something in it,
    /// and its controls are drawn: the pixels under the first control are not the bare wash.
    @Test func everySectionRendersInEveryLook() throws {
        let models = SettingsWindowModels.inMemory(notices: try AboutSectionTests.notices()) // About lists its notices
        for section in SettingsWindowSection.allCases {
            for (dark, contrast, solid) in [(true, false, false), (false, false, false), (true, true, false), (false, false, true)] {
                let (view, window) = WindowTest.window(section, models: models)
                defer { window.close() }
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                view.increaseContrastOverride = contrast
                view.reduceTransparencyOverride = solid
                WindowTest.settle(view)
                let note: Comment = "\(section) dark \(dark) IC \(contrast) RT \(solid)"
                let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                let scale = CGFloat(rep.pixelsWide) / view.bounds.width
                func colours(in rect: CGRect, step: Int) -> Set<UInt32> {
                    var seen = Set<UInt32>()
                    for y in stride(from: Int(rect.minY * scale), to: Int(rect.maxY * scale), by: step) {
                        for x in stride(from: Int(rect.minX * scale), to: Int(rect.maxX * scale), by: step) {
                            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                            seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
                        }
                    }
                    return seen
                }
                let width = view.bounds.width
                let left = SettingsWindowMetrics.columnLeft(window: width, section: section)
                let pane = CGRect(x: left, y: SettingsWindowMetrics.titleBar, width: SettingsWindowMetrics.contentWidth(window: width, section: section),
                                  height: view.bounds.height - SettingsWindowMetrics.titleBar - SettingsWindowMetrics.inset)
                let inPane = colours(in: pane, step: 7)
                #expect(inPane.count >= 8, "\(note): \(inPane.count) colours in the pane")
                let first = try #require(WindowTest.paneControls(view).first, "\(note): no control")
                #expect(pane.contains(CGPoint(x: first.frame.midX, y: first.frame.midY)), "\(note): \(first.label) \(first.frame)")
                let drawn = colours(in: first.frame, step: 2)
                #expect(drawn.count >= 3, "\(note): \(first.label) drew \(drawn.count) colours")
            }
        }
    }

    // MARK: VoiceOver and the busy mark

    /// A disclosure capsule tells VoiceOver what it opens and whether it is open: About's Licence capsules are named
    /// after their notice ("Licence, Zembil"), Diagnostics' "More" after what it shows; each is a disclosure triangle, not
    /// expanded until pressed, then expanded (value 1), and closed again.
    @Test func disclosuresSayWhatTheyOpenAndWhetherOpen() throws {
        let notices = try AboutSectionTests.notices()
        let (about, aboutWindow) = WindowTest.window(.about, models: .inMemory(notices: notices))
        defer { aboutWindow.close() }
        let capsules = AboutSectionTests.capsules(about)
        #expect(capsules.map { $0.accessibilityLabel() ?? "" } == notices.entries.map { L10n.format(.licenceOf, $0.title) })
        let zembil = try #require(capsules.first { $0.accessibilityLabel() == L10n.format(.licenceOf, "Zembil 1.0.0") }, "\(capsules.map { $0.accessibilityLabel() ?? "" })")
        try Self.expectOpensAndCloses(zembil, in: about, "About")

        let (diagnostics, diagnosticsWindow) = WindowTest.window(.diagnostics)
        defer { diagnosticsWindow.close() }
        let more = try #require(diagnostics.focusOrder().first { $0.accessibilityLabel() == L10n.text(.diagMoreVoice) })
        let before = diagnostics.textFramesForTesting()[L10n.text(.diagLimits)]
        #expect(before == nil, "the limits are folded at first")
        try Self.expectOpensAndCloses(more, in: diagnostics, "Diagnostics")
    }

    static func expectOpensAndCloses(_ capsule: PointerSurfaceView, in view: SettingsWindowView, _ note: Comment) throws {
        #expect(capsule.accessibilityRole() == .disclosureTriangle, note)
        #expect(!capsule.isAccessibilityExpanded() && capsule.accessibilityValue() as? Int == 0, note)
        #expect(capsule.accessibilityPerformPress(), note)
        WindowTest.settle(view)
        let open = try #require(view.focusOrder().first { $0.accessibilityLabel() == capsule.accessibilityLabel() }, note)
        #expect(open.isAccessibilityExpanded() && open.accessibilityValue() as? Int == 1, note)
        #expect(open.accessibilityPerformPress(), note)
        WindowTest.settle(view)
        let closed = try #require(view.focusOrder().first { $0.accessibilityLabel() == capsule.accessibilityLabel() }, note)
        #expect(!closed.isAccessibilityExpanded(), note)
    }

    /// The kit's busy mark turns in the render server at no more than 30 pictures a second, only while it is in a window;
    /// under Reduce Motion it stands still; it is not a VoiceOver element.
    @Test func theBusyMarkTurnsSlowlyAndOnlyInAWindow() throws {
        func mark(reduceMotion: Bool) -> (BusyMarkView?, NSWindow) {
            let host = NSHostingView(rootView: BusyMark().padding(10).environment(\.look, Look(reduceMotion: reduceMotion)))
            host.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = host
            WindowTest.settle(host)
            func find(_ v: NSView) -> BusyMarkView? { (v as? BusyMarkView) ?? v.subviews.lazy.compactMap(find).first }
            return (find(host), window)
        }
        let (turning, window) = mark(reduceMotion: false)
        defer { window.close() }
        let view = try #require(turning)
        #expect(view.isTurning)
        let rate = try #require(view.turningFrameRate)
        #expect(rate.maximum <= 30 && rate.preferred ?? 0 <= 30, "\(rate)")
        #expect(!view.isAccessibilityElement())
        #expect(view.frame.size == CGSize(width: 12, height: 12))
        view.removeFromSuperview()
        #expect(!view.isTurning, "out of the window it stops")

        let (still, other) = mark(reduceMotion: true)
        defer { other.close() }
        #expect(try #require(still).isTurning == false, "Reduce Motion: it stands still")
    }

    /// No stock control in the panes (§1.6): only the kit's controls (its `BusyMark` for something running), text,
    /// images and stacks. No `ProgressView` either: the stock spinner stood apart from the glass.
    @Test func thePanesUseOnlyTheKit() throws {
        let panes = SourceTree.hostSources.appendingPathComponent("Panes")
        let files = try FileManager.default.contentsOfDirectory(atPath: panes.path).filter { $0.hasSuffix(".swift") }
        #expect(files.count >= 5)
        let controls = ["Picker", "Toggle", "Stepper", "Slider", "Button", "Menu", "Form", "DisclosureGroup", "Table", "List", "TextField", "ProgressView"]
        let pattern = try NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.])("# + controls.joined(separator: "|") + #")\s*[({<]"#)
        let modifiers = [".toolbar", ".searchable", ".navigationTitle", ".navigationSubtitle", ".buttonStyle", ".pickerStyle"]
        var offenders: [String] = []
        for file in files {
            let text = try String(contentsOf: panes.appendingPathComponent(file), encoding: .utf8)
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let s = String(line)
                if s.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                if pattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { offenders.append("\(file):\(i + 1): \(s)") }
                for m in modifiers where s.contains(m + "(") || s.contains(m + " {") || s.contains(m + "{") { offenders.append("\(file):\(i + 1): \(s)") }
            }
        }
        #expect(offenders.isEmpty, "\(offenders.joined(separator: "\n"))")
    }
}
