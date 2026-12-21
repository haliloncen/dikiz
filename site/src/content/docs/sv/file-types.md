---
title: Filtyper som stöds
description: Varje filsort som {app} visar, med sina filändelser och versionen som ger den.
section: files
order: 1
---

**1.0** markerar filsorterna som den första versionen visar, **Senare** de som är planerade efter den. Tryck på <kbd>⌘</kbd><kbd>F</kbd> för att hitta en filändelse på sidan, eller på <kbd>/</kbd> för att söka i all dokumentation.

## Markdown och dokument

<div data-types="markdown"></div>

## Kod och konfiguration

<div data-types="code"></div>

## 3D-utskrift och CAD

<div data-types="3d-printing"></div>

## Arkiv, appar och paket

<div data-types="archives"></div>

## Data och tabeller

<div data-types="data"></div>

## Media och design

<div data-types="media"></div>

## E-böcker och serier

<div data-types="books"></div>

## Diagram

<div data-types="diagrams"></div>

## Text, mappar och resten

<div data-types="text"></div>

## Filer som {app} lämnar åt macOS

macOS visar redan de här bra, så {app} ber inte om dem: foton och bilder som PNG, JPEG, HEIC, WebP och GIF; PDF och HTML; Office- och iWork-dokument; MP3-, AAC- och WAV-ljud; MP4- och MOV-video; TTF- och OTF-typsnitt; USDZ-modeller.

## När macOS behåller en typ för sig själv

För några typer har macOS en egen förhandsvisning: Markdown, JSON, XML, egenskapslistor och vanlig text, samt STL-, OBJ- och PLY-modeller. {app} ber om dem också, men macOS bestämmer vilken förhandsvisning Finder använder. Appens diagnostik visar vilken som svarade; se [Inställningar](/docs/settings/).

> [!NOTE]
> macOS ger `.ts`-filer typen MPEG-video. {app} tittar inuti och förhandsvisar TypeScript som kod, men Finders miniatyr för de här filerna förblir videosymbolen.
