---
title: "Installer {app}"
description: Téléchargez l’app, placez-la dans Applications et ouvrez-la une fois.
section: start
order: 1
---

## Ce qu’il vous faut

- Un Mac avec puce Apple et macOS {macos} ou ultérieur.
- Quelques minutes pour [activer les extensions](/docs/enable-extensions/) après le premier lancement.

## Télécharger l’image disque

1. Téléchargez l’image disque (DMG) depuis la [page d’accueil](/#install). Toutes les versions, avec leurs sommes de contrôle, sont aussi sur la [page des versions sur GitHub](https://github.com/haliloncen/dikiz/releases).
2. Ouvrez-la et faites glisser {app} dans votre dossier **Applications**.
3. Éjectez l’image disque.

Apple a vérifié et notarisé {app}, qui porte une signature Developer ID : Gatekeeper le laisse donc s’ouvrir sans avertissement.

## Ou installer avec Homebrew

```sh
brew install --cask {tap}
```

{app} se met à jour tout seul, donc `brew upgrade` le laisse de côté, sauf si vous ajoutez `--greedy`. Voir [Mises à jour](/docs/updates/).

## L’ouvrir une fois

Ouvrez {app} depuis votre dossier Applications. macOS enregistre ses extensions Quick Look à la première ouverture de l’app ; inutile de la laisser ouverte. C’est dans l’app que vous changez les réglages et voyez quel aperçu répond pour quel fichier.

Ensuite, [activez les extensions](/docs/enable-extensions/) dans Réglages Système.

> [!TIP]
> Gardez {app} dans Applications. macOS cherche les extensions Quick Look dans les apps qu’il a enregistrées ; si vous déplacez l’app, ouvrez-la une fois de plus depuis son nouvel emplacement.
