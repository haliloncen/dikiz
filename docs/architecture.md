# Architecture (short)

Dikiz is a small SwiftUI host app with 16 embedded Quick Look extensions (12 view-based
previews, 4 thumbnail providers). All logic lives in one SwiftPM package, `DikizKit`, so it
is testable headless; the extensions are thin shells. The platform rules below (registration,
precedence, the sandbox) come from measurements on macOS 27.3 in December 2026.

```
Dikiz.app (works.halil.dikiz, Developer ID, hardened runtime, not sandboxed)
├── Contents/Info.plist        UTImportedTypeDeclarations from Catalog/*.yaml; CFBundleDocumentTypes Viewer/Alternate only;
│                              SUFeedURL, SUPublicEDKey and Sparkle's defaults (docs/updates.md)
├── Contents/Frameworks/Sparkle.framework   Sparkle 2.11.0, the app's updater only (no extension links it)
└── Contents/PlugIns/
    ├── CodePreview.appex      works.halil.dikiz.code.preview        (allow-jit)
    ├── PlainPreview.appex     ...plain.preview   catch-all public.data / unix-executable
    ├── MarkdownPreview.appex  ...markdown.preview (WKWebView, network.client for WebKit helpers)
    ├── Print3D/Data/Archive/Package/Design/Ebook Preview.appex
    ├── MediaPreview.appex     ...media.preview (WKWebView for WebM/MKV, network.client for WebKit helpers)
    ├── DiagramPreview.appex   ...diagram.preview (allow-jit, network.client for WebKit helpers)
    ├── FolderPreview.appex    public.folder
    ├── TextThumbnail.appex    ...text.thumbnail     code/config/markdown/table text
    ├── PlainThumbnail.appex   ...plain.thumbnail    (on by default)
    ├── Print3DThumbnail.appex ...print3d.thumbnail
    └── MediaThumbnail.appex   ...media.thumbnail    + design/ebook/package/archive/data/diagram hooks
```

Every appex: app sandbox, App Group `3XSUL2TZW6.works.halil.dikiz` (TEAMID prefix, no
provisioning profile), hardened runtime, Developer ID Application (team 3XSUL2TZW6).

## Request flow

Preview: Quick Look → `PreviewViewController` (subclass of `AppexSupport.DikizPreviewController`)
→ logs `DIKIZ-HANDLED`, re-reads `SharedSettings` (App Group), resolves the catalog entry
→ `<Module>Preview.makeView(for: PreviewInput)` on the main actor → the view is installed in a
`RenderKit.PreviewComposition`: the content over the Dikiz bar (`PreviewFooter`, see the Chrome kit), which takes
22 pt under the content when `SharedSettings.showPreviewFooter` is on (the default) and the preview is at least
420 × 222. Or the thrown error goes back to Quick Look (generic preview), and nothing is installed. `dikiz-render`
builds the same composition, so its pictures show the bar (`--no-bar`: the setting off).

Thumbnail: ThumbnailsAgent → `ThumbnailProvider` (subclass of `DikizThumbnailProvider`)
→ marker, settings, catalog entry → hook `drawing(for: ThumbnailInput) -> ThumbnailDrawing?`
→ `QLThumbnailReply(contextSize:drawing:)` (context scaled from pixels to points by the base
class), `extensionBadge`; `nil` declines and the system keeps its icon.

Pictures: everything ImageIO decodes goes through `RenderKit.SourcePicture`, which reads size, depth and layout from
the header and refuses what would take more than `Limits.pictureMaxBytes` before decoding. Formats ImageIO reduces while
reading (JPEG, HEIC, plain PNG, striped TIFF, PSD) may be larger. `EmbeddedPictures` does the same for `data:` pictures
in an SVG or a web page (smaller version or grey box), `PDFPictures` for a PDF page, and `PictureBudget` bounds all
pictures of one diagram together. New decoders must use them.

## Modules (Packages/DikizKit)

| Module | Family | Role |
|---|---|---|
| Core | shared | `Brand` (display name constant), `Appex` list, `Limits`, `FileReading`, `DikizLog` (os.Logger + signposts + marker), `SharedSettings`, `DikizError` |
| TypeCatalog | shared | generated tables from `Catalog/*.yaml`, `Catalog.entry(for:)`, `DynUTI` encoder |
| RenderKit | shared | `Chrome/` (see Chrome kit), `PreviewComposition` (content + Dikiz bar, for the appexes and `dikiz-render`), `AppIconArt` (the app icon's drawing; the app's asset catalog parts stay in DikizHost), `CardView`, `MonospacedTextView`, `ThumbnailCanvas`, `Theme`, `Offscreen`, `WebPage` (blocked WKWebView), `SourcePicture` and `EmbeddedPictures` (picture limits), `Golden`, `PreviewInput`; its own strings (the bar) in `Resources/l10n` |
| AppexSupport | shared | base classes for every appex |
| CatalogTool + `gen-catalog` | shared | validates catalogs, writes Swift tables and Info.plists |
| `qlthumbs`, `qlpreviews`, `dikiz-render` | shared | e2e thumbnail and preview CLIs against the registered build; headless preview/thumbnail renderer |
| TextCore, Highlight | code | decoding (UTF-8 → CP1254 → CP1252 → MacRoman, BOM, NUL = binary), SwiftHighlight 1.0.0, code view (see Code folding), text thumbnails |
| SecretSniff, PlainKit | plain | secret detection, catch-all preview, plain thumbnails |
| MarkdownCore | markdown | cmark-gfm (swift-cmark 0.9.0), Yams, Markdown/ipynb/MHTML preview, Markdown thumbnail hook |
| ContainerCore | archive | `ZipArchive` (Zip64, stored/DEFLATE), archive preview |
| Print3D, DataKit, PackageKit, MediaKit, DesignKit, EbookKit, DiagramKit, FolderKit | one each | one module per family |

