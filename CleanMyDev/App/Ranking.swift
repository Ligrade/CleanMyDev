import Foundation

/// Tri, filtres et regroupements partagés par toutes les listes d'éléments.
enum ItemSort: String, CaseIterable, Identifiable {
    case recommended = "Recommandé"
    case size = "Taille"
    case age = "Ancienneté"
    case name = "Nom"
    var id: String { rawValue }

    var help: String {
        switch self {
        case .recommended: "Le sans-risque d'abord, puis le plus lourd"
        case .size: "Le plus lourd d'abord"
        case .age: "Le plus ancien d'abord"
        case .name: "Ordre alphabétique"
        }
    }
}

enum RiskFilter: String, CaseIterable, Identifiable {
    case all = "Tous les risques"
    case safe = "Sans risque"
    case review = "À vérifier"
    case dangerous = "Risqué"
    /// Les éléments que l'utilisateur a vérifiés et gardés, pour les revoir.
    case kept = "Déjà vérifiés"
    var id: String { rawValue }

    func accepts(_ item: CleanupItem) -> Bool {
        switch self {
        case .all, .kept: true
        case .safe: item.safety == .safe
        case .review: item.safety == .review
        case .dangerous: item.safety == .dangerous
        }
    }
}

enum ItemGrouping: String, CaseIterable, Identifiable {
    case tool = "Par outil"
    case project = "Par projet"
    case category = "Par catégorie"
    case disk = "Par disque"
    case none = "Sans regroupement"
    var id: String { rawValue }
}

/// Disque d'un élément : le Mac ou un disque externe (par nom).
enum DiskFilter: Hashable, Identifiable {
    case all
    case mac
    case volume(String)

    var id: String {
        switch self {
        case .all: "all"
        case .mac: "mac"
        case let .volume(name): "v:" + name
        }
    }

    var label: String {
        switch self {
        case .all: "Tous les disques"
        case .mac: "Ce Mac"
        case let .volume(name): name
        }
    }

    func accepts(_ item: CleanupItem) -> Bool {
        let volume = item.path.flatMap(Volumes.volumeName(for:))
        switch self {
        case .all: return true
        case .mac: return volume == nil
        case let .volume(name): return volume == name
        }
    }
}

enum Ranking {
    /// Ordre « Recommandé » : sélectionnable d'abord, puis le moins risqué, puis le plus lourd.
    static func recommendedOrder(_ a: CleanupItem, _ b: CleanupItem) -> Bool {
        if a.isSelectable != b.isSelectable { return a.isSelectable }
        if a.safety != b.safety { return a.safety < b.safety }
        return a.size > b.size
    }

    static func sorted(_ items: [CleanupItem], by sort: ItemSort) -> [CleanupItem] {
        switch sort {
        case .recommended: items.sorted(by: recommendedOrder)
        case .size: items.sorted { $0.size > $1.size }
        case .age:
            items.sorted { a, b in
                switch (a.lastModified, b.lastModified) {
                case let (x?, y?): x < y
                case (.some, nil): true
                case (nil, .some): false
                case (nil, nil): a.size > b.size
                }
            }
        case .name: items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    /// Ce que l'app recommande de libérer en premier : sûr ou à vérifier, jamais les gros fichiers personnels.
    static func recommendations(from items: some Collection<CleanupItem>, limit: Int) -> [CleanupItem] {
        Array(items.filter { $0.isSelectable && $0.safety != .dangerous && $0.category != .largeFiles && $0.size > 0 }
            .sorted(by: recommendedOrder)
            .prefix(limit))
    }

    /// Phrase courte qui dit pourquoi l'élément est recommandé.
    static func reason(for item: CleanupItem) -> String {
        switch item.safety {
        case .safe: item.regenerable ? "Se régénère tout seul" : "Sans risque"
        case .review: "À vérifier avant de nettoyer"
        case .dangerous: "Risqué"
        }
    }
}
