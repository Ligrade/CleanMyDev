<p align="center">
  <img src="CleanMyDev/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Icône de CleanMyDev">
</p>

<h1 align="center">CleanMyDev</h1>

<p align="center">
  Le nettoyeur de disque pour les développeurs sur Mac.<br>
  Caches, dépendances, worktrees, données des outils d'IA : récupérez de l'espace sans casser un projet.
</p>

<p align="center">macOS 26+ · SwiftUI · version 0.1.3 · by Ligrade</p>

---

## Pourquoi

Un Mac de développeur se remplit tout seul : `node_modules`, DerivedData, simulateurs, caches npm ou Cargo, worktrees créés par les agents, copies d'un même projet. Les nettoyeurs généralistes ne savent pas ce qui peut partir. CleanMyDev, si : il lit l'état git de chaque projet, reconnaît les données de Claude Code et explique chaque élément avant de le proposer.

## Ce que fait l'app

- **Analyse en lecture seule** de sept familles :
  - Projets & environnements : dépôts, worktrees, copies et dépendances, regroupés par projet.
  - IA & Claude : Claude Code, Claude, Cursor, VS Code, modèles locaux.
  - Xcode & Apple : DerivedData, simulateurs, archives, supports d'appareils.
  - Caches de dev : npm, pnpm, pip, uv, Cargo, Go, Gradle, Homebrew…
  - Restes d'apps : fichiers laissés par des apps désinstallées.
  - Caches & journaux : caches d'apps, journaux, rapports de plantage.
  - Gros fichiers : fichiers volumineux dans vos dossiers personnels, listés à part.
- **Classement** : l'ordre « Recommandé » met le sans-risque et le plus lourd en premier. Tri par taille, ancienneté ou nom. Filtres par risque et par disque. Regroupement par outil, projet, catégorie ou disque.
- **Un seul bac** : on coche dans n'importe quel écran, tout atterrit dans le même bac. Un seul récapitulatif, un seul bouton « Nettoyer… ».
- **Désinstallation complète** : l'app et tout ce qu'elle laisse (préférences, caches, conteneurs, agents de lancement), cochés d'un coup. Limité au disque interne.
- **Disques externes** : les SSD externes sont analysés quand ils sont activés dans les Réglages.
- **Historique** : chaque nettoyage est consigné et restaurable depuis la Corbeille.

## Les garde-fous

- Tout part à la **Corbeille**, donc tout se restaure. Seules les commandes officielles signalées « Définitif » (`simctl`, `git worktree remove`) ne passent pas par elle.
- Trois niveaux de risque : **Sans risque** (coché d'office), **À vérifier**, **Risqué**.
- Jamais touchés : la mémoire et les réglages de Claude Code, le travail git non commité ou non poussé, les racines protégées, les dossiers système des disques externes.
- Une app ouverte bloque le nettoyage de ses fichiers : l'app demande de la quitter d'abord.
- **Aucun réseau** : aucune donnée ne quitte le Mac.

## Installation depuis les sources

Prérequis : macOS 26, Xcode 26 et [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate && xcodebuild -project CleanMyDev.xcodeproj -scheme CleanMyDev -derivedDataPath build.noindex build
```

```bash
open build.noindex/Build/Products/Debug/CleanMyDev.app
```

Pour tout analyser, accordez l'**Accès complet au disque** à CleanMyDev dans Réglages Système › Confidentialité et sécurité. L'app reste utilisable sans, mais certains dossiers ne seront pas lus.

## Développement

Lancer les tests :

```bash
xcodebuild -project CleanMyDev.xcodeproj -scheme CleanMyDev -derivedDataPath build.noindex test
```

Analyse en lecture seule avec captures de chaque écran et un rapport texte, sans rien supprimer :

```bash
build.noindex/Build/Products/Debug/CleanMyDev.app/Contents/MacOS/CleanMyDev --scan-report ~/Desktop/rapport-cleanmydev
```

Régénérer l'icône (1024 px, à redimensionner ensuite dans `AppIcon.appiconset`) :

```bash
swift tools/make-icon.swift icon-1024.png
```

### Organisation

| Dossier | Contenu |
|---|---|
| `CleanMyDev/Engine` | Scanners, calcul des tailles, nettoyage, désinstallation, planification du bac |
| `CleanMyDev/App` | Modèles d'état (`AppModel`, `UninstallerModel`), classement, rapport d'analyse |
| `CleanMyDev/Views` | Écrans SwiftUI et jetons de design (`Theme.swift`) |
| `CleanMyDev/Models` | Types partagés : éléments, catégories, niveaux de risque |
| `CleanMyDevTests` | Tests du moteur |
| `tools` | Génération de l'icône |

Les choix de produit sont décrits dans [PRODUCT.md](PRODUCT.md), ceux d'interface dans [DESIGN.md](DESIGN.md).

---

<p align="center">by Ligrade</p>