Static linking: each appex links only the products it needs (largest appex ~5 MB, app
~30 MB in Debug). A shared dynamic framework is an option if cold start or size ever demands it.

## Code folding (Highlight)

Blocks close and open as in VS Code: an arrow beside the line number, `{ … }` after a closed line, a click on the
dots or the arrow, Option-click for the blocks inside, "Fold all" / "Unfold all" in the header.

- **Which blocks.** `FoldScanner.style(for:)` says how a language is read: brackets, tags, `[section]`s,
  `\begin … \end`, or indentation (with or without a closing `end`, `fi`, `done`). Brackets and tags come from the
  highlighter's tokens, so those in strings, comments and patterns do not count. A language without an entry folds by
  brackets. `Fixtures/golden/folds.txt` shows every sample file with all its blocks closed; look at its diff after a
  grammar change.
- **What the grammars miss.** The scanner helps where a wrong token would move the end of a block: a tag name at the end
  of its line and tags after text (JSX), here-documents (Ruby, PHP, Perl), the page around `<?php … ?>`, and `#if` /
  `#else` branches that open the same block (C family). A line inside a string never opens or ends a block, whatever
  its first token is. A long line that is shown in pieces counts as one (`CodeDocument.continuesLine`).
- **The mark** is the block's own end (`},`, `</ul>`, `end`, `*/`), read from its last line. Python and YAML blocks have
  none. A line that closes one block and opens the next (`} else {`) stays visible.
- **The text view holds only the lines shown.** `CodeFolding` keeps the whole text and translates offsets; every line
  number elsewhere (`enumerateLines`, tints, swatches, gutter) is the document's. Hiding paragraphs in TextKit instead
  (`NSTextContentManagerDelegate.shouldEnumerate`) was measured and dropped: it goes over the hidden ones again and
  again, 2 to 12 s for "Fold all" in the middle of 1 to 2 MB.
- **Up to 64 KB the text is edited in place, a longer one is set anew.** TextKit estimates the places of lines it has not
  laid out and keeps wrong ones after an edit; lines then end up on top of each other. So the storage is emptied and
  filled again (30 to 280 ms per click in 0.3 to 2 MB; without the emptying it takes seconds). It must stay the same
  storage: after `NSTextContentStorage.textStorage` gets another one, `NSTextLayoutManager` can search for the visible part
  for ever, in 1 of about 130 random sessions of folding and scrolling. `CodeFolding.keep` then puts the clicked line
  back to its place.
- **Copying** gives the file's text, closed blocks included. Hidden values never reach the view or the copy: folding
  works on the masked text.
- **Limits.** Up to 64 KB (`Limits.foldsBeforeFirstScreen`) the blocks are looked for before the first screen, in longer
  files after it (~70 ms per MB). Files over 2 MB, which are coloured while scrolling, have no arrows (over
  8 MB only the first 2 MB are shown, and those have them).

## Chrome kit (RenderKit/Chrome)

Liquid Glass for the preview chrome (design spec "Dikiz Liquid Glass", §3 and §5); macOS 26 is the floor, so there is
no pre-glass fallback. Glass only goes on the control layer: one floating cluster over a canvas, never on headers, cards or the preview root. The
Quick Look panel is glass itself, so headers stay plain content. All custom chrome goes through these types; no other
file calls a glass API (`ChromeTests.testGlassAPIOnlyInTheChromeFolders` checks `glassEffect`, `NSGlassEffect`,
`GlassEffectContainer`, `.buttonStyle(.glass)` and `.glassProminent`, `bezelStyle = .glass`, `tintProminence`,
`Glass.regular|clear|identity`, `backgroundExtensionEffect`, `ConcentricRectangle`, `containerConcentric`,
`ToolbarSpacer` and `sharedBackgroundVisibility` outside `RenderKit/Chrome/` and `DikizHost/Chrome/`; the one
allowed use is `ToolbarSpacer` in `DikizHost/TryFile.swift`, until that toolbar retires with the settings window port).

**Mode.** `ChromeEnvironment.current` gives a `ChromeMode`, in this order:

1. the override: environment variable `DIKIZ_CHROME=glass|solid|painted`, else the App Group default
   `debug.chromeMode` (no setting in the app; offscreen and under XCTest only the variable counts, so a key left on
   the Mac changes neither goldens nor tests; the retired value `material` is ignored);
2. `painted` while `ChromeEnvironment.isOffscreen` (set by `Offscreen.png(of:)` for the call and by `dikiz-render`);
3. otherwise `glass`, also under Reduce Transparency, where the system frosts its own glass. `resolve` still takes
   `reduceTransparency`, so returning `solid` there (should a live check find a frosted cluster unreadable) is one
   line and its test.

