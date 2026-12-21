# Trademarks and artwork

Dikiz's source code is licensed under the [Apache License 2.0](LICENSE), the files ported from Zembil included (see
[NOTICE](NOTICE)). The licence covers the code. It does not cover Dikiz's identity: section 6 of the Apache License says
that it grants no permission to use the licensor's trade names, trademarks, service marks or product names. To be
clear about what that means here:

**Not licensed** (all rights reserved, Halil Öncen):

- the name **Dikiz**, used for this app, its website and its packages;
- the **app icon** as a mark and as a picture: `App/Assets.xcassets/AppIcon.appiconset/`, the icon the app shows in
  About, and the website's icons (`site/public/img/icon.svg`, `site/public/img/icon-180.png`, `site/public/favicon.svg`);
- the **artwork** of Dikiz: the website's share picture (`site/public/img/og.png`), the screenshots and pictures of the
  app in `docs/images/` and `site/public/shots/`, and the trailer and its poster.

The code that draws the icon (`Packages/DikizKit/Sources/DikizHost/AppIconArt.swift` and `dikiz-host-tool icon`) is part
of the code and licensed like the rest of it. That licence covers the code, not the icon it draws as Dikiz's mark: what a
fork must do with it is below.

## What you may do

- Build Dikiz from this repository for yourself, run it, change it and send changes back as pull requests.
- Say that your work is "based on Dikiz" or "a fork of Dikiz", and link to this repository.
- Write about Dikiz, review it, and show screenshots of it.

## What a fork or a redistributed build must do

If you publish a modified version, or distribute builds of your own (as a download, a Homebrew cask, a package or in an
app store):

- give it **another name**, one that is not confusable with Dikiz;
- replace the **app icon** with your own (change what `AppIconArt.swift` draws, or the icon files);
- use **your own bundle identifiers** (not `works.halil.dikiz` and its `works.halil.dikiz.*` extensions) and **your own
  App Group**;
- use **your own update feed and your own update signing key** (Sparkle's `SUFeedURL` and `SUPublicEDKey`), so that your
  builds never offer themselves as updates to Dikiz or the other way round;
- not suggest that it is made or endorsed by the Dikiz project.

The rest of the licence applies as written: keep the `LICENSE`, `LICENSES/` and `NOTICE` files and the copyright
notices, and mark the files you changed (section 4 of the Apache License).

Zembil's name, icon and mascots are not part of the code ported from it (Zembil's own `TRADEMARKS.md`). Third-party names
and marks mentioned in this repository (macOS, Finder, Quick Look, Xcode, Homebrew, GitHub and others) belong to their
owners.

Questions: open an issue at https://github.com/haliloncen/dikiz/issues.
