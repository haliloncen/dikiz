---
title: Updates
description: How {app} keeps itself up to date, how to check by hand, and what changes with Homebrew.
section: app
order: 3
---

<!-- for editors only, never shown on the page
app    Sparkle 2 (App/Info.plist: SUEnableAutomaticChecks, SUScheduledCheckInterval 86400, SUAutomaticallyUpdate, SUFeedURL https://dikiz.halil.works/appcast.xml); About › Updates (L10n.swift: updatesAutomatic, updatesCheckNow, updatesLastChecked, checkForUpdatesMenu)
cask   packaging/homebrew/dikiz.rb: auto_updates true
-->

## Automatic updates

While {app} is open, it looks for a new version once a day. The extensions work without the app, so you may seldom open it: the check then happens the next time you do. A new version downloads in the background and installs when you quit {app}. The extensions are part of the app and update with it, and {app} refreshes Quick Look once after each update.

Every update is signed. {app} checks the signature before it unpacks anything, and refuses an update that does not match. The list of versions comes from `dikiz.halil.works`, the update itself from the project's [releases on GitHub](https://github.com/haliloncen/dikiz/releases).

## Check by hand

Open {app} and click **Check Now** under **Updates** in About, or choose **Check for Updates…** in the {app} menu. The update window says that {app} is up to date, or shows the new version with what changed and offers to install it. About also says when {app} last checked.

## Turn the checks off

Switch off **Check for updates automatically** in About. {app} then asks for nothing until you click **Check Now**. Nothing else in {app} uses the network, and previews and thumbnails never do; see [Privacy and security](/docs/privacy-security/).

## Homebrew

If you installed {app} with Homebrew, it still updates itself as described here. That is why `brew upgrade` leaves it alone; to update it through Homebrew as well, add `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Both ways install the same signed app.
