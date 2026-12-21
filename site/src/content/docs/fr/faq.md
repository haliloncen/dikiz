---
title: Questions et réponses
description: Le prix, les Mac, les aperçus d’Apple, les autres apps Quick Look, et le nom.
section: help
order: 2
---

## {app} est-il payant ?

Non. {app} est gratuit et open source, sous licence [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Voir [À propos](/about/).

## Sur quels Mac fonctionne-t-il ?

Sur tout Mac avec puce Apple et macOS {macos} ou ultérieur. Depuis macOS 15, les anciens plug-ins Quick Look (`.qlgenerator`) ne se chargent plus ; {app} repose sur les extensions Quick Look plus récentes qui les ont remplacés.

## Où l’obtenir ?

Téléchargez l’image disque depuis la [page d’accueil](/#install), ou installez-le avec Homebrew. [Installer {app}](/docs/install/) vous guide pour les deux. {app} se tient ensuite à jour tout seul ; voir [Mises à jour](/docs/updates/).

## Remplace-t-il les aperçus d’Apple ?

Seulement là où il fait mieux. Les fichiers que macOS montre déjà bien, comme les photos, les PDF, les documents Office et les vidéos, ne sont pas touchés. Pour Markdown, JSON, le texte brut et quelques autres types, macOS a son propre aperçu ; {app} les demande aussi, et c’est macOS qui décide lequel le Finder utilise. Voir [Types de fichiers pris en charge](/docs/file-types/).

## Fonctionne-t-il avec d’autres apps Quick Look ?

Oui, mais quand deux apps veulent le même type, macOS en choisit une. Désactivez les extensions dont vous ne voulez pas dans Réglages Système ; voir le [Dépannage](/docs/troubleshooting/).

## Lit-il mes fichiers ou envoie-t-il quelque chose ?

Il ne lit un fichier que pour dessiner son aperçu, dans la sandbox d’Apple, et les aperçus ne chargent jamais rien depuis le réseau. L’app elle-même ne fait que rechercher les mises à jour, et vous pouvez désactiver cela. Il ne collecte rien. Voir [Confidentialité et sécurité](/docs/privacy-security/).

## Peut-il modifier des fichiers ?

Non. Quick Look ne fait qu’afficher les fichiers ; {app} ne les modifie jamais.

## Pourquoi une vignette est-elle claire quand mon Mac est sombre ?

Le Finder ne dit pas aux extensions dans quelle apparence il est, et il garde les vignettes qu’il a dessinées ; les vignettes sont donc une carte claire et neutre. Les aperçus, eux, suivent l’apparence de votre Mac. Voir [Vignettes du Finder](/docs/thumbnails/).

## Puis-je demander un type de fichier ?

Oui : ouvrez une issue sur [GitHub](https://github.com/haliloncen/dikiz/issues). La page [Types de fichiers pris en charge](/docs/file-types/) montre ce que {app} affiche aujourd’hui et ce qui est prévu pour plus tard.

## Que veut dire le nom ?

*{app}* veut dire en turc un coup d’œil rapide par une fente, ce qui est exactement le rôle de Quick Look.
