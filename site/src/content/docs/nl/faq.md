---
title: Vragen en antwoorden
description: Prijs, Macs, de voorvertoningen van Apple, andere Quick Look-apps en de naam.
section: help
order: 2
---

## Kost {app} iets?

Nee. {app} is gratis en open source onder de licentie [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Zie [Over](/about/).

## Op welke Macs werkt het?

Op elke Mac met Apple silicon en macOS {macos} of nieuwer. Sinds macOS 15 worden de oude Quick Look-plug-ins (`.qlgenerator`) niet meer geladen; {app} is gebouwd op de nieuwere Quick Look-extensies die ze hebben vervangen.

## Waar haal ik hem?

Download de schijfkopie van de [startpagina](/#install) of installeer hem met Homebrew. [{app} installeren](/docs/install/) helpt je bij allebei. Daarna houdt {app} zichzelf bij; zie [Updates](/docs/updates/).

## Vervangt het de voorvertoningen van Apple?

Alleen waar het beter is. Bestanden die macOS al goed toont, zoals foto’s, pdf’s, Office-documenten en video, blijven ongemoeid. Voor Markdown, JSON, platte tekst en een paar andere typen heeft macOS een eigen voorvertoning; {app} vraagt er ook om, en macOS bepaalt welke de Finder gebruikt. Zie [Ondersteunde bestandstypen](/docs/file-types/).

## Werkt het samen met andere Quick Look-apps?

Ja, maar als twee apps hetzelfde type willen, kiest macOS er één. Schakel de extensies die je niet wilt uit in Systeeminstellingen; zie [Problemen oplossen](/docs/troubleshooting/).

## Leest het mijn bestanden of verstuurt het iets?

Hij leest een bestand alleen om de voorvertoning te tekenen, in de sandbox van Apple, en voorvertoningen laden nooit iets van het netwerk. De app zelf zoekt alleen naar updates, en dat kun je uitschakelen. Hij verzamelt niets. Zie [Privacy en beveiliging](/docs/privacy-security/).

## Kan het bestanden bewerken?

Nee. Quick Look toont bestanden alleen; {app} verandert ze nooit.

## Waarom is een miniatuur licht als mijn Mac donker is?

De Finder vertelt extensies niet welke weergave hij gebruikt, en bewaart de miniaturen die hij heeft getekend, dus miniaturen zijn een neutrale lichte kaart. Voorvertoningen volgen wel de weergave van je Mac. Zie [Miniaturen in de Finder](/docs/thumbnails/).

## Kan ik om een bestandstype vragen?

Ja: open een issue op [GitHub](https://github.com/haliloncen/dikiz/issues). De pagina [Ondersteunde bestandstypen](/docs/file-types/) toont wat {app} nu laat zien en wat voor later gepland is.

## Wat betekent de naam?

*{app}* is Turks voor een snelle blik door een kier, en daar is Quick Look precies voor.
