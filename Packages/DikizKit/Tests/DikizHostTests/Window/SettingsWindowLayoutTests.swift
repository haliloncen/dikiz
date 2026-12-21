// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsWindowSectionsTests.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: the tile, column, scroller, fade and thumb tests only; Dikiz's five tiles at 25 ΔE; the column per
// section (no maximum width); the thumb on the house looks instead of Zembil's themes; the off switch's edges (Dikiz).
import AppKit
import SwiftUI
import Testing
@testable import DikizHost

@MainActor @Suite(.english) struct SettingsWindowLayoutTests {
    static let widths: [CGFloat] = [660, 820, 1180, 1600]
    /// The sections rebuilt from the kit so far; the legacy panes the others host scroll themselves (add a
    /// section here once it is rebuilt from the kit).
    static let rebuilt: [SettingsWindowSection] = [.general, .families, .about]

    @Test func everyTileReadsApart() {
        let all = SettingsWindowSection.allCases
        #expect(Set(all.map(\.symbol)).count == all.count)
        let quiet: Set<Substring> = ["fill", "filled", "circle", "inset", "2"]
        for (i, a) in all.enumerated() {
            #expect(NSImage(systemSymbolName: a.symbol, accessibilityDescription: nil) != nil, "\(a.symbol)")
            #expect(!a.symbol.contains("apple"), "\(a.symbol)")
            for b in all[(i + 1)...] {
                let shared = Set(a.symbol.split(separator: ".")).intersection(b.symbol.split(separator: ".")).subtracting(quiet)
                #expect(shared.isEmpty, "\(a) and \(b) share \(shared)")
            }
        }
        for dark in [true, false] {
            for (i, a) in all.enumerated() {
                for b in all[(i + 1)...] {
                    let distance = Self.deltaE(a.tile(dark: dark), b.tile(dark: dark))
                    #expect(distance >= 25, "\(dark ? "dark" : "light"): \(a) and \(b) are \(distance) apart")
                }
                // White on the tile, or black where white would not read.
                let tile = a.tile(dark: dark)
                let symbol: Double = SidebarTile.isLight(tile) ? 0 : 1
                #expect(Contrast.ratio(Contrast.luminance(tile), symbol) >= 2.2, "\(a): \(String(tile, radix: 16))")
            }
        }
    }

    /// As much air on either side of the column, at every width, measured on the section's title (as wide as the column),
    /// with a trackpad's overlay scrollers and with a mouse's legacy ones; a legacy scroller stands in the column's right
    /// margin, clear of every control.
    @Test(arguments: [NSScroller.Style.overlay, .legacy]) func thePaneColumnIsCentred(scrollers: NSScroller.Style) throws {
        for section in Self.rebuilt {
            for width in Self.widths {
                let (view, window) = WindowTest.window(section, size: CGSize(width: width, height: 600), scrollers: scrollers)
                defer { window.close() }
                let note: Comment = "\(scrollers) \(section) at \(width)"
                #expect(view.paneScrollViewForTesting?.scrollerStyle == scrollers, note)
                let column = SettingsWindowMetrics.contentWidth(window: width, section: section)
                let title = try #require(view.textFramesForTesting()[section.title], note)
                #expect(abs(title.minX - SettingsWindowMetrics.columnLeft(window: width, section: section)) <= 0.5 && abs(title.width - column) <= 0.5, "\(note): \(title)")
                let card = SettingsWindowMetrics.paneLeading
                #expect(abs((title.minX - card) - (width - title.maxX)) <= 1.5, "\(note): \(title.minX - card) and \(width - title.maxX)")
                if let scroller = view.legacyScrollerFrameForTesting {
                    for (label, frame) in WindowTest.paneControls(view) {
                        #expect(frame.maxX <= scroller.minX - 8, "\(note): \(label) \(frame) beside the scroller \(scroller)")
                    }
                }
            }
        }
    }

