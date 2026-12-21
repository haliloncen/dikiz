---
title: Installera {app}
description: Hämta appen, flytta den till Program och öppna den en gång.
section: start
order: 1
---

## Vad du behöver

- En Mac med Apple-chip och macOS {macos} eller senare.
- Några minuter för att [slå på tilläggen](/docs/enable-extensions/) efter första starten.

## Hämta skivavbilden

1. Hämta skivavbilden (DMG) från [startsidan](/#install). Alla versioner, med sina kontrollsummor, finns också på [versionssidan på GitHub](https://github.com/haliloncen/dikiz/releases).
2. Öppna den och dra {app} till mappen **Program**.
3. Mata ut skivavbilden.

Apple har granskat och notariserat {app}, som bär en Developer ID-signatur, så Gatekeeper låter den öppnas utan varningar.

## Eller installera med Homebrew

```sh
brew install --cask {tap}
```

{app} uppdaterar sig själv, så `brew upgrade` låter den vara om du inte lägger till `--greedy`. Se [Uppdateringar](/docs/updates/).

## Öppna den en gång

Öppna {app} från mappen Program. macOS registrerar dess Quick Look-tillägg första gången appen öppnas; du behöver inte ha den igång. I appen ändrar du inställningar och ser vilken förhandsvisning som svarar för vilken fil.

[Slå sedan på tilläggen](/docs/enable-extensions/) i Systeminställningar.

> [!TIP]
> Behåll {app} i Program. macOS letar efter Quick Look-tillägg i de appar som det har registrerat; om du flyttar appen ska du öppna den en gång till från dess nya plats.
