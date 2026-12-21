---
title: Frågor och svar
description: Pris, Mac-datorer, Apples egna förhandsvisningar, andra Quick Look-appar och namnet.
section: help
order: 2
---

## Kostar {app} något?

Nej. {app} är gratis och öppen källkod under licensen [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Se [Om](/about/).

## Vilka Mac-datorer fungerar den på?

Alla Mac-datorer med Apple-chip och macOS {macos} eller senare. Sedan macOS 15 läses de gamla Quick Look-insticksprogrammen (`.qlgenerator`) inte längre in; {app} bygger på de nyare Quick Look-tilläggen som ersatte dem.

## Var får jag tag på den?

Hämta skivavbilden från [startsidan](/#install) eller installera med Homebrew. [Installera {app}](/docs/install/) går igenom båda. Sedan håller {app} sig själv uppdaterad; se [Uppdateringar](/docs/updates/).

## Ersätter den Apples förhandsvisningar?

Bara där den gör det bättre. Filer som macOS redan visar bra, som bilder, PDF:er, Office-dokument och video, lämnas i fred. För Markdown, JSON, vanlig text och några andra typer har macOS en egen förhandsvisning; {app} ber om dem också, och macOS bestämmer vilken Finder använder. Se [Filtyper som stöds](/docs/file-types/).

## Fungerar den med andra Quick Look-appar?

Ja, men när två appar vill ha samma typ väljer macOS en av dem. Stäng av de tillägg du inte vill ha i Systeminställningar; se [Felsökning](/docs/troubleshooting/).

## Läser den mina filer eller skickar något?

Den läser en fil bara för att rita dess förhandsvisning, i Apples sandlåda, och förhandsvisningar hämtar aldrig något från nätverket. Själva appen söker bara efter uppdateringar, och det kan du stänga av. Den samlar inget. Se [Integritet och säkerhet](/docs/privacy-security/).

## Kan den redigera filer?

Nej. Quick Look visar bara filer; {app} ändrar dem aldrig.

## Varför är en miniatyr ljus när min Mac är mörk?

Finder talar inte om för tilläggen vilket utseende den har, och den sparar de miniatyrer den redan har ritat, så miniatyrer är ett neutralt ljust kort. Förhandsvisningar följer däremot utseendet på din Mac. Se [Miniatyrer i Finder](/docs/thumbnails/).

## Kan jag önska en filtyp?

Ja: öppna ett ärende på [GitHub](https://github.com/haliloncen/dikiz/issues). Sidan [Filtyper som stöds](/docs/file-types/) visar vad {app} visar nu och vad som är planerat till senare.

## Vad betyder namnet?

*{app}* är turkiska för en snabb titt genom en springa, och det är precis vad Quick Look är till för.