    /// At every width from the least to 1600, every section's right margin holds a legacy scroller with 8 pt of air.
    @Test func theRightMarginHoldsALegacyScroller() {
        let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        for section in SettingsWindowSection.allCases {
            for width in stride(from: SettingsWindowMetrics.minimumSize.width, through: 1600, by: 1) {
                let right = width - SettingsWindowMetrics.columnLeft(window: width, section: section) - SettingsWindowMetrics.contentWidth(window: width, section: section)
                #expect(right >= scroller + 8, "\(section) at \(width): \(right) pt beside the column, the scroller \(scroller)")
            }
        }
    }

    /// The column stands where it does whatever scrollers the Mac shows: the same controls at the same frames with either,
    /// in English and the pseudo language, and clear of a legacy scroller. General at 660 × 600 scrolls, so a legacy
    /// scroller is measured there.
    @Test func theColumnStaysPutBesideALegacyScroller() throws {
        var scrolled: [String] = []
        for code in ["en", "pseudo"] {
            try Languages.speaking(code) {
                for section in Self.rebuilt {
                    for width in Self.widths.dropLast() {
                        let size = CGSize(width: width, height: 600)
                        let (overlay, a) = WindowTest.window(section, size: size, scrollers: .overlay)
                        defer { a.close() }
                        let (legacy, b) = WindowTest.window(section, size: size, scrollers: .legacy)
                        defer { b.close() }
                        let note: Comment = "\(code) \(section) at \(width)"
                        #expect(overlay.nav.paneScrolls == legacy.nav.paneScrolls, note)
                        let mouse = WindowTest.paneControls(legacy), trackpad = WindowTest.paneControls(overlay)
                        #expect(mouse.map(\.label) == trackpad.map(\.label), note)
                        for ((label, frame), (_, other)) in zip(mouse, trackpad) {
                            let moved = max(abs(frame.minX - other.minX), abs(frame.minY - other.minY), abs(frame.width - other.width), abs(frame.height - other.height))
                            #expect(moved <= 0.5, "\(note): \(label) \(frame) with a legacy scroller, \(other) with an overlay one")
                        }
                        if let scroller = legacy.legacyScrollerFrameForTesting {
                            scrolled.append("\(code) \(section) \(Int(width))")
                            for (label, frame) in mouse {
                                #expect(frame.maxX <= scroller.minX - 8, "\(note): \(label) \(frame) beside the scroller \(scroller)")
                            }
                        }
                    }
                }
            }
        }
        #expect(scrolled.contains("en general 660") && scrolled.contains("pseudo general 660"), "\(scrolled)")
    }

    @Test func theTopFadeWaitsForTheScroll() {
        let fade = SettingsWindowMetrics.fade
        #expect(SettingsWindowMetrics.topFade(scrolledBy: 0) == 0)
        #expect(SettingsWindowMetrics.topFade(scrolledBy: -6) == 0)
        #expect(SettingsWindowMetrics.topFade(scrolledBy: 5) == 5)
        #expect(SettingsWindowMetrics.topFade(scrolledBy: 300) == fade)
    }

    /// The slider's white thumb has an edge at 3:1 or more from the unfilled track beside it and from the page above it
    /// (the contrast WCAG asks of a control's boundary), on the light house look and the dark.
    @Test(arguments: [false, true]) func theThumbStandsOutFromItsTrack(dark: Bool) throws {
        let (track, page) = try Self.thumbContrast(Look(base: .house(dark: dark)))
        #expect(track >= 3 && page >= 3, "\(dark ? "dark" : "light"): \(track) on the track, \(page) on the page")
    }

