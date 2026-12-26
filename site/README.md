# Dikiz website

This folder builds the website of Dikiz, the Mac app that adds Quick Look previews, at **https://dikiz.halil.works**. [Astro](https://astro.build) turns it into plain files: a homepage, one page for each file family, a handbook (the docs), the changelog and an about page, each in 20 languages. The pages load no web fonts and set no cookies. They count no visitors and fetch nothing from another server; the one exception is the film on the homepage, which loads from YouTube's no-cookie host only after a click on Play. The few things that move are CSS and a small amount of TypeScript. They pause when they are off screen, and they keep still for a visitor who asks for less motion.

The name, the address, the version and the download live in one place, `src/config.mjs`; see "Publishing" and "Renaming".

## Running it locally

You need Node 22.12 or newer.

```sh
cd site
npm ci
npm run dev        # serves the site at http://localhost:4331 and reloads it as you edit
```

`npm run build` puts the finished site in `dist/`. It then prints, for each kind of page, the average weight of its HTML, CSS and scripts, raw and gzipped, along with the heaviest page of that kind. A page that needs more than 64 kB gzipped gets a warning (`scripts/size.mjs`). `npm run preview` serves `dist/` on the same port. This site keeps to port 4331, because the Zembil site uses 4321 and 4322.

## Tests

```sh
npm run check:i18n          # the languages, without a build
npm run build && npm test   # the sources, the built files, and the built site in a browser
```

| File | What it covers |
|---|---|
| `tests/source.test.mjs` | Needs no build. The language check passes, and each language has exactly one message file. `src/data/types.json` is what `scripts/types.mjs` makes of the app's catalog (`../Catalog/*.yaml`) and carries only the site's fields. The sources write the product name as `{app}`, and `src/config.mjs` fills it in. `src/data/video.ts` hides the film while its id is empty, stops the build on an id that is not one, and plays from `youtube-nocookie.com` |
| `tests/lookup.test.mjs` | Needs no build. Unit checks of `src/scripts/lookup-core.ts`, which Node loads as TypeScript directly: folding a character at a time agrees with `bareLetters()` over every docs page and message file, highlights cover whole letters in Hindi and Korean where folding changes the length, every typed word must occur, a title outweighs a heading, the description and the body, the English address only tips a tie, at most eight results, and quotes never start or end inside a letter |
| `tests/static.test.mjs`, `tests/built.mjs` | Reads `dist/` as files. `built.mjs` lists the pages, parses the style sheets into rules and reads picture sizes. The checks: <br>• **Languages.** Every page exists in every language. A complete language (English, Turkish) has no English words, can be indexed, and points to the other complete ones with `hreflang`. An unfinished one shows the English text marked `lang="en"`, says so at the top and carries `noindex`. <br>• **Page basics.** Titles, descriptions, canonical addresses and the share picture are there, and no `{placeholder}` is left. <br>• **Links.** Header, footer and homepage lead to the docs of their own language. Every link and `#place` resolves, nothing is loaded from another site, and the only outside links go to the author's site, the project on GitHub and, once the film is set, its page on YouTube. <br>• **The release.** Both download buttons on each homepage point to the Latest release's page on GitHub (`releases/latest`), the install section names the disk image as `scripts/release/release.sh` does (`Dikiz-<version>.dmg`, checked when that file is there), and no link offers a `.dmg` file. <br>• **The update feed.** The build makes no `appcast.xml` and no page links to it (`.github/workflows/pages.yml` adds it to `dist/` when it deploys), and `public/CNAME` names the site's host. <br>• **The film.** With `youtubeId` empty there is no film and nothing that mentions YouTube; with an id, each homepage has one facade whose player and fallback link use that id, no `<iframe>` is in the HTML, and no other page has a player. <br>• **The Homebrew command.** It wraps only after a word or a slash. <br>• **Glass.** It turns solid under Reduce Transparency and Increase Contrast, and a variant or hover changes variables, never the background. It has a fill where backdrop blur is missing and borders under forced colours. There are at most 10 glass surfaces on a page. Nothing animates a blur, a filter or every property of the glass, and the backlight drift ends after a finite number of runs. <br>• **The header popover** takes the clicks that the rest of the header lets through. <br>• **Pictures.** Every picture is drawn at its real proportions. Screenshots match `SHOTS.md`, and the share picture and the home screen icon have their sizes. <br>• **File types.** The type tables and the homepage counts match `types.json`. <br>• **Docs.** Each language's search index covers every page. The contents list every page and mark the current one. The docs name the real System Settings path and the real `qlmanage` and `pluginkit` commands |
| `tests/layout.test.mjs` | Opens the built site in headless Chromium through `tests/chrome.mjs`, which has no dependencies and talks to the browser over the DevTools protocol with Node's own WebSocket. The checks: <br>• **Fit.** 8 pages, each in English, Turkish and Japanese, at 5 widths from 1440 down to 320 px: nothing spills sideways, the header's controls stay inside it and apart, no picture is broken, and no other host is asked for anything. <br>• **Controls.** Up to 880 px the docs contents fold behind a button that opens them. The hero's file list works from the keyboard, and the appearance switch changes the page and remembers the choice. <br>• **Glass.** The header's words keep 4.5:1 contrast over every pixel that scrolls beneath them, on the home, a feature page and a docs page, in dark and light; the pixels are read from screenshots. The search results lie above code blocks at 760 and 1440 px. Reduce Transparency, Increase Contrast and forced colours make every surface solid, a hovered card included. No glass transitions a filter or `all`, the backlight (`.backlit::before` and `::after`) stops drifting, and the light under the pointer reaches only the box under it |

