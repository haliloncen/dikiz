---
title: Uaktualnienia
description: Jak {app} sam się uaktualnia, jak sprawdzić to samodzielnie i co zmienia się przy Homebrew.
section: app
order: 3
---

## Automatyczne uaktualnienia

Gdy {app} jest otwarty, raz dziennie sprawdza, czy jest nowa wersja. Rozszerzenia działają bez aplikacji, więc być może rzadko ją otwierasz: sprawdzenie odbywa się wtedy przy następnym otwarciu. Nowa wersja pobiera się w tle i instaluje, gdy zamykasz {app}. Rozszerzenia są częścią aplikacji i uaktualniają się razem z nią, a {app} odświeża Quick Look raz po każdym uaktualnieniu.

Każde uaktualnienie jest podpisane. {app} sprawdza podpis, zanim cokolwiek rozpakuje, i odrzuca uaktualnienie, które się nie zgadza. Lista wersji pochodzi z `dikiz.halil.works`, a samo uaktualnienie z [wydań projektu na GitHubie](https://github.com/haliloncen/dikiz/releases).

## Sprawdzanie samodzielne

Otwórz {app} i kliknij **Sprawdź teraz** w grupie **Uaktualnienia** w sekcji O programie albo wybierz **Sprawdź uaktualnienia…** z menu {app}. Okno uaktualnienia mówi, że {app} jest aktualny, albo pokazuje nową wersję z listą zmian i proponuje jej instalację. Sekcja O programie pokazuje też, kiedy {app} ostatnio sprawdzał.

## Wyłączanie sprawdzania

Wyłącz **Sprawdzaj uaktualnienia automatycznie** w sekcji O programie. {app} niczego już nie pyta, dopóki nie klikniesz **Sprawdź teraz**. Nic innego w {app} nie korzysta z sieci, a podglądy i miniatury nigdy tego nie robią; zobacz [Prywatność i bezpieczeństwo](/docs/privacy-security/).

## Homebrew

Jeśli zainstalowałeś {app} przez Homebrew, i tak uaktualnia się sam, jak opisano tutaj. Dlatego `brew upgrade` go pomija; aby uaktualniać go także przez Homebrew, dodaj `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Obie drogi instalują tę samą podpisaną aplikację.
