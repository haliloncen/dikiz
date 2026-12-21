# Screenshots

The site shows pictures of the app in a few places. Until a real picture exists, a placeholder stands in: `public/shots/<id>.placeholder.svg`, a Quick Look window with the shot's id where the picture will be (drawn by `node tools/shot-placeholders.mjs` from the table below).

## Add a real picture

1. Take the screenshot on a Mac at 2x (Retina), in **dark mode**, of the Quick Look window or the area named below. A window shot with its shadow is fine; crop to about 16:10.
2. Save it as WebP, at most **200 KB**, 1600 px wide or a little less (`cwebp -q 82 in.png -o <id>.webp`).
3. Put it in `public/shots/<id>.webp`. A picture with words in a particular language (System Settings, the app's own windows) goes in `public/shots/<lang>/<id>.webp` instead, one per language; a language without its own picture shows the neutral one, and without that the placeholder.
4. `npm run build && npm test`. The picture is drawn at half its pixel size, lazily; the placeholder is no longer used but stays for the next shot of the same kind.

The files the shots show are ordinary example files. Never use a real private key, kubeconfig or `.env` file: the secret shots use fake files written for the purpose.

## How the current pictures were made

`tools/shots/make-shots.sh` renders them with Dikiz's own code, offscreen, never by capturing a screen: it writes invented example files (`make_samples.py`, `make_3mf.py`), draws each preview with `dikiz-render` (the same factory the Quick Look extension calls, with the Dikiz bar under it as in Quick Look), at 2x in dark mode and English, frames it as a window and writes WebP (`compose.py window`). The settings pictures come from `dikiz-host-tool shot <pane> --size 820x600 --dark --lang <lang>`: the real settings window, drawn in a window that is never shown, with in-memory default settings, the system's blue accent, Apple's own extensions in Diagnostics, the made-up `player.gd` in Try a File, and in About the version of `Config/Base.xcconfig` with a build number in the form a release gives it (UTC `YYYYMMDDHHMM`, from `scripts/release/build-number.sh`) and an updater that has not checked yet. The script draws them in every language the app has (`App/Sources/<lang>.lproj`) and keeps the tool's own window strip (`compose.py app`); English is the neutral picture, the others go in `public/shots/<lang>/`. Offscreen, glass and the blur behind the window are not drawn, so the pictures show the window's fills and rims. The Finder picture is a composition of thumbnails drawn by the thumbnail renderers, not a capture of Finder. System Settings cannot be drawn this way (it is Apple's window), so /docs/enable-extensions/ shows no picture of it: a placeholder never goes on a page (a test checks it). A picture taken by hand (the steps above, one per language) comes with its own row in the table below.

Run it again after a change to the settings window or a new app language: `zsh tools/shots/make-shots.sh` (it needs Xcode, and python3 with Pillow and fontTools).

## The shots

| Id | File name in the title bar | Where it appears | What to show |
|---|---|---|---|
| `family-markdown` | `kas-dive-trip.md` | /features/markdown/ | A Markdown note in Quick Look: frontmatter table, a heading, a callout, a wikilink and a table |
| `family-code` | `player.gd` | /features/code/ | A GDScript file with line numbers and colours (dark theme) |
| `family-3d-printing` | `desk-organizer.3mf` | /features/3d-printing/ | A 3MF project: the plate picture, the plate tabs and the filament list |
| `family-archives` | `site-export.zip` | /features/archives/ | A zip archive's tree with folders open, sizes and the summary line |
| `family-data` | `orders.csv` | /features/data/ | A CSV file as a table with a header row |
| `family-media` | `STIXTwoText.woff2` | /features/media/ | A WOFF2 font showing its letters (STIX Two Text, SIL Open Font License, from macOS) |
| `family-books` | `the-time-machine.epub` | /features/books/ | An EPUB (a public-domain book) with its cover |
| `family-diagrams` | `architecture.drawio` | /features/diagrams/ | A draw.io diagram with a few boxes and arrows |
| `family-text` | `Projects` | /features/text/ | A folder preview: its files, sizes, dates and the total |
| `finder-thumbnails` | `Finder` | /docs/thumbnails/ | A Finder window in icon view with Dikiz thumbnails of .md, .yaml, .toml, .gcode, .3mf, .go, .tscn and .tf files (macOS often keeps drawing .md and .py itself; /docs/thumbnails/ says so) |
| `settings-general` | `General` | /docs/settings/ | The settings window on General: appearance, privacy, thumbnails, the System Settings button, the Dikiz bar's switch, Refresh Quick Look and the 3D switch (one per language the app has) |
| `settings-families` | `Families` | /docs/settings/ | The settings window on Families: Turn All On and Off, a switch per family with its tags and extensions (one per language) |
| `settings-try-file` | `Try a File` | /docs/settings/ | The settings window on Try a File with the made-up `player.gd`: the preview, the thumbnails and the timings (one per language) |
| `settings-diagnostics` | `Diagnostics` | /docs/settings/ | The settings window on Diagnostics: the search field, the summary and the first results, with Apple's extensions only (one per language) |
| `settings-about` | `About` | /docs/settings/ | The settings window on About: the version, the Updates group (automatic checks, Check Now) and the third-party software (one per language) |
