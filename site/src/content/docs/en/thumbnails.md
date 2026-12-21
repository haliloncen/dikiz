---
title: Finder thumbnails
description: Readable Finder icons for text, code, Markdown, 3D prints and more.
section: files
order: 2
---

<!-- for editors only, never shown on the page
app    thumbnail extensions Text, PlainThumb, Print3D, Embedded/Package/Media; drawn with CoreGraphics, an embedded picture first; a light, neutral card; PlainThumb is on from the start
-->

Finder draws an icon for each file. With {app}, the icons of files it knows show what is inside, so you can tell them apart without opening them.

![Finder icons of Markdown, code and G-code files drawn by {app}](/shots/finder-thumbnails.webp "Thumbnails in a Finder window")

## What gets a thumbnail

- **Text, code, config and Markdown:** the first lines in colour on a light card, with the extension as a badge. Markdown shows its title and first paragraphs; frontmatter gets a line of its own.
- **Files without an extension:** Dockerfile, LICENSE, dotfiles and scripts get the same card when they hold text. Binary files keep their usual icon.
- **3D printing:** a 3MF project shows the picture of its plate, G-code its toolpath, and STL its model.
- **Archives, packages and media:** pictures saved inside the file, such as an app's icon or an album cover.
- **Secrets:** private keys and credential files are never drawn; they keep their plain icon. Kubernetes Secrets, `secrets.yaml` files and password or token values in YAML, JSON and TOML files are drawn with only their keys.

## When macOS draws the icon instead

macOS keeps drawing some types itself, often `.py`, `.md`, `.json`, `.log`, `.txt` and `.csv`, especially files it had already drawn before {app} was installed; logging out and back in can change this. Those icons are Apple's: they show the file as it is, a private key included, and without {app}'s fix for Turkish text. {app}'s secret protection covers only the icons and previews {app} draws. The **Diagnostics** pane of the app shows which extension each type goes to.

## Why thumbnails are always light

Finder does not tell an extension whether your Mac is in light or dark mode, and it keeps the thumbnails it has drawn. So thumbnails are a neutral light card, like Apple's own, and they do not change with {app}'s settings.

## Draw thumbnails again

Finder keeps thumbnails until a file changes. To have them all drawn again, for example after updating {app}, run this in Terminal:

```sh
qlmanage -r cache
```

Then relaunch Finder: hold <kbd>⌥</kbd>, Control-click Finder in the Dock and choose **Relaunch**.

## Turn thumbnails off

Turn off the {app} thumbnail items in System Settings, as described in [Turn on the extensions](/docs/enable-extensions/). Finder goes back to its own icons.
