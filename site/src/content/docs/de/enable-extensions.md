---
title: Erweiterungen einschalten
description: Erlauben Sie macOS in den Systemeinstellungen, die Vorschauen und Miniaturen von {app} zu nutzen.
section: start
order: 2
---

macOS führt die Quick-Look-Erweiterungen einer App erst aus, wenn Sie sie einschalten. {app} hat eine Vorschau-Erweiterung pro Dateifamilie und einige für Miniaturen, sodass Sie genau die behalten können, die Sie möchten.

## Einschalten

1. Öffnen Sie die **Systemeinstellungen**.
2. Wählen Sie **Allgemein**, dann **Anmeldeobjekte & Erweiterungen**.
3. Scrollen Sie zu **Erweiterungen**. Ist die Liste nach App sortiert, wählen Sie **Nach Kategorie**.
4. Klicken Sie auf die Infotaste <kbd>ⓘ</kbd> neben **Quick Look**.
5. Schalten Sie die gewünschten Einträge von {app} ein und klicken Sie auf **Fertig**.

Die App {app} hat eine Taste **Anmeldeobjekte & Erweiterungen öffnen**, die Sie direkt zu Schritt 3 bringt.

Wählen Sie jetzt eine Datei im Finder aus, etwa eine Markdown-Notiz oder ein 3MF-Projekt, und drücken Sie die <kbd>Leertaste</kbd>.

## Welche Einträge es gibt

| Eintrag | Was er zeigt |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, Jupyter-Notebooks, Mermaid |
| Code | Quellcode, Konfiguration, Logs, Diffs, Dotfiles, `.env`-Dateien, JSON |
| Plain | Dateien ohne Endung und Dateien, die sonst niemand übernimmt |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV und TSV, Property Lists, Lokalisierungsdateien, SQLite, HAR |
| Archive and Package | Archive, Installer, Disk-Images, Apps, Binaries |
| Media, Design, Ebook, Diagram | Die Familien mit diesen Namen |
| Folder | Den Inhalt von Ordnern |
| Thumbnails | Finder-Symbole für Text, Code, Markdown, 3D-Drucke und mehr |

Die genaue Liste wächst mit jeder [Version](/docs/file-types/).

## Eine Familie ausschalten

Schalten Sie ihren Eintrag in derselben Liste aus. Der Finder kehrt dann zur Vorschau zurück, die macOS für diese Dateien hat, oder zum einfachen Symbol. Sie können Familien auch in der App ausschalten, unter [Einstellungen](/docs/settings/).

## Wenn {app} nicht in der Liste steht

- Prüfen Sie, ob {app} in Ihrem Ordner **Programme** liegt, und öffnen Sie die App einmal.
- Öffnen Sie das Terminal, führen Sie `qlmanage -r` aus und schauen Sie erneut.
- Fehlt sie immer noch? Siehe [Fehlerbehebung](/docs/troubleshooting/).
