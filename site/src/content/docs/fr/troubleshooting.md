---
title: Dépannage
description: Que faire quand un aperçu n’apparaît pas, s’affiche mal ou vient d’une autre app.
section: help
order: 1
---

## Un fichier n’a pas d’aperçu, ou un aperçu simple

Suivez cette liste dans l’ordre ; la plupart des problèmes s’arrêtent à la première ou à la deuxième étape.

1. **L’extension est désactivée.** Ouvrez Réglages Système › Général › Ouverture et extensions › Quick Look et vérifiez que l’élément de {app} pour cette famille est activé. Voir [Activer les extensions](/docs/enable-extensions/).
2. **La famille est désactivée dans l’app.** Ouvrez {app} et vérifiez son interrupteur dans les [Réglages](/docs/settings/).
3. **Quick Look ne l’a pas encore remarqué.** Cliquez sur **Actualiser Coup d’œil** dans la section Général de {app}, ou rechargez la liste d’extensions de Quick Look et ses vignettes dans Terminal :

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Puis relancez le Finder : maintenez <kbd>⌥</kbd>, cliquez sur le Finder dans le Dock en maintenant la touche Contrôle et choisissez **Relancer**.
4. **{app} n’est pas là où macOS l’attend.** Assurez-vous qu’il est dans **Applications** et ouvrez-le une fois.
5. **Un autre aperçu répond.** La section Diagnostic de l’app montre quelle extension répond pour le fichier ; voir plus bas.

## L’aperçu d’une autre app apparaît à la place

Quand deux apps ont une extension pour le même type, macOS en choisit une. Dans Réglages Système › Général › Ouverture et extensions › Quick Look, désactivez les extensions de l’autre app pour les types que {app} doit afficher, puis exécutez `qlmanage -r`.

## Markdown, JSON ou le texte brut ressemblent encore à l’aperçu d’Apple

macOS a ses propres aperçus pour Markdown, JSON, XML, les listes de propriétés et le texte brut. {app} demande ces types, mais macOS décide quel aperçu l’emporte, et cela peut changer d’une version de macOS à l’autre. La section Diagnostic de {app} vous dit lequel répond. Les modèles STL, OBJ et PLY reviennent à {app} tant que **Afficher les fichiers STL, OBJ et PLY avec {app}** est activé dans Général.

## Les fichiers `.ts` affichent une icône vidéo

macOS donne aux fichiers `.ts` le type vidéo MPEG, car la même extension sert aux flux vidéo. {app} regarde à l’intérieur et affiche le TypeScript comme du code quand vous appuyez sur <kbd>Espace</kbd>, mais la vignette du Finder reste l’icône vidéo. Les fichiers `.mts` et `.cts` se comportent de la même façon.

## Une vignette n’est pas à jour

Le Finder garde les vignettes qu’il a dessinées. Exécutez `qlmanage -r cache` et relancez le Finder ; voir [Vignettes du Finder](/docs/thumbnails/).

## Un gros fichier n’affiche que son début

C’est la limite pour les gros fichiers, et la note en haut indique la part affichée. Pour tout voir, ouvrez le fichier dans une app.

## Un fichier indique que son contenu n’est pas affiché

{app} a reconnu une clé privée ou un fichier d’identifiants et le garde hors de vue exprès. Voir [Confidentialité et sécurité](/docs/privacy-security/).

## Vérifier depuis Terminal

Pour voir un aperçu sans le Finder, exécutez :

```sh
qlmanage -p ~/Desktop/notes.md
```

Fermez la fenêtre avec <kbd>Esc</kbd>. Pour lister les extensions d’aperçu de {app} telles que macOS les voit :

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Un `+` devant un nom signifie que vous l’avez activée, un `-` que vous l’avez désactivée.
