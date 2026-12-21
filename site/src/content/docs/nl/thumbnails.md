---
title: Miniaturen in de Finder
description: Leesbare Finder-symbolen voor tekst, code, Markdown, 3D-prints en meer.
section: files
order: 2
---

De Finder tekent voor elk bestand een symbool. Met {app} tonen de symbolen van de bestanden die het kent wat erin zit, zodat je ze uit elkaar houdt zonder ze te openen.

![Finder-symbolen van Markdown-, code- en G-code-bestanden, getekend door {app}](/shots/finder-thumbnails.webp "Miniaturen in een Finder-venster")

## Wat een miniatuur krijgt

- **Tekst, code, configuratie en Markdown:** de eerste regels in kleur op een lichte kaart, met de extensie als label. Markdown toont de titel en de eerste alinea’s; frontmatter krijgt een eigen regel.
- **Bestanden zonder extensie:** Dockerfile, LICENSE, dotfiles en scripts krijgen dezelfde kaart als ze tekst bevatten. Binaire bestanden houden hun gewone symbool.
- **3D-printen:** een 3MF-project toont de afbeelding van de plaat, G-code het printpad en STL het model.
- **Archieven, pakketten en media:** afbeeldingen die in het bestand zijn bewaard, zoals het symbool van een app of een albumhoes.
- **Geheimen:** privésleutels en bestanden met inloggegevens worden nooit getekend; ze houden hun gewone symbool. Kubernetes-Secrets, `secrets.yaml`-bestanden en waarden van wachtwoorden of tokens in YAML-, JSON- en TOML-bestanden worden alleen met hun sleutels getekend.

## Als macOS het symbool zelf tekent

Sommige typen blijft macOS zelf tekenen, vaak `.py`, `.md`, `.json`, `.log`, `.txt` en `.csv`, vooral bestanden die het al had getekend voordat {app} werd geïnstalleerd; af- en weer aanmelden kan dat veranderen. Die symbolen zijn van Apple: ze tonen het bestand zoals het is, een privésleutel inbegrepen, en zonder de correctie van {app} voor Turkse tekst. De geheimenbescherming van {app} geldt alleen voor de symbolen en voorvertoningen die {app} tekent. Het onderdeel **Diagnose** van de app laat zien naar welke extensie elk type gaat.

## Waarom miniaturen altijd licht zijn

De Finder vertelt een extensie niet of je Mac licht of donker is, en bewaart de miniaturen die hij heeft getekend. Daarom zijn miniaturen een neutrale lichte kaart, net als die van Apple, en veranderen ze niet mee met de instellingen van {app}.

## Miniaturen opnieuw tekenen

De Finder bewaart miniaturen tot een bestand verandert. Om ze allemaal opnieuw te laten tekenen, bijvoorbeeld na een update van {app}, voer je dit uit in Terminal:

```sh
qlmanage -r cache
```

Start daarna de Finder opnieuw: houd <kbd>⌥</kbd> ingedrukt, klik met de Control-toets ingedrukt op de Finder in het Dock en kies **Start opnieuw**.

## Miniaturen uitschakelen

Schakel de miniatuuronderdelen van {app} uit in Systeeminstellingen, zoals beschreven bij [De extensies inschakelen](/docs/enable-extensions/). De Finder gaat terug naar zijn eigen symbolen.
