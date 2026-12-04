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
            ([URL(fileURLWithPath: executable).lastPathComponent] + arguments).joined(separator: " ")
        case .displayOnly: "Information seulement"
        }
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

    var allPaths: [String] { (path.map { [$0] } ?? []) + additionalPaths }

    var isSelectable: Bool { protectedReason == nil && method.isActionable }
    var isPreselected: Bool { isSelectable && safety == .safe }
    var url: URL? { path.map { URL(fileURLWithPath: $0) } }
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
}

/// Erreurs non bloquantes remontées pendant l'analyse.
struct ScanIssue: Sendable, Hashable, Identifiable {
    var id: String { path + message }
    var path: String
    var message: String
    var isPermission: Bool
}
