import Foundation

/// Niveau de risque d'un élément. Seuls les éléments `safe` sont présélectionnés.
enum Safety: String, Codable, Sendable, CaseIterable, Comparable {
    case safe
    case review
    case dangerous

    var label: String {
        switch self {
        case .safe: "Sans risque"
        case .review: "À vérifier"
        case .dangerous: "Risqué"
        }
    }

    var explanation: String {
        switch self {
        case .safe: "Régénéré automatiquement par l'outil concerné."
        case .review: "Peut contenir des données utiles : vérifiez avant de nettoyer."
        case .dangerous: "Suppression déconseillée sans savoir exactement ce que c'est."
        }
    }

    private var rank: Int {
        switch self {
        case .safe: 0
        case .review: 1
        case .dangerous: 2
        }
    }

    static func < (lhs: Safety, rhs: Safety) -> Bool { lhs.rank < rhs.rank }
}

/// Grandes familles affichées dans la barre latérale.
enum CleanupCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case xcode
    case devCaches
    case aiTools
    case projects
    case orphans
    case systemJunk
    case installed
    case largeFiles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xcode: "Xcode & Apple"
        case .devCaches: "Caches de dev"
        case .aiTools: "IA & Claude"
        case .projects: "Projets & environnements"
        case .orphans: "Restes d'apps"
        case .systemJunk: "Caches & journaux"
        case .installed: "Outils & polices"
        case .largeFiles: "Gros fichiers"
        }
    }

    var subtitle: String {
        switch self {
        case .xcode: "DerivedData, simulateurs, archives, supports d'appareils"
        case .devCaches: "npm, pnpm, pip, uv, cargo, Go, Gradle, Homebrew…"
        case .aiTools: "Claude Code, Claude, Cursor, VS Code, modèles locaux"
        case .projects: "Dépôts, worktrees, copies et dépendances par projet"
        case .orphans: "Fichiers d'apps désinstallées, albums retirés de Musique"
        case .systemJunk: "Caches d'apps, journaux, rapports de plantage"
        case .installed: "Paquets Homebrew et polices que vous avez ajoutés"
        case .largeFiles: "Fichiers volumineux dans vos dossiers personnels"
        }
    }

    var symbol: String {
        switch self {
        case .xcode: "hammer"
        case .devCaches: "shippingbox"
        case .aiTools: "sparkles"
        case .projects: "folder.badge.gearshape"
        case .orphans: "puzzlepiece.extension"
        case .systemJunk: "doc.text.magnifyingglass"
        case .installed: "wrench.and.screwdriver"
        case .largeFiles: "externaldrive"
        }
    }
}

/// Comment un élément est nettoyé.
enum CleanupMethod: Codable, Sendable, Hashable {
    /// Mise à la Corbeille (restaurable).
    case trash
    /// `git worktree remove` puis `git worktree prune` (refuse un worktree modifié).
    case gitWorktreeRemove(repository: String)
    /// Commande officielle de l'outil (ex. `xcrun simctl delete <UDID>`).
    case command(executable: String, arguments: [String])
    /// Affiché pour information uniquement (ex. image disque Docker).
    case displayOnly

    var label: String {
        switch self {
        case .trash: "Mise à la Corbeille"
        case .gitWorktreeRemove: "git worktree remove"
        case let .command(executable, arguments):
            Self.commandLabel(executable: executable, arguments: arguments)
        case .displayOnly: "Information seulement"
        }
    }

    /// Libellé sans chemin ni option : « git worktree prune », « xcrun simctl delete … ».
    static func commandLabel(executable: String, arguments: [String]) -> String {
        let tool = URL(fileURLWithPath: executable).lastPathComponent
        // git : seulement la sous-commande, après les options globales (-c clé=valeur, -C dossier, --no-pager).
        if tool == "git", let c = arguments.lastIndex(of: "-C") {
            return (["git"] + arguments.dropFirst(c + 2).filter { !$0.contains("/") }).joined(separator: " ")
        }
        return ([tool] + arguments.map { $0.contains("/") ? "…" : $0 }).joined(separator: " ")
    }

    var isActionable: Bool {
        if case .displayOnly = self { return false }
        return true
    }

    var isRestorable: Bool {
        if case .trash = self { return true }
        return false
    }
}

