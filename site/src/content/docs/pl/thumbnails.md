---
title: Miniaturki w Finderze
description: Czytelne ikony w Finderze dla tekstu, kodu, Markdownu, wydruków 3D i innych.
section: files
order: 2
---

Finder rysuje ikonę dla każdego pliku. Z {app} ikony plików, które zna, pokazują, co jest w środku, więc odróżnisz je bez otwierania.

![Ikony plików Markdown, kodu i G-code w Finderze narysowane przez {app}](/shots/finder-thumbnails.webp "Miniaturki w oknie Findera")

## Co dostaje miniaturkę

- **Tekst, kod, konfiguracja i Markdown:** pierwsze wiersze w kolorze na jasnej karcie, z rozszerzeniem jako plakietką. Markdown pokazuje tytuł i pierwsze akapity; frontmatter dostaje osobny wiersz.
- **Pliki bez rozszerzenia:** Dockerfile, LICENSE, dotfiles i skrypty dostają tę samą kartę, jeśli zawierają tekst. Pliki binarne zachowują zwykłą ikonę.
- **Druk 3D:** projekt 3MF pokazuje obraz swojej płyty, G-code ścieżkę narzędzia, a STL swój model.
- **Archiwa, pakiety i multimedia:** obrazy zapisane w pliku, na przykład ikona aplikacji albo okładka albumu.
- **Sekrety:** klucze prywatne i pliki z danymi logowania nigdy nie są rysowane; zachowują zwykłą ikonę. Kubernetes Secrets, pliki `secrets.yaml` oraz wartości haseł i tokenów w plikach YAML, JSON i TOML są rysowane tylko z kluczami.

## Kiedy ikonę rysuje macOS

macOS nadal sam rysuje niektóre typy, często `.py`, `.md`, `.json`, `.log`, `.txt` i `.csv`, zwłaszcza pliki, które narysował, zanim {app} została zainstalowana; wylogowanie się i ponowne zalogowanie może to zmienić. Te ikony pochodzą od Apple: pokazują plik taki, jaki jest, łącznie z kluczem prywatnym, i bez poprawki tekstu tureckiego, którą wprowadza {app}. Ochrona sekretów obejmuje tylko ikony i podglądy, które rysuje {app}. Panel **Diagnostyka** w aplikacji pokazuje, do którego rozszerzenia trafia każdy typ.

## Dlaczego miniaturki są zawsze jasne

Finder nie mówi rozszerzeniu, czy Twój Mac jest w trybie jasnym, czy ciemnym, i zachowuje już narysowane miniaturki. Dlatego miniaturki to neutralna jasna karta, jak te od Apple, i nie zmieniają się razem z ustawieniami {app}.

## Narysuj miniaturki ponownie

Finder zachowuje miniaturki, dopóki plik się nie zmieni. Aby narysować wszystkie od nowa, na przykład po aktualizacji {app}, uruchom w Terminalu:

```sh
qlmanage -r cache
```

Potem uruchom ponownie Findera: przytrzymaj <kbd>⌥</kbd>, kliknij Findera w Docku z klawiszem Control i wybierz **Uruchom ponownie**.

## Wyłącz miniaturki

Wyłącz pozycje miniaturek {app} w Ustawieniach systemowych, jak opisano w [Włączaniu rozszerzeń](/docs/enable-extensions/). Finder wróci do własnych ikon.
