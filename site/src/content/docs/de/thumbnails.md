---
title: Finder-Miniaturen
description: Lesbare Finder-Symbole für Text, Code, Markdown, 3D-Drucke und mehr.
section: files
order: 2
---

Der Finder zeichnet für jede Datei ein Symbol. Mit {app} zeigen die Symbole der Dateien, die es kennt, ihren Inhalt, sodass Sie sie unterscheiden können, ohne sie zu öffnen.

![Finder-Symbole von Markdown-, Code- und G-code-Dateien, gezeichnet von {app}](/shots/finder-thumbnails.webp "Miniaturen in einem Finder-Fenster")

## Was eine Miniatur bekommt

- **Text, Code, Konfiguration und Markdown:** die ersten Zeilen in Farbe auf einer hellen Karte, mit der Endung als Etikett. Markdown zeigt seinen Titel und die ersten Absätze; Frontmatter bekommt eine eigene Zeile.
- **Dateien ohne Endung:** Dockerfile, LICENSE, Dotfiles und Skripte bekommen dieselbe Karte, wenn sie Text enthalten. Binärdateien behalten ihr übliches Symbol.
- **3D-Druck:** ein 3MF-Projekt zeigt das Bild seiner Platte, G-code seinen Werkzeugpfad und STL sein Modell.
- **Archive, Pakete und Medien:** in der Datei gespeicherte Bilder, etwa das Symbol einer App oder ein Albumcover.
- **Geheimnisse:** private Schlüssel und Dateien mit Zugangsdaten werden nie gezeichnet; sie behalten ihr einfaches Symbol. Kubernetes-Secrets, `secrets.yaml`-Dateien und Werte von Passwörtern oder Tokens in YAML-, JSON- und TOML-Dateien werden nur mit ihren Schlüsseln gezeichnet.

## Wenn macOS das Symbol selbst zeichnet

Manche Typen zeichnet macOS weiterhin selbst, oft `.py`, `.md`, `.json`, `.log`, `.txt` und `.csv`, vor allem Dateien, die es schon vor der Installation von {app} gezeichnet hatte; Ab- und wieder Anmelden kann das ändern. Diese Symbole stammen von Apple: Sie zeigen die Datei, wie sie ist, samt privatem Schlüssel und ohne die Korrektur von {app} für türkischen Text. Der Geheimnisschutz von {app} gilt nur für die Symbole und Vorschauen, die {app} zeichnet. Der Bereich **Diagnose** der App zeigt, an welche Erweiterung jeder Typ geht.

## Warum Miniaturen immer hell sind

Der Finder sagt einer Erweiterung nicht, ob Ihr Mac hell oder dunkel ist, und er behält die Miniaturen, die er gezeichnet hat. Darum sind Miniaturen eine neutrale helle Karte, wie Apples eigene, und sie ändern sich nicht mit den Einstellungen von {app}.

## Miniaturen neu zeichnen

Der Finder behält Miniaturen, bis sich eine Datei ändert. Um alle neu zeichnen zu lassen, etwa nach einem Update von {app}, führen Sie dies im Terminal aus:

```sh
qlmanage -r cache
```

Starten Sie danach den Finder neu: Halten Sie <kbd>⌥</kbd> gedrückt, klicken Sie mit gedrückter Control-Taste auf den Finder im Dock und wählen Sie **Neu starten**.

## Miniaturen ausschalten

Schalten Sie die Miniatur-Einträge von {app} in den Systemeinstellungen aus, wie unter [Erweiterungen einschalten](/docs/enable-extensions/) beschrieben. Der Finder kehrt zu seinen eigenen Symbolen zurück.
