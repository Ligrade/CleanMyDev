# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos (application native SwiftUI, macOS 26+ ; hors des valeurs web/ios/android/adaptive)

## Users

Des développeurs sur Mac, en particulier ceux qui travaillent avec Claude Code et des outils d'IA. Ils voient leur disque se remplir de caches, de dépendances, de worktrees et de copies de projets, sans savoir ce qui peut partir sans risque. L'app est destinée à être distribuée à d'autres développeurs, pas seulement à son auteur : la première ouverture doit être compréhensible sans aide.

## Product Purpose

Récupérer de l'espace disque sur un Mac de développeur sans jamais casser un projet ni perdre du travail. Chaque élément trouvé est expliqué, classé par risque et mis à la Corbeille, donc restaurable. C'est réussi quand l'utilisateur libère beaucoup d'espace en quelques minutes, en comprenant ce qu'il supprime.

## Positioning

Spécialisé « dev et IA » plutôt que nettoyeur généraliste. L'app comprend l'état git des worktrees et des projets (travail non commité ou non poussé protégé), les données de Claude Code (mémoire et réglages jamais touchés) et les environnements parallèles créés par les agents. Elle regroupe aussi les versions et copies d'un même projet.

## Operating Context

- Analyse en lecture seule : caches de dev (npm, pip, Cargo, Gradle…), Xcode (DerivedData, simulateurs, runtimes), outils d'IA (Claude, Claude Code, Cursor, modèles locaux), projets et worktrees, restes d'apps, caches et journaux, gros fichiers.
- Disques externes (SSD) analysés quand ils sont activés dans les Réglages.
- Désinstallation d'apps du disque interne avec recherche de leurs fichiers restants, façon Pearcleaner.
- Accès complet au disque recommandé ; l'app reste utilisable sans lui.

## Capabilities and Constraints

- Tout passe par la Corbeille et reste restaurable depuis l'Historique, sauf ce qui est signalé « définitif » : la désinstallation d'une app et les commandes officielles (simctl, git worktree remove, Homebrew, caches Go et pnpm).
- Trois niveaux de risque : Sans risque (présélectionné), À vérifier, Risqué. Seul le sans-risque est coché d'office.
- Garde-fous : racines protégées, mémoire et réglages de Claude Code, travail git non sauvegardé, apps ouvertes, dossiers système des disques externes.
- Interface en français. Pas de réseau : aucune donnée ne quitte le Mac.
- Classement voulu (confirmé) : priorités recommandées par l'app (le plus d'espace pour le moins de risque), tri et filtres (taille, ancienneté, risque, type, projet, disque), et vue par projet ou par outil.
- Nettoyage voulu (confirmé) : un bac unique. On coche dans n'importe quel écran ; un seul récapitulatif et un seul bouton de nettoyage, toujours au même endroit, sans répéter « supprimer » partout.

## Brand Commitments

- Nom : CleanMyDev. Signature « by Ligrade », affichée sous les disques avec la version.
- Icône : carré arrondi en dégradé violet-bleu, anneau et disque interne du Mac en blanc (`tools/make-icon.swift`).
- Exigence de l'auteur : sobriété et précision d'une page produit Apple, aucun effet « généré par IA ».

## Evidence on Hand

Aucun témoignage, chiffre d'usage ou client à afficher. Les seuls chiffres légitimes sont ceux mesurés sur le Mac de l'utilisateur pendant l'analyse.

## Product Principles

1. La confiance avant le volume : expliquer pourquoi chaque élément est là et s'il peut partir.
2. Le travail de l'utilisateur est sacré : en cas de doute, on protège.
3. Un seul geste de nettoyage, réversible, au même endroit.
4. Classer pour décider vite : le plus utile et le plus sûr d'abord.
5. Doux à l'œil, complet sur le fond : peu de bruit, toute l'information à un clic.
