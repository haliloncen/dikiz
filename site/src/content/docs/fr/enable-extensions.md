---
title: Activer les extensions
description: Autorisez macOS à utiliser les aperçus et les vignettes de {app}, dans Réglages Système.
section: start
order: 2
---

macOS n’exécute les extensions Quick Look d’une app qu’une fois que vous les avez activées. {app} a une extension d’aperçu par famille de fichiers et quelques-unes pour les vignettes, pour que vous gardiez exactement celles que vous voulez.

## Les activer

1. Ouvrez **Réglages Système**.
2. Choisissez **Général**, puis **Ouverture et extensions**.
3. Faites défiler jusqu’à **Extensions**. Si la liste est triée par app, choisissez **Par catégorie**.
4. Cliquez sur le bouton d’information <kbd>ⓘ</kbd> à côté de **Quick Look**.
5. Activez les éléments de {app} que vous voulez, puis cliquez sur **OK**.

L’app {app} a un bouton **Ouvrir Éléments d’ouverture et extensions** qui vous amène directement à l’étape 3.

Sélectionnez maintenant un fichier dans le Finder, par exemple une note Markdown ou un projet 3MF, et appuyez sur <kbd>Espace</kbd>.

## Les éléments disponibles

| Élément | Ce qu’il affiche |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notebooks Jupyter, Mermaid |
| Code | Code source, configuration, journaux, diffs, dotfiles, fichiers `.env`, JSON |
| Plain | Fichiers sans extension et fichiers qu’aucun autre élément ne prend |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV et TSV, listes de propriétés, fichiers de localisation, SQLite, HAR |
| Archive and Package | Archives, installeurs, images disque, apps, binaires |
| Media, Design, Ebook, Diagram | Les familles qui portent ces noms |
| Folder | Le contenu des dossiers |
| Thumbnails | Les icônes du Finder pour le texte, le code, le Markdown, les impressions 3D et plus |

La liste exacte s’allonge à chaque [version](/docs/file-types/).

## Désactiver une famille

Désactivez son élément dans la même liste. Le Finder revient à l’aperçu que macOS a pour ces fichiers, ou à l’icône simple. Vous pouvez aussi désactiver des familles dans l’app, dans les [Réglages](/docs/settings/).

## Quand {app} n’est pas dans la liste

- Vérifiez que {app} est dans votre dossier **Applications**, et ouvrez-le une fois.
- Ouvrez Terminal, exécutez `qlmanage -r`, puis regardez à nouveau.
- Toujours absent ? Consultez le [Dépannage](/docs/troubleshooting/).
