---
title: "{app} installeren"
description: Download de app, zet hem in Programma’s en open hem één keer.
section: start
order: 1
---

## Wat je nodig hebt

- Een Mac met Apple silicon en macOS {macos} of nieuwer.
- Een paar minuten om na de eerste keer openen [de extensies in te schakelen](/docs/enable-extensions/).

## De schijfkopie downloaden

1. Download de schijfkopie (DMG) van de [startpagina](/#install). Alle versies, met hun controlesommen, staan ook op de [releasepagina op GitHub](https://github.com/haliloncen/dikiz/releases).
2. Open hem en sleep {app} naar je map **Programma’s**.
3. Werp de schijfkopie uit.

Apple heeft {app} gecontroleerd en genotariseerd, en de app draagt een Developer ID-handtekening; daarom laat Gatekeeper hem zonder waarschuwing openen.

## Of installeren met Homebrew

```sh
brew install --cask {tap}
```

{app} werkt zichzelf bij, dus `brew upgrade` laat hem met rust, tenzij je `--greedy` toevoegt. Zie [Updates](/docs/updates/).

## Eén keer openen

Open {app} vanuit je map Programma’s. macOS registreert de Quick Look-extensies de eerste keer dat de app opent; je hoeft hem niet open te laten. In de app wijzig je instellingen en zie je welke voorvertoning voor welk bestand antwoordt.

[Schakel daarna de extensies in](/docs/enable-extensions/) in Systeeminstellingen.

> [!TIP]
> Laat {app} in Programma’s staan. macOS zoekt Quick Look-extensies in de apps die het heeft geregistreerd; verplaats je de app, open hem dan nog een keer vanaf de nieuwe plek.
