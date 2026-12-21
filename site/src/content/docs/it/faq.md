---
title: Domande e risposte
description: Prezzo, Mac, le anteprime di Apple, altre app per Quick Look e il nome.
section: help
order: 2
---

## {app} costa qualcosa?

No. {app} è gratuito e open source con licenza [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Vedi [Informazioni](/about/).

## Su quali Mac funziona?

Su qualsiasi Mac con chip Apple e macOS {macos} o successivo. Da macOS 15 i vecchi plug-in di Quick Look (`.qlgenerator`) non vengono più caricati; {app} si basa sulle estensioni Quick Look più recenti che li hanno sostituiti.

## Dove lo trovo?

Scarica l’immagine disco dalla [pagina principale](/#install) o installalo con Homebrew. [Installa {app}](/docs/install/) ti guida in entrambi i casi. Dopo, {app} si tiene aggiornato da solo; vedi [Aggiornamenti](/docs/updates/).

## Sostituisce le anteprime di Apple?

Solo dove fa meglio. I file che macOS mostra già bene, come foto, PDF, documenti Office e video, restano come sono. Per Markdown, JSON, testo semplice e pochi altri tipi macOS ha una propria anteprima; anche {app} li chiede, e macOS decide quale usa il Finder. Vedi [Tipi di file supportati](/docs/file-types/).

## Funziona con altre app per Quick Look?

Sì, ma quando due app vogliono lo stesso tipo, macOS ne sceglie una. Disattiva in Impostazioni di Sistema le estensioni che non vuoi; vedi [Risoluzione dei problemi](/docs/troubleshooting/).

## Legge i miei file o invia qualcosa?

Legge un file solo per disegnarne l’anteprima, nella sandbox di Apple, e le anteprime non caricano mai nulla dalla rete. L’app stessa controlla solo gli aggiornamenti, e puoi disattivarlo. Non raccoglie nulla. Vedi [Privacy e sicurezza](/docs/privacy-security/).

## Può modificare i file?

No. Quick Look mostra soltanto i file; {app} non li cambia mai.

## Perché una miniatura è chiara quando il mio Mac è scuro?

Il Finder non dice alle estensioni quale aspetto sta usando, e conserva le miniature che ha disegnato, quindi le miniature sono una scheda chiara e neutra. Le anteprime invece seguono l’aspetto del tuo Mac. Vedi [Miniature del Finder](/docs/thumbnails/).

## Posso chiedere un tipo di file?

Sì: apri una issue su [GitHub](https://github.com/haliloncen/dikiz/issues). La pagina [Tipi di file supportati](/docs/file-types/) mostra cosa {app} mostra ora e cosa è previsto per dopo.

## Cosa significa il nome?

*{app}* in turco significa una rapida occhiata attraverso una fessura, che è proprio lo scopo di Quick Look.
