---
title: "Installa {app}"
description: Scarica l’app, spostala in Applicazioni e aprila una volta.
section: start
order: 1
---

## Cosa ti serve

- Un Mac con chip Apple e macOS {macos} o successivo.
- Qualche minuto per [attivare le estensioni](/docs/enable-extensions/) dopo il primo avvio.

## Scarica l’immagine disco

1. Scarica l’immagine disco (DMG) dalla [pagina principale](/#install). Tutte le versioni, con i loro checksum, sono anche nella [pagina delle release su GitHub](https://github.com/haliloncen/dikiz/releases).
2. Aprila e trascina {app} nella cartella **Applicazioni**.
3. Espelli l’immagine disco.

Apple ha verificato e notarizzato {app}, che porta una firma Developer ID: per questo Gatekeeper lo lascia aprire senza avvisi.

## Oppure installa con Homebrew

```sh
brew install --cask {tap}
```

{app} si aggiorna da solo, quindi `brew upgrade` lo lascia stare, a meno che tu non aggiunga `--greedy`. Vedi [Aggiornamenti](/docs/updates/).

## Aprila una volta

Apri {app} dalla cartella Applicazioni. macOS registra le sue estensioni Quick Look la prima volta che l’app si apre; non serve tenerla aperta. Nell’app cambi le impostazioni e vedi quale anteprima risponde per ogni file.

Poi [attiva le estensioni](/docs/enable-extensions/) in Impostazioni di Sistema.

> [!TIP]
> Tieni {app} in Applicazioni. macOS cerca le estensioni Quick Look nelle app che ha registrato; se sposti l’app, aprila un’altra volta dalla nuova posizione.