/// Un élément trouvé par l'analyse, que l'utilisateur peut nettoyer.
struct CleanupItem: Identifiable, Sendable, Hashable, Codable {
    var id: String
    var title: String
    var detail: String
    var path: String?
    var size: Int64
    var safety: Safety
    var category: CleanupCategory
    /// Sous-groupe affiché (ex. « npm », « Simulateurs », nom du projet).
    var group: String
    var method: CleanupMethod
    var ruleID: String
    var lastModified: Date?
    /// Si non nul, l'élément est protégé et ne peut pas être sélectionné.
    var protectedReason: String?
    /// Apps qui doivent être fermées avant le nettoyage.
    var owningBundleIDs: [String] = []
    /// Le chemin est-il régénéré automatiquement ?
    var regenerable: Bool = false
    /// Autres chemins nettoyés avec cet élément (ex. fichiers d'un même projet Claude).
    var additionalPaths: [String] = []
    /// Identité de chaque chemin relevée à l'analyse (périphérique + inode), revérifiée avant de supprimer.
    /// Optionnel : les analyses enregistrées avant ce champ se relisent sans lui.
    var identities: [String: FileIdentity]? = nil

    var allPaths: [String] { (path.map { [$0] } ?? []) + additionalPaths }

    /// Le même élément avec l'identité actuelle de ses chemins, à relever au moment de l'analyse.
    func stampingIdentities() -> CleanupItem {
        var copy = self
        var found: [String: FileIdentity] = [:]
        for p in allPaths { found[p] = FileIdentity.of(p) }
        copy.identities = found.isEmpty ? nil : found
        return copy
    }

    var isSelectable: Bool { protectedReason == nil && method.isActionable }
    var isPreselected: Bool { isSelectable && safety == .safe }
    var url: URL? { path.map { URL(fileURLWithPath: $0) } }
}

/// Identité d'un chemin sur le disque : un élément remplacé (supprimé puis recréé, lien changé) n'a plus la même.
/// Ni date de modification ni taille : un cache change sans cesse sans être remplacé. Ni numéro de périphérique :
/// il change quand un SSD est rebranché.
struct FileIdentity: Codable, Sendable, Hashable {
    var inode: UInt64
    /// Type de l'entrée (`st_mode & S_IFMT`) : fichier, dossier, lien…
    var type: UInt16

    /// Sans suivre le dernier lien symbolique : c'est le lien lui-même qui part à la Corbeille.
    static func of(_ path: String) -> FileIdentity? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return FileIdentity(inode: UInt64(st.st_ino), type: UInt16(st.st_mode & S_IFMT))
    }

    /// Même élément qu'à l'analyse ? Un fichier ordinaire réécrit d'un bloc par macOS (préférences .plist)
    /// change d'inode sans être remplacé : pour lui, seul un changement de type compte.
    /// Dossiers et liens gardent la comparaison d'inode.
    func isSameItem(as current: FileIdentity) -> Bool {
        guard type == current.type else { return false }
        return type == UInt16(S_IFREG) || inode == current.inode
    }
}

/// Une entrée de l'historique des nettoyages.
struct HistoryEntry: Codable, Sendable, Identifiable, Hashable {
    var id: UUID
    var date: Date
    var title: String
    var originalPath: String?
    var trashedPath: String?
    var size: Int64
    var method: String
    var succeeded: Bool
    var message: String?
    var restored: Bool = false
}

/// Résultat d'un nettoyage.
struct CleanupOutcome: Sendable {
    var freed: Int64 = 0
    var succeeded: [CleanupItem] = []
    var failures: [(item: CleanupItem, reason: String)] = []
    var entries: [HistoryEntry] = []
    /// Éléments refusés par le système de fichiers faute de droits (ex. app installée par root).
    var permissionDeniedIDs: Set<String> = []
    /// Albums déjà retirés de Musique (en tout ou en partie), même si leurs fichiers n'ont pas bougé.
    var removedFromMusic = 0
}

/// Erreurs non bloquantes remontées pendant l'analyse.
struct ScanIssue: Sendable, Hashable, Identifiable {
    var id: String { path + message }
    var path: String
    var message: String
    var isPermission: Bool
}
