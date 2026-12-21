---
title: Confidentialité et sécurité
description: Ce que {app} lit, ce qu’il ne fait jamais, et comment il garde les secrets hors de vue.
section: app
order: 2
---

Quick Look ouvre des fichiers que vous n’avez pas encore ouverts, parfois des fichiers que vous venez de télécharger. {app} est conçu pour que regarder un fichier soit toujours sans danger.

## Le réseau : seulement la recherche de mises à jour

Les extensions de {app} s’exécutent dans la sandbox d’Apple et ne chargent jamais rien depuis Internet : Mermaid, les formules et les diagrammes sont dessinés par du code dans l’app. Trois extensions (Markdown, Diagram et Media) portent l’autorisation réseau sortante d’Apple uniquement parce que WebKit, qui dessine leurs pages, ne peut pas lancer ses processus d’aide sans elle. Chaque requête de ces pages est bloquée par une liste de règles de contenu et une Content-Security-Policy, donc rien n’est récupéré.

L’app elle-même ne fait qu’une sorte de requête : une fois par jour quand elle est ouverte, elle demande à `dikiz.halil.works` s’il existe une nouvelle version, et télécharge une mise à jour depuis les versions du projet sur GitHub. Comme toute recherche de mises à jour, la requête indique au serveur la version de {app} et celle de macOS, et rien sur vos fichiers. Vous pouvez désactiver cette recherche ; voir [Mises à jour](/docs/updates/). {app} n’a aucune mesure d’audience et n’envoie rien d’autre nulle part.

## Rien dans un fichier n’est exécuté

- Les scripts des fichiers Markdown, HTML et SVG ne s’exécutent pas ; seul le code de dessin de {app} s’exécute.
- Les fichiers XML ne chargent pas de définitions ni d’entités externes.
- Les archives sont lues, jamais décompressées sur le disque, et rien de leur contenu n’est ouvert par une autre app.
- Les binaires sont lus comme des données : leurs architectures et bibliothèques sont listées, mais aucun code n’est chargé.

## Les fichiers secrets ne sont jamais affichés

Avant d’afficher du texte, {app} vérifie si le fichier contient un secret, d’après son contenu et son nom :

- clés privées (clés PEM, OpenSSH et PuTTY), et fichiers nommés comme `id_rsa` ou `id_ed25519` ;
- fichiers `kubeconfig` avec des clés client ou des jetons ;
- identifiants AWS, fichiers `.netrc`, `.pgpass` et `.htpasswd` ;
- fichiers `.key`, `.p8`, `.p12` et `.pem` qui contiennent une clé privée.

Pour ces fichiers, l’aperçu n’affiche qu’une carte indiquant que le contenu n’est pas montré, et aucune vignette n’est dessinée. Cela ne peut pas être désactivé.

La vérification couvre tout ce qu’un aperçu affiche, pas seulement le début du fichier : la fin d’un long journal, un fichier dans une archive, les parties décodées d’une archive web ou d’un notebook, et le texte d’un diagramme.

## Valeurs masquées

- Les fichiers `.env` et les modèles comme `.env.example` montrent leurs clés, avec les valeurs masquées jusqu’à ce que vous cliquiez sur **Afficher les valeurs**. Vous pouvez changer cela dans les [Réglages](/docs/settings/).
- Les cookies des fichiers HAR, les mots de passe des profils de configuration et les clés des fichiers VPN sont masqués aussi.
- Les manifestes de Secret Kubernetes et les fichiers nommés comme `secrets.yaml` montrent leurs clés avec toutes les valeurs masquées ; les valeurs de mots de passe, de jetons et de clés d’API des autres fichiers YAML, JSON, TOML et INI sont masquées de la même façon. **Afficher les valeurs** les révèle.
- Dans tous les autres fichiers texte, de code et de configuration, y compris les fichiers de démarrage du shell comme `.zshrc`, les listes de propriétés, le Markdown et les fichiers à l’intérieur des archives, les formats de jetons connus (comme les jetons GitHub, Slack et Stripe et les clés d’accès AWS), les mots de passe dans les URL et les valeurs des variables nommées comme un mot de passe ou un jeton sont toujours masqués, quel que soit le réglage. Dans un aperçu de code, **Afficher les valeurs** les révèle le temps de ce coup d’œil.

## Quand macOS affiche le fichier

Certains types restent aux extensions d’Apple : macOS garde les aperçus des `.txt`, `.csv` et `.svg`, et souvent les vignettes des `.py`, `.md`, `.json` et `.log` (voir [Vignettes du Finder](/docs/thumbnails/)). Ce qu’Apple affiche échappe à la protection de {app} : une clé privée dans un tel fichier peut apparaître dans son aperçu ou son icône, et l’aperçu SVG d’Apple peut charger des images et des styles depuis Internet.

## Les archives qui tentent des tours

Les aperçus d’archives avertissent des entrées avec `../` ou des chemins absolus, des noms avec des caractères de droite à gauche, et des archives qui grossiraient bien au-delà de leur taille une fois décompressées. Les archives dans des archives sont ouvertes sur deux niveaux au plus, et chaque liste a une limite de temps, d’entrées et d’octets.

## Journaux

{app} n’écrit dans le journal système que ce qui aide à trouver une panne, comme la durée d’un aperçu. Les chemins et les contenus de fichiers sont marqués comme privés, ils n’apparaissent donc pas dans les journaux que vous partagez.
