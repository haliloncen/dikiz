---
title: Aktualizace
description: Jak se {app} aktualizuje sám, jak hledat aktualizace ručně a co se mění s Homebrew.
section: app
order: 3
---

## Automatické aktualizace

Když je {app} otevřený, jednou denně hledá novou verzi. Rozšíření fungují bez aplikace, takže ji možná otevíráte jen zřídka: hledání pak proběhne při příštím otevření. Nová verze se stáhne na pozadí a nainstaluje se, když {app} ukončíte. Rozšíření jsou součástí aplikace a aktualizují se s ní, a {app} po každé aktualizaci jednou obnoví Quick Look.

Každá aktualizace je podepsaná. {app} ověří podpis dřív, než cokoli rozbalí, a aktualizaci, která nesedí, odmítne. Seznam verzí pochází z `dikiz.halil.works`, samotná aktualizace z [vydání projektu na GitHubu](https://github.com/haliloncen/dikiz/releases).

## Ruční hledání

Otevřete {app} a v sekci O aplikaci klikněte ve skupině **Aktualizace** na **Hledat nyní**, nebo v nabídce {app} zvolte **Hledat aktualizace…**. Okno aktualizace řekne, že je {app} aktuální, nebo ukáže novou verzi se seznamem změn a nabídne její instalaci. Sekce O aplikaci také ukazuje, kdy {app} hledal naposledy.

## Vypnutí hledání

V sekci O aplikaci vypněte **Automaticky hledat aktualizace**. {app} se pak na nic neptá, dokud nekliknete na **Hledat nyní**. Nic jiného v {app} síť nepoužívá a náhledy ani miniatury ji nepoužívají nikdy; viz [Soukromí a zabezpečení](/docs/privacy-security/).

## Homebrew

Pokud jste {app} instalovali přes Homebrew, stejně se aktualizuje sám, jak je popsáno tady. Proto ho `brew upgrade` vynechá; chcete-li ho aktualizovat i přes Homebrew, přidejte `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Obě cesty instalují stejnou podepsanou aplikaci.
