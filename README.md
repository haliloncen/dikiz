# Dikiz

Quick Look previews and Finder thumbnails for the files macOS shows badly or not at all. Select a Markdown note, a
G-code toolpath, a zip, a `.env` file or a Godot scene in Finder, press <kbd>Space</kbd>, and see what is inside: rendered,
coloured and searchable, with secrets hidden. Free and open source, for Macs with Apple silicon.

Website and docs: [dikiz.halil.works](https://dikiz.halil.works)

![A Markdown note in Quick Look: headings, a table and a Mermaid diagram, drawn by Dikiz](docs/images/preview-markdown.webp)

[![Dikiz in Finder: a file is selected, Space opens Quick Look, and the down arrow steps through a draw.io diagram, a Jupyter notebook, a web font, an Excalidraw sketch, a zip, an OpenRaster image and an OpenEXR image with the panel open](docs/images/demo.gif)](https://youtu.be/xcP4PvdGHzY)

*Select a file, press <kbd>Space</kbd>, and step through the folder with the arrow keys. The one-minute film:
[youtu.be/xcP4PvdGHzY](https://youtu.be/xcP4PvdGHzY).*

![A G-code toolpath, layer by layer, with the print's layer height, layer count and size](docs/images/preview-gcode.webp)

| | |
|---|---|
| ![Swift code with syntax colours and line numbers, in dark mode](docs/images/preview-code-dark.webp) | ![A .env file whose values are hidden until you choose Show values](docs/images/preview-env.webp) |
| ![The files and folders inside a zip archive, with sizes and compression ratios](docs/images/preview-zip.webp) | ![Finder thumbnails drawn by Dikiz: a Markdown note, Swift code, a .env file with hidden values and a G-code cup](docs/images/thumbnails.webp) |

*The pictures are drawn from made-up files by `scripts/readme-images.sh`, with the same code the extensions run. The
animation is a screen recording of Finder and Quick Look with a made-up folder, cut from the film's footage.*

## What it previews

Hundreds of file extensions in twelve families, each family an extension you can turn on or off:

| Family | For example |
|---|---|
| **Markdown and documents** | Markdown with tables, maths and Mermaid diagrams, MDX, R Markdown, Quarto, Jupyter notebooks, web archives, man pages, RSS and OPML |
| **Code and config** | JavaScript, TypeScript, Python, Swift, C and C++, Go, Rust, Kotlin, GDScript and Godot scenes, Terraform, YAML, TOML, JSON, lock files, logs, diffs, `.env` files; blocks fold as in an editor |
| **3D printing and CAD** | 3MF plates, G-code and binary G-code with a layer slider, STL, OBJ, PLY, glTF, STEP, OpenSCAD, DXF |
| **Archives** | zip, tar and its compressed forms, 7-Zip, RAR, comic book archives: the contents without unpacking them |
| **Apps and packages** | installer packages, disk images, iOS and Android apps, Xcode archives and projects, Mach-O binaries, WebAssembly, Wallet passes |
| **Data** | property lists and entitlements, TSV, localisation files, SQLite databases, HAR, torrents, configuration profiles |
| **Media** | subtitles, OpenEXR, QOI, APNG, PSB, EPS, web fonts, FLAC, Ogg, MIDI, tracker modules, MKV, WebM, AVI and more |
| **Design** | Sketch, Krita, Procreate, Aseprite, XMind, Adobe XD and others: their embedded previews and facts |
| **Ebooks** | EPUB, MOBI, AZW3, FB2 and OpenDocument |
| **Diagrams** | draw.io, Excalidraw, Graphviz, Lottie and Rive animations, SVGZ |
| **Folders** | what a folder holds, at a glance |
| **Plain text** | dotfiles, files without an extension (Justfile, Brewfile, Procfile), text in odd encodings, unknown binaries |

Finder thumbnails come for text, code, Markdown, 3D prints, media, apps and packages. The full list, with every
extension: [Supported file types](https://dikiz.halil.works/docs/file-types/).

Dikiz leaves alone what macOS already shows well: images, PDF, HTML, Office and iWork documents, common audio and
video. For a few types macOS keeps its own preview however an extension asks (plain text, CSV, SVG, RTF, `.odt`; STL, OBJ
and PLY on a tie); see [Who previews what](#who-previews-what).

## Install

Dikiz needs a Mac with Apple silicon and **macOS 26 (Tahoe) or later**.

**Homebrew.**

```sh
brew install --cask haliloncen/tap/dikiz
```

**Disk image.** Download `Dikiz-<version>.dmg` from the
[latest release](https://github.com/haliloncen/dikiz/releases/latest), open it and drag Dikiz onto Applications. The
app is signed with a Developer ID and notarized by Apple.

Then open Dikiz once and turn its extensions on: **System Settings → General → Login Items & Extensions →
Extensions → Quick Look** (the app's **Open Login Items & Extensions** button takes you there). Select a file in Finder
and press <kbd>Space</kbd>. More: [Install](https://dikiz.halil.works/docs/install/) and
[Turn on the extensions](https://dikiz.halil.works/docs/enable-extensions/).

## Privacy

Nothing you preview leaves your Mac. The extensions run in Apple's sandbox, read files without changing them, never run a
file's code or scripts, and load nothing from the network; the three that draw with WebKit (Markdown, diagrams, media)
carry the network permission only because WebKit needs it to start, and block every request. Private keys and
credential files are never shown, and values in `.env` files, passwords and tokens are masked.

The app itself goes online for one thing only: to check for updates. It asks `dikiz.halil.works/appcast.xml` for the
list of versions and downloads an update from this repository's releases when there is one; it never sends a file, a
file name or anything read from a file, and Sparkle's system profile stays off, so a check carries only Sparkle's user
agent with the app's name and version. There are no analytics, no telemetry and no account. More: [Privacy and security](https://dikiz.halil.works/docs/privacy-security/).

## Updates

Dikiz checks for new versions with [Sparkle](https://sparkle-project.org): the list of versions comes from
`dikiz.halil.works/appcast.xml`, the update itself from this repository's releases, and every update is signed and
checked before it is installed. You can check by hand or turn automatic checks off in Settings → About. Installed
with Homebrew, Dikiz still updates itself, so `brew upgrade` leaves it alone unless you add `--greedy`.

![The About pane of Dikiz's settings: the version, the Updates group with automatic checks and Check Now, and the third-party software](docs/images/settings-about.webp)

## Settings

![The Families pane of Dikiz's settings, in dark mode: a switch for each family with its file types](docs/images/settings-families.webp)

- **General**: the theme of the previews, the code font size, line numbers, `.env` masking, thumbnails for plain text,
  and **Quick Look**: "Show the Dikiz bar under previews" (on by default) keeps a thin line with Dikiz's icon, the file's
  kind and its size under each preview, so you can tell that Dikiz drew it; "Refresh Quick Look" restarts Finder's
  thumbnail agent and clears its cache (Dikiz does this once after each install or update), and "Preview STL, OBJ and
  PLY files with Dikiz" (on by default) turns off Apple's own 3D preview for your user account so that Dikiz's takes
  over; switching it off gives Apple's back.
- **Families**: a switch for each family of files.
- **Try a File**: drop a file, or open it with Finder's "Open With → Dikiz", and see its preview and thumbnail with the
  timings, without Quick Look.
- **Diagnostics**: which extension Quick Look will use for a file type on this Mac, and why.
- **About**: the version, the licence, **Updates** (automatic checks on or off, Check Now) and the notices of every
  third-party component.

![Try a File: a G-code file's preview and its thumbnails at three sizes, with the time each took](docs/images/settings-try-a-file.webp)

## Who previews what

Quick Look keeps some types for Apple whatever an extension claims: plain text (`.txt`, README), CSV, SVG, HTML, RTF,
PDF, images, Office and iWork; Apple also wins `.odt` and STL, OBJ and PLY on an exact tie. Other apps' claims on a
parent type (`public.source-code`) are never used, so Dikiz lists exact types. The thumbnail agent remembers the
provider it chose for a type until it restarts. The app's Diagnostics pane predicts the answer for any type on your
Mac; the details are in [docs/architecture.md](docs/architecture.md), "Who draws a type".

## Uninstall

1. "Preview STL, OBJ and PLY files with Dikiz" is on by default: switch it off in Settings → General **before** you
   delete Dikiz. macOS keeps that per-user setting after the app is gone, and STL, OBJ and PLY files would have no
   preview. Already deleted? Run `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.
2. Quit Dikiz and move it to the Trash, or run `brew uninstall --cask dikiz` (`--zap` also removes its settings and
   gives Apple's 3D preview back, as the command above does).
3. Finder redraws the thumbnails Dikiz drew after you log out and back in; `qlmanage -r` and `qlmanage -r cache` do it
   at once.

More: [Uninstall](https://dikiz.halil.works/docs/uninstall/).

## Building from source

You need Xcode 27 (the macOS 26 SDK or later, Swift 6.4) on an Apple silicon Mac with macOS 26, and XcodeGen 2.49 to
build the app.

```sh
git clone https://github.com/haliloncen/dikiz.git
cd dikiz
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # your Xcode 27
scripts/gen-catalog                                                # type tables from Catalog/*.yaml
(cd Packages/DikizKit && swift build --build-tests && swift test --skip-build)   # every test, headless
scripts/e2e-preview.sh render README.md out.png                    # one preview, nothing installed
scripts/build.sh Debug                                             # build/out.noindex/Dikiz.app
```

`scripts/build.sh` signs with a Developer ID Application certificate; for a build of your own, set your team, bundle
identifiers and App Group (see [TRADEMARKS.md](TRADEMARKS.md)). "Dikiz" is one constant
(`Packages/DikizKit/Sources/Core/Brand.swift`) and one build setting (`DIKIZ_DISPLAY_NAME` in `Config/Base.xcconfig`);
Dikiz's own bundle ids are `works.halil.dikiz[.<family>.<kind>]` and its App Group `3XSUL2TZW6.works.halil.dikiz`. The
layout:

| Path | What |
|---|---|
| `project.yml` | XcodeGen root: the app and one target per extension |
| `App/` | the settings app (SwiftUI) |
| `Extensions/<Target>/` | one Quick Look extension each: a thin principal class, its Info.plist template and entitlements |
| `Packages/DikizKit/` | the Swift package with every shared module; all logic and tests live here |
| `Catalog/<family>.yaml` | the file types of each family; `scripts/gen-catalog` turns them into the extensions' type lists and Swift tables |
| `scripts/` | build, register, render and check scripts |
| `site/` | the website ([site/README.md](site/README.md)) |
| `docs/` | [architecture](docs/architecture.md), [publication](docs/publication.md) |

Contributions: [CONTRIBUTING.md](CONTRIBUTING.md). Security reports: [SECURITY.md](SECURITY.md).

## Licence and trademarks

The source code is licensed under the [Apache License 2.0](LICENSE). The settings window's controls and a few other
files are ported from [Zembil](https://github.com/haliloncen/zembil), under the same licence; [NOTICE](NOTICE) lists
them, and every third-party component with its licence.

The name "Dikiz", the app icon and the artwork are **not** covered by the licence; the code that draws the icon is. A
fork or a redistributed build must use its own name, icon, bundle identifier and update key: see
[TRADEMARKS.md](TRADEMARKS.md).

## Credits

- [Zembil](https://github.com/haliloncen/zembil), the drop-down terminal by the same author: Dikiz's settings window,
  its glass controls and the release pipeline come from it.
- [swift-cmark](https://github.com/swiftlang/swift-cmark), [SwiftHighlight](https://github.com/CreatureSurvive/SwiftHighlight),
  [Yams](https://github.com/jpsim/Yams), [zstd](https://github.com/facebook/zstd),
  [Lottie](https://github.com/airbnb/lottie-ios), [OpenEXR](https://openexr.com),
  [libarchive](https://www.libarchive.org), [KaTeX](https://katex.org), [Mermaid](https://mermaid.js.org) and
  [Sparkle](https://sparkle-project.org). Their licences: [NOTICE](NOTICE).

Made by [Halil Öncen](https://halil.works).
