---
title: Fehlerbehebung
description: Was zu tun ist, wenn eine Vorschau nicht erscheint, falsch aussieht oder von einer anderen App kommt.
section: help
order: 1
---

## Eine Datei zeigt keine oder nur eine einfache Vorschau

Gehen Sie diese Liste von oben nach unten durch; die meisten Probleme enden beim ersten oder zweiten Schritt.

1. **Die Erweiterung ist aus.** Öffnen Sie Systemeinstellungen › Allgemein › Anmeldeobjekte & Erweiterungen › Quick Look und prüfen Sie, ob der Eintrag von {app} für diese Familie eingeschaltet ist. Siehe [Erweiterungen einschalten](/docs/enable-extensions/).
2. **Die Familie ist in der App aus.** Öffnen Sie {app} und prüfen Sie ihren Schalter unter [Einstellungen](/docs/settings/).
3. **Quick Look hat es noch nicht bemerkt.** Klicken Sie im Bereich „Allgemein“ von {app} auf **Übersicht aktualisieren** oder laden Sie im Terminal die Liste der Erweiterungen und die Miniaturen neu:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Starten Sie danach den Finder neu: Halten Sie <kbd>⌥</kbd> gedrückt, klicken Sie mit gedrückter Control-Taste auf den Finder im Dock und wählen Sie **Neu starten**.
4. **{app} liegt nicht dort, wo macOS es erwartet.** Stellen Sie sicher, dass die App im Ordner **Programme** liegt, und öffnen Sie sie einmal.
5. **Eine andere Vorschau antwortet.** Der Bereich „Diagnose“ der App zeigt, welche Erweiterung für die Datei antwortet; siehe unten.

## Stattdessen erscheint die Vorschau einer anderen App

Wenn zwei Apps eine Erweiterung für denselben Typ haben, wählt macOS eine aus. Schalten Sie unter Systemeinstellungen › Allgemein › Anmeldeobjekte & Erweiterungen › Quick Look die Erweiterungen der anderen App für die Typen aus, die {app} zeigen soll, und führen Sie dann `qlmanage -r` aus.

## Markdown, JSON oder reiner Text sehen noch aus wie Apples Vorschau

macOS hat eigene Vorschauen für Markdown, JSON, XML, Property Lists und reinen Text. {app} fragt nach diesen Typen, aber macOS entscheidet, welche Vorschau gewinnt, und das kann sich von einer macOS-Version zur nächsten ändern. Der Bereich „Diagnose“ von {app} zeigt, welche antwortet. STL-, OBJ- und PLY-Modelle gehen an {app}, solange **STL-, OBJ- und PLY-Dateien mit {app} anzeigen** unter „Allgemein“ eingeschaltet ist.

## `.ts`-Dateien zeigen ein Videosymbol

macOS gibt `.ts`-Dateien den Typ MPEG-Video, weil dieselbe Endung für Videostreams genutzt wird. {app} schaut hinein und zeigt TypeScript als Code, wenn Sie die <kbd>Leertaste</kbd> drücken, aber die Finder-Miniatur bleibt das Videosymbol. `.mts`- und `.cts`-Dateien verhalten sich genauso.

## Eine Miniatur ist veraltet

Der Finder behält Miniaturen, die er gezeichnet hat. Führen Sie `qlmanage -r cache` aus und starten Sie den Finder neu; siehe [Finder-Miniaturen](/docs/thumbnails/).

## Eine große Datei zeigt nur ihren Anfang

Das ist die Grenze für große Dateien, und der Hinweis oben sagt, wie viel gezeigt wird. Um alles zu sehen, öffnen Sie die Datei in einer App.

## Eine Datei sagt, ihr Inhalt werde nicht gezeigt

{app} hat einen privaten Schlüssel oder eine Datei mit Zugangsdaten erkannt und hält sie absichtlich außer Sicht. Siehe [Datenschutz und Sicherheit](/docs/privacy-security/).

## Im Terminal prüfen

Um eine Vorschau ohne Finder zu sehen, führen Sie aus:

```sh
qlmanage -p ~/Desktop/notes.md
```

Schließen Sie das Fenster mit <kbd>Esc</kbd>. Um die Vorschau-Erweiterungen von {app} so aufzulisten, wie macOS sie sieht:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Ein `+` vor einem Namen heißt, dass Sie die Erweiterung eingeschaltet haben, ein `-`, dass Sie sie ausgeschaltet haben.
