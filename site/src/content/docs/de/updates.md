---
title: Updates
description: Wie sich {app} aktuell hält, wie Sie selbst nach Updates suchen und was sich mit Homebrew ändert.
section: app
order: 3
---

## Automatische Updates

Solange {app} geöffnet ist, sucht es einmal am Tag nach einer neuen Version. Die Erweiterungen arbeiten ohne die App, daher öffnen Sie sie vielleicht selten: Die Suche geschieht dann beim nächsten Öffnen. Eine neue Version wird im Hintergrund geladen und installiert, wenn Sie {app} beenden. Die Erweiterungen gehören zur App und werden mit ihr aktualisiert, und {app} aktualisiert Quick Look nach jedem Update einmal.

Jedes Update ist signiert. {app} prüft die Signatur, bevor es etwas entpackt, und lehnt ein Update ab, das nicht passt. Die Liste der Versionen kommt von `dikiz.halil.works`, das Update selbst aus den [Releases des Projekts auf GitHub](https://github.com/haliloncen/dikiz/releases).

## Selbst nach Updates suchen

Öffnen Sie {app} und klicken Sie unter „Über“ bei **Updates** auf **Jetzt suchen**, oder wählen Sie im Menü „{app}“ **Nach Updates suchen …**. Das Update-Fenster sagt, dass {app} aktuell ist, oder zeigt die neue Version mit ihren Änderungen und bietet an, sie zu installieren. „Über“ zeigt auch, wann {app} zuletzt gesucht hat.

## Die Suche ausschalten

Schalten Sie unter „Über“ **Automatisch nach Updates suchen** aus. {app} fragt dann nichts mehr, bis Sie auf **Jetzt suchen** klicken. Nichts anderes in {app} nutzt das Netzwerk, und Vorschauen und Miniaturen tun es nie; siehe [Datenschutz und Sicherheit](/docs/privacy-security/).

## Homebrew

Wenn Sie {app} mit Homebrew installiert haben, aktualisiert es sich trotzdem selbst wie hier beschrieben. Deshalb lässt `brew upgrade` die App aus; um sie auch über Homebrew zu aktualisieren, fügen Sie `--greedy` hinzu:

```sh
brew upgrade --cask --greedy {tap}
```

Beide Wege installieren dieselbe signierte App.
