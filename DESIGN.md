# Design

Mode : **Operate** (app native macOS). Le monde visuel est macOS lui-même, dans la sobriété d'une page produit Apple : rien d'inventé là où le système a déjà une réponse.

## Principes appliqués

- **Un seul geste de nettoyage.** Le bac (`AppModel.selection` + `uninstallJobs`) est global. Une seule barre en bas de la fenêtre (`CartBar`), identique sur chaque écran, et un seul récapitulatif (`CartSheet`). Seuls ces deux endroits emploient le verbe « Nettoyer » ou la confirmation « Mettre à la Corbeille ». Ailleurs, on coche, on « met dans le bac » ou on « retire ». Le mot « supprimer » n'apparaît pas dans l'interface.
- **Désinstaller passe aussi par le bac.** L'app est la première ligne de ce qui part, cochée par défaut, au même rang que ses restes ; « Tout cocher » prend tout d'un coup. Ouvrir une app ne la met jamais dans le bac : le bouton « Mettre dans le bac » crée un `UninstallJob`. `CartPlanner` fait partir chaque app avant ses restes, et ne traite jamais deux fois le même chemin, même quand l'analyse liste ce chemin elle aussi.
- **Classer pour décider vite.** L'ordre « Recommandé » met le sans-risque d'abord, puis le plus lourd. Il ne montre aucun score inventé. Toutes les listes partagent les mêmes réglages (`ItemBrowser`) :
  - Tri : Recommandé, Taille, Ancienneté, Nom.
  - Filtres : risque et disque.
  - Regroupement : par outil, projet, catégorie ou disque, ou sans regroupement.
- **Doux à l'œil, complet sur le fond.**
  - Les pastilles de risque sont un simple point coloré. Le mot ne s'affiche que pour « À vérifier » et « Risqué ».
  - Les icônes de catégorie sont des symboles teintés sur un fond à 14 %, sans dégradé.
  - Le chemin et la date restent visibles. Le bouton Finder n'apparaît qu'au survol.

## Jetons (`Views/Theme.swift`)

- **Accent :** `#5C6BFF` par défaut, au choix dans les Réglages (7 teintes, `Preferences.Accent`). Il sert aux actions principales, aux sélections et au bac, jamais à la décoration. Le second accent, `accent2`, est réservé aux disques externes.
- **Risque :** vert, orange et rouge du système.
- **Catégories :** sept teintes douces, utilisées seulement pour l'icône de la catégorie.
- **Surfaces :**
  - Le fond est `.background`.
  - Les blocs groupés à la manière des Réglages (`GroupedBlock`) utilisent `Color.primary` à 4,5 %, avec des filets à 8 %.
  - Le rayon est de 12 pt.
- **Espacements :** grille de 4 pt (4, 8, 12, 16, 24, 32).
- **Typographie :** SF Pro uniquement. Les titres d'écran sont en `title2` semibold, la vue d'ensemble en `largeTitle` semibold. Les chiffres sont en `monospacedDigit`. Le monospace sert seulement aux chemins.
- **Mouvement :** 150 à 250 ms en ease-out, uniquement pour un changement d'état (survol, total du bac, barres de stockage).

## Personnalisation et mémoire

- Réglages en trois onglets : Général (thème, couleur d'accent, tailles dans la barre latérale, ordre des listes, présélection du sans-risque, analyse au lancement), Disques et dossiers, À propos.
- La dernière analyse est gardée (`ScanStore`, `last-scan.json`) et reprise au lancement, sans les chemins disparus depuis. La vue d'ensemble et le bac le signalent, avec un lien pour relancer.

## À éviter

- Grilles de cartes de même taille.
- Anneau de progression en guise de contenu.
- Chiffre géant entouré de statistiques.
- Texte en dégradé.
- Gros boutons rouges dans les écrans.
- Un bouton « Nettoyer » par écran.
- Surtitre au-dessus d'un titre.
