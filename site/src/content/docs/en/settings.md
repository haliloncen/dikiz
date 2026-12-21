---
title: Settings
description: The settings window of {app}, section by section, and where your choices are kept.
section: app
order: 1
---

<!-- for editors only, never shown on the page
app    the settings window (Panes/ in the host package) and its strings (L10n.swift in the host package under Packages/); the Updates group is in About and comes with Sparkle (App/Info.plist)
shots  settings-general, settings-families, settings-try-file, settings-diagnostics, settings-about (SHOTS.md; tools/shots/make-shots.sh)
mind   bold words are the app's own labels; in a translation, use the app's wording in that language
-->

Open {app} from your Applications folder to change its settings. The window has five sections in its sidebar, and <kbd>⌘</kbd><kbd>1</kbd> to <kbd>⌘</kbd><kbd>5</kbd> jump between them. A change applies at once: the extensions read the settings each time they draw, so the next preview you open follows it. The app does not need to stay open.

## General

![The General section of the {app} settings window](/shots/settings-general.webp "General")

- **Theme:** **Automatic** follows the look of your Mac; **Light** and **Dark** keep previews in one look. Thumbnails are always light.
- **Code font size:** the size of the text in code previews, from 9 to 24 points.
- **Show line numbers** in code previews.
- **Mask values in .env files:** on at first; see [Privacy and security](/docs/privacy-security/).
- **Thumbnails for plain and unknown text files:** Finder icons for dotfiles and other text files without a known type.
- **Open Login Items & Extensions…** opens the Quick Look list of System Settings, where you [turn the extensions on](/docs/enable-extensions/).
- **Show the {app} bar under previews:** on at first. A thin line under each preview with {app}'s icon and name and the file's kind and size, so you can tell that {app} drew it. It stays out of small previews such as Finder's column view, and thumbnails never show it.
- **Refresh Quick Look** restarts Finder's thumbnail agent and clears its cache, so that file types macOS drew before {app} was installed come to {app}. {app} does this once after each install and update by itself.
- **Preview STL, OBJ and PLY files with {app}:** on at first. It turns Apple's own 3D preview off for your user account, so that {app} shows these models. Switch it off to give them back to Apple, and before you delete {app}: see [Uninstall {app}](/docs/uninstall/).
- **Restore Defaults** puts every setting back the way it was at first.

## Families

![The Families section, with a switch for each family of files](/shots/settings-families.webp "Families")

Each family of files has a switch, with the kinds of file it covers and whether it draws previews, thumbnails or both. A family that is off declines its files, and Finder shows the preview macOS has for them, or their plain icon. **Turn All On** and **Turn All Off** switch every family at once.

To hand a type to another app instead, turn {app}'s extension off in System Settings; see [Turn on the extensions](/docs/enable-extensions/).

## Try a File

![Try a File showing a GDScript file with its thumbnails and timings](/shots/settings-try-file.webp "Try a File")

Drop a file anywhere on the window, or click **Choose File…**. {app} draws it with the same code its extensions use and shows:

- the preview, in the look you pick above it: from Settings, light or dark;
- the thumbnail at Finder's sizes, with its badge;
- a note when Finder would do something else, such as show Apple's own preview;
- under **Details**, the file's type, the extensions that would answer, and how long the drawing took.

Nothing is registered or cached, so trying a file changes nothing in Finder.

## Diagnostics

![Diagnostics, showing which extension answers for each type](/shots/settings-diagnostics.webp "Diagnostics")

macOS cannot be asked which extension Quick Look uses for a file, so Diagnostics predicts it from the installed extensions and Apple's rules. Type extensions, file names or types such as `net.daringfireball.markdown` into the search field, or click **All Catalog Types**. For each one you see:

- the type macOS gives it;
- which preview and which thumbnail answer, {app}'s or another app's, and why;
- other apps whose extensions want the same type.

**Copy Report** copies the result as text, for a bug report. **Installed Quick Look extensions** lists every extension on your Mac, who made it, whether it is on and how many types it claims.

## About

![The About section: the version, the Updates group and the software by others](/shots/settings-about.webp "About")

The version of {app}, the **Updates** group, and the software by others it uses, each with its licence.

- **Check for updates automatically** and **Check Now:** see [Updates](/docs/updates/).

## What you cannot turn off

Passwords, tokens and keys in text, code and configuration files, such as shell startup files like `.zshrc`, configuration profiles and URLs, are masked whether the .env switch is on or off. In a code preview, **Show values** reveals them for that one look.

Private keys and credential files are never shown or drawn. No setting changes that; see [Privacy and security](/docs/privacy-security/).

## Where settings are kept

In the app group container `~/Library/Group Containers/{group}/`. The extensions read them each time they draw, so a change applies to the next preview you open.
