---
title: Troubleshooting
description: What to do when a preview does not appear, looks wrong or comes from another app.
section: help
order: 1
---

<!-- for editors only, never shown on the page
app    who wins against Apple's own previews (.ts typed as video); the secrets card; large files
tried  every qlmanage and pluginkit option on the page, on macOS 27.3
-->

## A file shows no preview, or a plain one

Work down this list; most problems end at the first or second step.

1. **The extension is off.** Open System Settings › General › Login Items & Extensions › Quick Look and check that the {app} item for that family is on. See [Turn on the extensions](/docs/enable-extensions/).
2. **The family is off in the app.** Open {app} and check its switch in [Settings](/docs/settings/).
3. **Quick Look has not noticed yet.** Click **Refresh Quick Look** in the General section of {app}, or reload Quick Look's list of extensions and its thumbnails in Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Then relaunch Finder: hold <kbd>⌥</kbd>, Control-click Finder in the Dock and choose **Relaunch**.
4. **{app} is not where macOS expects it.** Make sure it is in **Applications** and open it once.
5. **Another preview answers.** The Diagnostics section of the app shows which extension answers for the file; see below.

## Another app's preview appears instead

When two apps have an extension for the same type, macOS chooses one. In System Settings › General › Login Items & Extensions › Quick Look, turn off the other app's extensions for the types you want {app} to show, then run `qlmanage -r`.

## Markdown, JSON or plain text still look like Apple's preview

macOS has its own previews for Markdown, JSON, XML, property lists and plain text. {app} asks for these types, but macOS decides which preview wins, and it can differ from one macOS version to the next. The Diagnostics section of {app} tells you which one answers. STL, OBJ and PLY models come to {app} while **Preview STL, OBJ and PLY files with {app}** is on in General.

## `.ts` files show a video icon

macOS gives `.ts` files the type of MPEG video, because the same extension is used for video streams. {app} looks inside and previews TypeScript as code when you press <kbd>Space</kbd>, but Finder's thumbnail stays the video icon. `.mts` and `.cts` files work the same way.

## A thumbnail is out of date

Finder keeps thumbnails it has drawn. Run `qlmanage -r cache` and relaunch Finder; see [Finder thumbnails](/docs/thumbnails/).

## A big file shows only its start

That is the limit for large files at work, and the note at the top says how much is shown. To see all of it, open the file in an app.

## A file says its contents are not shown

{app} recognised a private key or a credential file and keeps it out of sight on purpose. See [Privacy and security](/docs/privacy-security/).

## Check from Terminal

To see a preview without Finder, run:

```sh
qlmanage -p ~/Desktop/notes.md
```

Close the window with <kbd>Esc</kbd>. To list {app}'s preview extensions as macOS sees them:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

A `+` in front of a name means you turned it on, a `-` that you turned it off.
