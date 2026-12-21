---
title: Włączanie rozszerzeń
description: Pozwól macOS korzystać z podglądów i miniaturek {app} w Ustawieniach systemowych.
section: start
order: 2
---

macOS uruchamia rozszerzenia Quick Look danej aplikacji dopiero po ich włączeniu. {app} ma jedno rozszerzenie podglądu dla każdej rodziny plików i kilka dla miniaturek, więc możesz zostawić dokładnie te, które chcesz.

## Włącz je

1. Otwórz **Ustawienia systemowe**.
2. Wybierz **Ogólne**, a potem **Rzeczy otwierane podczas logowania i rozszerzenia**.
3. Przewiń do sekcji **Rozszerzenia**. Jeśli lista jest posortowana według aplikacji, wybierz **Według kategorii**.
4. Kliknij przycisk informacji <kbd>ⓘ</kbd> obok **Quick Look**.
5. Włącz wybrane pozycje {app}, a potem kliknij **Gotowe**.

Aplikacja {app} ma przycisk **Otwórz Rzeczy otwierane podczas logowania i rozszerzenia**, który przenosi Cię prosto do kroku 3.

Teraz zaznacz plik w Finderze, na przykład notatkę w Markdownie albo projekt 3MF, i naciśnij <kbd>Space</kbd>.

## Jakie są pozycje

| Pozycja | Czego podgląd pokazuje |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notatniki Jupyter, Mermaid |
| Code | Kod źródłowy, konfiguracja, logi, diffy, dotfiles, pliki `.env`, JSON |
| Plain | Pliki bez rozszerzenia i pliki, których nic innego nie obsługuje |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV i TSV, listy właściwości, pliki lokalizacji, SQLite, HAR |
| Archive i Package | Archiwa, instalatory, obrazy dysków, aplikacje, pliki binarne |
| Media, Design, Ebook, Diagram | Rodziny o tych nazwach |
| Folder | Zawartość folderów |
| Miniaturki | Ikony Findera dla tekstu, kodu, Markdownu, wydruków 3D i innych |

Dokładna lista rośnie z każdą [wersją](/docs/file-types/).

## Wyłącz rodzinę

Wyłącz jej pozycję na tej samej liście. Finder wróci do podglądu, który macOS ma dla tych plików, albo do zwykłej ikony. Rodziny możesz też wyłączać w samej aplikacji, w [Ustawieniach](/docs/settings/).

## Gdy {app} nie ma na liście

- Sprawdź, czy {app} jest w folderze **Aplikacje**, i otwórz ją raz.
- Otwórz Terminal i uruchom `qlmanage -r`, a potem sprawdź jeszcze raz.
- Nadal jej nie ma? Zobacz [Rozwiązywanie problemów](/docs/troubleshooting/).