The layout test uses the Chromium in `CHROME`, or else the headless shell in Playwright's cache (`~/Library/Caches/ms-playwright/chromium_headless_shell-*`), and skips itself if there is none; it never installs one. It serves `dist/` on `127.0.0.1:4331` (`LAYOUT_PORT`), blocks every other host, and stops the server and the browser when it ends. `SCRATCH=<dir>` puts the browser's throwaway profile there.

`node tools/snap.mjs /tr/ --size 390x844 --whole -o tr.png` saves a PNG of a built page the same way. Other options: `--scheme light`, `--still` (reduced motion), `--run "<js>"` (evaluated before the capture), `--settle <ms>`.

## Where things are

| Path | What lives there |
|---|---|
| `src/config.mjs` | The product facts: name, address, macOS version, app version, Homebrew tap, GitHub repository, bundle id, App Group, author, and the licence (Apache 2.0, linked to `LICENSE` in the repository through the `{licence}` slot). From them come the disk image's name and the download, releases and update-feed addresses. `fillProduct()` fills `{app}`, `{macos}`, `{version}`, `{tap}`, `{group}` and `{bundle}` with them |
| `src/layouts/Base.astro` | The `<head>` of every page (title, description, canonical address, `hreflang`, share tags), plus the small inline script that applies the remembered appearance before the first paint |
| `src/pages/` | The routes. English sits at `/` and every other language at `/<code>/`: `index`, `features/[family]`, `changelog`, `about`, `docs/[...slug]`, and the `docs/search.json` of each language. There is also `404.astro` |
| `src/components/Page.astro`, `sections/` | The homepage: hero, families, highlights, setup, install, questions |
| `src/components/Film.astro`, `src/data/video.ts`, `src/scripts/film.ts` | The film under the hero: a poster and a Play button that swaps in the YouTube player only when clicked (see "Publishing") |
| `src/components/StructuredData.astro` | The homepage's JSON-LD: the app and, once there is one, the film |
| `src/components/Hero.astro`, `src/scripts/hero.ts` | A Finder list and a Quick Look window with seven sample files: Markdown, GDScript, a 3MF plate, a G-code layer, a zip, a masked `.env`, and a private key that stays hidden. Like real files, their contents are the same in every language |
| `src/components/FeaturePage.astro` | A page per family: what it shows, a screenshot, and the family's type table |
| `src/components/ChangelogPage.astro`, `AboutPage.astro` | The release and what it shows, against what comes later (from `types.json`), and the about page with the licences, the source code and the trademark notes |
| `src/components/Header.astro`, `Footer.astro`, `Trail.astro`, `EnglishNote.astro`, `T.astro`, `Icon.astro` | The parts every page shares. The header strip holds the appearance switch and the language list. `Trail` is the "where am I" line, and `EnglishNote` tells the visitor a page is still in English. `T` prints a message and marks it when it is borrowed from English, and `Icon` draws the line icons from `src/data/icons.ts` |
| `src/scripts/` | `start.ts` runs on every page. It sets up the appearance switch (`look.ts`), the way sections rise into view as they scroll in (`.rise`) and the pausing of off-screen motion (`onscreen.ts`), the copy buttons (`copy.ts`) and the light under the pointer (`glow.ts`). `docs.ts` adds the docs contents and outline (`docs-folds.ts`) and the search box (`docs-lookup.ts`, with its DOM-free folding, scoring and highlighting in `lookup-core.ts`). `page.ts` holds a few shared helpers |
| `src/styles/base.css` | Tokens and the look: ink and paper, with the amber light of a keyhole. Three lights drift out and back once at full motion, then rest so that the page can idle. Dark comes first, light comes with `[data-shade='light']`. Also: spacing, the `--settle` spring and `--glide` easing, and type for Chinese, Japanese, Korean and Hindi |
| `src/styles/chrome.css`, `home.css`, `pages.css`, `docs.css` | The header strip, language list, trail and footer; the homepage; the feature, changelog and about pages; the docs |
| `src/styles/surfaces.css` | Two layers, after Apple's Liquid Glass: chrome is glass, and content is solid or sheen. `.chrome-glass` blurs what lies behind it. It is used for the header strip, the language list, the docs shelf, the hero's file list and a quiet button standing alone. `.card` and `.sheen-pill` are a translucent sheen with no blur. Text, tables, code and pictures stay solid. `--edge-light` (stacked inset shadows) lights the edges, and whatever sits on glass uses fills, never more glass. There are fallbacks for missing backdrop blur, Reduce Transparency, Increase Contrast and forced colours. While the pointer is over a `[data-glow]` box, the box gets a soft light (`.lit`, with `--gx`/`--gy` set by `src/scripts/glow.ts`; only for mouse or pen, and only at full motion) |
| `src/data/families.mjs` | The nine families of the site, and which of the catalog's twelve families (and which single types) go to each |
| `src/data/types.json`, `scripts/types.mjs` | The file types: the committed list the site is built from, and the script that makes it from the app's catalog (see "File types") |
| `src/data/types.ts` | Counts and type tables |
| `src/data/docs*.ts`, `html.ts`, `letters.ts`, `src/components/docs/` | The documentation (see "Documentation") |
| `src/data/shots.ts`, `webp.ts`, `src/components/Shot.astro`, `SHOTS.md`, `public/shots/` | Screenshots and their placeholders (see "Screenshots"); `webp.ts` reads a screenshot's size from its file |
| `src/i18n/` | The list of languages (`locales.mjs`), the wording of a page in one language (`t.ts`, `wordingFor({ lang, kind })`), the reader that turns a message file into `path → text` pairs (`phrases.mjs`, also used by `scripts/i18n.mjs`), and the message files (`messages/*.json`) |
| `public/img/` | The app's icon (`icon.svg`, drawn from the numbers in the app's `AppIconArt.swift`; `public/favicon.svg` is a copy of it), the share picture `og.png` and the home screen icon `icon-180.png`. `node tools/og.mjs` redraws both PNGs from the icon, the name and the English tagline |

