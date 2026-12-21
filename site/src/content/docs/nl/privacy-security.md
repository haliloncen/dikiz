---
title: Privacy en beveiliging
description: Wat {app} leest, wat het nooit doet en hoe het geheimen uit het zicht houdt.
section: app
order: 2
---

Quick Look opent bestanden die je nog niet hebt geopend, soms bestanden die je net hebt gedownload. {app} is zo gebouwd dat naar een bestand kijken altijd veilig is.

## Het netwerk: alleen het zoeken naar updates

De extensies van {app} draaien in de sandbox van Apple en laden nooit iets van internet: Mermaid, formules en diagrammen worden getekend door code in de app. Drie extensies (Markdown, Diagram en Media) hebben Apples recht op uitgaande netwerkverbindingen alleen omdat WebKit, dat hun pagina’s tekent, zonder dat zijn hulpprocessen niet kan starten. Elk verzoek van die pagina’s wordt tegengehouden door een lijst met inhoudsregels en een Content-Security-Policy, dus er wordt niets opgehaald.

De app zelf doet maar één soort verzoek: eens per dag, terwijl hij open is, vraagt hij `dikiz.halil.works` of er een nieuwe versie is, en hij downloadt een update van de releases van het project op GitHub. Zoals bij elke updatecontrole vertelt het verzoek de server welke versie van {app} en van macOS je hebt, en niets over je bestanden. Je kunt het zoeken uitschakelen; zie [Updates](/docs/updates/). {app} heeft geen analyse en stuurt verder niets naar wie dan ook.

## Niets in een bestand wordt uitgevoerd

- Scripts in Markdown-, HTML- en SVG-bestanden draaien niet; alleen de eigen tekencode van {app} draait.
- XML-bestanden laden geen externe definities of entiteiten.
- Archieven worden gelezen, nooit naar de schijf uitgepakt, en niets erin wordt door een andere app geopend.
- Binaries worden als data gelezen: hun architecturen en bibliotheken worden getoond, maar er wordt geen code geladen.

## Geheime bestanden worden nooit getoond

Voordat {app} tekst toont, controleert het aan de hand van inhoud en naam of het bestand een geheim bevat:

- privésleutels (PEM-, OpenSSH- en PuTTY-sleutels) en bestanden met namen zoals `id_rsa` of `id_ed25519`;
- `kubeconfig`-bestanden met clientsleutels of tokens;
- AWS-inloggegevens en `.netrc`-, `.pgpass`- en `.htpasswd`-bestanden;
- `.key`-, `.p8`-, `.p12`- en `.pem`-bestanden die een privésleutel bevatten.

Voor deze bestanden toont de voorvertoning alleen een kaart die zegt dat de inhoud niet wordt getoond, en er wordt geen miniatuur getekend. Dit kan niet worden uitgeschakeld.

De controle geldt voor alles wat een voorvertoning toont, niet alleen voor het begin van het bestand: het einde van een lang log, een bestand in een archief, de gedecodeerde delen van een webarchief of notebook en de tekst van een diagram.

## Verborgen waarden

- `.env`-bestanden en sjablonen zoals `.env.example` tonen hun sleutels, met de waarden verborgen tot je op **Toon waarden** klikt. Je kunt dit wijzigen bij [Instellingen](/docs/settings/).
- Cookies in HAR-bestanden, wachtwoorden in configuratieprofielen en sleutels in VPN-bestanden worden ook verborgen.
- Kubernetes-Secret-manifesten en bestanden met namen zoals `secrets.yaml` tonen hun sleutels met alle waarden verborgen; waarden van wachtwoorden, tokens en API-sleutels in andere YAML-, JSON-, TOML- en INI-bestanden worden op dezelfde manier verborgen. **Toon waarden** maakt ze zichtbaar.
- In alle andere tekst-, code- en configuratiebestanden, ook in opstartbestanden van de shell zoals `.zshrc`, property lists, Markdown en bestanden in archieven, worden bekende tokenformaten (zoals tokens van GitHub, Slack en Stripe en AWS-toegangssleutels), wachtwoorden in URL’s en de waarden van variabelen met een naam als wachtwoord of token altijd verborgen, hoe de instelling ook staat. In een codevoorvertoning maakt **Toon waarden** ze zichtbaar voor die ene keer kijken.

## Waar macOS het bestand toont

Sommige typen blijven bij de eigen extensies van Apple: macOS houdt de voorvertoningen van `.txt`, `.csv` en `.svg`, en vaak de miniaturen van `.py`, `.md`, `.json` en `.log` (zie [Miniaturen in de Finder](/docs/thumbnails/)). Wat Apple toont, valt buiten de bescherming van {app}: een privésleutel in zo’n bestand kan in de voorvertoning of het symbool verschijnen, en de SVG-voorvertoning van Apple kan afbeeldingen en stijlen van internet laden.

## Archieven met trucs

Archiefvoorvertoningen waarschuwen voor items met `../` of absolute paden, namen met tekens van rechts naar links en archieven die bij het uitpakken ver boven hun grootte uit zouden groeien. Archieven in archieven worden hooguit twee niveaus diep geopend, en elke lijst heeft een grens voor tijd, items en bytes.

## Logs

{app} schrijft naar het systeemlog alleen wat helpt om een fout te vinden, zoals hoe lang een voorvertoning duurde. Paden en bestandsinhoud zijn als privé gemarkeerd, dus ze verschijnen niet in logs die je deelt.
