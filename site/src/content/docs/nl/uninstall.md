---
title: "{app} verwijderen"
description: Verwijder de app, de instellingen en de miniaturen, en geef de Finder zijn eigen voorvertoningen terug.
section: help
order: 3
---

## De app verwijderen

1. Open {app} en schakel **Toon STL-, OBJ- en PLY-bestanden met {app}** in Algemeen uit. De eigen 3D-voorvertoningen van Apple komen terug; anders zou macOS ze uitgeschakeld laten, ook nadat de app weg is.
2. Stop {app} als de app open is.
3. Sleep {app} van **Programma’s** naar de prullenmand.
4. Laad Quick Look en de miniaturen opnieuw in Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Start de Finder opnieuw: houd <kbd>⌥</kbd> ingedrukt, klik met de Control-toets ingedrukt op de Finder in het Dock en kies **Start opnieuw**.

De Finder gaat terug naar de voorvertoningen en symbolen die macOS voor die bestanden heeft. Heb je met Homebrew geïnstalleerd, voer dan `brew uninstall --cask {tap}` uit in plaats van stap 2 en 3.

> [!WARNING]
> Is {app} al verwijderd en hebben STL-, OBJ- of PLY-bestanden geen 3D-voorvertoning, schakel die van Apple dan weer in met `pluginkit -e default -i com.apple.HydraQLPreviewExtension` in Terminal.

## De instellingen verwijderen

De instellingen staan in de app-groepcontainer. Om ze ook te verwijderen, sleep je deze map naar de prullenmand nadat de app weg is:

```text
~/Library/Group Containers/{group}
```

Kies in de Finder **Ga › Ga naar map** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), plak het pad en sleep de map naar de prullenmand. Met Homebrew verwijdert `brew uninstall --zap --cask {tap}` de app samen met zijn instellingen en caches.

> [!TIP]
> Wil je {app} een tijdje niet gebruiken zonder de app te verwijderen, schakel dan de onderdelen uit in Systeeminstellingen › Algemeen › Inlogonderdelen en extensies › Quick Look.
