---
title: Instellingen
description: Het instellingenvenster van {app}, gedeelte voor gedeelte, en waar je keuzes bewaard worden.
section: app
order: 1
---

Open {app} vanuit je map Programma’s om de instellingen te wijzigen. Het venster heeft vijf gedeelten in de navigatiekolom, en <kbd>⌘</kbd><kbd>1</kbd> tot en met <kbd>⌘</kbd><kbd>5</kbd> springen ertussen. Een wijziging geldt meteen: de extensies lezen de instellingen elke keer dat ze tekenen, dus de volgende voorvertoning die je opent volgt haar. De app hoeft niet open te blijven.

## Algemeen

![Het gedeelte Algemeen van het instellingenvenster van {app}](/shots/settings-general.webp "Algemeen")

- **Thema:** **Automatisch** volgt de weergave van je Mac; **Licht** en **Donker** houden voorvertoningen in één weergave. Miniaturen zijn altijd licht.
- **Codelettergrootte:** de grootte van tekst in codevoorvertoningen, van 9 tot 24 punten.
- **Toon regelnummers** in codevoorvertoningen.
- **Maskeer waarden in .env-bestanden:** staat in het begin aan; zie [Privacy en beveiliging](/docs/privacy-security/).
- **Miniaturen voor platte en onbekende tekstbestanden:** Finder-symbolen voor dotfiles en andere tekstbestanden zonder bekend type.
- **Open Inlogonderdelen en extensies…** opent de Quick Look-lijst van Systeeminstellingen, waar je [de extensies inschakelt](/docs/enable-extensions/).
- **Toon de {app}-balk onder voorvertoningen:** staat in het begin aan. Een dunne regel onder elke voorvertoning met het symbool en de naam van {app} en de soort en grootte van het bestand, zodat je ziet dat {app} de voorvertoning tekende. Kleine voorvertoningen, zoals de kolomweergave van de Finder, tonen hem niet, en miniaturen nooit.
- **Vernieuw Snelle weergave** start de miniaturenagent van de Finder opnieuw en leegt zijn cache, zodat bestandstypen die macOS tekende voordat {app} er was, naar {app} gaan. {app} doet dit zelf één keer na elke installatie en elke update.
- **Toon STL-, OBJ- en PLY-bestanden met {app}:** staat in het begin aan. Het schakelt de eigen 3D-voorvertoning van Apple uit voor je gebruikersaccount, zodat {app} deze modellen toont. Schakel het uit om ze aan Apple terug te geven, en ook voordat je {app} verwijdert: zie [{app} verwijderen](/docs/uninstall/).
- **Herstel standaardwaarden** zet elke instelling terug zoals ze in het begin was.

## Families

![Het gedeelte Families, met een schakelaar voor elke bestandsfamilie](/shots/settings-families.webp "Families")

Elke bestandsfamilie heeft een schakelaar, met de bestandssoorten die ze dekt en of ze voorvertoningen, miniaturen of allebei tekent. Een uitgeschakelde familie weigert haar bestanden, en de Finder toont de voorvertoning die macOS ervoor heeft, of hun gewone symbool. **Alles aan** en **Alles uit** schakelen alle families tegelijk.

Wil je een type liever aan een andere app laten, schakel dan de extensie van {app} uit in Systeeminstellingen; zie [De extensies inschakelen](/docs/enable-extensions/).

## Probeer een bestand

![Probeer een bestand met een GDScript-bestand, zijn miniaturen en tijden](/shots/settings-try-file.webp "Probeer een bestand")

Sleep een bestand ergens op het venster of klik op **Kies bestand…**. {app} tekent het met dezelfde code die zijn extensies gebruiken en toont:

- de voorvertoning, in de weergave die je erboven kiest: die van de instellingen, licht of donker;
- de miniatuur in de formaten van de Finder, met zijn label;
- een melding als de Finder iets anders zou doen, zoals de voorvertoning van Apple tonen;
- onder **Details** het type van het bestand, de extensies die zouden antwoorden en hoe lang het tekenen duurde.

Niets wordt geregistreerd of in de cache bewaard, dus een bestand proberen verandert niets in de Finder.

## Diagnose

![Diagnose, die laat zien welke extensie voor elk type antwoordt](/shots/settings-diagnostics.webp "Diagnose")

Je kunt macOS niet vragen welke extensie Quick Look voor een bestand gebruikt, dus Diagnose voorspelt het uit de geïnstalleerde extensies en de regels van Apple. Typ extensies, bestandsnamen of typen zoals `net.daringfireball.markdown` in het zoekveld, of klik op **Alle catalogustypen**. Voor elk ervan zie je:

- het type dat macOS eraan geeft;
- welke voorvertoning en welke miniatuur antwoorden, die van {app} of van een andere app, en waarom;
- andere apps waarvan de extensies hetzelfde type willen.

**Kopieer rapport** kopieert het resultaat als tekst, voor een foutmelding. **Geïnstalleerde Snelle weergave-extensies** toont elke extensie op je Mac, wie haar maakte, of ze aan staat en hoeveel typen ze claimt.

## Over

![Het gedeelte Over, met de versie, de groep Updates en de software van anderen](/shots/settings-about.webp "Over")

De versie van {app}, de groep **Updates** en de software van anderen die hij gebruikt, elk met zijn licentie.

- **Zoek automatisch naar updates** en **Zoek nu:** zie [Updates](/docs/updates/).

## Wat je niet kunt uitschakelen

Wachtwoorden, tokens en sleutels in tekst-, code- en configuratiebestanden, zoals opstartbestanden van de shell (`.zshrc`), configuratieprofielen en URL’s, worden altijd gemaskeerd, of de schakelaar nu aan of uit staat. In een codevoorvertoning maakt **Toon waarden** ze zichtbaar voor die ene keer kijken.

Privésleutels en bestanden met inloggegevens worden nooit getoond of getekend. Geen instelling verandert dat; zie [Privacy en beveiliging](/docs/privacy-security/).

## Waar de instellingen staan

In de app-groepcontainer `~/Library/Group Containers/{group}/`. De extensies lezen ze elke keer dat ze tekenen, dus een wijziging geldt voor de volgende voorvertoning die je opent.
