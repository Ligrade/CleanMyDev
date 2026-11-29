# BoostMyMac — plan produit (v0.1)

Nettoyeur macOS natif (SwiftUI, macOS 26+), pensé pour les développeurs qui travaillent avec Claude Code et des outils de dev.
Synthèse d'un atelier de 4 agents (écosystème dev, Claude/IA, Mac général, produit/architecture), mesures faites en lecture seule sur ce Mac.

## Ce qui pèse lourd sur ce Mac (mesuré le 29/11/2026)

| Poste | Taille | Niveau |
|---|---|---|
| Runtimes simulateur iOS 27.0 + 27.1 | 14,8 Go | À vérifier (`xcrun simctl runtime delete`) |
| Claude Desktop (VM 9,5 Go, caches Electron ~3,5 Go) | 14 Go | VM à vérifier, caches sans risque app fermée |
| Android (SDK Homebrew 5,9 Go + AVD 1,9 Go) | 7,8 Go | À vérifier |
| Reste de jeu Albion Online (launcher absent) | 7 Go | Reste d'app, à vérifier |
| Hugging Face (whisper-large-v3) | 2,9 Go | À vérifier (re-téléchargement) |
| Projet Voice Studio : .venv + .uv-cache | 3,5 Go | Sans risque (régénérable) |
| ~/.cache/hyperframes | 1,7 Go | À vérifier |
| ~/.npm (_npx 842 Mo dont ~520 Mo de doublons) | 1,3 Go | Sans risque |
| ~/.claude/projects (transcripts, dont cwd disparus) | 906 Mo | À vérifier, `memory/` jamais touché |
| Gradle | 800 Mo | Sans risque |

## Écrans

1. **Tableau de bord** : jauge du disque, « jusqu'à X récupérables », répartition par catégorie, bouton Analyser.
2. **Projets & environnements** : chaque projet regroupé avec ses worktrees (Claude ou non), copies et versions (`site`, `site-v2`, `site copie`), état git (branche, modifs non commitées, commits non poussés, dernier commit), dépendances régénérables (node_modules, .venv, .uv-cache, target, .build, .next…).
3. **IA & Claude** : transcripts Claude Code de projets disparus, caches de Claude Desktop, logs, npx, Hugging Face, HyperFrames, éditeurs.
4. **Xcode & Apple** : DerivedData, simulateurs indisponibles, runtimes, Device Support, archives, previews.
5. **Caches de dev** : npm, pnpm (prune), pip, uv, Gradle, Maven, Cargo, Go, Homebrew, Playwright, node-gyp, Android…
6. **Restes d'apps** : fichiers d'apps désinstallées (identifiant de bundle absent de toutes les apps installées, y compris sur disques externes via Spotlight).
7. **Caches & journaux** : caches d'apps, logs, rapports de plantage.
8. **Gros fichiers** : fichiers > 300 Mo dans les dossiers personnels.
9. **Historique** : chaque action, restauration depuis la Corbeille en un clic.

## Règles de sécurité (non négociables)

- Corbeille par défaut (`FileManager.trashItem`), jamais de bascule silencieuse vers une suppression définitive.
- Commandes officielles quand elles existent : `git worktree remove` (sans `--force`), `xcrun simctl delete/runtime delete`, `brew cleanup`, `pnpm store prune`, `go clean -modcache`. Signalées « définitif ».
- `PathGuard` : uniquement sous le dossier personnel (ou dossiers ajoutés par l'utilisateur), jamais les racines (`~`, `~/Library`, `~/Documents`…), jamais Keychains/iCloud/Mail/.ssh, jamais `~/.claude/projects/*/memory`, réglages, plugins, skills.
- Liens symboliques jamais suivis (mesure FTS_PHYSICAL, pas de changement de volume, hard links comptés une fois).
- Projet ou worktree avec modifications non commitées ou commits ni poussés ni fusionnés : **protégé**.
- App propriétaire ouverte (Xcode, Claude, VS Code…) : nettoyage de ses caches refusé tant qu'elle tourne.
- Seuls les éléments « Sans risque » sont présélectionnés ; projets actifs (< 7 jours) rétrogradés en « À vérifier ».
- Revérification juste avant l'action (existence, git propre, app fermée).
- Totaux affichés « jusqu'à » (clones APFS). L'espace n'est libéré qu'au vidage de la Corbeille.
- Aucun envoi réseau, aucune télémétrie.

## Architecture

```
BoostMyMac/
  App/        BoostMyMacApp, AppModel (@MainActor @Observable)
  Models/     Safety, CleanupCategory, CleanupMethod, CleanupItem, HistoryEntry
  Engine/     Paths, PathGuard, SizeCalculator (fts), Shell (Process sans shell, timeout)
              RuleCatalog + RuleScanner (règles déclaratives)
              ProjectScanner (projets, worktrees, familles, artefacts) + GitInspector
              ClaudeScanner (transcripts orphelins via le champ cwd)
              XcodeScanner (simctl : simulateurs, runtimes)
              OrphanScanner, LargeFileScanner, Cleaner + HistoryStore, DiskInfo, FullDiskAccess
  Views/      Sidebar, Dashboard, ItemList, Projects, History, Settings, ConfirmSheet
BoostMyMacTests/  PathGuard, tailles, glob, familles, worktrees, nettoyage sur fixtures
```

`BOOSTMYMAC_HOME=/chemin/fixtures` pointe toute l'app vers un faux dossier personnel pour tester sans risque.

## V1 (cette version)
Tout ce qui précède, sauf les points V2.

## V2
- Désinstallateur complet (glisser une .app).
- Doublons par hash, téléchargements anciens.
- Docker/OrbStack (prune guidé), Ollama/LM Studio.
- Helper privilégié (SMAppService) pour `/Library` et `/opt/homebrew`.
- Barre de menus + alerte d'espace faible, analyse planifiée.
- Rattachement de `memory/` Claude à un projet déplacé.
- Détection des processus npx/MCP vivants avant de toucher `~/.npm/_npx`.
- Signature Developer ID + notarisation (l'Accès complet au disque reste accordé entre versions).