    /// The off switch: its knob's edge stands at 3:1 or more from the track beside it, in both looks and with Increase
    /// Contrast; on the light look the track's edge stands at 3:1 or more from the page too (a white knob in a pale track
    /// on a pale page was about 1.25:1). In dark the white knob on the dark track is what tells the switch.
    @Test(arguments: [false, true]) func theSwitchStandsOutFromItsTrack(dark: Bool) throws {
        for contrast in [false, true] {
            let (knob, edge) = try Self.switchContrast(Look(base: .house(dark: dark), increasedContrast: contrast))
            let note: Comment = "\(dark ? "dark" : "light")\(contrast ? " IC" : ""): knob \(knob) on the track, track's edge \(edge) on the page"
            #expect(knob >= 3, note)
            if !dark { #expect(edge >= 3, note) }
        }
    }

    /// A switch that is off, on the house background at 2x: the largest contrast across the knob's right edge against the
    /// track beside it, and across the track's top edge against the page above it.
    static func switchContrast(_ look: Look) throws -> (knob: Double, edge: Double) {
        let toggle = GlassToggle(title: "t", showsTitle: false, isOn: false, set: { _ in })
        let root = toggle.padding(20).background(Color(hex: look.base.background)).environment(\.look, look)
        let size = CGSize(width: 88, height: 76)
        let (rep, luminance) = try render(root, size: size)
        _ = rep
        // The switch is 48 × 27 in a row 36 high: x 20 … 68, y 24.5 … 51.5. The knob (26 × 21) rests at x 23 … 49.
        let middle: CGFloat = 38
        let track = luminance(60, middle), page = luminance(52, 12)
        let acrossTheKnob = stride(from: CGFloat(45), through: 52, by: 0.5).map { Contrast.ratio(track, luminance($0, middle)) }.max() ?? 1
        let acrossTheEdge = stride(from: CGFloat(21), through: 29, by: 0.5).map { Contrast.ratio(page, luminance(52, $0)) }.max() ?? 1
        return (acrossTheKnob, acrossTheEdge)
    }

    /// `view` in a window that is never ordered in, drawn at 2x; the luminance at a point (points, from the top left).
    static func render<V: View>(_ view: V, size: CGSize) throws -> (NSBitmapImageRep, (CGFloat, CGFloat) -> Double) {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return (rep, { x, y in
            let color = rep.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB) ?? .black
            func channel(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
        })
    }

    /// A slider at its middle, 300 pt wide, on the house background at 2x (as Zembil measured it).
    static func thumbContrast(_ look: Look) throws -> (track: Double, page: Double) {
        let slider = GlassSlider(title: "t", value: 0.5, scale: SliderScale(0 ... 1, step: 0.01), defaultValue: 0.5, format: { "\($0)" }, set: { _, _ in })
        let root = slider.frame(width: 300).padding(20).background(Color(hex: look.base.background)).environment(\.look, look)
        let host = NSHostingView(rootView: root)
        host.frame = CGRect(x: 0, y: 0, width: 340, height: GlassSlider.height + 40)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 680, pixelsHigh: Int(host.frame.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = host.frame.size
        host.cacheDisplay(in: host.bounds, to: rep)
        func luminance(_ x: CGFloat, _ y: CGFloat) -> Double {
            let color = rep.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB) ?? .black
            func channel(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
        }
        let middle = 20 + GlassSlider.height / 2
        let track = luminance(230, middle), page = luminance(170, middle - 15)
        let acrossTheTrack = stride(from: CGFloat(176), through: 190, by: 0.5).map { Contrast.ratio(track, luminance($0, middle)) }.max() ?? 1
        let acrossThePage = stride(from: middle - 13, through: middle - 3, by: 0.5).map { Contrast.ratio(page, luminance(170, $0)) }.max() ?? 1
        return (acrossTheTrack, acrossThePage)
    }

    /// CIE76 distance in Lab between two sRGB colours.
    static func deltaE(_ a: UInt32, _ b: UInt32) -> CGFloat {
        func lab(_ hex: UInt32) -> (Double, Double, Double) {
            func lin(_ v: UInt32) -> Double {
                let c = Double(v & 0xFF) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            let r = lin(hex >> 16), g = lin(hex >> 8), b = lin(hex)
            let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047, y = 0.2126 * r + 0.7152 * g + 0.0722 * b, z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
            func f(_ t: Double) -> Double { t > 0.008856 ? pow(t, 1.0 / 3) : 7.787 * t + 16.0 / 116 }
            return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
        }
        let p = lab(a), q = lab(b)
        return CGFloat(((p.0 - q.0) * (p.0 - q.0) + (p.1 - q.1) * (p.1 - q.1) + (p.2 - q.2) * (p.2 - q.2)).squareRoot())
    }
}