`ChromeEnvironment.didChange` is posted when an accessibility display option changes or `isOffscreen` flips. The
`FloatingCluster` rebuilds its surface on it (a mode change swaps glass, solid or painted); the
`PreviewHeader` and the cluster mark their whole subtree for redraw, and the kit's drawn views (`ClusterButton`,
`ClusterPullDown`, `SegmentRail`, `HeaderChipView`, `HeaderBannerView`, `PreviewFooter`) also observe it themselves, so a chip or
rail outside a header follows too. Colours are resolved at draw time, so redrawing is enough for Increase Contrast;
the same views redraw on `viewDidChangeEffectiveAppearance`. The cluster follows the preview's appearance, so a
pinned light or dark theme recolours it. On the SwiftUI side the bridge reads `\.colorSchemeContrast`, so
Increase Contrast updates the window live as well.

| Mode | Cluster surface |
|---|---|
| glass | `NSGlassEffectView`, style `.regular`, no tint, items in `contentView`, `cornerRadius = h/2`; over it `GlassRimView`, the settings window's rim (`GlassRim`, ported from Zembil's `Rim`: light from the top left, 1 pt, 1.5 pt under Increase Contrast, strength 0.7 as Zembil's floating sidebar card), drawn only on a size, appearance or contrast change and never hit |
| solid | `windowBackgroundColor` and the edge (the debug override; the settings window's opaque look is its own) |
| painted | `Painted.drawCluster`: fill, top highlight, edge and shadow (deterministic, used by every golden) |

**Tokens.** `DikizStyle`: colours (`edge`, `fillQuiet`, `fillHover`, `fillPressed`, `groupSeparator`, `textSecondary`,
`footerFill`, `accent`; `chip(_:for:)` and `banner(_:for:)` per `Tone` .neutral/.accent/.info/.warning/.danger; `wash`, `painted`,
`SectionHue`), `Radius`, `Spacing`, `Size`, `Font`, `Motion`. Every colour has an Increase Contrast variant; text on
chips and chrome is at least 4.5:1 (`ChromeTests.testTextOnChromeIsReadable`). The file content palette stays `Theme`.

**Types** (all `@MainActor` AppKit views; strings come from the calling module's L10n, en + tr):

| Type | Use | Key API |
|---|---|---|
| `FloatingCluster` | one floating group over a canvas, bottom-centre, 12 above the edge, 36 high, at most min(w − 24, 560) | `init(label:items:placement:)`, `init(round:)` (36 pt circle, bottom left), `install(over: canvas)` / `install(in: host)`, `items`, `presentation`, `onPresentationChange`, `canvasInset`, `static canvasInset(for:)`, `setShown(_:animated:)` |
| `FloatingCluster.Item` | how an item behaves in narrow previews | `.primary(view)` (always), `.secondary(view)` (full only), `.compactOnly(view)` (compact only), `.separator` |
| `ClusterButton` | borderless symbol and/or text button with hover and pressed fills | `init(symbol:title:label:onPress:)`, `symbol`, `label`, `isSelected`, `isCompact`; or `target`/`action` |
| `ClusterPullDown` | "Plate 2 of 4" + chevron; the system menu | `init(items:selection:label:symbol:title:onSelect:)`, `items`, `selection`, `titleForSelection`, `compactTitleForSelection`, `onSelect`, `choose(_:)` |
| `ClusterSlider` | small system slider, at least 160 wide | `init(value:in:label:preferredWidth:onChange:)`, `value`, `valueDescription`, `onChange`, `slider` |
| `ClusterLabel` | counter text on a cluster ("Layer 42 / 180") | `init(_:reserving:)`, `stringValue` |
| `FloatingChrome` | the bare surface, if a view needs one without the cluster layout | `init(content:shape:role:)`, `mode`, `shape` (.capsule / .rounded(r)) |
| `PreviewFooter` | the Dikiz bar at the bottom of every preview (`PreviewComposition` puts it there): 22 high, plain content on its own opaque ground (`footerFill`) with a hairline (`edge`) on its top edge; the app icon's tile (14 pt, `AppIconArt.drawTile`) and `Brand.displayName` at the left, the facts at the right ("Swift Source · 4 KB": the system's description of the file's type, the kind Finder shows, else "GCODE file"; the size in Finder's decimal units; a folder has none), the first facts cut first and the size kept whole; drawn by itself, one accessibility element ("Previewed by Dikiz, Swift Source, 4 KB", also its tooltip) | `init(for: PreviewInput)`, `init(brand:facts:label:)`, `static facts(for:contentType:)`, `static label(brand:facts:)`, `static height` |
| `PreviewHeader` | the info bar at the top, plain content with a hairline | `init(title:facts:chips:banners:accessories:density:)`, `title`, `facts`, `icon`, `chips: [HeaderChip]`, `banners: [HeaderBanner]`, `accessories: [NSView]`, `detail`, `showsHairline`, `height(forWidth:)`, `titleField`, `factsField`; density `.regular` (≥ 30) / `.compact` (24) |
| `HeaderChip` / `HeaderBanner` | chip (capsule, 18 high) and banner (radius 8) values | `HeaderChip(text, tone:, toolTip:)`, `HeaderBanner(text, tone:)` |
| `HeaderChipView` / `HeaderBannerView` | the same, as views for headers with their own layout (archives) | `init(_:)`, banner `height(forWidth:)` |
| `InlineControl` | one small button in a header (glass bezel; push in the solid mode) | `init(title:label:role:onPress:)` |
| `HeaderSwitch` | mini `NSSwitch` with its text | `init(title:isOn:onChange:)`, `isOn`, `title`, `toggle()`, `control` |
| `SegmentRail` | in-flow tabs: quiet track; the chosen tab is the settings window's lens live (`GlassRim.drawLens`: white glaze 0.17 dark / 0.85 light, rim, soft shadow, grey edge in light, label in the label colour) and an accent capsule in the solid and painted modes (goldens unchanged); hand-drawn, overflow pull-down | `init(titles:selection:label:onSelect:)`, `selection`, `choose(_:)`, `static height` |
| `CardView` | centred message/info card, max 420 wide, symbol per kind | `init(title:subtitle:rows:kind:)`, kind `.info` / `.unsupported` / `.error` / `.withheld` |

**Per family** (spec §5.2 and §5.3):

| View | Use |
|---|---|
| Print3D 3MF plates | `FloatingCluster(label: "Plate controls", items: [.primary(ClusterPullDown(...))])` over the model canvas |
| G-code layers | `[.secondary(ClusterLabel("Layer 42 / 180", reserving: "Layer 999 / 999")), .primary(ClusterSlider(...))]`; drop the strip, bottom inset `cluster.canvasInset` |
| EXR | `[.secondary(layer pull-down), .separator, .primary(exposure slider), .secondary(ClusterLabel("+1.5 EV", reserving: "+8.0 EV"))]` (+ an "Auto" `ClusterButton` as `.secondary`) |
| MIDI, Lottie play | `FloatingCluster(round: ClusterButton(symbol: "play.fill", label: …))`; on toggle set `symbol` to `pause.fill` and `label` |
| Comic reader | `[.primary(prev), .secondary(ClusterLabel("3 / 24")), .primary(next), .separator, .secondary(grid)]` with `chevron.left`, `chevron.right`, `square.grid.2x2` |
| Diagram pages | ≤ 4: one `.secondary(ClusterButton(title:))` per page with `isSelected`, plus `.compactOnly(ClusterPullDown)`; more: `.primary(ClusterPullDown)` "Page 2 of 7" with `compactTitleForSelection` "2 / 7"; title and info in a `PreviewHeader` |
| Code | `PreviewHeader(title:chips:)` (emphasis chip = `.accent`), Show/Hide values = `InlineControl` in `accessories` |
| Plain / hex | `PreviewHeader(facts: status, density: .compact)`; keep the identifier on `factsField` |
| Data | `PreviewHeader(title:facts:banners:)` + `detail` for the language chips; `SegmentRail` for sheets and views |
| Folder | `PreviewHeader` with `icon`, totals in `facts`, `HeaderSwitch` "Show hidden files (n)" in `accessories` |
| Archive | keep FlowStack; `HeaderBannerView` (lay it out with `height(forWidth:)`) for Bands, `HeaderSwitch` for macOS metadata |
| Cards | `CardView(..., kind: .error / .unsupported / .withheld)` where the message says so |

**The Dikiz bar** (macOS gives an extension no word in the Quick Look panel's own title, so the preview itself says
that Dikiz drew it). `PreviewComposition` lays out the content and the bar with frames:
the content gets the bounds minus 22 pt, the bar is pinned to the bottom, and every module's floating cluster lives in
its content view, so it stays 12 pt above the bar. The bar shows only when `SharedSettings.showPreviewFooter` is on
(Settings → General, "Show the Dikiz bar under previews" in the Quick Look group under the System Settings button,
on by default; a settings dictionary without the key reads as on) and the preview is at least `PreviewComposition.minimumWidth` (420, the kit's narrow line,
`FloatingCluster.compactBelow`: Finder's column and gallery preview panes and Get Info are narrower) by
`minimumHeight` (222: `FloatingCluster.minimumHeight` plus the bar, so the bar never costs a cluster its place). Each
resize decides again. Thumbnails have no bar. The bar's words (VoiceOver's label, "GCODE file") are RenderKit's own
table, in the twenty languages. The kind is the system's own word, so it reads as Finder's Kind column does: for the
types the app imports (`Catalog/*.yaml` `imports`, `UTImportedTypeDeclarations` in `App/Info.plist`) the system has
only their English `description` ("GDScript source"), and both Finder and the bar show it in every interface language
until those descriptions get `InfoPlist.strings` of their own (not done for 1.0.0). The app's Try a File builds the same
composition (`TryFileModel`), with the bar's switch and the pinned theme from General.

Example (a canvas-filling view):

```swift
final class LayerView: NSView {
    private let canvas = PictureView()              // your canvas
    private let count = ClusterLabel("", reserving: "Layer 999 / 999")
    private lazy var slider = ClusterSlider(value: 1, in: 1...Double(layers), label: L10n.t("Layer")) { [weak self] v in
        self?.show(layer: Int(v))
    }
    private lazy var cluster = FloatingCluster(label: L10n.t("Layer controls"), items: [.secondary(count), .primary(slider)])

    func build() {
        addSubview(canvas)
        cluster.install(over: canvas)                 // above the canvas, follows its frame
        cluster.onPresentationChange = { [weak self] _ in self?.needsLayout = true }
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds                         // the canvas runs to the bottom edge
        canvas.fitInsets.bottom = FloatingCluster.canvasInset(for: bounds.size)  // the fitted picture stays clear of it
    }
}
```

Rules: one cluster per view, none over scrolling text or tables (a view switcher next to scrolling text goes into the
header as a `SegmentRail`, as Graphviz does); never toggle it during open (it is there from the first frame);
`.compactOnly` takes a factory so the narrow-only control is built the first time it is shown; every icon-only control gets a `label` (tooltip and VoiceOver name), and the cluster a group `label`
("Plate controls"). Goldens render the painted mode, so a family's golden shows its cluster.

### Settings window chrome (DikizHost/Chrome)

**The settings window (Zembil port, `Chrome/Window` and `Chrome/Kit`).** From build 7 Dikiz's one window is
Zembil's settings window, ported (Apache 2.0, `NOTICE`). `SettingsWindowController` makes a
`SettingsWindow` (an `NSWindow` subclass: transparent title bar, hidden title, an empty unified toolbar for the 52 pt
strip, not opaque, clear background) whose content view is a behind-window `NSVisualEffectView` with
`SettingsWindowView` inside. The view hosts `SettingsWindowRoot` (SwiftUI): a fixed 214 pt sidebar card (glass, the
traffic lights inside it, five rows with coloured tiles and an accent lens that glides to the choice) and the pane
(title, subtitle, a centred column of at most 780 pt for General, Families and About, the full pane for Try a File
and Diagnostics). The wash is the house palette (`Look`: `#1D1D1D` at 84 % dark, `#F9F9F9` at 86 % light, 95 % under
Increase Contrast, opaque under Reduce Transparency) with a sheen over the top. Panes are built only from the kit:
`GlassToggle`, `GlassSlider`/`StackedSliderRow`, `LensSegments`, `GlassButton` (one `prominent` per pane),
`DisclosureCapsule`, `GlassSearchField`, `TagCapsule`, `BusyMark`, `ValueField` (and `GlassPopUp`, kept for the
language choice); all of them input through `PointerSurface` (AppKit: pointer,
keyboard, VoiceOver) and draw in SwiftUI. Keys: ⌘1–5, ⌘W, ⌘M, ⌘, and ⌘F in the view; Esc never closes the window
(`escapeCloses`). The window opens at 820 × 600, stops at 660 × 460, has no maximum and remembers its frame and the
user's chosen section in the app's own defaults (`settingsWindow.frame`, `settingsWindow.section`). The kit calls
`glassEffect` and `GlassEffectContainer` directly, as Zembil does (macOS 26 floor, no `#available`). Tests:
`Tests/DikizHostTests/Window/` (ported Zembil tests in en, tr and a pseudo language 40 % longer, plus Dikiz's own).
`dikiz-host-tool shot <section>` draws the real window offscreen at 2x (system blue accent, so pictures match on
every Mac); `--desktop` composes it over a made-up desktop (`WindowShot`). `dikiz-host-tool live` shows it on screen
for at most 60 s: the main session's live check only (`--system` follows the Mac's own appearance and accessibility
settings instead of forcing a look).

**Legacy root (retired).** The SwiftUI scene root of builds 1–6 (`DikizRootView` in a `NavigationSplitView`,
`WindowBackdrop`/`WindowGround` with its KVO guard against the scene bridge, `PaneChrome` rows, `SidebarStepInset`,
the `ChromeBridge` helpers, `HostWindowTests`, `ChromeBridgeTests`) was deleted in step R (review round 1,
2026-12-20). Each of its tests has a twin in the new
window's tests.

**Wash numbers** (RenderKit `DikizStyle.wash` and `DikizStyle.pane`, which `Look` takes its warning colour from). Wash: grey 0.115 (`#1D1D1D`) at 84 % in dark, grey 0.975 at 82 % in light, 95 % with no
sheen under Increase Contrast, opaque under Reduce Transparency. Sheen: white 5 % dark, 28 % light, over the top
35 %. Spec §4.1 asks for body text at 7:1 over a pure white and a pure black desktop. Computed worst case (the blur
counted as no help, the material's own tint left out, no sheen and the sheen where content starts, 52 pt in a
560 pt window), the spec's 80 % dark wash gives 6.88:1 (6.26:1 with the sheen), so dark is 84 %, the least on a
0.01 step that keeps 7:1 (`ChromeTests.testWashIsTheLeastThatKeepsSevenToOne`); light keeps 7:1 from 70 % and
stays at the spec's 82 %. Worst case over every pane ground (wash, slot, box, the glass button's fill),
`ChromeTests.testWashKeepsBodyTextAtSevenToOne`:

