---
title: Impostazioni
description: La finestra delle impostazioni di {app}, sezione per sezione, e dove vengono salvate le tue scelte.
section: app
order: 1
---

Apri {app} dalla cartella Applicazioni per cambiarne le impostazioni. La finestra ha cinque sezioni nella barra laterale, e da <kbd>⌘</kbd><kbd>1</kbd> a <kbd>⌘</kbd><kbd>5</kbd> passano dall’una all’altra. Una modifica vale subito: le estensioni leggono le impostazioni ogni volta che disegnano, quindi la prossima anteprima che apri la segue. L’app non deve restare aperta.

## Generali

![La sezione Generali della finestra delle impostazioni di {app}](/shots/settings-general.webp "Generali")

- **Tema:** **Automatico** segue l’aspetto del tuo Mac; **Chiaro** e **Scuro** tengono le anteprime in un solo aspetto. Le miniature sono sempre chiare.
- **Dimensione codice:** la dimensione del testo nelle anteprime di codice, da 9 a 24 punti.
- **Mostra numeri di riga** nelle anteprime di codice.
- **Maschera i valori nei file .env:** attivo all’inizio; vedi [Privacy e sicurezza](/docs/privacy-security/).
- **Miniature per file di testo semplice e sconosciuti:** icone del Finder per i dotfile e gli altri file di testo senza un tipo noto.
- **Apri Elementi login ed estensioni…** apre l’elenco Quick Look di Impostazioni di Sistema, dove [attivi le estensioni](/docs/enable-extensions/).
- **Mostra la barra di {app} sotto le anteprime:** attivo all’inizio. Una riga sottile sotto ogni anteprima con l’icona e il nome di {app}, il tipo e la dimensione del file, così sai che l’anteprima è di {app}. Non compare nelle anteprime piccole, come la vista a colonne del Finder, né mai nelle miniature.
- **Aggiorna Quick Look** riavvia l’agente delle miniature del Finder e ne svuota la cache, così i tipi di file che macOS disegnava prima dell’installazione di {app} passano a {app}. {app} lo fa da solo una volta dopo ogni installazione e ogni aggiornamento.
- **Mostra i file STL, OBJ e PLY con {app}:** attivo all’inizio. Disattiva l’anteprima 3D di Apple per il tuo account utente, così {app} mostra questi modelli. Disattivalo per restituirli ad Apple, e prima di eliminare {app}: vedi [Disinstalla {app}](/docs/uninstall/).
- **Ripristina predefiniti** riporta ogni impostazione allo stato iniziale.

## Famiglie

![La sezione Famiglie, con un interruttore per ogni famiglia di file](/shots/settings-families.webp "Famiglie")

Ogni famiglia di file ha un interruttore, con i tipi di file che copre e se disegna anteprime, miniature o entrambe. Una famiglia disattivata rifiuta i suoi file, e il Finder mostra l’anteprima che macOS ha per loro, o la loro icona semplice. **Attiva tutto** e **Disattiva tutto** cambiano tutte le famiglie insieme.

Per lasciare invece un tipo a un’altra app, disattiva l’estensione di {app} in Impostazioni di Sistema; vedi [Attiva le estensioni](/docs/enable-extensions/).

## Prova un file

![Prova un file con un file GDScript, le sue miniature e i suoi tempi](/shots/settings-try-file.webp "Prova un file")

Trascina un file in qualsiasi punto della finestra o fai clic su **Scegli file…**. {app} lo disegna con lo stesso codice usato dalle sue estensioni e mostra:

- l’anteprima, nell’aspetto che scegli sopra di essa: quello delle impostazioni, chiaro o scuro;
- la miniatura nelle dimensioni del Finder, con la sua etichetta;
- una nota quando il Finder farebbe altro, per esempio mostrare l’anteprima di Apple;
- in **Dettagli**, il tipo del file, le estensioni che risponderebbero e quanto ha richiesto il disegno.

Nulla viene registrato o messo in cache, quindi provare un file non cambia nulla nel Finder.

## Diagnostica

![Diagnostica, che mostra quale estensione risponde per ogni tipo](/shots/settings-diagnostics.webp "Diagnostica")

Non si può chiedere a macOS quale estensione usa Quick Look per un file, quindi Diagnostica lo prevede dalle estensioni installate e dalle regole di Apple. Scrivi estensioni, nomi di file o tipi come `net.daringfireball.markdown` nel campo di ricerca, oppure fai clic su **Tipi del catalogo**. Per ciascuno vedi:

- il tipo che macOS gli dà;
- quale anteprima e quale miniatura rispondono, quelle di {app} o di un’altra app, e perché;
- le altre app le cui estensioni vogliono lo stesso tipo.

**Copia rapporto** copia il risultato come testo, per una segnalazione di bug. **Estensioni Quick Look installate** elenca ogni estensione sul tuo Mac, chi l’ha fatta, se è attiva e quanti tipi rivendica.

## Info

![La sezione Info, con la versione, il gruppo Aggiornamenti e il software di altri](/shots/settings-about.webp "Info")

La versione di {app}, il gruppo **Aggiornamenti** e il software di altri che usa, ognuno con la sua licenza.

- **Controlla automaticamente gli aggiornamenti** e **Controlla ora:** vedi [Aggiornamenti](/docs/updates/).

## Cosa non puoi disattivare

Password, token e chiavi nei file di testo, di codice e di configurazione, come i file di avvio della shell (`.zshrc`), i profili di configurazione e gli URL, vengono sempre mascherati, qualunque sia la posizione dell’interruttore. In un’anteprima del codice, **Mostra valori** li rivela per quella sola occhiata.

Chiavi private e file di credenziali non vengono mai mostrati né disegnati. Nessuna impostazione lo cambia; vedi [Privacy e sicurezza](/docs/privacy-security/).

## Dove sono salvate le impostazioni

Nel contenitore del gruppo di app `~/Library/Group Containers/{group}/`. Le estensioni le leggono ogni volta che disegnano, quindi una modifica vale per la prossima anteprima che apri.
