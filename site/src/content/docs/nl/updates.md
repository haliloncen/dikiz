---
title: Updates
description: Hoe {app} zichzelf bijwerkt, hoe je zelf zoekt en wat er verandert met Homebrew.
section: app
order: 3
---

## Automatische updates

Zolang {app} open is, zoekt hij eens per dag naar een nieuwe versie. De extensies werken zonder de app, dus misschien open je hem zelden: het zoeken gebeurt dan de volgende keer dat je hem opent. Een nieuwe versie wordt op de achtergrond gedownload en geïnstalleerd als je {app} afsluit. De extensies horen bij de app en worden samen met hem bijgewerkt, en {app} vernieuwt Quick Look één keer na elke update.

Elke update is ondertekend. {app} controleert de handtekening voordat hij iets uitpakt, en weigert een update die niet klopt. De lijst met versies komt van `dikiz.halil.works`, de update zelf van de [releases van het project op GitHub](https://github.com/haliloncen/dikiz/releases).

## Zelf zoeken

Open {app} en klik op **Zoek nu** onder **Updates** in het onderdeel Over, of kies **Zoek naar updates…** in het menu {app}. Het updatevenster zegt dat {app} bij is, of toont de nieuwe versie met wat er veranderd is en biedt aan haar te installeren. Het onderdeel Over laat ook zien wanneer {app} voor het laatst gezocht heeft.

## Het zoeken uitschakelen

Schakel **Zoek automatisch naar updates** in het onderdeel Over uit. {app} vraagt dan niets meer tot je op **Zoek nu** klikt. Niets anders in {app} gebruikt het netwerk, en voorvertoningen en miniaturen doen dat nooit; zie [Privacy en beveiliging](/docs/privacy-security/).

## Homebrew

Heb je {app} met Homebrew geïnstalleerd, dan werkt hij zichzelf toch bij zoals hier beschreven. Daarom laat `brew upgrade` hem met rust; voeg `--greedy` toe om hem ook via Homebrew bij te werken:

```sh
brew upgrade --cask --greedy {tap}
```

Beide wegen installeren dezelfde ondertekende app.
