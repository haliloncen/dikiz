---
title: Datenschutz und Sicherheit
description: Was {app} liest, was es nie tut und wie es Geheimnisse außer Sicht hält.
section: app
order: 2
---

Quick Look öffnet Dateien, die Sie noch nicht geöffnet haben, manchmal gerade erst geladene. {app} ist so gebaut, dass das Ansehen einer Datei immer sicher ist.

## Das Netzwerk: nur die Suche nach Updates

Die Erweiterungen von {app} laufen in Apples Sandbox und laden nie etwas aus dem Internet: Mermaid, Formeln und Diagramme zeichnet Code in der App. Drei Erweiterungen (Markdown, Diagram und Media) tragen Apples Berechtigung für ausgehende Verbindungen nur, weil WebKit, das ihre Seiten zeichnet, seine Hilfsprozesse sonst nicht starten kann. Jede Anfrage dieser Seiten wird durch eine Inhaltsregel-Liste und eine Content-Security-Policy blockiert, also wird nichts geholt.

Die App selbst stellt nur eine Art von Anfrage: Solange sie geöffnet ist, fragt sie einmal am Tag bei `dikiz.halil.works`, ob es eine neue Version gibt, und lädt ein Update aus den Releases des Projekts auf GitHub. Wie jede Suche nach Updates nennt die Anfrage dem Server die Version von {app} und die von macOS, aber nichts über Ihre Dateien. Sie können die Suche ausschalten; siehe [Updates](/docs/updates/). {app} hat keine Analyse und sendet sonst nichts irgendwohin.

## Nichts aus einer Datei wird ausgeführt

- Skripte in Markdown-, HTML- und SVG-Dateien laufen nicht; nur der eigene Zeichencode von {app} läuft.
- XML-Dateien laden keine externen Definitionen oder Entitäten.
- Archive werden gelesen, nie auf die Festplatte entpackt, und nichts darin wird von einer anderen App geöffnet.
- Binaries werden als Daten gelesen: Ihre Architekturen und Bibliotheken werden aufgelistet, aber kein Code wird geladen.

## Geheime Dateien werden nie gezeigt

Bevor {app} Text zeigt, prüft es anhand von Inhalt und Name, ob die Datei ein Geheimnis enthält:

- private Schlüssel (PEM-, OpenSSH- und PuTTY-Schlüssel) und Dateien mit Namen wie `id_rsa` oder `id_ed25519`;
- `kubeconfig`-Dateien mit Client-Schlüsseln oder Tokens;
- AWS-Zugangsdaten sowie `.netrc`-, `.pgpass`- und `.htpasswd`-Dateien;
- `.key`-, `.p8`-, `.p12`- und `.pem`-Dateien, die einen privaten Schlüssel enthalten.

Für diese Dateien zeigt die Vorschau nur eine Karte, die sagt, dass der Inhalt nicht gezeigt wird, und es wird keine Miniatur gezeichnet. Das lässt sich nicht abschalten.

Die Prüfung umfasst alles, was eine Vorschau zeigt, nicht nur den Anfang der Datei: das Ende eines langen Logs, eine Datei in einem Archiv, die entschlüsselten Teile eines Webarchivs oder Notebooks und den Text eines Diagramms.

## Verborgene Werte

- `.env`-Dateien und Vorlagen wie `.env.example` zeigen ihre Schlüssel, die Werte bleiben verborgen, bis Sie auf **Werte zeigen** klicken. Das können Sie unter [Einstellungen](/docs/settings/) ändern.
- Cookies in HAR-Dateien, Passwörter in Konfigurationsprofilen und Schlüssel in VPN-Dateien werden ebenfalls verborgen.
- Kubernetes-Secret-Manifeste und Dateien mit Namen wie `secrets.yaml` zeigen ihre Schlüssel, alle Werte bleiben verborgen; Werte von Passwörtern, Tokens und API-Schlüsseln in anderen YAML-, JSON-, TOML- und INI-Dateien werden ebenso verborgen. **Werte zeigen** macht sie sichtbar.
- In allen anderen Text-, Code- und Konfigurationsdateien, auch in Shell-Startdateien wie `.zshrc`, Property-Listen, Markdown und Dateien in Archiven, werden bekannte Token-Formate (etwa Tokens von GitHub, Slack und Stripe und AWS-Zugriffsschlüssel), Passwörter in URLs und die Werte von Variablen, die wie ein Passwort oder Token heißen, immer verborgen, egal wie die Einstellung steht. In einer Code-Vorschau zeigt **Werte zeigen** sie für dieses eine Mal.

## Wo macOS die Datei zeigt

Manche Typen bleiben bei Apples eigenen Erweiterungen: macOS behält die Vorschauen von `.txt`, `.csv` und `.svg` und oft die Miniaturen von `.py`, `.md`, `.json` und `.log` (siehe [Finder-Miniaturen](/docs/thumbnails/)). Was Apple zeigt, liegt außerhalb des Schutzes von {app}: Ein privater Schlüssel in einer solchen Datei kann in ihrer Vorschau oder ihrem Symbol erscheinen, und Apples SVG-Vorschau kann Bilder und Stile aus dem Internet laden.

## Archive mit Tricks

Archivvorschauen warnen vor Einträgen mit `../` oder absoluten Pfaden, vor Namen mit Rechts-nach-links-Zeichen und vor Archiven, die beim Entpacken weit über ihre Größe hinauswachsen würden. Archive in Archiven werden höchstens zwei Ebenen tief geöffnet, und jede Auflistung hat eine Grenze für Zeit, Einträge und Bytes.

## Logs

{app} schreibt ins Systemprotokoll nur, was bei der Fehlersuche hilft, etwa wie lange eine Vorschau gedauert hat. Pfade und Dateiinhalte sind als privat markiert und erscheinen daher nicht in Protokollen, die Sie weitergeben.