## Details that are easy to miss

- Scripts only add to a page. Turn JavaScript off, or ask the Mac for less motion, and every page still shows all of its content, nothing on it moves, and the hero simply opens on its first sample file.
- The visitor's appearance choice (auto, dark, light) is kept in `localStorage` under `dikiz.appearance` (`product.storage`).
- Address overrides for testing and screenshots: `?look=dark` or `?look=light` forces the appearance, `?movement=still` forces reduced motion, and `?capture` sets `data-capture` on `<html>`, which switches off animations and transitions and shows reveal-on-scroll blocks in their final state.

## Languages

Every language is translated from English: `src/i18n/messages/en.json` and `src/content/docs/en/`. At the moment all twenty are complete, and English and Turkish have to stay that way or `check:i18n` fails. A language that lacks a text or a docs page borrows the English one, and the page then says so in four ways: the borrowed words carry `lang="en"`, a line at the top tells the visitor that the page is not translated yet, a `noindex` keeps it out of search results, and the `hreflang` links on the other languages' pages leave it out.

[I18N.md](I18N.md) explains how to translate a language and which files to touch. In short: translate `src/i18n/messages/<code>.json` and `src/content/docs/<code>/*.md`, then run `npm run i18n -- --only <code>` and `npm run check:i18n -- --complete <code>`. The first command puts a `_progress` record at the top of each language's file: its `status` (complete, partial or untranslated) and, under `missing`, the texts it still shows in English.

