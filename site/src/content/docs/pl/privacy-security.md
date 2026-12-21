---
title: Prywatność i bezpieczeństwo
description: Co {app} czyta, czego nigdy nie robi i jak trzyma sekrety z dala od oczu.
section: app
order: 2
---

Quick Look otwiera pliki, których jeszcze nie otwierałeś, czasem takie, które dopiero co pobrałeś. {app} jest zbudowana tak, by oglądanie pliku było zawsze bezpieczne.

## Sieć: tylko sprawdzanie uaktualnień

Rozszerzenia {app} działają w piaskownicy Apple i nigdy niczego nie wczytują z internetu: Mermaid, wzory i diagramy rysuje kod wbudowany w aplikację. Trzy rozszerzenia (Markdown, Diagram i Media) mają uprawnienie Apple do połączeń wychodzących tylko dlatego, że WebKit, który rysuje ich strony, bez niego nie może uruchomić swoich procesów pomocniczych. Każde żądanie tych stron blokuje lista reguł treści i Content-Security-Policy, więc nic nie zostaje pobrane.

Sama aplikacja wysyła tylko jeden rodzaj żądania: raz dziennie, gdy jest otwarta, pyta `dikiz.halil.works`, czy jest nowa wersja, i pobiera uaktualnienie z wydań projektu na GitHubie. Jak każde sprawdzanie uaktualnień, żądanie podaje serwerowi wersję {app} i wersję macOS, i nic o Twoich plikach. Możesz wyłączyć sprawdzanie; zobacz [Uaktualnienia](/docs/updates/). {app} nie ma analityki i nie wysyła niczego więcej.

## Nic z pliku nie jest uruchamiane

- Skrypty w plikach Markdown, HTML i SVG się nie uruchamiają; działa tylko kod rysujący {app}.
- Pliki XML nie wczytują zewnętrznych definicji ani encji.
- Archiwa są odczytywane, ale nigdy nie są rozpakowywane na dysk, a nic z ich wnętrza nie jest otwierane przez inną aplikację.
- Pliki binarne są odczytywane jako dane: ich architektury i biblioteki są wymieniane, ale żaden kod nie jest wczytywany.

## Pliki z sekretami nigdy nie są pokazywane

Zanim pokaże jakikolwiek tekst, {app} sprawdza po zawartości i po nazwie, czy plik zawiera sekret:

- klucze prywatne (klucze PEM, OpenSSH i PuTTY) oraz pliki o nazwach takich jak `id_rsa` lub `id_ed25519`;
- pliki `kubeconfig` z kluczami klienta lub tokenami;
- dane logowania AWS oraz pliki `.netrc`, `.pgpass` i `.htpasswd`;
- pliki `.key`, `.p8`, `.p12` i `.pem` zawierające klucz prywatny.

Dla tych plików podgląd pokazuje tylko kartę z informacją, że zawartość nie jest pokazywana, i nie jest rysowana żadna miniaturka. Tego nie da się wyłączyć.

Sprawdzenie obejmuje wszystko, co pokazuje podgląd, nie tylko początek pliku: koniec długiego logu, plik wewnątrz archiwum, zdekodowane części archiwum internetowego lub notatnika oraz tekst diagramu.

## Ukryte wartości

- Pliki `.env` i szablony takie jak `.env.example` pokazują klucze, a wartości pozostają ukryte, dopóki nie klikniesz **Pokaż wartości**. Możesz to zmienić w [Ustawieniach](/docs/settings/).
- Ukrywane są też ciasteczka w plikach HAR, hasła w profilach konfiguracyjnych i klucze w plikach VPN.
- Manifesty Kubernetes Secret i pliki o nazwach takich jak `secrets.yaml` pokazują klucze, a wszystkie wartości są ukryte; wartości haseł, tokenów i kluczy API w innych plikach YAML, JSON, TOML i INI są ukrywane tak samo. **Pokaż wartości** je odsłania.
- We wszystkich innych plikach tekstowych, plikach z kodem i plikach konfiguracyjnych, w tym w plikach startowych powłoki takich jak `.zshrc`, listach właściwości, Markdownie i plikach wewnątrz archiwów, zawsze ukrywane są znane formaty tokenów (na przykład tokeny GitHub, Slack i Stripe oraz klucze dostępu AWS), hasła w adresach URL i wartości zmiennych nazwanych jak hasło lub token, niezależnie od ustawienia. W podglądzie kodu **Pokaż wartości** odsłania je na to jedno spojrzenie.

## Gdzie plik pokazuje macOS

Niektóre typy zostają przy własnych rozszerzeniach Apple: macOS zachowuje podglądy plików `.txt`, `.csv` i `.svg`, a często też miniaturki plików `.py`, `.md`, `.json` i `.log` (zobacz [Miniaturki w Finderze](/docs/thumbnails/)). To, co pokazuje Apple, jest poza ochroną, którą daje {app}: klucz prywatny w takim pliku może pojawić się w jego podglądzie lub ikonie, a podgląd SVG od Apple może wczytywać obrazy i style z internetu.

## Archiwa, które próbują sztuczek

Podglądy archiwów ostrzegają przed pozycjami ze ścieżkami `../` lub bezwzględnymi, nazwami ze znakami pisanymi od prawej do lewej oraz archiwami, które po rozpakowaniu urosłyby daleko ponad swój rozmiar. Archiwa w archiwach są otwierane najwyżej na dwa poziomy w głąb, a każda lista ma limit czasu, pozycji i bajtów.

## Logi

{app} zapisuje w logu systemowym tylko to, co pomaga znaleźć błąd, na przykład ile trwało przygotowanie podglądu. Ścieżki i zawartość plików są oznaczone jako prywatne, więc nie pojawiają się w logach, które udostępniasz.
