---
title: Inställningar
description: Inställningsfönstret i {app}, del för del, och var dina val sparas.
section: app
order: 1
---

Öppna {app} från mappen Program för att ändra inställningarna. Fönstret har fem delar i sidofältet, och <kbd>⌘</kbd><kbd>1</kbd> till <kbd>⌘</kbd><kbd>5</kbd> hoppar mellan dem. En ändring gäller direkt: tilläggen läser inställningarna varje gång de ritar, så nästa förhandsvisning du öppnar följer den. Appen behöver inte vara öppen.

## Allmänt

![Delen Allmänt i inställningsfönstret för {app}](/shots/settings-general.webp "Allmänt")

- **Tema:** **Automatiskt** följer utseendet på din Mac; **Ljust** och **Mörkt** håller förhandsvisningar i ett utseende. Miniatyrer är alltid ljusa.
- **Teckenstorlek för kod:** storleken på texten i kodförhandsvisningar, från 9 till 24 punkter.
- **Visa radnummer** i kodförhandsvisningar.
- **Maskera värden i .env-filer:** på från början; se [Integritet och säkerhet](/docs/privacy-security/).
- **Miniatyrer för vanliga och okända textfiler:** Finder-symboler för dotfiler och andra textfiler utan känd typ.
- **Öppna Inloggningsobjekt och tillägg…** öppnar Quick Look-listan i Systeminställningar, där du [slår på tilläggen](/docs/enable-extensions/).
- **Visa {app}-fältet under förhandsvisningar:** på från början. En tunn rad under varje förhandsvisning med symbolen och namnet för {app} samt filens typ och storlek, så att du ser att {app} ritade den. Den visas inte i små förhandsvisningar, som Finders kolumnvy, och aldrig på miniatyrer.
- **Uppdatera Snabbtitt** startar om Finders miniatyragent och tömmer dess cacheminne, så att filtyper som macOS ritade innan {app} installerades går över till {app}. {app} gör det själv en gång efter varje installation och uppdatering.
- **Förhandsvisa STL-, OBJ- och PLY-filer med {app}:** på från början. Det stänger av Apples egen 3D-förhandsvisning för ditt användarkonto, så att {app} visar de här modellerna. Stäng av det för att lämna tillbaka dem till Apple, och innan du tar bort {app}: se [Avinstallera {app}](/docs/uninstall/).
- **Återställ förval** sätter tillbaka alla inställningar som de var från början.

## Familjer

![Delen Familjer, med ett reglage för varje filfamilj](/shots/settings-families.webp "Familjer")

Varje filfamilj har ett reglage, med filsorterna den täcker och om den ritar förhandsvisningar, miniatyrer eller båda. En avstängd familj avböjer sina filer, och Finder visar den förhandsvisning macOS har för dem, eller deras enkla symbol. **Slå på alla** och **Slå av alla** ändrar alla familjer på en gång.

Vill du hellre lämna en typ till en annan app, stänger du av tillägget från {app} i Systeminställningar; se [Slå på tilläggen](/docs/enable-extensions/).

## Testa en fil

![Testa en fil med en GDScript-fil, dess miniatyrer och tider](/shots/settings-try-file.webp "Testa en fil")

Släpp en fil var som helst på fönstret eller klicka på **Välj fil…**. {app} ritar den med samma kod som tilläggen använder och visar:

- förhandsvisningen, i det utseende du väljer ovanför: inställningarnas, ljust eller mörkt;
- miniatyren i Finders storlekar, med sin etikett;
- en notis när Finder skulle göra något annat, som att visa Apples egen förhandsvisning;
- under **Detaljer** filens typ, tilläggen som skulle svara och hur lång tid ritningen tog.

Inget registreras eller sparas i cacheminnet, så att prova en fil ändrar inget i Finder.

## Diagnostik

![Diagnostik visar vilket tillägg som svarar för varje typ](/shots/settings-diagnostics.webp "Diagnostik")

Det går inte att fråga macOS vilket tillägg Quick Look använder för en fil, så Diagnostik förutsäger det utifrån de installerade tilläggen och Apples regler. Skriv filändelser, filnamn eller typer som `net.daringfireball.markdown` i sökfältet, eller klicka på **Alla katalogtyper**. För var och en ser du:

- typen som macOS ger den;
- vilken förhandsvisning och vilken miniatyr som svarar, de från {app} eller en annan app, och varför;
- andra appar vars tillägg vill ha samma typ.

**Kopiera rapport** kopierar resultatet som text, till exempel för en felrapport. **Installerade Snabbtittstillägg** listar alla tillägg på din Mac, vem som gjort dem, om de är på och hur många typer de gör anspråk på.

## Om

![Delen Om, med versionen, gruppen Uppdateringar och programvaran från andra](/shots/settings-about.webp "Om")

Versionen av {app}, gruppen **Uppdateringar** och programvaran från andra som den använder, var och en med sin licens.

- **Sök efter uppdateringar automatiskt** och **Sök nu:** se [Uppdateringar](/docs/updates/).

## Det du inte kan stänga av

Lösenord, token och nycklar i text-, kod- och konfigurationsfiler, till exempel skalets startfiler (`.zshrc`), konfigurationsprofiler och URL:er, maskeras alltid, oavsett hur reglaget står. I en kodförhandsvisning visar **Visa värden** dem för just den titten.

Privata nycklar och filer med inloggningsuppgifter visas eller ritas aldrig. Ingen inställning ändrar det; se [Integritet och säkerhet](/docs/privacy-security/).

## Var inställningarna sparas

I appgruppens behållare `~/Library/Group Containers/{group}/`. Tilläggen läser dem varje gång de ritar, så en ändring gäller från nästa förhandsvisning du öppnar.