## Documentation

Each page is a Markdown file, `src/content/docs/<lang>/<slug>.md`, and its file name becomes its address: `install.md` is served at `/docs/install/` and `/tr/docs/install/`. English has all the pages, and `index.md` is the docs home. The fields at the top are checked by `src/content.config.ts`:

```md
---
title: Turn on the extensions
description: Let macOS use …
section: start
order: 2
draft: true
---
```

| Field | |
|---|---|
| `title` | The page's heading and its `<title>`. `{app}` works here too. |
| `description` | One sentence. It stands under the heading, on the page's card on the docs home, and in the meta description. |
| `section` | `start`, `files`, `app` or `help` (`src/data/docs-sections.mjs`). `home` belongs to `index.md` and to no other page. |
| `order` | Where the page stands in its section, lowest first. A translation repeats the English `section` and `order`; the site places every language's page by the English ones. |
| `draft` | Optional. With `true` the page opens with a note that it is unfinished and carries `noindex`. |

In the text:

- `{app}`, `{macos}`, `{version}`, `{tap}`, `{group}`, `{bundle}` are filled from `src/config.mjs`, in code blocks too.
- `> [!NOTE]`, `> [!TIP]`, `> [!WARNING]` are callouts. `<kbd>⌘</kbd>` is a key.
- `<div data-types="code"></div>` becomes the type table of a family, in the page's language.
- `![alt](/shots/<id>.webp "caption")` is a screenshot from `SHOTS.md`; until it exists its placeholder is drawn.
- Links to `/docs/…`, `/features/…`, `/changelog/`, `/about/` and `/#…` are written in English form and point to the page's own language when built.

Each language gets its own search index (`/docs/search.json`, `/tr/docs/search.json`, …). It is built with the site and fetched the first time a visitor focuses the search field or types in it. Every typed word has to appear on a page, ignoring case and accents; a word in the title counts most, then headings, the description and the body, and the English page address adds a little. Up to eight pages are listed. Pressing `/` jumps to the search field.

## File types

The type tables, the counts on the homepage and the changelog come from `src/data/types.json`, which is committed; the build reads that file. It is made from the app's own type catalog, `../Catalog/*.yaml` (the files the app's extensions are generated from), so the site lists exactly what the app handles:

```sh
npm run types              # after a catalog change
node scripts/types.mjs --check
```

`npm test` runs the check, so a catalog change without `npm run types` fails it. Each row has its id, its site family, its extensions (a file name pattern such as `*.tar.gz` as `.tar.gz`), its exact file names, and `later` for a type the catalog keeps for after this version (no extension shows it yet; `released()` in `src/data/families.mjs`). The counts on the homepage and the changelog include only released types. Types the catalog claims by kind rather than by name (folders, files without an extension, any other source code) show a token instead (`tokensByType`, rendered with `types.tokens.<name>`).

