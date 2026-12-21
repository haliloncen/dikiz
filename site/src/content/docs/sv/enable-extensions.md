---
title: Slå på tilläggen
description: Låt macOS använda förhandsvisningarna och miniatyrerna från {app}, i Systeminställningar.
section: start
order: 2
---

macOS kör en apps Quick Look-tillägg först när du har slagit på dem. {app} har ett förhandsvisningstillägg för varje filfamilj och några för miniatyrer, så att du kan behålla exakt de du vill ha.

## Slå på dem

1. Öppna **Systeminställningar**.
2. Välj **Allmänt** och sedan **Inloggningsobjekt och tillägg**.
3. Rulla till **Tillägg**. Om listan är sorterad efter app väljer du **Efter kategori**.
4. Klicka på infoknappen <kbd>ⓘ</kbd> bredvid **Quick Look**.
5. Slå på de objekt för {app} som du vill ha och klicka sedan på **Klar**.

Appen {app} har knappen **Öppna Inloggningsobjekt och tillägg** som tar dig direkt till steg 3.

Markera nu en fil i Finder, till exempel en Markdown-anteckning eller ett 3MF-projekt, och tryck på <kbd>Space</kbd>.

## Vilka objekt som finns

| Objekt | Vad det förhandsvisar |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, Jupyter-anteckningsböcker, Mermaid |
| Code | Källkod, konfiguration, loggar, diffar, punktfiler, `.env`-filer, JSON |
| Plain | Filer utan filändelse och filer som inget annat gör anspråk på |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV och TSV, egenskapslistor, lokaliseringsfiler, SQLite, HAR |
| Archive och Package | Arkiv, installerare, skivavbilder, appar, binärfiler |
| Media, Design, Ebook, Diagram | Familjerna med de namnen |
| Folder | Innehållet i mappar |
| Miniatyrer | Finder-symboler för text, kod, Markdown, 3D-utskrifter och mer |

Den exakta listan växer med varje [version](/docs/file-types/).

## Stäng av en familj

Stäng av dess objekt i samma lista. Finder går tillbaka till den förhandsvisning som macOS har för de filerna, eller till den vanliga symbolen. Du kan också stänga av familjer i appen, under [Inställningar](/docs/settings/).

## När {app} inte finns i listan

- Kontrollera att {app} ligger i mappen **Program** och öppna den en gång.
- Öppna Terminal och kör `qlmanage -r`, och titta sedan igen.
- Saknas den fortfarande? Se [Felsökning](/docs/troubleshooting/).
