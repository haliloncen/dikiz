---
title: Avinstallera {app}
description: Ta bort appen, dess inställningar och dess miniatyrer, och ge Finder tillbaka sina egna förhandsvisningar.
section: help
order: 3
---

## Ta bort appen

1. Öppna {app} och stäng av **Förhandsvisa STL-, OBJ- och PLY-filer med {app}** under Allmänt. Apples egna 3D-förhandsvisningar kommer tillbaka; annars skulle macOS låta dem vara avstängda även när appen är borttagen.
2. Avsluta {app} om den är öppen.
3. Flytta {app} från **Program** till papperskorgen.
4. Läs in Quick Look och dess miniatyrer på nytt i Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Starta om Finder: håll ned <kbd>⌥</kbd>, kontroll-klicka på Finder i Dock och välj **Starta om**.

Finder går tillbaka till de förhandsvisningar och symboler som macOS har för de filerna. Om du installerade med Homebrew kör du `brew uninstall --cask {tap}` i stället för steg 2 och 3.

> [!WARNING]
> Om {app} redan är borttagen och STL-, OBJ- eller PLY-filer saknar 3D-förhandsvisning, slå på Apples igen i Terminal med `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Ta bort inställningarna

Inställningarna finns i appgruppens behållare. Om du vill ta bort dem också flyttar du den här mappen till papperskorgen när appen är borta:

```text
~/Library/Group Containers/{group}
```

Välj **Gå › Gå till mapp** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>) i Finder, klistra in sökvägen och flytta mappen till papperskorgen. Med Homebrew tar `brew uninstall --zap --cask {tap}` bort appen tillsammans med dess inställningar och cacheminnen.

> [!TIP]
> Om du vill sluta använda {app} ett tag utan att ta bort den stänger du av dess objekt i Systeminställningar › Allmänt › Inloggningsobjekt och tillägg › Quick Look.