A new row needs an English name in `en.json` (`types.names.<id>`); the tests say which. Which site family a row goes to is set in `src/data/families.mjs`.

## Screenshots

`SHOTS.md` lists every picture, what it shows and how it is made; `zsh tools/shots/make-shots.sh` makes them again from the app's own drawing code, with made-up files. A picture that does not exist yet draws its placeholder (`public/shots/<id>.placeholder.svg`, made by `node tools/shot-placeholders.mjs` from the table in `SHOTS.md`). `public/shots/<id>.webp` (or `public/shots/<lang>/<id>.webp` for one language) is drawn at half its size. The five pictures of the settings window are made in every language the app has (`App/Sources/*.lproj`); the other languages show the English ones.

## Renaming

The name is `product.name` in `src/config.mjs`; the messages and the docs say `{app}`. To rename:

1. Change `name` (and `site`, `tap`, `storage` if they change) in `src/config.mjs`.
2. Read the Turkish messages and docs for suffixes after `{app}`: Turkish adds endings to names (`Dikiz'i`, `Dikiz'in`), and the sentences are written to avoid them ("{app} uygulamasını"), but check `faq.name` and `about.name` in every language, which explain the name itself.
3. If the app's icon changes, redraw `public/img/icon.svg` to match, copy it to `public/favicon.svg` and run `node tools/og.mjs`.
4. `npm run build && npm test`.

## Publishing

`.github/workflows/pages.yml` builds this folder and puts `dist/` on GitHub Pages at the address in `public/CNAME`. It also copies the update feed, `appcast.xml`, from the latest GitHub release into `dist/`, so the site must not make one of its own; a test checks that.

For each release:

1. Set `product.version` in `src/config.mjs` to the new version, in the pull request that brings the release notes: `release.yml` refuses a tag it does not match. The download buttons lead to the Latest release's page, so they work whatever the number says; the number is what the button, the install section and the changelog show.
2. Write the changelog entry (a new `<article>` on top of `ChangelogPage.astro` with its own message, as `changelog.folding` for 1.1.0; the release notes themselves live on GitHub).
3. `npm run build && npm test`.

The film under the hero is the trailer on YouTube (unlisted, `xcP4PvdGHzY`, 1:00, uploaded 2026-12-21), set in `src/data/video.ts`. It replaced the first trailer (`kqm48EDnxbI`, 1:02, now private). Its poster is the film's end card, `public/img/film-poster.webp` (1280×720), with the same picture as `film-poster.jpg` for the structured data. Nothing is fetched from YouTube until a visitor presses Play, and the player comes from `youtube-nocookie.com`. Each homepage also carries JSON-LD (`src/components/StructuredData.astro`): the app as a `SoftwareApplication` (version, price, Apache 2.0 licence, download) and the film as a `VideoObject` (title, length, upload day, poster, embed address). A new film means a new id, poster, `length`, `duration` and `uploaded`; with `youtubeId` empty the film and its `VideoObject` disappear.

## Licence and dependencies

- **Licence.** Apache 2.0, the same as the app's own code (`../LICENSE`).
- **Dependencies.** Astro (MIT), pinned in `package.json`; and for `npm run types` and its test, `yaml` (ISC), which Astro already brings.
- **Left out on purpose.** Astro asks for `sharp`, and `sharp` brings libvips (LGPL-3.0), for image work this site never does. The `overrides` field in `package.json` points `sharp` at an empty package, `tools/no-sharp`, so neither gets installed.
- **Build tools under other licences** than MIT, BSD, Apache or ISC, none of which ends up in `dist/`: `lightningcss` (MPL-2.0, the CSS tool inside Vite), `lru-cache`, `sax` and `common-ancestor-path` (BlueOak-1.0.0, a permissive licence) and `mdn-data` (CC0).