| Text | floor | dark | light | dark + IC | light + IC |
|---|---|---|---|---|---|
| body (`labelColor`) | 7 | 7.09 | 9.20 | 10.89 | 11.83 |
| glass button label | 7 | 9.34 | 13.55 | 9.66 | 13.78 |
| secondary (`PaneTokens.secondaryText`) | 4.5 (7 under IC) | 4.95 | 4.65 | 10.89 | 11.83 |
| warning (`PaneTokens.warningText`) | 4.5 (7 under IC) | 4.75 | 4.68 | 7.35 | 7.28 |

Secondary and warning colours are derived, not picked: secondary is the label colour at the least alpha (5 %
steps from 40 %) that keeps 4.5:1 over every ground (dark 65 %, light 60 %; the label itself under Increase
Contrast); warning is the system orange mixed toward white (dark, 20 %) or black (light, 55 %) in 5 % steps
until it keeps 4.5:1 with a 0.1 margin (7:1 under Increase Contrast). The system's `secondaryLabelColor` and
`systemOrange` fall under 4.5:1 on the wash; the settings window's own tiers and tones are `Look`'s.

## Build and registration

- `project.yml` (XcodeGen 2.49.1) includes `App/target.yml` and one `Extensions/<T>/target.yml`
  per extension; `Config/Base.xcconfig` holds `DIKIZ_DISPLAY_NAME`, signing and versions.
