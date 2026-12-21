---
title: Rozwiązywanie problemów
description: Co zrobić, gdy podgląd się nie pojawia, wygląda źle albo pochodzi z innej aplikacji.
section: help
order: 1
---

## Plik nie ma podglądu albo ma tylko prosty

Przejdź tę listę od góry; większość problemów kończy się na pierwszym lub drugim kroku.

1. **Rozszerzenie jest wyłączone.** Otwórz Ustawienia systemowe › Ogólne › Rzeczy otwierane podczas logowania i rozszerzenia › Quick Look i sprawdź, czy pozycja {app} dla tej rodziny jest włączona. Zobacz [Włączanie rozszerzeń](/docs/enable-extensions/).
2. **Rodzina jest wyłączona w aplikacji.** Otwórz {app} i sprawdź jej przełącznik w [Ustawieniach](/docs/settings/).
3. **Quick Look jeszcze tego nie zauważył.** Kliknij **Odśwież Szybki przegląd** w sekcji Ogólne {app} albo przeładuj listę rozszerzeń Quick Look i jego miniatury w Terminalu:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Potem uruchom ponownie Findera: przytrzymaj <kbd>⌥</kbd>, kliknij Findera w Docku z klawiszem Control i wybierz **Uruchom ponownie**.
4. **{app} nie jest tam, gdzie spodziewa się jej macOS.** Upewnij się, że jest w folderze **Aplikacje**, i otwórz ją raz.
5. **Odpowiada inny podgląd.** Sekcja Diagnostyka w aplikacji pokazuje, które rozszerzenie odpowiada za plik; zobacz niżej.

## Pojawia się podgląd innej aplikacji

Gdy dwie aplikacje mają rozszerzenie dla tego samego typu, macOS wybiera jedno. W Ustawieniach systemowych › Ogólne › Rzeczy otwierane podczas logowania i rozszerzenia › Quick Look wyłącz rozszerzenia drugiej aplikacji dla typów, które ma pokazywać {app}, a potem uruchom `qlmanage -r`.

## Markdown, JSON albo zwykły tekst nadal wyglądają jak podgląd Apple

macOS ma własne podglądy dla Markdownu, JSON, XML, list właściwości i zwykłego tekstu. {app} prosi o te typy, ale to macOS decyduje, który podgląd wygrywa, i może się to zmienić między wersjami macOS. Sekcja Diagnostyka w {app} pokazuje, który odpowiada. Modele STL, OBJ i PLY trafiają do {app}, dopóki w sekcji Ogólne włączona jest opcja **Podgląd plików STL, OBJ i PLY w {app}**.

## Pliki `.ts` mają ikonę wideo

macOS nadaje plikom `.ts` typ wideo MPEG, bo tego samego rozszerzenia używają strumienie wideo. {app} zagląda do środka i po naciśnięciu <kbd>Space</kbd> pokazuje TypeScript jako kod, ale miniaturka w Finderze pozostaje ikoną wideo. Pliki `.mts` i `.cts` działają tak samo.

## Miniaturka jest nieaktualna

Finder zachowuje narysowane miniaturki. Uruchom `qlmanage -r cache` i uruchom ponownie Findera; zobacz [Miniaturki w Finderze](/docs/thumbnails/).

## Duży plik pokazuje tylko początek

To limit dla dużych plików, a uwaga na górze mówi, ile pokazano. Aby zobaczyć całość, otwórz plik w aplikacji.

## Plik informuje, że jego zawartość nie jest pokazywana

{app} rozpoznała klucz prywatny albo plik z danymi logowania i celowo ukrywa go przed wzrokiem. Zobacz [Prywatność i bezpieczeństwo](/docs/privacy-security/).

## Sprawdź z Terminala

Aby zobaczyć podgląd bez Findera, uruchom:

```sh
qlmanage -p ~/Desktop/notes.md
```

Zamknij okno klawiszem <kbd>Esc</kbd>. Aby wyświetlić rozszerzenia podglądu {app} tak, jak widzi je macOS:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

`+` przed nazwą oznacza, że je włączyłeś, a `-`, że je wyłączyłeś.
