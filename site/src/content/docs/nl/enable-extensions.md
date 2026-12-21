---
title: De extensies inschakelen
description: Laat macOS de voorvertoningen en miniaturen van {app} gebruiken, in Systeeminstellingen.
section: start
order: 2
---

macOS voert de Quick Look-extensies van een app pas uit als je ze inschakelt. {app} heeft één voorvertoningsextensie per bestandsfamilie en een paar voor miniaturen, zodat je precies de extensies kunt houden die je wilt.

## Inschakelen

1. Open **Systeeminstellingen**.
2. Kies **Algemeen** en daarna **Inlogonderdelen en extensies**.
3. Scrol naar **Extensies**. Is de lijst gesorteerd op app, kies dan **Per categorie**.
4. Klik op de infoknop <kbd>ⓘ</kbd> naast **Quick Look**.
5. Schakel de onderdelen van {app} in die je wilt en klik op **Gereed**.

De app {app} heeft een knop **Open Inlogonderdelen en extensies** die je direct naar stap 3 brengt.

Selecteer nu een bestand in de Finder, bijvoorbeeld een Markdown-notitie of een 3MF-project, en druk op de <kbd>spatiebalk</kbd>.

## Welke onderdelen er zijn

| Onderdeel | Wat het toont |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, Jupyter-notebooks, Mermaid |
| Code | Broncode, configuratie, logs, diffs, dotfiles, `.env`-bestanden, JSON |
| Plain | Bestanden zonder extensie en bestanden die verder niemand claimt |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV en TSV, property lists, lokalisatiebestanden, SQLite, HAR |
| Archive and Package | Archieven, installatieprogramma’s, schijfkopieën, apps, binaries |
| Media, Design, Ebook, Diagram | De families met die namen |
| Folder | De inhoud van mappen |
| Thumbnails | Finder-symbolen voor tekst, code, Markdown, 3D-prints en meer |

De precieze lijst groeit met elke [versie](/docs/file-types/).

## Een familie uitschakelen

Schakel het onderdeel uit in dezelfde lijst. De Finder gaat terug naar de voorvertoning die macOS voor die bestanden heeft, of naar het gewone symbool. Je kunt families ook in de app uitschakelen, bij [Instellingen](/docs/settings/).

## Als {app} niet in de lijst staat

- Controleer of {app} in je map **Programma’s** staat en open de app één keer.
- Open Terminal, voer `qlmanage -r` uit en kijk opnieuw.
- Nog steeds niet? Zie [Problemen oplossen](/docs/troubleshooting/).
