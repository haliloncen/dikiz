---
title: Integritet och säkerhet
description: Vad {app} läser, vad den aldrig gör och hur den håller hemligheter utom synhåll.
section: app
order: 2
---

Quick Look öppnar filer som du inte har öppnat än, ibland filer du just har hämtat. {app} är byggd så att det alltid är säkert att titta på en fil.

## Nätverket: bara sökningen efter uppdateringar

Tilläggen i {app} körs i Apples sandlåda och hämtar aldrig något från internet: Mermaid, formler och diagram ritas av kod i appen. Tre tillägg (Markdown, Diagram och Media) har Apples behörighet för utgående nätverk bara för att WebKit, som ritar deras sidor, inte kan starta sina hjälpprocesser utan den. Varje begäran från de sidorna stoppas av en lista med innehållsregler och en Content-Security-Policy, så inget hämtas.

Själva appen gör bara en sorts begäran: en gång om dagen medan den är öppen frågar den `dikiz.halil.works` om det finns en ny version, och hämtar en uppdatering från projektets versioner på GitHub. Som vid varje uppdateringskontroll berättar begäran för servern vilken version av {app} och av macOS du har, och inget om dina filer. Du kan stänga av sökningen; se [Uppdateringar](/docs/updates/). {app} har ingen analys och skickar inget annat någonstans.

## Inget i en fil körs

- Skript i Markdown-, HTML- och SVG-filer körs inte; bara den egna ritkoden i {app} körs.
- XML-filer läser inte in externa definitioner eller entiteter.
- Arkiv läses men packas aldrig upp till disken, och inget i dem öppnas av en annan app.
- Binärfiler läses som data: deras arkitekturer och bibliotek listas, men ingen kod läses in.

## Hemliga filer visas aldrig

Innan någon text visas kontrollerar {app} om filen innehåller en hemlighet, utifrån innehållet och namnet:

- privata nycklar (PEM-, OpenSSH- och PuTTY-nycklar) och filer med namn som `id_rsa` eller `id_ed25519`;
- `kubeconfig`-filer med klientnycklar eller token;
- AWS-inloggningsuppgifter samt `.netrc`-, `.pgpass`- och `.htpasswd`-filer;
- `.key`-, `.p8`-, `.p12`- och `.pem`-filer som innehåller en privat nyckel.

För de här filerna visar förhandsvisningen bara ett kort som säger att innehållet inte visas, och ingen miniatyr ritas. Det går inte att stänga av.

Kontrollen gäller allt som en förhandsvisning visar, inte bara början av filen: slutet av en lång logg, en fil i ett arkiv, de avkodade delarna av ett webbarkiv eller en anteckningsbok och texten i ett diagram.

## Dolda värden

- `.env`-filer och mallar som `.env.example` visar sina nycklar, med värdena dolda tills du klickar på **Visa värden**. Du kan ändra det under [Inställningar](/docs/settings/).
- Cookies i HAR-filer, lösenord i konfigurationsprofiler och nycklar i VPN-filer döljs också.
- Kubernetes Secret-manifest och filer med namn som `secrets.yaml` visar sina nycklar med alla värden dolda; värden för lösenord, token och API-nycklar i andra YAML-, JSON-, TOML- och INI-filer döljs på samma sätt. **Visa värden** visar dem.
- I alla andra text-, kod- och konfigurationsfiler, även skalets startfiler som `.zshrc`, egenskapslistor, Markdown och filer i arkiv, döljs alltid kända tokenformat (till exempel token från GitHub, Slack och Stripe och AWS-åtkomstnycklar), lösenord i URL:er och värdena för variabler som heter som ett lösenord eller en token, oavsett inställning. I en kodförhandsvisning visar **Visa värden** dem för just den titten.

## Där macOS visar filen

Vissa typer stannar hos Apples egna tillägg: macOS behåller förhandsvisningarna av `.txt`, `.csv` och `.svg`, och ofta miniatyrerna av `.py`, `.md`, `.json` och `.log` (se [Miniatyrer i Finder](/docs/thumbnails/)). Det som Apple visar ligger utanför skyddet i {app}: en privat nyckel i en sådan fil kan synas i dess förhandsvisning eller symbol, och Apples SVG-förhandsvisning kan läsa in bilder och stilar från internet.

## Arkiv som försöker lura

Förhandsvisningar av arkiv varnar för poster med `../` eller absoluta sökvägar, namn med tecken som skrivs från höger till vänster och arkiv som skulle bli mycket större än sin storlek när de packas upp. Arkiv i arkiv öppnas högst två nivåer ned, och varje listning har en gräns för tid, poster och byte.

## Loggar

{app} skriver bara det som hjälper att hitta ett fel till systemloggen, till exempel hur lång tid en förhandsvisning tog. Sökvägar och filinnehåll markeras som privata, så de syns inte i loggar som du delar.
