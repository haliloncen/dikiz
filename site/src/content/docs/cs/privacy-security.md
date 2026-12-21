---
title: Soukromí a zabezpečení
description: Co {app} čte, co nikdy nedělá a jak drží tajné údaje mimo dohled.
section: app
order: 2
---

Quick Look otevírá soubory, které jste ještě neotevřeli, někdy soubory, které jste právě stáhli. {app} je postavená tak, aby bylo prohlížení souboru vždy bezpečné.

## Síť: jen hledání aktualizací

Rozšíření {app} běží v sandboxu Applu a nikdy nic nenačítají z internetu: Mermaid, vzorce a diagramy kreslí kód uvnitř aplikace. Tři rozšíření (Markdown, Diagram a Media) mají oprávnění Applu k odchozím síťovým spojením jen proto, že WebKit, který kreslí jejich stránky, bez něj nedokáže spustit své pomocné procesy. Každý požadavek z těchto stránek zablokuje seznam pravidel obsahu a Content-Security-Policy, takže se nic nestáhne.

Samotná aplikace posílá jen jeden druh požadavku: jednou denně, když je otevřená, se zeptá `dikiz.halil.works`, jestli je k dispozici nová verze, a stáhne aktualizaci z vydání projektu na GitHubu. Jako každé hledání aktualizací požadavek serveru sdělí verzi {app} a verzi macOS, a nic o vašich souborech. Hledání můžete vypnout; viz [Aktualizace](/docs/updates/). {app} nemá žádnou analytiku a nic jiného nikam neposílá.

## Nic ze souboru se nespouští

- Skripty v souborech Markdown, HTML a SVG se nespouštějí; běží jen vlastní vykreslovací kód {app}.
- Soubory XML nenačítají vnější definice ani entity.
- Archivy se čtou, nikdy se nerozbalují na disk a nic z nich neotevírá jiná aplikace.
- Binární soubory se čtou jako data: vypíší se jejich architektury a knihovny, ale žádný kód se nenačte.

## Soubory s tajnými údaji se nikdy nezobrazí

Než zobrazí jakýkoli text, zkontroluje {app} podle obsahu i podle názvu, zda soubor neobsahuje tajný údaj:

- soukromé klíče (klíče PEM, OpenSSH a PuTTY) a soubory pojmenované jako `id_rsa` nebo `id_ed25519`;
- soubory `kubeconfig` s klientskými klíči nebo tokeny;
- přihlašovací údaje AWS a soubory `.netrc`, `.pgpass` a `.htpasswd`;
- soubory `.key`, `.p8`, `.p12` a `.pem`, které obsahují soukromý klíč.

U těchto souborů náhled ukáže jen kartu s informací, že se obsah nezobrazuje, a nevykreslí se žádná miniatura. Toto nelze vypnout.

Kontrola pokrývá vše, co náhled zobrazuje, nejen začátek souboru: konec dlouhého logu, soubor uvnitř archivu, dekódované části webového archivu nebo notebooku a text diagramu.

## Skryté hodnoty

- Soubory `.env` a šablony jako `.env.example` ukazují své klíče a hodnoty zůstanou skryté, dokud nekliknete na **Zobrazit hodnoty**. Můžete to změnit v [Nastavení](/docs/settings/).
- Skryté jsou také cookies v souborech HAR, hesla v konfiguračních profilech a klíče v souborech VPN.
- Manifesty Kubernetes Secret a soubory pojmenované jako `secrets.yaml` ukazují své klíče se všemi hodnotami skrytými; hodnoty hesel, tokenů a klíčů API v ostatních souborech YAML, JSON, TOML a INI se skrývají stejně. **Zobrazit hodnoty** je odhalí.
- Ve všech ostatních textových, konfiguračních a zdrojových souborech, včetně spouštěcích souborů shellu jako `.zshrc`, seznamů vlastností (plist), Markdownu a souborů uvnitř archivů, jsou vždy skryté známé formáty tokenů (například tokeny GitHub, Slack a Stripe a přístupové klíče AWS), hesla v adresách URL a hodnoty proměnných pojmenovaných jako heslo nebo token, ať je nastavení jakékoli. V náhledu kódu je **Zobrazit hodnoty** odkryje pro jedno nahlédnutí.

## Kde soubor zobrazuje macOS

Některé typy zůstávají u vlastních rozšíření Apple: macOS si ponechává náhledy souborů `.txt`, `.csv` a `.svg` a často i miniatury souborů `.py`, `.md`, `.json` a `.log` (viz [Miniatury ve Finderu](/docs/thumbnails/)). Na to, co zobrazuje Apple, se ochrana, kterou poskytuje {app}, nevztahuje: soukromý klíč v takovém souboru se může objevit v jeho náhledu nebo ikoně a náhled SVG od Apple může načítat obrázky a styly z internetu.

## Archivy, které zkoušejí triky

Náhledy archivů upozorňují na položky s cestami `../` nebo absolutními cestami, na názvy se znaky psanými zprava doleva a na archivy, které by po rozbalení narostly daleko nad svou velikost. Archivy v archivech se otevírají nejvýš do dvou úrovní a každý výpis má limit času, položek a bajtů.

## Logy

{app} zapisuje do systémového logu jen to, co pomáhá najít chybu, například jak dlouho náhled trval. Cesty a obsah souborů jsou označené jako soukromé, takže se neobjeví v lozích, které sdílíte.
