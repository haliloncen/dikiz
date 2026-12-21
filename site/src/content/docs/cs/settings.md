---
title: Nastavení
description: Okno nastavení {app}, sekce po sekci, a kde se ukládají vaše volby.
section: app
order: 1
---

Nastavení změníte, když otevřete {app} ze složky Aplikace. Okno má v bočním panelu pět sekcí a <kbd>⌘</kbd><kbd>1</kbd> až <kbd>⌘</kbd><kbd>5</kbd> mezi nimi přepínají. Změna platí hned: rozšíření čtou nastavení při každém kreslení, takže se jí řídí hned další náhled, který otevřete. Aplikace nemusí zůstat otevřená.

## Obecné

![Sekce Obecné v okně nastavení {app}](/shots/settings-general.webp "Obecné")

- **Motiv:** **Automaticky** se řídí vzhledem vašeho Macu; **Světlý** a **Tmavý** drží náhledy v jednom vzhledu. Miniatury jsou vždy světlé.
- **Velikost písma kódu:** velikost textu v náhledech kódu, od 9 do 24 bodů.
- **Zobrazit čísla řádků** v náhledech kódu.
- **Maskovat hodnoty v souborech .env:** na začátku zapnuté; viz [Soukromí a zabezpečení](/docs/privacy-security/).
- **Miniatury prostých a neznámých textových souborů:** ikony Finderu pro dotfiles a další textové soubory bez známého typu.
- **Otevřít Přihlašovací objekty a rozšíření…** otevře seznam Quick Look v Nastavení systému, kde [zapnete rozšíření](/docs/enable-extensions/).
- **Zobrazit pruh {app} pod náhledy:** na začátku zapnuté. Tenký řádek pod každým náhledem s ikonou a názvem {app} a s typem a velikostí souboru, podle kterého poznáte, že náhled vykreslil {app}. V malých náhledech, jako je sloupcové zobrazení Finderu, se nezobrazuje a miniatury ho nemají nikdy.
- **Obnovit Rychlý náhled** restartuje agenta miniatur Finderu a vyprázdní jeho mezipaměť, aby typy souborů, které macOS kreslil před instalací {app}, přešly k {app}. {app} to sám udělá jednou po každé instalaci a aktualizaci.
- **Náhledy souborů STL, OBJ a PLY v {app}:** na začátku zapnuté. Vypne vlastní 3D náhled Applu pro váš uživatelský účet, aby tyto modely zobrazoval {app}. Vypněte ho, chcete-li je vrátit Applu, a také před smazáním {app}: viz [Odinstalace {app}](/docs/uninstall/).
- **Obnovit výchozí** vrátí každé nastavení do počátečního stavu.

## Rodiny

![Sekce Rodiny s přepínačem pro každou rodinu souborů](/shots/settings-families.webp "Rodiny")

Každá rodina souborů má přepínač, u něj druhy souborů, které pokrývá, a zda kreslí náhledy, miniatury, nebo obojí. Vypnutá rodina své soubory odmítne a Finder ukáže náhled, který pro ně má macOS, nebo jejich obyčejnou ikonu. **Zapnout vše** a **Vypnout vše** přepnou všechny rodiny naráz.

Chcete-li typ místo toho nechat jiné aplikaci, vypněte rozšíření {app} v Nastavení systému; viz [Zapnutí rozšíření](/docs/enable-extensions/).

## Vyzkoušet soubor

![Vyzkoušet soubor se souborem GDScript, jeho miniaturami a časy](/shots/settings-try-file.webp "Vyzkoušet soubor")

Přetáhněte soubor kamkoli do okna, nebo klikněte na **Vybrat soubor…**. {app} ho nakreslí stejným kódem, jaký používají jeho rozšíření, a ukáže:

- náhled ve vzhledu, který zvolíte nad ním: podle nastavení, světlý nebo tmavý;
- miniaturu ve velikostech Finderu, s jejím štítkem;
- poznámku, když by Finder udělal něco jiného, třeba ukázal vlastní náhled Applu;
- v části **Podrobnosti** typ souboru, rozšíření, která by odpověděla, a jak dlouho kreslení trvalo.

Nic se neregistruje ani neukládá do mezipaměti, takže vyzkoušení souboru ve Finderu nic nezmění.

## Diagnostika

![Diagnostika ukazuje, které rozšíření odpovídá pro každý typ](/shots/settings-diagnostics.webp "Diagnostika")

macOS se nedá zeptat, které rozšíření Quick Look pro soubor použije, takže to Diagnostika předpovídá z nainstalovaných rozšíření a pravidel Applu. Napište do vyhledávacího pole přípony, názvy souborů nebo typy jako `net.daringfireball.markdown`, nebo klikněte na **Celý katalog**. U každého uvidíte:

- typ, který mu dává macOS;
- který náhled a která miniatura odpovídají, z {app}, nebo z jiné aplikace, a proč;
- jiné aplikace, jejichž rozšíření chtějí stejný typ.

**Kopírovat zprávu** zkopíruje výsledek jako text, třeba do hlášení chyby. **Nainstalovaná rozšíření Rychlého náhledu** vypíše každé rozšíření na vašem Macu, kdo ho vytvořil, zda je zapnuté a kolik typů si nárokuje.

## O aplikaci

![Sekce O aplikaci s verzí, skupinou Aktualizace a softwarem od jiných autorů](/shots/settings-about.webp "O aplikaci")

Verze {app}, skupina **Aktualizace** a software od jiných autorů, který používá, každý se svou licencí.

- **Automaticky hledat aktualizace** a **Hledat nyní:** viz [Aktualizace](/docs/updates/).

## Co nelze vypnout

Hesla, tokeny a klíče v textových souborech, ve zdrojovém kódu a v konfiguračních souborech, například ve spouštěcích souborech shellu (`.zshrc`), v konfiguračních profilech a v adresách URL, se maskují vždy, ať je přepínač zapnutý, nebo vypnutý. V náhledu kódu je **Zobrazit hodnoty** odkryje pro jedno nahlédnutí.

Soukromé klíče a soubory s přihlašovacími údaji se nikdy nezobrazují ani nevykreslují. Žádné nastavení to nezmění; viz [Soukromí a zabezpečení](/docs/privacy-security/).

## Kde se nastavení ukládá

V kontejneru skupiny aplikací `~/Library/Group Containers/{group}/`. Rozšíření ho čtou při každém vykreslování, takže změna platí od dalšího náhledu, který otevřete.
