---
title: Réglages
description: La fenêtre de réglages de {app}, section par section, et l’endroit où vos choix sont gardés.
section: app
order: 1
---

Ouvrez {app} depuis votre dossier Applications pour modifier ses réglages. La fenêtre a cinq sections dans sa barre latérale, et <kbd>⌘</kbd><kbd>1</kbd> à <kbd>⌘</kbd><kbd>5</kbd> passent de l’une à l’autre. Un changement s’applique aussitôt : les extensions lisent les réglages chaque fois qu’elles dessinent, donc le prochain aperçu que vous ouvrez le suit. L’app n’a pas besoin de rester ouverte.

## Général

![La section Général de la fenêtre de réglages de {app}](/shots/settings-general.webp "Général")

- **Thème :** **Automatique** suit l’apparence de votre Mac ; **Clair** et **Sombre** gardent les aperçus dans une seule apparence. Les vignettes sont toujours claires.
- **Taille du code :** la taille du texte dans les aperçus de code, de 9 à 24 points.
- **Afficher les numéros de ligne** dans les aperçus de code.
- **Masquer les valeurs des fichiers .env :** activé au départ ; voir [Confidentialité et sécurité](/docs/privacy-security/).
- **Vignettes des fichiers texte simples et inconnus :** des icônes du Finder pour les dotfiles et les autres fichiers texte sans type connu.
- **Ouvrir Éléments d’ouverture et extensions…** ouvre la liste Quick Look des Réglages Système, où vous [activez les extensions](/docs/enable-extensions/).
- **Afficher la barre {app} sous les aperçus :** activé au départ. Une fine ligne sous chaque aperçu, avec l’icône et le nom de {app}, le type et la taille du fichier : vous savez ainsi que l’aperçu vient de {app}. Elle n’apparaît pas dans les petits aperçus, comme la présentation en colonnes du Finder, ni jamais sur les vignettes.
- **Actualiser Coup d’œil** relance l’agent de vignettes du Finder et vide son cache, pour que les types de fichiers que macOS dessinait avant l’installation de {app} passent à {app}. {app} le fait de lui-même une fois après chaque installation et chaque mise à jour.
- **Afficher les fichiers STL, OBJ et PLY avec {app} :** activé au départ. Il désactive l’aperçu 3D d’Apple pour votre compte utilisateur, pour que {app} montre ces modèles. Désactivez-le pour les rendre à Apple, et avant de supprimer {app} : voir [Désinstaller {app}](/docs/uninstall/).
- **Rétablir les valeurs par défaut** remet chaque réglage comme au départ.

## Familles

![La section Familles, avec un interrupteur pour chaque famille de fichiers](/shots/settings-families.webp "Familles")

Chaque famille de fichiers a un interrupteur, avec les sortes de fichiers qu’elle couvre et ce qu’elle dessine : des aperçus, des vignettes ou les deux. Une famille désactivée refuse ses fichiers, et le Finder montre l’aperçu que macOS a pour eux, ou leur icône simple. **Tout activer** et **Tout désactiver** basculent toutes les familles à la fois.

Pour confier plutôt un type à une autre app, désactivez l’extension de {app} dans les Réglages Système ; voir [Activer les extensions](/docs/enable-extensions/).

## Tester un fichier

![Tester un fichier avec un fichier GDScript, ses vignettes et ses durées](/shots/settings-try-file.webp "Tester un fichier")

Déposez un fichier n’importe où sur la fenêtre, ou cliquez sur **Choisir un fichier…**. {app} le dessine avec le même code que ses extensions et montre :

- l’aperçu, dans l’apparence choisie au-dessus : celle des réglages, claire ou sombre ;
- la vignette aux tailles du Finder, avec son badge ;
- une note quand le Finder ferait autre chose, par exemple montrer l’aperçu d’Apple ;
- sous **Détails**, le type du fichier, les extensions qui répondraient et le temps qu’a pris le dessin.

Rien n’est enregistré ni mis en cache : essayer un fichier ne change rien dans le Finder.

## Diagnostic

![Diagnostic, qui montre quelle extension répond pour chaque type](/shots/settings-diagnostics.webp "Diagnostic")

On ne peut pas demander à macOS quelle extension Quick Look utilise pour un fichier ; Diagnostic la prédit donc à partir des extensions installées et des règles d’Apple. Tapez des extensions, des noms de fichiers ou des types comme `net.daringfireball.markdown` dans le champ de recherche, ou cliquez sur **Tous les types du catalogue**. Pour chacun, vous voyez :

- le type que macOS lui donne ;
- quel aperçu et quelle vignette répondent, ceux de {app} ou d’une autre app, et pourquoi ;
- les autres apps dont les extensions veulent le même type.

**Copier le rapport** copie le résultat sous forme de texte, pour un rapport de bug. **Extensions Coup d’œil installées** liste toutes les extensions de votre Mac, qui les a faites, si elles sont activées et combien de types elles revendiquent.

## À propos

![La section À propos, avec la version, le groupe Mises à jour et les logiciels d’autres auteurs](/shots/settings-about.webp "À propos")

La version de {app}, le groupe **Mises à jour**, et les logiciels d’autres auteurs qu’il utilise, chacun avec sa licence.

- **Rechercher automatiquement les mises à jour** et **Rechercher maintenant :** voir [Mises à jour](/docs/updates/).

## Ce que vous ne pouvez pas désactiver

Les mots de passe, jetons et clés des fichiers texte, de code et de configuration, comme les fichiers de démarrage du shell (`.zshrc`), les profils de configuration et les URL, sont toujours masqués, quelle que soit la position de l’interrupteur. Dans un aperçu de code, **Afficher les valeurs** les révèle le temps de ce coup d’œil.

Les clés privées et les fichiers d’identifiants ne sont jamais affichés ni dessinés. Aucun réglage ne change cela ; voir [Confidentialité et sécurité](/docs/privacy-security/).

## Où sont gardés les réglages

Dans le conteneur de groupe d’apps `~/Library/Group Containers/{group}/`. Les extensions les lisent à chaque dessin : un changement s’applique donc au prochain aperçu que vous ouvrez.
