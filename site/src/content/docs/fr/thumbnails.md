---
title: Vignettes du Finder
description: Des icônes du Finder lisibles pour le texte, le code, le Markdown, les impressions 3D et plus.
section: files
order: 2
---

Le Finder dessine une icône pour chaque fichier. Avec {app}, les icônes des fichiers qu’il connaît montrent leur contenu, pour que vous les distinguiez sans les ouvrir.

![Icônes du Finder de fichiers Markdown, code et G-code dessinées par {app}](/shots/finder-thumbnails.webp "Vignettes dans une fenêtre du Finder")

## Ce qui a une vignette

- **Texte, code, configuration et Markdown :** les premières lignes en couleur sur une carte claire, avec l’extension en badge. Le Markdown montre son titre et ses premiers paragraphes ; le frontmatter a sa propre ligne.
- **Fichiers sans extension :** Dockerfile, LICENSE, dotfiles et scripts ont la même carte quand ils contiennent du texte. Les fichiers binaires gardent leur icône habituelle.
- **Impression 3D :** un projet 3MF montre l’image de son plateau, le G-code son parcours d’outil et le STL son modèle.
- **Archives, paquets et médias :** les images enregistrées dans le fichier, comme l’icône d’une app ou une pochette d’album.
- **Secrets :** les clés privées et les fichiers d’identifiants ne sont jamais dessinés ; ils gardent leur icône simple. Les Secrets Kubernetes, les fichiers `secrets.yaml` et les valeurs de mots de passe ou de jetons des fichiers YAML, JSON et TOML sont dessinés avec leurs clés seulement.

## Quand macOS dessine l’icône lui-même

macOS continue de dessiner lui-même certains types, souvent `.py`, `.md`, `.json`, `.log`, `.txt` et `.csv`, surtout les fichiers qu’il avait déjà dessinés avant l’installation de {app} ; fermer la session puis la rouvrir peut changer cela. Ces icônes sont celles d’Apple : elles montrent le fichier tel quel, clé privée comprise, et sans la correction de {app} pour le texte turc. La protection des secrets de {app} ne couvre que les icônes et les aperçus que {app} dessine. La section **Diagnostic** de l’app montre à quelle extension va chaque type.

## Pourquoi les vignettes sont toujours claires

Le Finder ne dit pas à une extension si votre Mac est en mode clair ou sombre, et il garde les vignettes qu’il a dessinées. Les vignettes sont donc une carte claire et neutre, comme celles d’Apple, et elles ne changent pas avec les réglages de {app}.

## Redessiner les vignettes

Le Finder garde les vignettes jusqu’à ce qu’un fichier change. Pour les faire toutes redessiner, par exemple après une mise à jour de {app}, exécutez ceci dans Terminal :

```sh
qlmanage -r cache
```

Puis relancez le Finder : maintenez <kbd>⌥</kbd>, cliquez sur le Finder dans le Dock en maintenant la touche Contrôle et choisissez **Relancer**.

## Désactiver les vignettes

Désactivez les éléments de vignette de {app} dans Réglages Système, comme décrit dans [Activer les extensions](/docs/enable-extensions/). Le Finder revient à ses propres icônes.
