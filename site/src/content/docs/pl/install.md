---
title: Instalacja {app}
description: Pobierz aplikację, przenieś ją do folderu Aplikacje i otwórz raz.
section: start
order: 1
---

## Czego potrzebujesz

- Maca z czipem Apple i macOS {macos} lub nowszym.
- Kilku minut na [włączenie rozszerzeń](/docs/enable-extensions/) po pierwszym uruchomieniu.

## Pobierz obraz dysku

1. Pobierz obraz dysku (DMG) ze [strony głównej](/#install). Wszystkie wersje z sumami kontrolnymi są też na [stronie wydań na GitHubie](https://github.com/haliloncen/dikiz/releases).
2. Otwórz go i przeciągnij {app} do folderu **Aplikacje**.
3. Wysuń obraz dysku.

Apple sprawdziło {app} i przeprowadziło notaryzację, a aplikacja ma podpis Developer ID, więc Gatekeeper pozwala ją otworzyć bez ostrzeżeń.

## Albo zainstaluj przez Homebrew

```sh
brew install --cask {tap}
```

{app} uaktualnia się sam, więc `brew upgrade` go pomija, chyba że dodasz `--greedy`. Zobacz [Uaktualnienia](/docs/updates/).

## Otwórz ją raz

Otwórz {app} z folderu Aplikacje. macOS rejestruje jej rozszerzenia Quick Look przy pierwszym otwarciu aplikacji; nie musi ona działać cały czas. W aplikacji zmieniasz ustawienia i sprawdzasz, który podgląd odpowiada za który plik.

Następnie [włącz rozszerzenia](/docs/enable-extensions/) w Ustawieniach systemowych.

> [!TIP]
> Trzymaj {app} w folderze Aplikacje. macOS szuka rozszerzeń Quick Look w aplikacjach, które zarejestrował; jeśli przeniesiesz aplikację, otwórz ją jeszcze raz z nowego miejsca.
