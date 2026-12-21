---
title: Pytania i odpowiedzi
description: Cena, Maki, podglądy Apple, inne aplikacje do Quick Look i nazwa.
section: help
order: 2
---

## Czy {app} coś kosztuje?

Nie. {app} jest darmowa i ma otwarty kod na licencji [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Zobacz [O aplikacji](/about/).

## Na jakich Macach działa?

Na każdym Macu z czipem Apple i macOS {macos} lub nowszym. Od macOS 15 stare wtyczki Quick Look (`.qlgenerator`) nie są już wczytywane; {app} korzysta z nowszych rozszerzeń Quick Look, które je zastąpiły.

## Skąd go wziąć?

Pobierz obraz dysku ze [strony głównej](/#install) albo zainstaluj go przez Homebrew. [Instalacja {app}](/docs/install/) prowadzi przez oba sposoby. Potem {app} sam dba o swoje uaktualnienia; zobacz [Uaktualnienia](/docs/updates/).

## Czy zastępuje podglądy Apple?

Tylko tam, gdzie robi to lepiej. Pliki, które macOS już dobrze pokazuje, takie jak zdjęcia, pliki PDF, dokumenty Office i wideo, pozostają bez zmian. Dla Markdownu, JSON, zwykłego tekstu i kilku innych typów macOS ma własny podgląd; {app} też o nie prosi, a macOS decyduje, którego używa Finder. Zobacz [Obsługiwane typy plików](/docs/file-types/).

## Czy działa z innymi aplikacjami do Quick Look?

Tak, ale gdy dwie aplikacje chcą obsługiwać ten sam typ, macOS wybiera jedną. Wyłącz niechciane rozszerzenia w Ustawieniach systemowych; zobacz [Rozwiązywanie problemów](/docs/troubleshooting/).

## Czy czyta moje pliki albo coś wysyła?

Czyta plik tylko po to, by narysować jego podgląd, w piaskownicy Apple, a podglądy nigdy niczego nie wczytują z sieci. Sama aplikacja tylko sprawdza uaktualnienia, a to możesz wyłączyć. Niczego nie zbiera. Zobacz [Prywatność i bezpieczeństwo](/docs/privacy-security/).

## Czy może edytować pliki?

Nie. Quick Look tylko pokazuje pliki; {app} nigdy ich nie zmienia.

## Dlaczego miniaturka jest jasna, gdy mój Mac jest ciemny?

Finder nie mówi rozszerzeniom, jakiego wyglądu używa, i zachowuje narysowane miniaturki, więc miniaturki to neutralna jasna karta. Podglądy za to podążają za wyglądem Twojego Maca. Zobacz [Miniaturki w Finderze](/docs/thumbnails/).

## Czy mogę poprosić o nowy typ pliku?

Tak: otwórz zgłoszenie na [GitHubie](https://github.com/haliloncen/dikiz/issues). Strona [Obsługiwane typy plików](/docs/file-types/) pokazuje, co {app} pokazuje teraz, a co jest zaplanowane na później.

## Co znaczy nazwa?

*{app}* to po turecku szybkie zerknięcie przez szparę, a do tego właśnie służy Quick Look.