- Version: `MARKETING_VERSION` 1.1.1; `CURRENT_PROJECT_VERSION` is the UTC minute `YYYYMMDDHHMM` in a
  release (`scripts/release/build-number.sh`, passed on xcodebuild's command line) and a small number in
  `Config/Base.xcconfig` for local builds, so Sparkle always offers a release to a local build (docs/updates.md).
- `Packages/DikizKit/Package.resolved` is SwiftPM's (originHash `9ab91536…`, DikizKit's five pins): `swift build`,
  `swift test` and a fresh `swift package resolve` leave it as it is. xcodebuild resolves the Xcode project's whole
  graph and writes it into the same file: Sparkle's pin added and that graph's hash (`3dedbd43…`, byte for byte the
  same on two builds). Committed, SwiftPM would drop the Sparkle pin again and write `4293d718…` (measured with a
  fresh scratch path), so the two tools would take turns dirtying the tree. `scripts/keep-package-resolved.py`, run by
  `scripts/build.sh` and `scripts/release/build-app.sh` after xcodebuild, puts the committed file back when only the
  hash and the project's own packages (project.yml `packages:` with a `url:`) changed, and says so; a moved pin of
  DikizKit's own stays for review. A build leaves the tree clean, which `release.sh` requires for a real release.
  Sparkle's own pin is `exactVersion: 2.11.0` in project.yml.
