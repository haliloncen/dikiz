---
title: Otázky a odpovědi
description: Cena, Macy, vlastní náhledy od Apple, jiné aplikace pro Quick Look a název.
section: help
order: 2
---

## Stojí {app} něco?

Ne. {app} je zdarma a s otevřeným kódem pod licencí [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Viz [O aplikaci](/about/).

## Na kterých Macích běží?

Na každém Macu s čipem Apple a macOS {macos} nebo novějším. Od macOS 15 se staré zásuvné moduly Quick Look (`.qlgenerator`) už nenačítají; {app} stojí na novějších rozšířeních Quick Look, která je nahradila.

## Kde ho získám?

Stáhněte obraz disku z [hlavní stránky](/#install) nebo ho nainstalujte přes Homebrew. [Instalace {app}](/docs/install/) vás provede obojím. Potom se {app} aktualizuje sám; viz [Aktualizace](/docs/updates/).

## Nahrazuje náhledy od Apple?

Jen tam, kde to dělá lépe. Soubory, které macOS už zobrazuje dobře, jako fotky, PDF, dokumenty Office a video, zůstávají beze změny. Pro Markdown, JSON, prostý text a několik dalších typů má macOS vlastní náhled; {app} o ně žádá také a macOS rozhoduje, který Finder použije. Viz [Podporované typy souborů](/docs/file-types/).

## Funguje s jinými aplikacemi pro Quick Look?

Ano, ale když dvě aplikace chtějí stejný typ, macOS vybere jednu. Rozšíření, která nechcete, vypněte v Nastavení systému; viz [Řešení potíží](/docs/troubleshooting/).

## Čte moje soubory nebo něco odesílá?

Soubor čte jen proto, aby nakreslil jeho náhled, v sandboxu Applu, a náhledy nikdy nic nenačítají ze sítě. Samotná aplikace jen hledá aktualizace, a to můžete vypnout. Nic nesbírá. Viz [Soukromí a zabezpečení](/docs/privacy-security/).

## Umí upravovat soubory?

Ne. Quick Look soubory jen ukazuje; {app} je nikdy nemění.

## Proč je miniatura světlá, když je můj Mac tmavý?

Finder rozšířením neříká, jaký vzhled používá, a ponechává si miniatury, které už vykreslil, takže miniatury jsou neutrální světlá karta. Náhledy se vzhledem vašeho Macu řídí. Viz [Miniatury ve Finderu](/docs/thumbnails/).

## Můžu si o typ souboru říct?

Ano: založte issue na [GitHubu](https://github.com/haliloncen/dikiz/issues). Stránka [Podporované typy souborů](/docs/file-types/) ukazuje, co {app} zobrazuje teď a co je naplánované na později.

## Co znamená název?

*{app}* je turecky rychlý pohled škvírou, a přesně k tomu Quick Look slouží.
