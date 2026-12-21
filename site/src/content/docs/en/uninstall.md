---
title: Uninstall {app}
description: Remove the app, its settings and its thumbnails, and give Finder its own previews back.
section: help
order: 3
---

<!-- for editors only, never shown on the page
app    settings in the App Group container; the bundle and group identifiers of src/config.mjs; brew uninstall --zap also runs pluginkit -e default for Apple's 3D preview (packaging/homebrew/dikiz.rb)
app    the 3D switch turns com.apple.HydraQLPreviewExtension off with pluginkit for the user, and macOS keeps that after the app is gone (L10n.swift hydraFootnote)
-->

## Remove the app

1. Open {app} and switch off **Preview STL, OBJ and PLY files with {app}** in General. Apple's own 3D previews come back; macOS would keep them off after the app is gone.
2. Quit {app}.
3. Move {app} from **Applications** to the Trash.
4. Reload Quick Look and its thumbnails in Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Relaunch Finder: hold <kbd>⌥</kbd>, Control-click Finder in the Dock and choose **Relaunch**.

Finder goes back to the previews and icons macOS has for those files. If you installed with Homebrew, run `brew uninstall --cask {tap}` instead of steps 2 and 3.

> [!WARNING]
> If {app} is already gone and STL, OBJ or PLY files get no 3D preview, turn Apple's back on in Terminal with `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Remove its settings

The settings live in the app group container. To remove them too, move this folder to the Trash after the app is gone:

```text
~/Library/Group Containers/{group}
```

In Finder, choose **Go › Go to Folder** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), paste the path, and move the folder to the Trash. With Homebrew, `brew uninstall --zap --cask {tap}` removes the app together with its settings and caches.

> [!TIP]
> To stop using {app} for a while without removing it, turn its items off in System Settings › General › Login Items & Extensions › Quick Look.
