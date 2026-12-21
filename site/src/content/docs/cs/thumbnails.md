---
title: Miniatury ve Finderu
description: Čitelné ikony ve Finderu pro text, kód, Markdown, 3D tisky a další.
section: files
order: 2
---

Finder kreslí pro každý soubor ikonu. S {app} ukazují ikony souborů, které zná, co je uvnitř, takže je rozeznáte bez otevírání.

![Ikony souborů Markdown, kódu a G-code ve Finderu vykreslené pomocí {app}](/shots/finder-thumbnails.webp "Miniatury v okně Finderu")

## Co dostane miniaturu

- **Text, kód, konfigurace a Markdown:** první řádky barevně na světlé kartě, s příponou jako štítkem. Markdown ukazuje svůj název a první odstavce; frontmatter dostane vlastní řádek.
- **Soubory bez přípony:** Dockerfile, LICENSE, tečkové soubory a skripty dostanou stejnou kartu, pokud obsahují text. Binární soubory si ponechají obvyklou ikonu.
- **3D tisk:** projekt 3MF ukáže obrázek své podložky, G-code svou dráhu nástroje a STL svůj model.
- **Archivy, balíčky a média:** obrázky uložené v souboru, například ikona aplikace nebo obal alba.
- **Tajné údaje:** soukromé klíče a soubory s přihlašovacími údaji se nikdy nevykreslují; ponechají si obyčejnou ikonu. Kubernetes Secrets, soubory `secrets.yaml` a hodnoty hesel nebo tokenů v souborech YAML, JSON a TOML se vykreslují jen s klíči.

## Když ikonu vykresluje macOS

macOS některé typy dál vykresluje sám, často `.py`, `.md`, `.json`, `.log`, `.txt` a `.csv`, hlavně soubory, které vykreslil už předtím, než byla {app} nainstalovaná; odhlášení a nové přihlášení to může změnit. Tyto ikony jsou od Apple: ukazují soubor tak, jak je, včetně soukromého klíče, a bez opravy tureckého textu, kterou přináší {app}. Ochrana tajných údajů se týká jen ikon a náhledů, které vykresluje {app}. Panel **Diagnostika** v aplikaci ukazuje, ke kterému rozšíření každý typ míří.

## Proč jsou miniatury vždy světlé

Finder rozšíření neříká, jestli je váš Mac ve světlém nebo tmavém režimu, a ponechává si miniatury, které už vykreslil. Proto jsou miniatury neutrální světlá karta, jako ty od Apple, a nemění se s nastavením {app}.

## Vykreslete miniatury znovu

Finder si miniatury ponechává, dokud se soubor nezmění. Chcete-li je nechat všechny vykreslit znovu, třeba po aktualizaci {app}, spusťte v Terminálu:

```sh
qlmanage -r cache
```

Pak Finder spusťte znovu: podržte <kbd>⌥</kbd>, klikněte na Finder v Docku se stisknutou klávesou Control a vyberte **Spustit znovu**.

## Vypněte miniatury

Vypněte položky miniatur {app} v Nastavení systému, jak je popsáno v části [Zapnutí rozšíření](/docs/enable-extensions/). Finder se vrátí ke svým vlastním ikonám.
