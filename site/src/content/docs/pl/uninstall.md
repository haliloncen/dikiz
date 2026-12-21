---
title: Odinstalowanie {app}
description: Usuń aplikację, jej ustawienia i miniaturki oraz przywróć Finderowi jego własne podglądy.
section: help
order: 3
---

## Usuń aplikację

1. Otwórz {app} i w sekcji Ogólne wyłącz **Podgląd plików STL, OBJ i PLY w {app}**. Wracają własne podglądy 3D Apple; inaczej macOS zostawiłby je wyłączone nawet po usunięciu aplikacji.
2. Zamknij {app}, jeśli jest otwarta.
3. Przenieś {app} z folderu **Aplikacje** do Kosza.
4. Wczytaj ponownie Quick Look i jego miniaturki w Terminalu:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Uruchom ponownie Findera: przytrzymaj <kbd>⌥</kbd>, kliknij Findera w Docku z klawiszem Control i wybierz **Uruchom ponownie**.

Finder wróci do podglądów i ikon, które macOS ma dla tych plików. Jeśli instalowałeś przez Homebrew, zamiast kroków 2 i 3 uruchom `brew uninstall --cask {tap}`.

> [!WARNING]
> Jeśli {app} jest już usunięty, a pliki STL, OBJ lub PLY nie mają podglądu 3D, włącz z powrotem podgląd Apple w Terminalu poleceniem `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Usuń jej ustawienia

Ustawienia znajdują się w kontenerze grupy aplikacji. Aby je też usunąć, po usunięciu aplikacji przenieś ten folder do Kosza:

```text
~/Library/Group Containers/{group}
```

W Finderze wybierz **Idź › Idź do folderu** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), wklej ścieżkę i przenieś folder do Kosza. Przez Homebrew polecenie `brew uninstall --zap --cask {tap}` usuwa aplikację razem z jej ustawieniami i pamięcią podręczną.

> [!TIP]
> Aby na jakiś czas przestać używać {app} bez jej usuwania, wyłącz jej pozycje w Ustawieniach systemowych › Ogólne › Rzeczy otwierane podczas logowania i rozszerzenia › Quick Look.
