---
title: "{app} installieren"
description: Die App laden, in den Ordner Programme bewegen und einmal öffnen.
section: start
order: 1
---

## Was Sie brauchen

- Einen Mac mit Apple Chip und macOS {macos} oder neuer.
- Ein paar Minuten, um nach dem ersten Start [die Erweiterungen einzuschalten](/docs/enable-extensions/).

## Das Disk-Image laden

1. Laden Sie das Disk-Image (DMG) von der [Startseite](/#install). Alle Versionen mit ihren Prüfsummen finden Sie auch auf der [Release-Seite auf GitHub](https://github.com/haliloncen/dikiz/releases).
2. Öffnen Sie es und ziehen Sie {app} in Ihren Ordner **Programme**.
3. Werfen Sie das Disk-Image aus.

Apple hat {app} geprüft und notarisiert, und die App trägt eine Developer-ID-Signatur – deshalb lässt Gatekeeper sie ohne Warnung starten.

## Oder mit Homebrew installieren

```sh
brew install --cask {tap}
```

{app} aktualisiert sich selbst, daher lässt `brew upgrade` die App aus, wenn Sie nicht `--greedy` hinzufügen. Siehe [Updates](/docs/updates/).

## Einmal öffnen

Öffnen Sie {app} aus dem Ordner Programme. macOS registriert die Quick-Look-Erweiterungen beim ersten Öffnen der App; sie muss danach nicht weiterlaufen. In der App ändern Sie Einstellungen und sehen, welche Vorschau für welche Datei antwortet.

Danach [schalten Sie die Erweiterungen ein](/docs/enable-extensions/), in den Systemeinstellungen.

> [!TIP]
> Lassen Sie {app} im Ordner Programme. macOS sucht Quick-Look-Erweiterungen in den Apps, die es registriert hat; wenn Sie die App verschieben, öffnen Sie sie am neuen Ort noch einmal.
