---
title: Einstellungen
description: Das Einstellungsfenster von {app}, Bereich für Bereich, und wo Ihre Auswahl gespeichert wird.
section: app
order: 1
---

Öffnen Sie {app} aus dem Ordner Programme, um die Einstellungen zu ändern. Das Fenster hat fünf Bereiche in der Seitenleiste, und <kbd>⌘</kbd><kbd>1</kbd> bis <kbd>⌘</kbd><kbd>5</kbd> springen zwischen ihnen. Eine Änderung gilt sofort: Die Erweiterungen lesen die Einstellungen bei jedem Zeichnen, also folgt ihr die nächste Vorschau, die Sie öffnen. Die App muss nicht geöffnet bleiben.

## Allgemein

![Der Bereich „Allgemein“ im Einstellungsfenster von {app}](/shots/settings-general.webp "Allgemein")

- **Design:** **Automatisch** folgt dem Erscheinungsbild Ihres Mac; **Hell** und **Dunkel** halten Vorschauen in einem Erscheinungsbild. Miniaturen sind immer hell.
- **Code-Schriftgröße:** die Größe des Texts in Code-Vorschauen, von 9 bis 24 Punkt.
- **Zeilennummern anzeigen** in Code-Vorschauen.
- **Werte in .env-Dateien maskieren:** anfangs eingeschaltet; siehe [Datenschutz und Sicherheit](/docs/privacy-security/).
- **Miniaturen für einfache und unbekannte Textdateien:** Finder-Symbole für Dotfiles und andere Textdateien ohne bekannten Typ.
- **Anmeldeobjekte & Erweiterungen öffnen …** öffnet die Quick-Look-Liste der Systemeinstellungen, wo Sie [die Erweiterungen einschalten](/docs/enable-extensions/).
- **{app}-Leiste unter Vorschauen anzeigen:** anfangs eingeschaltet. Eine schmale Zeile unter jeder Vorschau mit Symbol und Namen von {app} sowie Art und Größe der Datei; daran sehen Sie, dass {app} die Vorschau gezeichnet hat. In kleinen Vorschauen wie der Spaltenansicht des Finders erscheint sie nicht, auf Miniaturen nie.
- **Übersicht aktualisieren** startet den Miniaturen-Dienst des Finder neu und leert seinen Cache, damit Dateitypen, die macOS vor der Installation von {app} gezeichnet hat, zu {app} kommen. {app} tut das nach jeder Installation und jedem Update einmal von selbst.
- **STL-, OBJ- und PLY-Dateien mit {app} anzeigen:** anfangs eingeschaltet. Es schaltet Apples eigene 3D-Vorschau für Ihren Benutzeraccount aus, damit {app} diese Modelle zeigt. Schalten Sie es aus, um sie Apple zurückzugeben, und auch, bevor Sie {app} löschen: siehe [{app} deinstallieren](/docs/uninstall/).
- **Standard wiederherstellen** setzt alle Einstellungen auf den Anfangszustand zurück.

## Familien

![Der Bereich „Familien“ mit einem Schalter für jede Dateifamilie](/shots/settings-families.webp "Familien")

Jede Dateifamilie hat einen Schalter, mit den Dateiarten, die sie umfasst, und ob sie Vorschauen, Miniaturen oder beides zeichnet. Eine ausgeschaltete Familie lehnt ihre Dateien ab, und der Finder zeigt die Vorschau, die macOS für sie hat, oder ihr einfaches Symbol. **Alle ein** und **Alle aus** schalten alle Familien auf einmal.

Um einen Typ stattdessen einer anderen App zu überlassen, schalten Sie die Erweiterung von {app} in den Systemeinstellungen aus; siehe [Erweiterungen einschalten](/docs/enable-extensions/).

## Datei testen

![„Datei testen“ mit einer GDScript-Datei, ihren Miniaturen und Zeiten](/shots/settings-try-file.webp "Datei testen")

Legen Sie eine Datei irgendwo auf dem Fenster ab oder klicken Sie auf **Datei wählen …**. {app} zeichnet sie mit demselben Code, den seine Erweiterungen verwenden, und zeigt:

- die Vorschau, im Erscheinungsbild, das Sie darüber wählen: aus den Einstellungen, hell oder dunkel;
- die Miniatur in den Größen des Finder, mit ihrem Etikett;
- einen Hinweis, wenn der Finder etwas anderes täte, etwa Apples eigene Vorschau zeigen;
- unter **Details** den Typ der Datei, die Erweiterungen, die antworten würden, und wie lange das Zeichnen gedauert hat.

Nichts wird registriert oder zwischengespeichert, daher ändert das Ausprobieren nichts im Finder.

## Diagnose

![Die Diagnose zeigt, welche Erweiterung für jeden Typ antwortet](/shots/settings-diagnostics.webp "Diagnose")

macOS lässt sich nicht fragen, welche Erweiterung Quick Look für eine Datei nimmt, also sagt die Diagnose es aus den installierten Erweiterungen und Apples Regeln voraus. Geben Sie Endungen, Dateinamen oder Typen wie `net.daringfireball.markdown` in das Suchfeld ein oder klicken Sie auf **Alle Katalogtypen**. Für jeden sehen Sie:

- den Typ, den macOS ihm gibt;
- welche Vorschau und welche Miniatur antworten, die von {app} oder die einer anderen App, und warum;
- andere Apps, deren Erweiterungen denselben Typ wollen.

**Bericht kopieren** kopiert das Ergebnis als Text, etwa für einen Fehlerbericht. **Installierte Übersicht-Erweiterungen** listet jede Erweiterung auf Ihrem Mac auf, wer sie gemacht hat, ob sie eingeschaltet ist und wie viele Typen sie beansprucht.

## Über

![Der Bereich „Über“ mit der Version, der Gruppe „Updates“ und der Software von anderen](/shots/settings-about.webp "Über")

Die Version von {app}, die Gruppe **Updates** und die Software von anderen, die es verwendet, jede mit ihrer Lizenz.

- **Automatisch nach Updates suchen** und **Jetzt suchen:** siehe [Updates](/docs/updates/).

## Was Sie nicht ausschalten können

Passwörter, Tokens und Schlüssel in Text-, Code- und Konfigurationsdateien, etwa in Shell-Startdateien wie `.zshrc`, Konfigurationsprofilen und URLs, werden immer maskiert, egal wie der Schalter steht. In einer Code-Vorschau zeigt **Werte zeigen** sie für dieses eine Mal.

Private Schlüssel und Dateien mit Zugangsdaten werden nie gezeigt oder gezeichnet. Keine Einstellung ändert das; siehe [Datenschutz und Sicherheit](/docs/privacy-security/).

## Wo die Einstellungen liegen

Im App-Group-Container `~/Library/Group Containers/{group}/`. Die Erweiterungen lesen sie bei jedem Zeichnen, also gilt eine Änderung für die nächste Vorschau, die Sie öffnen.
