---
title: Risoluzione dei problemi
description: Cosa fare quando un’anteprima non compare, si vede male o arriva da un’altra app.
section: help
order: 1
---

## Un file non mostra un’anteprima, o ne mostra una semplice

Segui questo elenco dall’alto; la maggior parte dei problemi si risolve al primo o al secondo passo.

1. **L’estensione è disattivata.** Apri Impostazioni di Sistema › Generali › Elementi login ed estensioni › Quick Look e controlla che l’elemento di {app} per quella famiglia sia attivo. Vedi [Attiva le estensioni](/docs/enable-extensions/).
2. **La famiglia è disattivata nell’app.** Apri {app} e controlla il suo interruttore nelle [Impostazioni](/docs/settings/).
3. **Quick Look non se ne è ancora accorto.** Fai clic su **Aggiorna Quick Look** nella sezione Generali di {app}, oppure ricarica l’elenco delle estensioni di Quick Look e le sue miniature nel Terminale:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Poi riapri il Finder: tieni premuto <kbd>⌥</kbd>, fai clic sul Finder nel Dock tenendo premuto Control e scegli **Riapri**.
4. **{app} non è dove macOS se lo aspetta.** Assicurati che sia in **Applicazioni** e aprilo una volta.
5. **Risponde un’altra anteprima.** La sezione Diagnostica dell’app mostra quale estensione risponde per il file; vedi sotto.

## Compare l’anteprima di un’altra app

Quando due app hanno un’estensione per lo stesso tipo, macOS ne sceglie una. In Impostazioni di Sistema › Generali › Elementi login ed estensioni › Quick Look, disattiva le estensioni dell’altra app per i tipi che vuoi far mostrare a {app}, poi esegui `qlmanage -r`.

## Markdown, JSON o testo semplice sembrano ancora l’anteprima di Apple

macOS ha le sue anteprime per Markdown, JSON, XML, elenchi di proprietà e testo semplice. {app} chiede questi tipi, ma è macOS a decidere quale anteprima vince, e questo può cambiare da una versione di macOS all’altra. La sezione Diagnostica di {app} ti dice quale risponde. I modelli STL, OBJ e PLY vanno a {app} finché **Mostra i file STL, OBJ e PLY con {app}** è attivo in Generali.

## I file `.ts` mostrano un’icona video

macOS assegna ai file `.ts` il tipo video MPEG, perché la stessa estensione si usa per i flussi video. {app} guarda dentro e mostra il TypeScript come codice quando premi <kbd>Spazio</kbd>, ma la miniatura del Finder resta l’icona video. I file `.mts` e `.cts` funzionano allo stesso modo.

## Una miniatura non è aggiornata

Il Finder conserva le miniature che ha disegnato. Esegui `qlmanage -r cache` e riapri il Finder; vedi [Miniature del Finder](/docs/thumbnails/).

## Un file grande mostra solo l’inizio

È il limite per i file grandi, e la nota in alto dice quanto viene mostrato. Per vedere tutto, apri il file in un’app.

## Un file dice che il suo contenuto non viene mostrato

{app} ha riconosciuto una chiave privata o un file di credenziali e lo tiene fuori dalla vista apposta. Vedi [Privacy e sicurezza](/docs/privacy-security/).

## Controlla da Terminale

Per vedere un’anteprima senza il Finder, esegui:

```sh
qlmanage -p ~/Desktop/notes.md
```

Chiudi la finestra con <kbd>Esc</kbd>. Per elencare le estensioni di anteprima di {app} come le vede macOS:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Un `+` davanti a un nome significa che l’hai attivata, un `-` che l’hai disattivata.
