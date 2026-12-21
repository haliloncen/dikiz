---
title: Turn on the extensions
description: Let macOS use {app}'s previews and thumbnails, in System Settings.
section: start
order: 2
---

<!-- for editors only, never shown on the page
app    a preview extension per family plus the thumbnail extensions (Catalog/*.yaml); the General pane has a button that opens System Settings › Login Items & Extensions
mind   macOS releases word System Settings a little differently, so the steps name the places loosely
-->

macOS runs an app's Quick Look extensions only after you turn them on. {app} has one preview extension for each family of files and a few for thumbnails, so you can keep exactly the ones you want.

## Turn them on

1. Open **System Settings**.
2. Choose **General**, then **Login Items & Extensions**.
3. Scroll to **Extensions**. If the list is sorted by app, choose **By Category**.
4. Click the info button <kbd>ⓘ</kbd> beside **Quick Look**.
5. Turn on the {app} items you want, then click **Done**.

The {app} app has an **Open Login Items & Extensions** button that takes you straight to step 3.

Now select a file in Finder, for example a Markdown note or a 3MF project, and press <kbd>Space</kbd>.

## Which items there are

| Item | What it previews |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, Jupyter notebooks, Mermaid |
| Code | Source code, config, logs, diffs, dotfiles, `.env` files, JSON |
| Plain | Files without an extension and files nothing else claims |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV and TSV, property lists, localisation files, SQLite, HAR |
| Archive and Package | Archives, installers, disk images, apps, binaries |
| Media, Design, Ebook, Diagram | The families with those names |
| Folder | The contents of folders |
| Thumbnails | Finder icons for text, code, Markdown, 3D prints and more |

The exact list grows with each [version](/docs/file-types/).

## Turn a family off

Turn its item off in the same list. Finder goes back to the preview macOS has for those files, or to the plain icon. You can also switch families off inside the app, in [Settings](/docs/settings/).

## When {app} is not in the list

- Check that {app} is in your **Applications** folder, and open it once.
- Open Terminal and run `qlmanage -r`, then look again.
- Still missing? See [Troubleshooting](/docs/troubleshooting/).
