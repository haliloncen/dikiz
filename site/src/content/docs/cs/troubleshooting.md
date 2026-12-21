---
title: Řešení potíží
description: Co dělat, když se náhled neobjeví, vypadá špatně nebo pochází z jiné aplikace.
section: help
order: 1
---

## Soubor nemá náhled, nebo jen obyčejný

Projděte tento seznam shora; většina potíží skončí u prvního nebo druhého kroku.

1. **Rozšíření je vypnuté.** Otevřete Nastavení systému › Obecné › Položky při přihlášení a rozšíření › Quick Look a zkontrolujte, že je položka {app} pro danou rodinu zapnutá. Viz [Zapnutí rozšíření](/docs/enable-extensions/).
2. **Rodina je vypnutá v aplikaci.** Otevřete {app} a zkontrolujte její přepínač v [Nastavení](/docs/settings/).
3. **Quick Look si toho ještě nevšiml.** Klikněte na **Obnovit Rychlý náhled** v sekci Obecné aplikace {app}, nebo v Terminálu znovu načtěte seznam rozšíření Quick Look a jeho miniatury:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Pak Finder spusťte znovu: podržte <kbd>⌥</kbd>, klikněte na Finder v Docku se stisknutou klávesou Control a vyberte **Spustit znovu**.
4. **{app} není tam, kde ji macOS čeká.** Ujistěte se, že je ve složce **Aplikace**, a jednou ji otevřete.
5. **Odpovídá jiný náhled.** Sekce Diagnostika v aplikaci ukazuje, které rozšíření pro soubor odpovídá; viz níže.

## Místo toho se objeví náhled jiné aplikace

Když mají dvě aplikace rozšíření pro stejný typ, macOS vybere jedno. V Nastavení systému › Obecné › Položky při přihlášení a rozšíření › Quick Look vypněte rozšíření druhé aplikace pro typy, které má zobrazovat {app}, a pak spusťte `qlmanage -r`.

## Markdown, JSON nebo prostý text pořád vypadají jako náhled od Apple

macOS má vlastní náhledy pro Markdown, JSON, XML, seznamy vlastností a prostý text. {app} o tyto typy žádá, ale který náhled vyhraje, rozhoduje macOS, a to se může mezi verzemi macOS měnit. Sekce Diagnostika v {app} vám řekne, který odpovídá. Modely STL, OBJ a PLY jdou do {app}, dokud je v sekci Obecné zapnuté **Náhledy souborů STL, OBJ a PLY v {app}**.

## Soubory `.ts` mají ikonu videa

macOS přiřazuje souborům `.ts` typ videa MPEG, protože stejnou příponu používají videostreamy. {app} se podívá dovnitř a po stisku <kbd>Space</kbd> zobrazí TypeScript jako kód, ale miniatura ve Finderu zůstane ikonou videa. Soubory `.mts` a `.cts` fungují stejně.

## Miniatura je zastaralá

Finder si ponechává miniatury, které vykreslil. Spusťte `qlmanage -r cache` a spusťte Finder znovu; viz [Miniatury ve Finderu](/docs/thumbnails/).

## Velký soubor ukazuje jen začátek

To je limit pro velké soubory a poznámka nahoře říká, kolik se zobrazuje. Chcete-li vidět vše, otevřete soubor v aplikaci.

## Soubor hlásí, že se jeho obsah nezobrazuje

{app} rozpoznala soukromý klíč nebo soubor s přihlašovacími údaji a záměrně ho drží mimo dohled. Viz [Soukromí a zabezpečení](/docs/privacy-security/).

## Kontrola z Terminálu

Chcete-li vidět náhled bez Finderu, spusťte:

```sh
qlmanage -p ~/Desktop/notes.md
```

Okno zavřete klávesou <kbd>Esc</kbd>. Rozšíření pro náhledy {app} tak, jak je vidí macOS, vypíšete takto:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

`+` před názvem znamená, že jste ho zapnuli, `-`, že jste ho vypnuli.
