---
title: Miniatyrer i Finder
description: Läsbara Finder-symboler för text, kod, Markdown, 3D-utskrifter och mer.
section: files
order: 2
---

Finder ritar en symbol för varje fil. Med {app} visar symbolerna för filer den känner till vad de innehåller, så att du ser skillnad på dem utan att öppna dem.

![Finder-symboler för Markdown-, kod- och G-code-filer ritade av {app}](/shots/finder-thumbnails.webp "Miniatyrer i ett Finder-fönster")

## Vad som får en miniatyr

- **Text, kod, konfiguration och Markdown:** de första raderna i färg på ett ljust kort, med filändelsen som märke. Markdown visar sin titel och sina första stycken; frontmatter får en egen rad.
- **Filer utan filändelse:** Dockerfile, LICENSE, punktfiler och skript får samma kort när de innehåller text. Binärfiler behåller sin vanliga symbol.
- **3D-utskrift:** ett 3MF-projekt visar bilden av sin platta, G-code sin verktygsbana och STL sin modell.
- **Arkiv, paket och media:** bilder som sparats i filen, till exempel en apps symbol eller ett skivomslag.
- **Hemligheter:** privata nycklar och filer med inloggningsuppgifter ritas aldrig; de behåller sin vanliga symbol. Kubernetes Secrets, `secrets.yaml`-filer och värden för lösenord eller token i YAML-, JSON- och TOML-filer ritas med bara sina nycklar.

## När macOS ritar symbolen i stället

macOS fortsätter att rita vissa typer själv, ofta `.py`, `.md`, `.json`, `.log`, `.txt` och `.csv`, särskilt filer som den redan hade ritat innan {app} installerades; att logga ut och in igen kan ändra det. De symbolerna är Apples: de visar filen som den är, en privat nyckel inräknad, och utan rättelsen av turkisk text som {app} gör. Skyddet av hemligheter gäller bara de symboler och förhandsvisningar som {app} ritar. Panelen **Diagnostik** i appen visar vilket tillägg varje typ går till.

## Varför miniatyrer alltid är ljusa

Finder talar inte om för ett tillägg om din Mac är i ljust eller mörkt läge, och den sparar de miniatyrer den redan har ritat. Därför är miniatyrer ett neutralt ljust kort, som Apples egna, och de ändras inte med inställningarna i {app}.

## Rita miniatyrer på nytt

Finder sparar miniatyrer tills en fil ändras. Om du vill få alla ritade på nytt, till exempel efter att du uppdaterat {app}, kör du detta i Terminal:

```sh
qlmanage -r cache
```

Starta sedan om Finder: håll ned <kbd>⌥</kbd>, kontroll-klicka på Finder i Dock och välj **Starta om**.

## Stäng av miniatyrer

Stäng av miniatyrobjekten för {app} i Systeminställningar, så som det beskrivs i [Slå på tilläggen](/docs/enable-extensions/). Finder går tillbaka till sina egna symboler.
