---
title: Zapnutí rozšíření
description: Povolte macOS používat náhledy a miniatury {app} v Nastavení systému.
section: start
order: 2
---

macOS spustí rozšíření Quick Look nějaké aplikace teprve tehdy, když je zapnete. {app} má jedno rozšíření pro náhledy pro každou rodinu souborů a několik pro miniatury, takže si můžete nechat přesně ta, která chcete.

## Zapněte je

1. Otevřete **Nastavení systému**.
2. Vyberte **Obecné** a pak **Položky při přihlášení a rozšíření**.
3. Přejděte k části **Rozšíření**. Pokud je seznam seřazený podle aplikací, vyberte **Podle kategorie**.
4. Klikněte na informační tlačítko <kbd>ⓘ</kbd> vedle **Quick Look**.
5. Zapněte položky {app}, které chcete, a klikněte na **Hotovo**.

Aplikace {app} má tlačítko **Otevřít Přihlašovací objekty a rozšíření**, které vás přenese rovnou ke kroku 3.

Teď ve Finderu vyberte soubor, třeba poznámku v Markdownu nebo projekt 3MF, a stiskněte <kbd>Space</kbd>.

## Jaké položky existují

| Položka | Čemu dělá náhled |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notebooky Jupyter, Mermaid |
| Code | Zdrojový kód, konfigurace, logy, diffy, tečkové soubory, soubory `.env`, JSON |
| Plain | Soubory bez přípony a soubory, které si nic jiného nenárokuje |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV a TSV, seznamy vlastností, lokalizační soubory, SQLite, HAR |
| Archive a Package | Archivy, instalátory, obrazy disků, aplikace, binární soubory |
| Media, Design, Ebook, Diagram | Rodiny s těmito názvy |
| Folder | Obsah složek |
| Miniatury | Ikony ve Finderu pro text, kód, Markdown, 3D tisky a další |

Přesný seznam roste s každou [verzí](/docs/file-types/).

## Vypněte rodinu

Vypněte její položku ve stejném seznamu. Finder se vrátí k náhledu, který pro ty soubory má macOS, nebo k obyčejné ikoně. Rodiny můžete vypnout i přímo v aplikaci, v [Nastavení](/docs/settings/).

## Když {app} v seznamu není

- Zkontrolujte, že je {app} ve složce **Aplikace**, a jednou ji otevřete.
- Otevřete Terminál, spusťte `qlmanage -r` a podívejte se znovu.
- Pořád chybí? Viz [Řešení potíží](/docs/troubleshooting/).