- Swift: tools 6.2 (needed for `.macOS(.v26)`), **Swift 5 language mode** for our code (no
  strict-concurrency friction); dependencies keep their own mode.
- **macOS 26 and Apple silicon only**: `MACOSX_DEPLOYMENT_TARGET = 26.0` and
  `ARCHS = arm64` in `Config/Base.xcconfig`, `deploymentTarget` 26.0 in `project.yml`, `.macOS(.v26)` in
  `Package.swift`; the Info.plists take `LSMinimumSystemVersion` from `$(MACOSX_DEPLOYMENT_TARGET)`. SwiftPM links
  the tools and test bundles with build version 26.0, so `dikiz-host-tool` pictures have the macOS 26 layout
  without any relinking.
- `scripts/build.sh` = gen-catalog → xcodegen → xcodebuild → re-embed stale appexes (rebuild
  once if an embedded copy differs from its fresh product) → **undo xcodebuild's automatic
  LaunchServices registration** → copy to `build/out.noindex/Dikiz.app` → signature and
  entitlement gate → platform gate (`lipo -archs` is exactly `arm64` for the app and every
  appex, `LSMinimumSystemVersion` is 26.0 in every Info.plist, `vtool -show-build` minos 26.0
  for the app and every appex binary).
- Release (CI, signing, notarization, DMG, Sparkle appcast, Homebrew cask): `scripts/release/`, `.github/workflows/`,
  `packaging/`; the book is `docs/ci.md`, the first release's list `docs/release-checklist.md`.
- `scripts/register.sh` / `unregister.sh`: lsregister + pluginkit + qlmanage resets (register also restarts the
  thumbnail agent, see below); only one registered copy at a time (on the development Mac that is
  `build/out.noindex/Dikiz.app`).
- Logging: subsystem `works.halil.dikiz`, category = family; `DIKIZ-HANDLED`,
  `DIKIZ-RESULT` markers are public, paths are hashed/private.

## Integration

One appex per identifier; `scripts/gen-catalog` fails on a clash between appexes. Where two extensions
claimed or could show the same file, the more specific reader won:

| Files | Owner | Why |
|---|---|---|
| man pages, Atom, OPML, RSS | `markdown.yaml` | rendered, not shown as source |
| LaTeX, BibTeX | `code.yaml` | source with an outline |
| SolidWorks, FreeCAD, DXF, HP-GL | `print3d.yaml` | has the readers; DesignKit's FreeCAD reader is gone |
| CBZ, CBR, CB7, CBT | `archive.yaml` | one grid and reader for all four; EbookKit's CBZ view is gone |
| `.zshrc`, `Jenkinsfile`, `Gemfile`, ... by name | `code.yaml` | a language is known. Their type is `public.data`, so Quick Look still asks PlainPreview, which colours them through `Highlight` |
| Lottie `.json` | CodePreview | asks `LottieSupport.previewIfAnimation` first, then shows JSON |
| WireGuard `.conf` | CodePreview | `VPNConfig` hides the keys |

