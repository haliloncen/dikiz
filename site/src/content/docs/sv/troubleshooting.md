---
title: Felsökning
description: Vad du gör när en förhandsvisning inte visas, ser fel ut eller kommer från en annan app.
section: help
order: 1
---

## En fil visar ingen förhandsvisning, eller en enkel

Gå igenom listan uppifrån; de flesta problem löses i första eller andra steget.

1. **Tillägget är avstängt.** Öppna Systeminställningar › Allmänt › Inloggningsobjekt och tillägg › Quick Look och kontrollera att objektet för {app} för den familjen är på. Se [Slå på tilläggen](/docs/enable-extensions/).
2. **Familjen är avstängd i appen.** Öppna {app} och kontrollera dess reglage under [Inställningar](/docs/settings/).
3. **Quick Look har inte märkt det än.** Klicka på **Uppdatera Snabbtitt** under Allmänt i {app}, eller läs in Quick Looks lista över tillägg och miniatyrer igen i Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Starta sedan om Finder: håll ned <kbd>⌥</kbd>, kontroll-klicka på Finder i Dock och välj **Starta om**.
4. **{app} ligger inte där macOS väntar sig.** Se till att den ligger i **Program** och öppna den en gång.
5. **En annan förhandsvisning svarar.** Delen Diagnostik i appen visar vilket tillägg som svarar för filen; se nedan.

## En annan apps förhandsvisning visas i stället

När två appar har ett tillägg för samma typ väljer macOS ett av dem. I Systeminställningar › Allmänt › Inloggningsobjekt och tillägg › Quick Look stänger du av den andra appens tillägg för de typer du vill att {app} ska visa, och kör sedan `qlmanage -r`.

## Markdown, JSON eller vanlig text ser fortfarande ut som Apples förhandsvisning

macOS har egna förhandsvisningar för Markdown, JSON, XML, egenskapslistor och ren text. {app} ber om de här typerna, men macOS bestämmer vilken förhandsvisning som vinner, och det kan ändras från en macOS-version till nästa. Delen Diagnostik i {app} visar vilken som svarar. STL-, OBJ- och PLY-modeller går till {app} så länge **Förhandsvisa STL-, OBJ- och PLY-filer med {app}** är på under Allmänt.

## `.ts`-filer visar en videosymbol

macOS ger `.ts`-filer typen MPEG-video, eftersom samma filändelse används för videoströmmar. {app} tittar inuti och förhandsvisar TypeScript som kod när du trycker på <kbd>Space</kbd>, men Finders miniatyr förblir videosymbolen. `.mts`- och `.cts`-filer fungerar på samma sätt.

## En miniatyr är inaktuell

Finder sparar miniatyrer som den har ritat. Kör `qlmanage -r cache` och starta om Finder; se [Miniatyrer i Finder](/docs/thumbnails/).

## En stor fil visar bara början

Det är gränsen för stora filer, och meddelandet överst säger hur mycket som visas. Öppna filen i en app för att se allt.

## En fil säger att innehållet inte visas

{app} har känt igen en privat nyckel eller en fil med inloggningsuppgifter och håller den utom synhåll med flit. Se [Integritet och säkerhet](/docs/privacy-security/).

## Kontrollera från Terminal

Om du vill se en förhandsvisning utan Finder kör du:

```sh
qlmanage -p ~/Desktop/notes.md
```

Stäng fönstret med <kbd>Esc</kbd>. Så här listar du förhandsvisningstilläggen i {app} som macOS ser dem:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Ett `+` framför ett namn betyder att du har slagit på det, ett `-` att du har stängt av det.
