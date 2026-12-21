---
title: Mises à jour
description: Comment {app} se tient à jour, comment rechercher vous-même et ce qui change avec Homebrew.
section: app
order: 3
---

## Mises à jour automatiques

Tant que {app} est ouvert, il cherche une nouvelle version une fois par jour. Les extensions fonctionnent sans l’app, vous l’ouvrez donc peut-être rarement : la recherche a lieu alors à la prochaine ouverture. Une nouvelle version se télécharge en arrière-plan et s’installe quand vous quittez {app}. Les extensions font partie de l’app et se mettent à jour avec elle, et {app} actualise Quick Look une fois après chaque mise à jour.

Chaque mise à jour est signée. {app} vérifie la signature avant de décompresser quoi que ce soit, et refuse une mise à jour qui ne correspond pas. La liste des versions vient de `dikiz.halil.works`, la mise à jour elle-même des [versions du projet sur GitHub](https://github.com/haliloncen/dikiz/releases).

## Rechercher vous-même

Ouvrez {app} et cliquez sur **Rechercher maintenant** sous **Mises à jour** dans la section À propos, ou choisissez **Rechercher les mises à jour…** dans le menu {app}. La fenêtre de mise à jour vous dit que {app} est à jour, ou montre la nouvelle version avec ses changements et propose de l’installer. La section À propos indique aussi quand {app} a cherché pour la dernière fois.

## Désactiver les recherches

Désactivez **Rechercher automatiquement les mises à jour** dans la section À propos. {app} ne demande alors plus rien tant que vous ne cliquez pas sur **Rechercher maintenant**. Rien d’autre dans {app} n’utilise le réseau, et les aperçus et les vignettes ne le font jamais ; voir [Confidentialité et sécurité](/docs/privacy-security/).

## Homebrew

Si vous avez installé {app} avec Homebrew, il se met quand même à jour tout seul comme décrit ici. C’est pourquoi `brew upgrade` le laisse de côté ; pour le mettre à jour aussi par Homebrew, ajoutez `--greedy` :

```sh
brew upgrade --cask --greedy {tap}
```

Les deux chemins installent la même app signée.
