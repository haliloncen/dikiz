---
title: Fragen und Antworten
description: Preis, Macs, Apples eigene Vorschauen, andere Quick-Look-Apps und der Name.
section: help
order: 2
---

## Kostet {app} etwas?

Nein. {app} ist kostenlos und Open Source unter der Lizenz [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Siehe [Über](/about/).

## Auf welchen Macs läuft es?

Auf jedem Mac mit Apple Chip und macOS {macos} oder neuer. Seit macOS 15 werden die alten Quick-Look-Plug-ins (`.qlgenerator`) nicht mehr geladen; {app} baut auf den neueren Quick-Look-Erweiterungen auf, die sie ersetzt haben.

## Wo bekomme ich es?

Laden Sie das Disk-Image von der [Startseite](/#install) oder installieren Sie es mit Homebrew. [{app} installieren](/docs/install/) führt Sie durch beides. Danach hält sich {app} selbst aktuell; siehe [Updates](/docs/updates/).

## Ersetzt es Apples Vorschauen?

Nur dort, wo es besser ist. Dateien, die macOS schon gut zeigt, etwa Fotos, PDFs, Office-Dokumente und Videos, bleiben unberührt. Für Markdown, JSON, reinen Text und einige andere Typen hat macOS eine eigene Vorschau; {app} fragt auch nach ihnen, und macOS entscheidet, welche der Finder nimmt. Siehe [Unterstützte Dateitypen](/docs/file-types/).

## Funktioniert es mit anderen Quick-Look-Apps?

Ja, aber wenn zwei Apps denselben Typ wollen, wählt macOS eine aus. Schalten Sie die Erweiterungen, die Sie nicht wollen, in den Systemeinstellungen aus; siehe [Fehlerbehebung](/docs/troubleshooting/).

## Liest es meine Dateien oder sendet es etwas?

Es liest eine Datei nur, um ihre Vorschau zu zeichnen, in Apples Sandbox, und Vorschauen laden nie etwas aus dem Netzwerk. Die App selbst sucht nur nach Updates, und das können Sie ausschalten. Es sammelt nichts. Siehe [Datenschutz und Sicherheit](/docs/privacy-security/).

## Kann es Dateien bearbeiten?

Nein. Quick Look zeigt Dateien nur an; {app} ändert sie nie.

## Warum ist eine Miniatur hell, wenn mein Mac dunkel ist?

Der Finder sagt Erweiterungen nicht, in welchem Erscheinungsbild er ist, und er behält die Miniaturen, die er gezeichnet hat; darum sind Miniaturen eine neutrale helle Karte. Vorschauen folgen dagegen dem Erscheinungsbild Ihres Mac. Siehe [Finder-Miniaturen](/docs/thumbnails/).

## Kann ich mir einen Dateityp wünschen?

Ja: Eröffnen Sie ein Issue auf [GitHub](https://github.com/haliloncen/dikiz/issues). Die Seite [Unterstützte Dateitypen](/docs/file-types/) zeigt, was {app} jetzt zeigt und was für später geplant ist.

## Was bedeutet der Name?

*{app}* ist Türkisch für einen kurzen Blick durch einen Spalt, und genau dafür ist Quick Look da.
