---
title: Privacy e sicurezza
description: Cosa legge {app}, cosa non fa mai e come tiene i segreti fuori dalla vista.
section: app
order: 2
---

Quick Look apre file che non hai ancora aperto, a volte file che hai appena scaricato. {app} è fatto in modo che guardare un file sia sempre sicuro.

## La rete: solo il controllo degli aggiornamenti

Le estensioni di {app} girano nella sandbox di Apple e non caricano mai nulla da internet: Mermaid, le formule e i diagrammi sono disegnati da codice dentro l’app. Tre estensioni (Markdown, Diagram e Media) hanno il permesso di rete in uscita di Apple solo perché WebKit, che disegna le loro pagine, senza di esso non può avviare i suoi processi di supporto. Ogni richiesta di quelle pagine è bloccata da un elenco di regole sui contenuti e da una Content-Security-Policy, quindi non viene scaricato nulla.

L’app stessa fa un solo tipo di richiesta: una volta al giorno, mentre è aperta, chiede a `dikiz.halil.works` se c’è una nuova versione, e scarica l’aggiornamento dalle release del progetto su GitHub. Come ogni controllo degli aggiornamenti, la richiesta dice al server la versione di {app} e quella di macOS, e niente sui tuoi file. Puoi disattivare il controllo; vedi [Aggiornamenti](/docs/updates/). {app} non ha analisi e non invia nient’altro da nessuna parte.

## Nulla di un file viene eseguito

- Gli script nei file Markdown, HTML e SVG non vengono eseguiti; gira solo il codice di disegno di {app}.
- I file XML non caricano definizioni o entità esterne.
- Gli archivi vengono letti, mai estratti sul disco, e nulla al loro interno viene aperto da un’altra app.
- I binari vengono letti come dati: architetture e librerie sono elencate, ma nessun codice viene caricato.

## I file segreti non vengono mai mostrati

Prima di mostrare qualsiasi testo, {app} controlla se il file contiene un segreto, in base al contenuto e al nome:

- chiavi private (chiavi PEM, OpenSSH e PuTTY) e file con nomi come `id_rsa` o `id_ed25519`;
- file `kubeconfig` con chiavi client o token;
- credenziali AWS e file `.netrc`, `.pgpass` e `.htpasswd`;
- file `.key`, `.p8`, `.p12` e `.pem` che contengono una chiave privata.

Per questi file l’anteprima mostra solo una scheda che dice che il contenuto non viene mostrato, e nessuna miniatura viene disegnata. Non si può disattivare.

Il controllo copre tutto ciò che un’anteprima mostra, non solo l’inizio del file: la fine di un log lungo, un file dentro un archivio, le parti decodificate di un archivio web o di un notebook e il testo di un diagramma.

## Valori nascosti

- I file `.env` e i modelli come `.env.example` mostrano le chiavi, con i valori nascosti finché non fai clic su **Mostra valori**. Puoi cambiarlo nelle [Impostazioni](/docs/settings/).
- Anche i cookie nei file HAR, le password nei profili di configurazione e le chiavi nei file VPN vengono nascosti.
- I manifest dei Secret di Kubernetes e i file con nomi come `secrets.yaml` mostrano le chiavi con tutti i valori nascosti; i valori di password, token e chiavi API negli altri file YAML, JSON, TOML e INI vengono nascosti allo stesso modo. **Mostra valori** li rivela.
- In tutti gli altri file di testo, di codice e di configurazione, compresi i file di avvio della shell come `.zshrc`, le liste di proprietà, il Markdown e i file dentro gli archivi, i formati di token noti (come i token di GitHub, Slack e Stripe e le chiavi di accesso AWS), le password negli URL e i valori delle variabili con un nome da password o da token vengono sempre nascosti, qualunque sia l’impostazione. In un’anteprima del codice, **Mostra valori** li rivela per quella sola occhiata.

## Dove è macOS a mostrare il file

Alcuni tipi restano alle estensioni di Apple: macOS tiene le anteprime di `.txt`, `.csv` e `.svg`, e spesso le miniature di `.py`, `.md`, `.json` e `.log` (vedi [Miniature del Finder](/docs/thumbnails/)). Ciò che mostra Apple è fuori dalla protezione di {app}: una chiave privata in un file del genere può comparire nella sua anteprima o nella sua icona, e l’anteprima SVG di Apple può caricare immagini e stili da internet.

## Archivi che tentano trucchi

Le anteprime degli archivi avvisano di voci con `../` o percorsi assoluti, di nomi con caratteri da destra a sinistra e di archivi che, estratti, crescerebbero ben oltre la loro dimensione. Gli archivi dentro gli archivi vengono aperti al massimo per due livelli, e ogni elenco ha un limite di tempo, di voci e di byte.

## Log

{app} scrive nel log di sistema solo ciò che aiuta a trovare un guasto, come quanto ha impiegato un’anteprima. Percorsi e contenuti dei file sono contrassegnati come privati, quindi non compaiono nei log che condividi.
