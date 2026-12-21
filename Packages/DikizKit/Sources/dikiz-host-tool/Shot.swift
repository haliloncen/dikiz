// The `shot` command's picture, apart from main.swift so DikizHostTests can check it (sizes, active look).
import AppKit
import CoreImage
import DikizHost
import Foundation
import SwiftUI

/// What a picture shows: the section, the window's size, its look, and a file opened in Try a File.
struct ShotOptions {
    var section: SettingsWindowSection
    var size = SettingsWindowMetrics.defaultSize
    var dark = false
    /// Increase Contrast and Reduce Transparency, forced.
    var contrast = false
    var solid = false
    /// `live` only: the window follows the system (its appearance, Increase Contrast, Reduce Transparency, the accent), as
    /// the app's does; `dark`, `contrast` and `solid` are not applied.
    var system = false
    /// The accent the window is drawn with (`--accent RRGGBB`); the system's default blue when not given.
    var accent: UInt32 = 0x007AFF
    var file: URL?
    var notices: NoticesFile?
}

enum Shot {
    /// Renders the real settings window (`SettingsWindowView` in its `SettingsWindowController`'s window) at 2x, in a
    /// window that is never ordered in: in-memory settings and window memory, `.inert()` maintenance, no activator, the
    /// controller's `orderFront` a no-op. `file` opens as Finder's "Open With" would (the `.files` door). Offscreen the
    /// behind-window blur and the glass draw nothing: the picture has the wash, fills and rims, with the alpha the wash
    /// leaves (`--desktop` puts a desktop under it).
    @MainActor
    static func render(_ options: ShotOptions) -> NSBitmapImageRep? {
        var models = SettingsWindowModels.inMemory(diagnostics: systemExtensionsOnly, notices: options.notices)
        // Settings that read as a release build's App Group (its defaults, nothing of the user's), so General says what
        // the app says ("the app does not need to stay open") instead of "the App Group is not available". Nothing is
        // written: a picture changes no setting, and an empty suite that is only read leaves no file behind.
        models.store = SettingsStore(defaults: UserDefaults(suiteName: pictureSuite), appGroupAvailable: true)
        let link = SettingsWindowLink(models: models)
        link.orderFront = { _, _ in }
        let controller = link.window()
        let view = controller.view
        view.reduceMotionOverride = true
        // The system's default accent (or the one asked for), not this Mac's: the pictures are the same on every Mac.
        view.accentOverride = options.accent
        // Likewise Increase Contrast and Reduce Transparency: as asked, off when not (a hosted runner has Reduce
        // Transparency on).
        view.increaseContrastOverride = options.contrast
        view.reduceTransparencyOverride = options.solid
        controller.window.appearance = NSAppearance(named: options.dark ? .darkAqua : .aqua)
        if let file = options.file {
            link.open(.files([file]))
        }
        view.section = options.section
        controller.window.setContentSize(options.size)
        let frame = controller.window.contentView?.superview ?? view
        defer { controller.window.close() }
        // A file renders in the background (preview and thumbnail); give it time. Diagnostics: until the report is built
        // (at most 5 s).
        let start = Date()
        settle(frame, for: options.file == nil ? 0.4 : 3)
        if options.section == .diagnostics {
            while models.diagnostics.report == nil || models.diagnostics.isWorking, Date().timeIntervalSince(start) < 5 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            settle(frame, for: 0.3)
        }
        return WindowShot.bitmap(of: frame)
    }

    /// The settings suite of the pictures: never written, so it stays empty and reads as the defaults.
    static let pictureSuite = "works.halil.dikiz.picture"

    /// Lays the window out and lets SwiftUI's next turns land (a page is drawn a turn after it is chosen).
    @MainActor
    static func settle(_ view: NSView, for seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        } while Date() < end
        view.layoutSubtreeIfNeeded()
    }

    /// Apple's extensions in the system's ExtensionKit folder, read from their Info.plists: no pluginkit, and the same
    /// picture on every Mac (Dikiz is shown as if installed).
    static let systemExtensionsOnly: @Sendable () -> ExtensionInventory = {
        var appexes: [String] = []
        for dir in ExtensionInventory.extensionKitDirectories {
            let items = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            appexes += items.filter { $0.hasSuffix(".appex") }.sorted().map { "\(dir)/\($0)" }
        }
        return ExtensionInventory.build(pluginKitOutput: "", extensionKitAppexes: appexes) { path in
            try? Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist"))
        }
    }
}

