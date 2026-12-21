// dikiz-render: headless renderer check (no registration, no Quick Look).
//
//   dikiz-render preview <file> <out.png> [--appex <PreviewAppex>] [--dark] [--size 900x700] [--expand] [--no-bar]
//   dikiz-render thumbnail <file> <out.png> [--appex <ThumbnailAppex>] [--size 256]
//   (append -AppleLanguages "(en)" to render the interface in one language)
//
// Picks the appex the catalog assigns to the file (or --appex), calls the same DikizKit
// factory/hook the appex calls, and writes a PNG. Prints "appex=<A> ms=<t>" or "declined".
// --expand opens every row of the preview's outlines (plist and profile trees) before the shot.
// A preview is drawn as Quick Look shows it: RenderKit.PreviewComposition, the content with the Dikiz bar under it (hidden in
// small sizes, as in the appex); --no-bar draws it with the setting off.
// The dispatch is DikizHost.RenderRouter, the one the host app's "try a file" window uses.
import AppKit
import Core
import DikizHost
import RenderKit
import TypeCatalog
import WebKit

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data("error: \(s)\n".utf8)); exit(1) }

var args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3 else { fail("usage: dikiz-render preview|thumbnail <file> <out.png> [--appex X] [--dark] [--size WxH] [--expand] [--no-bar]") }
let mode = args.removeFirst(), file = URL(fileURLWithPath: args.removeFirst()), out = URL(fileURLWithPath: args.removeFirst())
var appexOverride: String?, dark = false, expand = false, size = CGSize(width: 900, height: 700)
// The settings a fresh install has (the App Group of this Mac is never read): the Dikiz bar on.
var settings = SharedSettings()
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--appex": appexOverride = args.isEmpty ? nil : args.removeFirst()
    case "--dark": dark = true
    case "--expand": expand = true
    case "--no-bar": settings.showPreviewFooter = false
    case "--size":
        let v = args.isEmpty ? "" : args.removeFirst()
        let p = v.split(separator: "x").compactMap { Double($0) }
        if p.count == 2 { size = CGSize(width: p[0], height: p[1]) } else if p.count == 1 { size = CGSize(width: p[0], height: p[0]) }
    // Foundation reads "-AppleLanguages (en)" from the arguments itself (screenshots in one language).
    case let flag where flag.hasPrefix("-") && !flag.hasPrefix("--"): if !args.isEmpty { args.removeFirst() }
    default: fail("unknown argument \(a)")
    }
}
if mode == "thumbnail" && size.width == 900 { size = CGSize(width: 256, height: 256) }

let uti = DikizLog.contentTypeIdentifier(of: file)
let entry = Catalog.entry(for: file, contentType: uti)

/// Every outline in the view, expanded to its last level (`--expand`).
@MainActor func expandOutlines(in view: NSView) {
    if let outline = view as? NSOutlineView { outline.expandItem(nil, expandChildren: true) }
    for sub in view.subviews { expandOutlines(in: sub) }
}

func appex(named name: String) -> Appex { Appex(rawValue: name) ?? { fail("unknown appex \(name)") }() }

_ = NSApplication.shared
NSApplication.shared.setActivationPolicy(.prohibited)
var finished = false
let t0 = Date()

if mode == "thumbnail" {
    let name = appexOverride ?? entry?.thumbnail ?? "PlainThumbnail"
    let input = ThumbnailInput(url: file, maximumSize: size, scale: 2, contentType: uti)
    do {
        guard let d = try RenderRouter.thumbnail(appex: appex(named: name), input: input, family: entry?.family) else { print("appex=\(name) declined"); exit(0) }
        guard let png = ThumbnailCanvas.png(of: d, scale: 2) else { fail("drawing failed") }
        try png.write(to: out)
        print("appex=\(name) ms=\(Int(Date().timeIntervalSince(t0) * 1000)) size=\(Int(d.contextSize.width))x\(Int(d.contextSize.height)) badge=\(d.badge ?? "-")")
    } catch { fail("\(error)") }
    exit(0)
}

let previewName = appexOverride ?? entry?.preview ?? "PlainPreview"
Task { @MainActor in
    ChromeEnvironment.isOffscreen = true // painted chrome from the start (DIKIZ_CHROME overrides)
    let input = PreviewInput(url: file, contentType: uti, catalogEntryID: entry?.id, catalogFamily: entry?.family, settings: settings)
    do {
        let view = try await RenderRouter.previewView(appex: appex(named: previewName), input: input)
        let firstContent = Int(Date().timeIntervalSince(t0) * 1000)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var png: Data?
        if let web = view as? WKWebView {
            // A web page does not draw into a bitmap: it is laid out in the composition (in a window that is never
            // ordered in), snapshotted at its own frame, and the picture goes in its place.
            let composition = PreviewComposition(content: web, input: input)
            composition.appearance = appearance
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = composition
            composition.layoutSubtreeIfNeeded()
            let deadline = Date().addingTimeInterval(10)
            while web.isLoading && Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
            try await Task.sleep(nanoseconds: 300_000_000)
            let image = try await web.takeSnapshot(configuration: nil)
            let picture = NSImageView(image: image)
            picture.imageScaling = .scaleAxesIndependently
            png = Offscreen.png(of: PreviewComposition(content: picture, input: input), size: size, appearance: appearance)
        } else {
            let composition = PreviewComposition(content: view, input: input)
            if expand {
                composition.frame = CGRect(origin: .zero, size: size)
                composition.layoutSubtreeIfNeeded()
                expandOutlines(in: view)
            }
            png = Offscreen.png(of: composition, size: size, appearance: appearance)
        }
        guard let png else { fail("render failed") }
        try png.write(to: out)
        print("appex=\(previewName) first_content_ms=\(firstContent) total_ms=\(Int(Date().timeIntervalSince(t0) * 1000))")
    } catch {
        print("appex=\(previewName) error=\(error)")
    }
    finished = true
}
while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
