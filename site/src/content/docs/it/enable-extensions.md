---
title: Attiva le estensioni
description: Permetti a macOS di usare le anteprime e le miniature di {app}, in Impostazioni di Sistema.
section: start
order: 2
---

macOS esegue le estensioni Quick Look di un’app solo dopo che le hai attivate. {app} ha un’estensione di anteprima per ogni famiglia di file e alcune per le miniature, così puoi tenere esattamente quelle che vuoi.

## Attivale

1. Apri **Impostazioni di Sistema**.
2. Scegli **Generali**, poi **Elementi login ed estensioni**.
3. Scorri fino a **Estensioni**. Se l’elenco è ordinato per app, scegli **Per categoria**.
4. Fai clic sul pulsante informazioni <kbd>ⓘ</kbd> accanto a **Quick Look**.
5. Attiva gli elementi di {app} che vuoi, poi fai clic su **Fine**.

L’app {app} ha un pulsante **Apri Elementi login ed estensioni** che ti porta direttamente al passo 3.

Ora seleziona un file nel Finder, per esempio una nota Markdown o un progetto 3MF, e premi <kbd>Spazio</kbd>.

## Quali elementi ci sono

| Elemento | Cosa mostra |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notebook Jupyter, Mermaid |
| Code | Codice sorgente, configurazione, log, diff, dotfile, file `.env`, JSON |
| Plain | File senza estensione e file che nessun altro reclama |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV e TSV, property list, file di localizzazione, SQLite, HAR |
| Archive and Package | Archivi, programmi di installazione, immagini disco, app, binari |
| Media, Design, Ebook, Diagram | Le famiglie con questi nomi |
| Folder | Il contenuto delle cartelle |
| Thumbnails | Icone del Finder per testo, codice, Markdown, stampe 3D e altro |

L’elenco preciso cresce a ogni [versione](/docs/file-types/).

## Disattiva una famiglia

Disattiva il suo elemento nello stesso elenco. Il Finder torna all’anteprima che macOS ha per quei file, o all’icona semplice. Puoi anche disattivare le famiglie nell’app, nelle [Impostazioni](/docs/settings/).

## Quando {app} non è nell’elenco

- Controlla che {app} sia nella cartella **Applicazioni** e aprilo una volta.
- Apri Terminale, esegui `qlmanage -r` e guarda di nuovo.
- Ancora assente? Vedi [Risoluzione dei problemi](/docs/troubleshooting/).
