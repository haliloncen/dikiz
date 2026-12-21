---
title: Uppdateringar
description: Hur {app} håller sig uppdaterad, hur du söker själv och vad som ändras med Homebrew.
section: app
order: 3
---

## Automatiska uppdateringar

Medan {app} är öppen söker den efter en ny version en gång om dagen. Tilläggen fungerar utan appen, så du öppnar den kanske sällan: då sker sökningen nästa gång du öppnar den. En ny version hämtas i bakgrunden och installeras när du avslutar {app}. Tilläggen är en del av appen och uppdateras med den, och {app} uppdaterar Quick Look en gång efter varje uppdatering.

Varje uppdatering är signerad. {app} kontrollerar signaturen innan något packas upp och avvisar en uppdatering som inte stämmer. Listan över versioner kommer från `dikiz.halil.works`, själva uppdateringen från [projektets versioner på GitHub](https://github.com/haliloncen/dikiz/releases).

## Söka själv

Öppna {app} och klicka på **Sök nu** under **Uppdateringar** i avsnittet Om, eller välj **Sök efter uppdateringar…** i menyn {app}. Uppdateringsfönstret säger att {app} är aktuell, eller visar den nya versionen med ändringarna och erbjuder att installera den. Avsnittet Om visar också när {app} senast sökte.

## Stänga av sökningarna

Stäng av **Sök efter uppdateringar automatiskt** i avsnittet Om. {app} frågar då inget förrän du klickar på **Sök nu**. Inget annat i {app} använder nätverket, och förhandsvisningar och miniatyrer gör det aldrig; se [Integritet och säkerhet](/docs/privacy-security/).

## Homebrew

Om du installerade {app} med Homebrew uppdaterar den sig ändå själv så som beskrivs här. Därför låter `brew upgrade` den vara; lägg till `--greedy` för att uppdatera den med Homebrew också:

```sh
brew upgrade --cask --greedy {tap}
```

Båda vägarna installerar samma signerade app.
