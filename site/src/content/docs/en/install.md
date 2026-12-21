---
title: Install {app}
description: Download the app, move it to Applications and open it once.
section: start
order: 1
---

<!-- for editors only, never shown on the page
app    Developer ID, a notarised DMG, a Homebrew tap of our own (packaging/homebrew/dikiz.rb); macOS 26 and Apple silicon only; the version is product.version in src/config.mjs
links  the download is the Latest GitHub release's page, with the disk image named as diskImage in src/config.mjs; the cask is haliloncen/tap/dikiz with auto_updates
-->

## What you need

- A Mac with Apple silicon and macOS {macos} or later.
- A few minutes to [turn on the extensions](/docs/enable-extensions/) after the first launch.

## Download the disk image

1. Download the disk image (DMG) from the [homepage](/#install). Every version, with its checksums, is also on the [releases page on GitHub](https://github.com/haliloncen/dikiz/releases).
2. Open it and drag {app} to your **Applications** folder.
3. Eject the disk image.

Apple has checked and notarised {app}, and it carries a Developer ID signature, so Gatekeeper lets it open without a warning.

## Or install with Homebrew

```sh
brew install --cask {tap}
```

{app} updates itself, so `brew upgrade` leaves it alone unless you add `--greedy`. See [Updates](/docs/updates/).

## Open it once

Open {app} from your Applications folder. macOS registers its Quick Look extensions the first time the app opens; you do not need to keep it running. The app is where you change settings and see which preview answers for which file.

Then [turn on the extensions](/docs/enable-extensions/) in System Settings.

> [!TIP]
> Keep {app} in Applications. macOS looks for Quick Look extensions in the apps it has registered; if you move the app, open it once more from its new place.
