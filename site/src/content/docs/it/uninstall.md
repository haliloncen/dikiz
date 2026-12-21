---
title: "Disinstalla {app}"
description: Rimuovi l’app, le sue impostazioni e le sue miniature, e restituisci al Finder le sue anteprime.
section: help
order: 3
---

## Rimuovi l’app

1. Apri {app} e disattiva **Mostra i file STL, OBJ e PLY con {app}** in Generali. Tornano le anteprime 3D di Apple; altrimenti macOS le lascerebbe disattivate anche dopo aver eliminato l’app.
2. Esci da {app} se è aperto.
3. Sposta {app} da **Applicazioni** al Cestino.
4. Ricarica Quick Look e le sue miniature in Terminale:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Riapri il Finder: tieni premuto <kbd>⌥</kbd>, fai clic sul Finder nel Dock tenendo premuto Control e scegli **Riapri**.

Il Finder torna alle anteprime e alle icone che macOS ha per quei file. Se hai installato con Homebrew, esegui `brew uninstall --cask {tap}` al posto dei passi 2 e 3.

> [!WARNING]
> Se {app} è già stato eliminato e i file STL, OBJ o PLY non hanno anteprima 3D, riattiva quella di Apple nel Terminale con `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Rimuovi le sue impostazioni

Le impostazioni stanno nel contenitore del gruppo di app. Per rimuovere anche quelle, sposta questa cartella nel Cestino dopo aver tolto l’app:

```text
~/Library/Group Containers/{group}
```

Nel Finder scegli **Vai › Vai alla cartella** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), incolla il percorso e sposta la cartella nel Cestino. Con Homebrew, `brew uninstall --zap --cask {tap}` rimuove l’app insieme alle sue impostazioni e alle sue cache.

> [!TIP]
> Per smettere di usare {app} per un po’ senza rimuoverlo, disattiva i suoi elementi in Impostazioni di Sistema › Generali › Elementi login ed estensioni › Quick Look.
