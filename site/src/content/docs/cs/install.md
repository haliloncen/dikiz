---
title: Instalace {app}
description: Stáhněte aplikaci, přesuňte ji do Aplikací a jednou ji otevřete.
section: start
order: 1
---

## Co potřebujete

- Mac s čipem Apple a macOS {macos} nebo novějším.
- Pár minut na [zapnutí rozšíření](/docs/enable-extensions/) po prvním spuštění.

## Stáhněte obraz disku

1. Stáhněte obraz disku (DMG) z [hlavní stránky](/#install). Všechny verze s kontrolními součty najdete také na [stránce vydání na GitHubu](https://github.com/haliloncen/dikiz/releases).
2. Otevřete ho a přetáhněte {app} do složky **Aplikace**.
3. Vysuňte obraz disku.

Společnost Apple {app} zkontrolovala a notarizovala a aplikace nese podpis Developer ID, takže ji Gatekeeper nechá otevřít bez varování.

## Nebo nainstalujte pomocí Homebrew

```sh
brew install --cask {tap}
```

{app} se aktualizuje sám, takže ho `brew upgrade` vynechá, pokud nepřidáte `--greedy`. Viz [Aktualizace](/docs/updates/).

## Jednou ji otevřete

Otevřete {app} ze složky Aplikace. macOS zaregistruje její rozšíření Quick Look při prvním otevření aplikace; nemusí stále běžet. V aplikaci měníte nastavení a vidíte, který náhled odpovídá za který soubor.

Pak v Nastavení systému [zapněte rozšíření](/docs/enable-extensions/).

> [!TIP]
> Nechte {app} ve složce Aplikace. macOS hledá rozšíření Quick Look v aplikacích, které zaregistroval; pokud aplikaci přesunete, otevřete ji ještě jednou z nového místa.
