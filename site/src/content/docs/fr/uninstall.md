---
title: "Désinstaller {app}"
description: Supprimer l’app, ses réglages et ses vignettes, et rendre au Finder ses propres aperçus.
section: help
order: 3
---

## Supprimer l’app

1. Ouvrez {app} et désactivez **Afficher les fichiers STL, OBJ et PLY avec {app}** dans Général. Les aperçus 3D d’Apple reviennent ; sinon macOS les laisserait désactivés même après la suppression de l’app.
2. Quittez {app} s’il est ouvert.
3. Déplacez {app} d’**Applications** vers la Corbeille.
4. Rechargez Quick Look et ses vignettes dans Terminal :

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Relancez le Finder : maintenez <kbd>⌥</kbd>, cliquez sur le Finder dans le Dock en maintenant la touche Contrôle et choisissez **Relancer**.

Le Finder revient aux aperçus et aux icônes que macOS a pour ces fichiers. Si vous l’avez installé avec Homebrew, exécutez `brew uninstall --cask {tap}` au lieu des étapes 2 et 3.

> [!WARNING]
> Si {app} est déjà supprimé et que les fichiers STL, OBJ ou PLY n’ont plus d’aperçu 3D, réactivez celui d’Apple dans Terminal avec `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Supprimer ses réglages

Les réglages se trouvent dans le conteneur de groupe d’apps. Pour les supprimer aussi, déplacez ce dossier vers la Corbeille une fois l’app supprimée :

```text
~/Library/Group Containers/{group}
```

Dans le Finder, choisissez **Aller › Aller au dossier** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), collez le chemin et déplacez le dossier vers la Corbeille. Avec Homebrew, `brew uninstall --zap --cask {tap}` supprime l’app avec ses réglages et ses caches.

> [!TIP]
> Pour ne plus utiliser {app} pendant un temps sans le supprimer, désactivez ses éléments dans Réglages Système › Général › Ouverture et extensions › Quick Look.
