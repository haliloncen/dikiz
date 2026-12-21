---
title: Miniature del Finder
description: Icone del Finder leggibili per testo, codice, Markdown, stampe 3D e altro.
section: files
order: 2
---

Il Finder disegna un’icona per ogni file. Con {app}, le icone dei file che conosce mostrano cosa c’è dentro, così li distingui senza aprirli.

![Icone del Finder di file Markdown, codice e G-code disegnate da {app}](/shots/finder-thumbnails.webp "Miniature in una finestra del Finder")

## Cosa ha una miniatura

- **Testo, codice, configurazione e Markdown:** le prime righe a colori su una scheda chiara, con l’estensione come etichetta. Il Markdown mostra il titolo e i primi paragrafi; il frontmatter ha una riga tutta sua.
- **File senza estensione:** Dockerfile, LICENSE, dotfile e script hanno la stessa scheda quando contengono testo. I file binari mantengono la loro icona abituale.
- **Stampa 3D:** un progetto 3MF mostra l’immagine del suo piatto, il G-code il percorso utensile e l’STL il modello.
- **Archivi, pacchetti e media:** le immagini salvate nel file, come l’icona di un’app o la copertina di un album.
- **Segreti:** chiavi private e file di credenziali non vengono mai disegnati; mantengono la loro icona semplice. I Secret di Kubernetes, i file `secrets.yaml` e i valori di password o token nei file YAML, JSON e TOML vengono disegnati solo con le chiavi.

## Quando è macOS a disegnare l’icona

macOS continua a disegnare da sé alcuni tipi, spesso `.py`, `.md`, `.json`, `.log`, `.txt` e `.csv`, soprattutto i file che aveva già disegnato prima che {app} fosse installato; uscire e rientrare nella sessione può cambiare le cose. Quelle icone sono di Apple: mostrano il file così com’è, chiave privata compresa, e senza la correzione di {app} per il testo turco. La protezione dei segreti di {app} copre solo le icone e le anteprime che disegna {app}. La sezione **Diagnostica** dell’app mostra a quale estensione va ogni tipo.

## Perché le miniature sono sempre chiare

Il Finder non dice a un’estensione se il tuo Mac è in modalità chiara o scura, e conserva le miniature che ha disegnato. Per questo le miniature sono una scheda chiara e neutra, come quelle di Apple, e non cambiano con le impostazioni di {app}.

## Ridisegna le miniature

Il Finder conserva le miniature finché un file non cambia. Per farle ridisegnare tutte, per esempio dopo aver aggiornato {app}, esegui questo in Terminale:

```sh
qlmanage -r cache
```

Poi riapri il Finder: tieni premuto <kbd>⌥</kbd>, fai clic sul Finder nel Dock tenendo premuto Control e scegli **Riapri**.

## Disattiva le miniature

Disattiva gli elementi delle miniature di {app} in Impostazioni di Sistema, come descritto in [Attiva le estensioni](/docs/enable-extensions/). Il Finder torna alle sue icone.
