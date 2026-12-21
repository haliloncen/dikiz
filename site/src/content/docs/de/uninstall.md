---
title: "{app} deinstallieren"
description: Die App, ihre Einstellungen und ihre Miniaturen entfernen und dem Finder seine eigenen Vorschauen zurückgeben.
section: help
order: 3
---

## Die App entfernen

1. Öffnen Sie {app} und schalten Sie unter „Allgemein“ **STL-, OBJ- und PLY-Dateien mit {app} anzeigen** aus. Apples eigene 3D-Vorschauen kommen zurück; macOS würde sie sonst auch nach dem Löschen der App ausgeschaltet lassen.
2. Beenden Sie {app}, falls die App geöffnet ist.
3. Bewegen Sie {app} aus **Programme** in den Papierkorb.
4. Laden Sie Quick Look und seine Miniaturen im Terminal neu:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Starten Sie den Finder neu: Halten Sie <kbd>⌥</kbd> gedrückt, klicken Sie mit gedrückter Control-Taste auf den Finder im Dock und wählen Sie **Neu starten**.

Der Finder kehrt zu den Vorschauen und Symbolen zurück, die macOS für diese Dateien hat. Wenn Sie mit Homebrew installiert haben, führen Sie statt der Schritte 2 und 3 `brew uninstall --cask {tap}` aus.

> [!WARNING]
> Ist {app} schon gelöscht und bekommen STL-, OBJ- oder PLY-Dateien keine 3D-Vorschau, schalten Sie Apples Vorschau im Terminal mit `pluginkit -e default -i com.apple.HydraQLPreviewExtension` wieder ein.

## Die Einstellungen entfernen

Die Einstellungen liegen im App-Group-Container. Um auch sie zu entfernen, bewegen Sie diesen Ordner in den Papierkorb, nachdem die App weg ist:

```text
~/Library/Group Containers/{group}
```

Wählen Sie im Finder **Gehe zu › Gehe zum Ordner** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), fügen Sie den Pfad ein und bewegen Sie den Ordner in den Papierkorb. Mit Homebrew entfernt `brew uninstall --zap --cask {tap}` die App zusammen mit ihren Einstellungen und Caches.

> [!TIP]
> Um {app} eine Zeit lang nicht zu nutzen, ohne es zu entfernen, schalten Sie seine Einträge unter Systemeinstellungen › Allgemein › Anmeldeobjekte & Erweiterungen › Quick Look aus.
