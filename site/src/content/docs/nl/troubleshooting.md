---
title: Problemen oplossen
description: Wat je doet als een voorvertoning niet verschijnt, er verkeerd uitziet of van een andere app komt.
section: help
order: 1
---

## Een bestand toont geen voorvertoning, of een eenvoudige

Loop deze lijst van boven naar beneden af; de meeste problemen zijn bij de eerste of tweede stap opgelost.

1. **De extensie staat uit.** Open Systeeminstellingen › Algemeen › Inlogonderdelen en extensies › Quick Look en controleer of het onderdeel van {app} voor die familie aanstaat. Zie [De extensies inschakelen](/docs/enable-extensions/).
2. **De familie staat uit in de app.** Open {app} en controleer de schakelaar bij [Instellingen](/docs/settings/).
3. **Quick Look heeft het nog niet gemerkt.** Klik op **Vernieuw Snelle weergave** in het gedeelte Algemeen van {app}, of laad de extensielijst van Quick Look en zijn miniaturen opnieuw in Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Start daarna de Finder opnieuw: houd <kbd>⌥</kbd> ingedrukt, klik met de Control-toets ingedrukt op de Finder in het Dock en kies **Start opnieuw**.
4. **{app} staat niet waar macOS de app verwacht.** Zorg dat de app in **Programma’s** staat en open hem één keer.
5. **Een andere voorvertoning antwoordt.** Het gedeelte Diagnose van de app laat zien welke extensie voor het bestand antwoordt; zie hieronder.

## In plaats daarvan verschijnt de voorvertoning van een andere app

Als twee apps een extensie voor hetzelfde type hebben, kiest macOS er één. Schakel in Systeeminstellingen › Algemeen › Inlogonderdelen en extensies › Quick Look de extensies van de andere app uit voor de typen die {app} moet tonen, en voer daarna `qlmanage -r` uit.

## Markdown, JSON of platte tekst zien er nog uit als de voorvertoning van Apple

macOS heeft eigen voorvertoningen voor Markdown, JSON, XML, property lists en platte tekst. {app} vraagt om deze typen, maar macOS beslist welke voorvertoning wint, en dat kan per macOS-versie veranderen. Het gedeelte Diagnose van {app} vertelt je welke antwoordt. STL-, OBJ- en PLY-modellen gaan naar {app} zolang **Toon STL-, OBJ- en PLY-bestanden met {app}** in Algemeen aan staat.

## `.ts`-bestanden tonen een videosymbool

macOS geeft `.ts`-bestanden het type MPEG-video, omdat dezelfde extensie voor videostreams wordt gebruikt. {app} kijkt erin en toont TypeScript als code wanneer je op de <kbd>spatiebalk</kbd> drukt, maar de miniatuur in de Finder blijft het videosymbool. `.mts`- en `.cts`-bestanden werken net zo.

## Een miniatuur is verouderd

De Finder bewaart miniaturen die hij heeft getekend. Voer `qlmanage -r cache` uit en start de Finder opnieuw; zie [Miniaturen in de Finder](/docs/thumbnails/).

## Een groot bestand toont alleen het begin

Dat is de grens voor grote bestanden, en de melding bovenaan zegt hoeveel er getoond wordt. Open het bestand in een app om alles te zien.

## Een bestand meldt dat de inhoud niet wordt getoond

{app} heeft een privésleutel of een bestand met inloggegevens herkend en houdt het met opzet uit het zicht. Zie [Privacy en beveiliging](/docs/privacy-security/).

## Controleren vanuit Terminal

Voer dit uit om een voorvertoning zonder de Finder te zien:

```sh
qlmanage -p ~/Desktop/notes.md
```

Sluit het venster met <kbd>Esc</kbd>. Om de voorvertoningsextensies van {app} te tonen zoals macOS ze ziet:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Een `+` voor een naam betekent dat je de extensie hebt ingeschakeld, een `-` dat je haar hebt uitgeschakeld.
