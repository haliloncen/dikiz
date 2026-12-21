---
title: Ustawienia
description: Okno ustawień {app}, sekcja po sekcji, i miejsce, w którym zapisywane są Twoje wybory.
section: app
order: 1
---

Otwórz {app} z folderu Aplikacje, aby zmienić ustawienia. Okno ma pięć sekcji na pasku bocznym, a <kbd>⌘</kbd><kbd>1</kbd> do <kbd>⌘</kbd><kbd>5</kbd> przełączają między nimi. Zmiana działa od razu: rozszerzenia czytają ustawienia przy każdym rysowaniu, więc następny otwarty podgląd już ją uwzględnia. Aplikacja nie musi być otwarta.

## Ogólne

![Sekcja Ogólne w oknie ustawień {app}](/shots/settings-general.webp "Ogólne")

- **Motyw:** **Automatyczny** podąża za wyglądem Twojego Maca; **Jasny** i **Ciemny** trzymają podglądy w jednym wyglądzie. Miniatury są zawsze jasne.
- **Rozmiar czcionki kodu:** wielkość tekstu w podglądach kodu, od 9 do 24 punktów.
- **Pokazuj numery wierszy** w podglądach kodu.
- **Maskuj wartości w plikach .env:** na początku włączone; zobacz [Prywatność i bezpieczeństwo](/docs/privacy-security/).
- **Miniatury zwykłych i nieznanych plików tekstowych:** ikony Findera dla plików kropkowych i innych plików tekstowych bez znanego typu.
- **Otwórz Rzeczy otwierane podczas logowania i rozszerzenia…** otwiera listę Quick Look w Ustawieniach systemowych, gdzie [włączasz rozszerzenia](/docs/enable-extensions/).
- **Pokazuj pasek {app} pod podglądami:** na początku włączone. Cienki wiersz pod każdym podglądem z ikoną i nazwą {app} oraz rodzajem i rozmiarem pliku, po którym poznasz, że podgląd narysował {app}. Nie pojawia się w małych podglądach, takich jak widok kolumn w Finderze, a na miniaturach nigdy.
- **Odśwież Szybki przegląd** uruchamia ponownie agenta miniatur Findera i czyści jego pamięć podręczną, aby typy plików, które macOS rysował przed instalacją {app}, przeszły do {app}. {app} robi to sam raz po każdej instalacji i uaktualnieniu.
- **Podgląd plików STL, OBJ i PLY w {app}:** na początku włączone. Wyłącza własny podgląd 3D Apple dla Twojego konta, aby te modele pokazywał {app}. Wyłącz je, aby oddać je Apple, oraz przed usunięciem {app}: zobacz [Odinstalowanie {app}](/docs/uninstall/).
- **Przywróć domyślne** ustawia każde ustawienie tak, jak było na początku.

## Rodziny

![Sekcja Rodziny z przełącznikiem dla każdej rodziny plików](/shots/settings-families.webp "Rodziny")

Każda rodzina plików ma przełącznik, a przy nim rodzaje plików, które obejmuje, i to, czy rysuje podglądy, miniatury czy jedno i drugie. Wyłączona rodzina odrzuca swoje pliki, a Finder pokazuje podgląd, który ma dla nich macOS, albo ich zwykłą ikonę. **Włącz wszystkie** i **Wyłącz wszystkie** przełączają wszystkie rodziny naraz.

Aby oddać typ innej aplikacji, wyłącz rozszerzenie {app} w Ustawieniach systemowych; zobacz [Włączanie rozszerzeń](/docs/enable-extensions/).

## Wypróbuj plik

![Wypróbuj plik z plikiem GDScript, jego miniaturami i czasami](/shots/settings-try-file.webp "Wypróbuj plik")

Upuść plik w dowolnym miejscu okna albo kliknij **Wybierz plik…**. {app} rysuje go tym samym kodem, którego używają jego rozszerzenia, i pokazuje:

- podgląd w wyglądzie wybranym nad nim: z ustawień, jasnym lub ciemnym;
- miniaturę w rozmiarach Findera, z etykietą;
- uwagę, gdy Finder zrobiłby coś innego, na przykład pokazał podgląd Apple;
- w sekcji **Szczegóły** typ pliku, rozszerzenia, które by odpowiedziały, i czas rysowania.

Nic nie jest rejestrowane ani zapisywane w pamięci podręcznej, więc wypróbowanie pliku niczego nie zmienia w Finderze.

## Diagnostyka

![Diagnostyka pokazuje, które rozszerzenie odpowiada za każdy typ](/shots/settings-diagnostics.webp "Diagnostyka")

macOS nie da się zapytać, którego rozszerzenia Quick Look użyje dla pliku, więc Diagnostyka przewiduje to na podstawie zainstalowanych rozszerzeń i reguł Apple. Wpisz rozszerzenia, nazwy plików lub typy takie jak `net.daringfireball.markdown` w polu wyszukiwania albo kliknij **Wszystkie typy katalogu**. Dla każdego widzisz:

- typ, jaki nadaje mu macOS;
- który podgląd i która miniatura odpowiadają, z {app} czy z innej aplikacji, i dlaczego;
- inne aplikacje, których rozszerzenia chcą tego samego typu.

**Kopiuj raport** kopiuje wynik jako tekst, na przykład do zgłoszenia błędu. **Zainstalowane rozszerzenia Szybkiego przeglądu** wymienia każde rozszerzenie na Twoim Macu, jego autora, to, czy jest włączone, i ile typów sobie przypisuje.

## O programie

![Sekcja O programie z wersją, grupą Uaktualnienia i oprogramowaniem innych autorów](/shots/settings-about.webp "O programie")

Wersja {app}, grupa **Uaktualnienia** i oprogramowanie innych autorów, którego używa, każde ze swoją licencją.

- **Sprawdzaj uaktualnienia automatycznie** i **Sprawdź teraz:** zobacz [Uaktualnienia](/docs/updates/).

## Czego nie można wyłączyć

Hasła, tokeny i klucze w plikach tekstowych, plikach z kodem i plikach konfiguracyjnych, takich jak pliki startowe powłoki (`.zshrc`), profile konfiguracyjne i adresy URL, są maskowane zawsze, niezależnie od przełącznika. W podglądzie kodu **Pokaż wartości** odsłania je na to jedno spojrzenie.

Klucze prywatne i pliki z danymi logowania nigdy nie są pokazywane ani rysowane. Żadne ustawienie tego nie zmienia; zobacz [Prywatność i bezpieczeństwo](/docs/privacy-security/).

## Gdzie są przechowywane ustawienia

W kontenerze grupy aplikacji `~/Library/Group Containers/{group}/`. Rozszerzenia odczytują je za każdym razem, gdy rysują, więc zmiana obowiązuje od następnego otwartego podglądu.