/// Reports itself active, so the AppKit controls a pane hosts (Try a File's preview) draw their active look. The tool's
/// activation policy stays `.prohibited`: nothing is activated or shown.
final class ShotApplication: NSApplication {
    override var isActive: Bool { true }
    @objc func _isActiveApp() -> Bool { true }
}

/// The `--desktop` pictures: the window over a synthetic busy desktop (`WindowShot.onDesktop`). An APPROXIMATION, not a
/// capture: offscreen AppKit draws no behind-window blur, so the tool blurs the desktop under the window itself (a
/// Gaussian blur, radius 30 pt) and the window's real wash, sidebar card, panes and controls lie over it. The system
/// material's own tint is left out, so the picture shows more of the desktop than the real window (the worst case for
/// legibility).
enum DesktopShot {
    static let margin: CGFloat = 56
    static let blurRadius: CGFloat = 30
    static let label = "APPROXIMATION: offscreen render over a synthetic desktop; blur composited by the tool"

    @MainActor
    static func render(_ options: ShotOptions) -> NSBitmapImageRep? {
        guard let window = Shot.render(options) else { return nil }
        let size = window.size
        let canvas = CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin + 28)
        let scale: CGFloat = 2
        guard let desktop = busyDesktop(size: canvas, scale: scale) else { return nil }
        // The part of the desktop under the window, blurred (CoreGraphics' origin is at the bottom left).
        let windowFrame = CGRect(x: margin, y: canvas.height - margin - size.height, width: size.width, height: size.height)
        let pixels = CGRect(x: windowFrame.minX * scale, y: windowFrame.minY * scale, width: windowFrame.width * scale, height: windowFrame.height * scale)
        let blurred = CIImage(cgImage: desktop).clampedToExtent().applyingGaussianBlur(sigma: Double(blurRadius * scale / 2)).cropped(to: pixels)
        guard let under = CIContext().createCGImage(blurred, from: pixels) else { return nil }
        return WindowShot.onDesktop(window, plate: desktop, under: under, canvas: canvas, frame: windowFrame, dark: options.dark, caption: label)
    }

    /// A busy desktop for judging legibility: pure white and pure black bands (the worst cases), saturated colours,
    /// gradients, and lines of dark and light "text", with sharp edges the blur has to smear.
    static func busyDesktop(size: CGSize, scale: CGFloat) -> CGImage? {
        guard let cg = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.scaleBy(x: scale, y: scale)
        let w = size.width, h = size.height
        let wallpaper = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                   colors: [NSColor(srgbRed: 0.98, green: 0.45, blue: 0.20, alpha: 1).cgColor,
                                            NSColor(srgbRed: 0.85, green: 0.15, blue: 0.55, alpha: 1).cgColor,
                                            NSColor(srgbRed: 0.20, green: 0.35, blue: 0.95, alpha: 1).cgColor,
                                            NSColor(srgbRed: 0.10, green: 0.75, blue: 0.55, alpha: 1).cgColor] as CFArray,
                                   locations: [0, 0.35, 0.7, 1])!
        cg.drawLinearGradient(wallpaper, start: .zero, end: CGPoint(x: w, y: h), options: [])
        cg.setFillColor(NSColor.white.cgColor)
        cg.fill(CGRect(x: w * 0.06, y: 0, width: w * 0.30, height: h))
        cg.setFillColor(NSColor.black.cgColor)
        cg.fill(CGRect(x: w * 0.62, y: 0, width: w * 0.22, height: h))
        let blobs: [(CGFloat, CGFloat, CGFloat, NSColor)] = [(0.45, 0.75, 150, .systemYellow), (0.52, 0.25, 120, .systemGreen),
                                                             (0.9, 0.55, 110, .systemRed), (0.2, 0.45, 90, .systemPurple)]
        for (x, y, r, colour) in blobs {
            cg.setFillColor(colour.usingColorSpace(.sRGB)!.cgColor)
            cg.fillEllipse(in: CGRect(x: w * x - r, y: h * y - r, width: 2 * r, height: 2 * r))
        }
        for i in 0 ..< Int(h / 14) {
            let y = CGFloat(i) * 14 + 4
            let length = CGFloat(60 + (i * 37) % 170)
            cg.setFillColor(NSColor(white: 0.1, alpha: 1).cgColor)
            cg.fill(CGRect(x: w * 0.08, y: y, width: length, height: 5))
            cg.setFillColor(NSColor(white: 0.92, alpha: 1).cgColor)
            cg.fill(CGRect(x: w * 0.64, y: y, width: length * 0.8, height: 5))
        }
        return cg.makeImage()
    }
}
