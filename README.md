<p align="center">
  <img src="CleanMyDev/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" alt="Icône de CleanMyDev">
</p>

<h1 align="center">CleanMyDev</h1>

<p align="center">
  Le nettoyeur de disque pour les développeurs sur Mac.<br>
  Caches, dépendances, worktrees, données des outils d'IA : récupérez de l'espace sans casser un projet.
</p>

<p align="center">macOS 26+ · SwiftUI · version 0.4.2 · by Ligrade</p>

---

## Ce que fait l'app

- Repère ce qui encombre un Mac de développeur : `node_modules`, DerivedData, simulateurs, caches npm, pip, Cargo, Homebrew…
- Regroupe projets, worktrees et copies, en lisant l'état git de chacun.
- Reconnaît les données de Claude Code, Cursor, VS Code et des modèles locaux.
- Retrouve les restes d'apps désinstallées, y compris dans la Bibliothèque du Mac (`/Library`), les « Relocated Items » laissés par macOS dans le dossier Partagé et les gros fichiers oubliés.
- Désinstalle une app avec tout ce qu'elle laisse derrière elle.
- Analyse aussi les SSD externes, si vous les activez dans les Réglages.

## Les garde-fous

- Les fichiers partent à la **Corbeille** et se restaurent depuis l'Historique.
- **Définitif, sans Corbeille** : désinstaller une app, et tout ce qui passe par une commande officielle (worktrees git, simulateurs, paquets Homebrew, caches Go et pnpm). L'app le dit avant de confirmer.
- Chaque élément a un niveau de risque : **Sans risque**, **À vérifier** ou **Risqué**.
- **Aucun réseau** : rien ne quitte votre Mac.

## Installation

1. Téléchargez le zip de la dernière version sur la page [Releases](https://github.com/Ligrade/CleanMyDev/releases/latest).
2. Décompressez-le et glissez **CleanMyDev** dans le dossier Applications.
3. Au premier lancement, faites clic droit sur l'app › **Ouvrir** (elle n'est pas notarisée). Ou dans le Terminal :
   ```bash
   xattr -dr com.apple.quarantine /Applications/CleanMyDev.app
   ```
4. Accordez l'**Accès complet au disque** dans Réglages Système › Confidentialité et sécurité, pour que l'app voie tout.

CleanMyDev est gratuit et open source, sous [licence MIT](LICENSE).

<details>
<summary>Compiler depuis les sources</summary>

Avec Xcode 26 :

```bash
brew install xcodegen
xcodegen generate && xcodebuild -project CleanMyDev.xcodeproj -scheme CleanMyDev -configuration Release -derivedDataPath build.noindex build
```

</details>

<details>
<summary>Rapport d'analyse en JSON (pour Claude Code)</summary>

```bash
/Applications/CleanMyDev.app/Contents/MacOS/CleanMyDev --scan-report ~/Desktop/rapport-cleanmydev
```

Lance une analyse en **lecture seule** (rien n'est nettoyé), écrit `rapport.txt`, `rapport.json` et des captures de l'interface, puis quitte. `rapport.json` suit un schéma versionné (`schemaVersion`, actuellement 2 : les totaux ne comptent plus deux fois un dossier contenu dans un autre, ni les éléments protégés) : `totals`, puis `categories[]`, chacune avec ses `items[]` (`path` en `~/…`, `sizeBytes`, `risk` : `safe` · `review` · `dangerous`, `protectionReason`, `method`, `restorable`). Seulement des chemins, des tailles et des motifs, jamais le contenu d'un fichier.

</details>

---

<p align="center">by Ligrade</p>