Thumbnails are dispatched by catalog family in `TextThumbnail` (markdown, data, else code) and
`MediaThumbnail` (design, ebook, package, archive, data, diagram, else media).
`DikizHost.RenderRouter` mirrors both for the app's "try a file" window and for `dikiz-render`: change
the two together. A `data` file never falls back to a text thumbnail, because that shows the columns
its own drawing masks.

Shared since the merge:

- `SecretSniff.EnvMasking` is the only env masker (there were three), so a `.env` looks the same in
  CodePreview, PlainPreview, thumbnails and archives. Archives use its strict rules for `.envrc` too.
- `SecretSniff.TextMasking` is the one entry for masking text. `ConfigMasking` says which keys and values are secrets;
  `StructuredScanner` finds them in YAML, JSON (also JSON5 and JSON Lines), TOML and INI by walking the structure, so a
  rule holds in every style, nested object, list and document. `LineBreaks` gives the masks LF text and puts the breaks
  of the file back. A new rule belongs there and gets its forms in `MaskingFormsTests` (each runs with LF, CRLF and CR).
- `References` decides whether a value only names one kept elsewhere (`${NAME}`, `{{ .Values.x }}`): that stays readable, a
  default written in it or text next to it is a value. `TurkishNames` lets the scanners read names with Turkish letters.
- `RenderKit.WebPage` compiles its block list (one rule per scheme; the old pattern never compiled)
  and is the only copy. The SVG view refuses to draw when the list is missing; Markdown, MHTML and
  WebM pages then still have their CSP (`default-src 'none'`).
- `RenderKit.MonospacedTextView` starts its text at a fixed origin, so long files do not block the main
  thread, and has `wrapLines()`.
- `DikizPreviewController` applies the theme setting to every preview.

### Who draws a type (macOS 27.3, measured with the registered build)

`DikizHost.QuickLookPredictor` implements these rules; Apple's lists are in `DikizHost/AppleQuickLookLists.swift`
(read from macOS 27.3; re-check after an OS update with `python3 -I scripts/apple-ql-lists.py --check`, read-only).

**Previews**, first rule that applies:

1. **Internally claimed** (`+[QLUTIManager internallyClaimedTypes]`, exact type): Quick Look's own viewer, no
   extension is asked: `public.plain-text` (`.txt`, README, LICENSE), CSV, SVG, RTF, HTML, PDF, images, Office,
   iWork, vCard, ics. Subtypes are not on it (`.log`, `.tsv`, `.patch` reach Dikiz). The audio/video entries are
   not absolute (`.ogg`, `.flac`, TypeScript `.ts` reached Dikiz), so the predictor applies the normal rules to them.
2. **External preferred** (json, xml, plist, markdown, ai, flac): another app's exact claim wins.
3. **Apple's exact claim** wins a tie: `.odt` (Apple's built-in text generator, not an extension) and STL/OBJ/PLY
   (`com.apple.HydraQLPreviewExtension`).
