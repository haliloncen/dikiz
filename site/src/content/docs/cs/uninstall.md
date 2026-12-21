---
title: Odinstalace {app}
description: Odstraňte aplikaci, její nastavení a miniatury a vraťte Finderu jeho vlastní náhledy.
section: help
order: 3
---

## Odstraňte aplikaci

1. Otevřete {app} a v sekci Obecné vypněte **Náhledy souborů STL, OBJ a PLY v {app}**. Vrátí se vlastní 3D náhledy Applu; jinak by je macOS nechal vypnuté i po smazání aplikace.
2. Ukončete {app}, pokud je otevřená.
3. Přesuňte {app} ze složky **Aplikace** do Koše.
4. Znovu načtěte Quick Look a jeho miniatury v Terminálu:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Spusťte Finder znovu: podržte <kbd>⌥</kbd>, klikněte na Finder v Docku se stisknutou klávesou Control a vyberte **Spustit znovu**.

Finder se vrátí k náhledům a ikonám, které pro ty soubory má macOS. Pokud jste instalovali pomocí Homebrew, spusťte místo kroků 2 a 3 `brew uninstall --cask {tap}`.

> [!WARNING]
> Pokud je {app} už smazaný a soubory STL, OBJ nebo PLY nemají 3D náhled, zapněte náhled Applu znovu v Terminálu příkazem `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Odstraňte její nastavení

Nastavení je uložené v kontejneru skupiny aplikací. Chcete-li ho odstranit také, přesuňte po odstranění aplikace tuto složku do Koše:

```text
~/Library/Group Containers/{group}
```

Ve Finderu vyberte **Otevřít › Otevřít složku** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), vložte cestu a přesuňte složku do Koše. S Homebrew odstraní `brew uninstall --zap --cask {tap}` aplikaci i s jejím nastavením a mezipamětí.

> [!TIP]
> Chcete-li {app} na čas přestat používat bez odstranění, vypněte její položky v Nastavení systému › Obecné › Položky při přihlášení a rozšíření › Quick Look.
