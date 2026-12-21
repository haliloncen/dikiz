---
title: Aggiornamenti
description: Come {app} si tiene aggiornato, come controllare da te e cosa cambia con Homebrew.
section: app
order: 3
---

## Aggiornamenti automatici

Mentre {app} è aperto, controlla una volta al giorno se c’è una nuova versione. Le estensioni funzionano senza l’app, quindi forse la apri di rado: il controllo avviene allora la prossima volta che la apri. Una nuova versione viene scaricata in background e installata quando esci da {app}. Le estensioni fanno parte dell’app e si aggiornano con lei, e {app} aggiorna Quick Look una volta dopo ogni aggiornamento.

Ogni aggiornamento è firmato. {app} verifica la firma prima di estrarre qualsiasi cosa e rifiuta un aggiornamento che non corrisponde. L’elenco delle versioni arriva da `dikiz.halil.works`, l’aggiornamento stesso dalle [release del progetto su GitHub](https://github.com/haliloncen/dikiz/releases).

## Controllare da te

Apri {app} e fai clic su **Controlla ora** in **Aggiornamenti**, dentro Info, oppure scegli **Controlla aggiornamenti…** dal menu {app}. La finestra di aggiornamento ti dice che {app} è aggiornato, oppure mostra la nuova versione con le sue novità e propone di installarla. Info dice anche quando {app} ha controllato l’ultima volta.

## Disattivare i controlli

Disattiva **Controlla automaticamente gli aggiornamenti** in Info. {app} non chiede più nulla finché non fai clic su **Controlla ora**. Nient’altro in {app} usa la rete, e anteprime e miniature non lo fanno mai; vedi [Privacy e sicurezza](/docs/privacy-security/).

## Homebrew

Se hai installato {app} con Homebrew, si aggiorna comunque da solo come descritto qui. Per questo `brew upgrade` lo lascia stare; per aggiornarlo anche con Homebrew, aggiungi `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Le due strade installano la stessa app firmata.
