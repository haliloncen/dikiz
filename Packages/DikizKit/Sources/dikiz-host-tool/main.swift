// dikiz-host-tool: regenerates the host app's generated files and runs diagnostics headless.
//
//   swift run dikiz-host-tool notices [--check]   App/Sources/Resources/ThirdPartyNotices.json
//   swift run dikiz-host-tool strings [--check]   App/Sources/en.lproj/Localizable.strings (from Str)
//   swift run dikiz-host-tool icon [--check]      App/Assets.xcassets/AppIcon.appiconset/*
//   swift run dikiz-host-tool diagnose [query…]   prints the diagnostics report (read-only pluginkit -mAv)
//   swift run dikiz-host-tool shot <section> <out.png> [--lang tr] [--dark] [--size 820x600] [--desktop] [--file <path>]
//                                  [--contrast] [--solid] [--accent RRGGBB] [--build N]
//       renders the real settings window at 2x in a window that is never ordered in:
//       in-memory settings and window memory, no tools run, nothing activated. Sections: general, families, tryFile,
//       diagnostics, about. --file: opens the file as Finder's "Open With" would, so Try a File shows it. --lang (default
//       en) also sets the language of the hosted previews: the tool starts itself again with -AppleLanguages.
//       --contrast, --solid: Increase Contrast, Reduce Transparency. --accent: the accent colour (default 007AFF, the
//       system's blue), e.g. FFC600, macOS's yellow in dark mode. Offscreen the behind-window blur and the glass draw
//       nothing: the picture is the wash, fills and rims (with the alpha the wash leaves). Diagnostics lists only the
//       system's ExtensionKit folder (no pluginkit) and is shot once its report is built. --build: the build number
//       About shows (default: CURRENT_PROJECT_VERSION of Config/Base.xcconfig, the local builds' number).
//       --desktop: an APPROXIMATION for judging legibility: the window over a synthetic busy desktop (pure white and
//       black bands, colours), the desktop under it blurred by the tool; the picture carries a caption saying so.
//   swift run dikiz-host-tool live <section> [--lang tr] [--dark] [--size WxH] [--at X,Y] [--seconds N] [--key] [--file <path>]
//                                  [--contrast] [--solid] [--system]
//       MAIN SESSION ONLY (§5.4, behind the shared screen lock): shows the real window on screen for N seconds (at most
//       60) with an accessory policy and in-memory settings, prints `rect X Y W H` (screencapture coordinates), quits.
//       --system: nothing forced; the window follows macOS's light/dark, Increase Contrast, Reduce Transparency and
//       accent while it is open, as the app's does (with --dark, --contrast or --solid it fails). It never changes them.
//
// --check exits 1 when a committed file is stale (licence allow-list violations also exit 1).
import AppKit
import DikizHost
import Foundation
import RenderKit
import SwiftUI

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let repoRoot = packageRoot.deletingLastPathComponent().deletingLastPathComponent()

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data("error: \(s)\n".utf8)); exit(1) }

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail("usage: dikiz-host-tool notices|strings|icon|diagnose [--check]") }
args.removeFirst()
let check = args.contains("--check")

/// Writes `data` to `url` or, with --check, reports whether it differs. Returns true when current.
func emit(_ data: Data, to url: URL) -> Bool {
    let current = (try? Data(contentsOf: url)) == data
    if check {
        if !current { print("stale: \(url.path.replacingOccurrences(of: repoRoot.path + "/", with: ""))") }
        return current
    }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    do { try data.write(to: url) } catch { fail("cannot write \(url.path): \(error)") }
    print("wrote \(url.path.replacingOccurrences(of: repoRoot.path + "/", with: ""))")
    return true
}