4. **Other apps' exact claims**; two different apps are a tie.
5. **Apple's claim on a supertype.** Another app's claim on a supertype (`public.source-code`, `public.script`) is
   never used: every subtype has to be listed (`.pas`, `.csh` stay Apple's otherwise).

**3D takeover.** `pluginkit -e ignore -i com.apple.HydraQLPreviewExtension` (per user) moves STL/OBJ/PLY previews
to Print3DPreview; `.usda`/`.usdc` then go to Apple's SceneKit viewer, `.usdz` stays with RealityKit, MaterialX and
Alembic were not measured. The app's General pane has the switch "Preview STL, OBJ and PLY files with Dikiz"
(`HydraTakeover`, `QuickLookMaintenance`). It is **on by default** (`HydraTakeover.enabledByDefault` is true, in line
with claiming every type Dikiz shows better): while the user has not chosen, every launch applies it under
the rules below, and General shows "Dikiz did this when it started: the switch is on by default." under the switch after it does. Rules:

- Dikiz ignores Hydra only while Print3DPreview is listed by pluginkit and not turned off (at launch it waits for
  pluginkit as the refresh does); otherwise Hydra stays on and the pane says why. If Print3DPreview later goes
  missing or is turned off, Dikiz gives the previews back to Apple and takes them again once it is on.
- At launch Dikiz only gives back what it took itself (the app default `HydraTakeover.appliedByDikiz` is set only
  when Hydra was on before Dikiz ignored it).
- If Hydra is on again after Dikiz had ignored it (someone ran `pluginkit -e default`, or a macOS update reset
  it), Dikiz does not override that: it turns its switch off and says so.
- Switching it off in General always runs `pluginkit -e default`, whoever ignored Hydra (also an election made by
  hand before Dikiz first started, which the launch check leaves alone because Dikiz did not make it).
- Undo: switch it off in General. Without the app: `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.
  The election outlives the app, so switch it off before deleting Dikiz (README, "Uninstall");
  `scripts/unregister.sh` gives the previews back too.

**Thumbnails**: the same order, plus:

- `com.apple.quicklook.ThumbnailsAgent` remembers per type which provider it picked while the process lives.
  `qlmanage -r` and `-r cache` do not reset that and the agent ignores SIGTERM; `killall -9` does (launchd starts
  it on the next request). After that 63 of 77 thumbnails Apple had drawn came to Dikiz. The app runs
  `killall -9 com.apple.quicklook.ThumbnailsAgent` + `qlmanage -r cache` on the first launch of each version (after
  pluginkit lists our thumbnail extension; after two failed attempts for a version it stops trying on launch,
  because each run clears the whole cache) and from the "Refresh Quick Look" button (`QuickLookRefresh`);
  `scripts/register.sh` does the same. The predictor answers for a fresh agent.
- Apple keeps: plain text, CSV, SVG, `.odt` (ExtensionKit extensions on `com.apple.quicklook.thumbnail.secure`,
  not in pluginkit, cannot be turned off) and STL/OBJ/PLY (Hydra). The agent ignores pluginkit elections for
  Apple's extensions, so the 3D takeover does not move thumbnails.
- Files whose type is `public.data` (dotfiles, Dockerfile, extensionless) and `dyn.*` types reach no thumbnail
  extension at all.
- The agent refuses a non-Apple thumbnail extension for a type whose filename extensions include one of 49
  (`pem key keys db sqlite dat crt asc kdbx keychain-db …`). The list lives once, in
  `TypeCatalog/ThumbnailAgentRules.swift`: the catalog validator rejects such thumbnail claims and the predictor
  (`AppleQuickLookLists.thirdPartyThumbnailForbiddenExtensions`) reads the same set. This is why
  `works.halil.dikiz.sqlite` / `.db` never got thumbnails; they use `thumbnail_exclude`, and `CatalogGenerator`
  writes no `dyn.*` ids for thumbnails (a `dyn.*` id cut the list in MediaThumbnail). The same rule
  (`ThumbnailAgentRules.thumbnailClaims`) builds the app's catalog fallback (`ClaimTable`), so Try a File and
  Diagnostics without a built bundle see the thumbnail lists the appexes really carry.

**Measuring.** `qlpreviews` and `qlthumbs` count a `DIKIZ-HANDLED` marker for a file only if its `uti=` (or, when a
type is unknown, `ext=`) is the file's (`Core/DikizMarker.swift`; `qlpreviews` takes the first match and the first
RESULT of that appex after it). Markers for other types are ignored (the `ignored` column); a background request
for another file of the SAME type can still be miscounted, because markers do not name the file: close Finder
windows showing that type while measuring. `qlthumbs` copies each file to `work/NNN/<original name>`, so
name-based types (Dockerfile, `.env`) keep their type.

## App behaviour

- `DikizApp` is a SwiftUI `App` whose only scene is an empty `Settings` (the system builds and localises the menus);
  "About Dikiz" and "Settings…" (⌘,) in the app menu and every system callback go to `SettingsWindowLink`
  (`AppDelegate.link`), which owns the models, the window's memory and the window, made at first use. Each way in is a
  door with a fixed section: launch (Try a File when Open With started the app, else the remembered section, else
  General), Dock click (the window as it was), ⌘, (the ring on the sidebar), About (the About section), files from
  Finder, the Dock icon or a drop on the window (Try a File). Only the user's own choice (the sidebar, ⌘1–5) is
  remembered. Files that arrive before the window exists wait in `OpenedFiles` for the launch door. Closing the
  window quits the app; the Dock icon, ⌘-Tab and ⌘Q are the system's. Hydra's election (the 3D switch, a check)
  refreshes Try a File's prediction and rescans Diagnostics through the link.
- Settings live in the App Group (`SharedSettings`); the app's own defaults (`works.halil.dikiz`) only hold
  its upkeep state: last refreshed version and result, the 3D takeover choice.
- `CFBundleDocumentTypes` (in `App/Info.plist`) are all Viewer + `LSHandlerRank` Alternate: Dikiz appears in
  Finder's "Open With" (plain text, CSV, SVG, ODT, STL/OBJ/PLY, JSON, YAML, Markdown, 3MF, G-code, STEP, diagrams,
  archives, databases, EPUB) and accepts drops on its Dock icon. Alternate only ranks Dikiz below every other app
  that opens a type; for a type no other app opens (Dikiz's own imported types such as `.gcode`, `.scad`,
  `.drawio`, `.tfstate`), a double-click most likely opens Dikiz (not checked with a registered build). An opened
  file is shown in Try a File (`OpenedFiles`, `AppDelegate.application(_:open:)`); with several files, the first
  one is shown and the pane says how many were opened.
- The app is Developer ID signed and not sandboxed; a Mac App Store build could not run killall/pluginkit and
  would have to ask the user to log out and back in instead.
- Network: the extensions never reach the network (`RenderKit.WebPage` blocks every remote load; `network.client` is
  there only for WebKit's helper processes). The app contacts the network only to check for updates: Sparkle reads
  `https://dikiz.halil.works/appcast.xml` once a day and fetches an update from GitHub Releases when there is one. No
  file, file name or anything from a file is ever sent, and Sparkle's system profile is off. Debug builds, test runs
  and `--no-updates` make no updater at all (docs/updates.md).