switch command {
case "notices":
    let file: NoticesFile
    do { file = try Notices.generate(packageRoot: packageRoot) } catch { fail("\(error)") }
    for e in file.entries { print("\(e.allowed ? "ok " : "NOT ALLOWED") \(e.name) \(e.version) \(e.licence)") }
    let ok = emit(Data(Notices.encode(file).utf8), to: repoRoot.appendingPathComponent("App/Sources/Resources/\(Notices.fileName)"))
    let missing = (try? Notices.assetsWithoutLicence(packageRoot: packageRoot)) ?? []
    if !missing.isEmpty {
        fail("no licence file next to: \(missing.joined(separator: ", ")) (add <asset>.LICENSE.txt, or list our own files under ownAssets in \(Notices.componentsPath)/components.json)")
    }
    if file.entries.contains(where: { !$0.allowed }) { fail("licence outside the allow list (MIT/BSD/Apache-2.0/ISC/zlib/0BSD/public domain)") }
    exit(ok ? 0 : 1)

case "strings":
    let ok = emit(Data(L10n.englishStringsFile().utf8), to: repoRoot.appendingPathComponent("App/Sources/en.lproj/Localizable.strings"))
    exit(ok ? 0 : 1)

case "icon":
    let dir = repoRoot.appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset")
    var ok = emit(Data(AppIconArt.contentsJSON().utf8), to: dir.appendingPathComponent("Contents.json"))
    ok = emit(Data("{\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n".utf8),
              to: repoRoot.appendingPathComponent("App/Assets.xcassets/Contents.json")) && ok
    var rendered: [Int: Data] = [:]
    for slot in AppIconArt.slots {
        let png = rendered[slot.pixels] ?? AppIconArt.png(pixels: slot.pixels)
        guard let png else { fail("cannot render \(slot.pixels) px") }
        rendered[slot.pixels] = png
        if check {
            // PNG bytes may differ between encoder runs; compare pixels instead.
            let url = dir.appendingPathComponent(slot.name)
            guard let old = try? Data(contentsOf: url), let diff = AppIconArt.difference(png, old), diff < 0.002 else {
                print("stale: App/Assets.xcassets/AppIcon.appiconset/\(slot.name)"); ok = false; continue
            }
        } else {
            ok = emit(png, to: dir.appendingPathComponent(slot.name)) && ok
        }
    }
    exit(ok ? 0 : 1)

case "diagnose":
    let queries = args.filter { !$0.hasPrefix("--") }
    _ = NSApplication.shared
    let inv = ExtensionInventory.scanSystem()
    // Our imports as gen-catalog wrote them for the app (scripts/gen-catalog → Generated/Info/Dikiz.plist).
    let plist = NSDictionary(contentsOf: repoRoot.appendingPathComponent("Generated/Info/Dikiz.plist")) as? [String: Any]
    let report = DiagnosticsReport.make(queries: queries.isEmpty ? TypeFacts.catalogQueries() : queries, inventory: inv,
                                        oracle: TypeOracle.system.memoized(), imports: ImportedType.from(infoDictionary: plist),
                                        settings: .init(),
                                        assumeInstalled: !args.contains("--registered"),
                                        virtualDikiz: ExtensionInventory.virtualDikiz(pluginsDirectory: nil,
                                                                                   infoPlistsDirectory: repoRoot.appendingPathComponent("Generated/Info")))
    print(report.markdown())

case "shot", "live":
    // The kits pick their language from AppleLanguages: start again with the picture's language set.
    if !CommandLine.arguments.contains("-AppleLanguages") {
        let lang = args.firstIndex(of: "--lang").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "en"
        let argv = CommandLine.arguments + ["-AppleLanguages", "(\(lang))"]
        let path = Bundle.main.executablePath ?? CommandLine.arguments[0]
        var cArgs = argv.map { strdup($0) } + [nil]
        execv(path, &cArgs)
        fail("cannot start \(path) again: \(String(cString: strerror(errno)))")
    }
    let flags: Set<String> = ["--dark", "--desktop", "--contrast", "--solid", "--key", "--system"]
    var rest: [String] = []
    var i = 0
    while i < args.count {
        if flags.contains(args[i]) { i += 1; continue }
        if ["--lang", "--size", "--file", "--at", "--seconds", "--accent", "--build", "-AppleLanguages", "-AppleLocale"].contains(args[i]) { i += 2; continue }
        rest.append(args[i]); i += 1
    }
    func value(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let usage = "usage: dikiz-host-tool \(command) general|families|tryFile|diagnostics|about \(command == "shot" ? "<out.png> " : "")[--lang tr] [--dark] [--size WxH] [--file path] [--contrast] [--solid]"
        + (command == "shot" ? " [--desktop] [--accent RRGGBB] [--build N]" : " [--at X,Y] [--seconds N] [--key] [--system]")
    guard rest.count >= (command == "shot" ? 2 : 1), let section = SettingsWindowSection(rawValue: rest[0]) else { fail(usage) }
    if args.contains("--window") || args.contains("--collapsed") { fail("--window and --collapsed are gone: the strip is always drawn and the sidebar is fixed") }
    var options = ShotOptions(section: section)
    options.dark = args.contains("--dark")
    options.contrast = args.contains("--contrast")
    options.solid = args.contains("--solid")
    options.system = args.contains("--system")
    if options.system, command != "live" { fail("--system is for live: a shot always forces its look") }
    if options.system, options.dark || options.contrast || options.solid { fail("--system follows macOS: leave out --dark, --contrast and --solid") }
    if let accent = value("--accent") {
        guard command == "shot", accent.count == 6, let hex = UInt32(accent, radix: 16) else { fail("--accent RRGGBB is for shot: " + usage) }
        options.accent = hex
    }
    options.file = value("--file").map { URL(fileURLWithPath: $0) }
    if let size = value("--size") {
        let p = size.split(separator: "x").compactMap { Double($0) }
        guard p.count == 2 else { fail(usage) }
        options.size = CGSize(width: p[0], height: p[1])
    }
    let lang = value("--lang") ?? "en"
    let lproj = repoRoot.appendingPathComponent("App/Sources/\(lang).lproj")
    guard let bundle = Bundle(url: lproj) else { fail("no \(lproj.path)") }
    L10n.bundle = bundle
    options.notices = (try? Data(contentsOf: repoRoot.appendingPathComponent("App/Sources/Resources/\(Notices.fileName)"))).flatMap(Notices.decode)
    if command == "live" {
        let at = value("--at").map { $0.split(separator: ",").compactMap { Double($0) } } ?? [200, 160]
        guard at.count == 2 else { fail(usage) }
        let seconds = value("--seconds").flatMap(Double.init) ?? 30
        MainActor.assumeIsolated {
            Live.run(options, topLeft: CGPoint(x: at[0], y: at[1]), seconds: seconds, key: args.contains("--key"))
        }
    }
    let out = URL(fileURLWithPath: rest[1])
    _ = ShotApplication.shared
    NSApplication.shared.setActivationPolicy(.prohibited)
    // The tool has no bundle version: About names the repository's (Config/Base.xcconfig).
    let config = (try? String(contentsOf: repoRoot.appendingPathComponent("Config/Base.xcconfig"), encoding: .utf8)) ?? ""
    func setting(_ name: String) -> String? {
        config.split(separator: "\n").lazy.map { $0.split(separator: "=", maxSplits: 1) }
            .first { $0.count == 2 && $0[0].trimmingCharacters(in: .whitespaces) == name }
            .map { $0[1].trimmingCharacters(in: .whitespaces) }
    }
    // The build: --build when given (the picture scripts pass the number a release made now would carry, UTC
    // YYYYMMDDHHMM from scripts/release/build-number.sh), else the local builds' CURRENT_PROJECT_VERSION.
    let version = setting("MARKETING_VERSION").flatMap { short in (value("--build") ?? setting("CURRENT_PROJECT_VERSION")).map { (short: short, build: $0) } }
    let done: Bool = MainActor.assumeIsolated {
        AboutVersion.fallback = version
        let picture = args.contains("--desktop") ? DesktopShot.render(options) : Shot.render(options)
        guard let rep = picture,
              let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: out) } catch { return false }
        print("wrote \(out.path) \(rep.pixelsWide)x\(rep.pixelsHigh)\(args.contains("--desktop") ? " (approximation)" : "")")
        return true
    }
    exit(done ? 0 : 1)

default:
    fail("unknown command \(command)")
}
