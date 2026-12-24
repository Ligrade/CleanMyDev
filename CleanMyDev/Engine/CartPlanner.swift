import Foundation

/// Une app mise dans le panier pour être désinstallée, avec les restes choisis.
struct UninstallJob: Identifiable, Sendable, Hashable {
    var app: InstalledApp
    var leftovers: [CleanupItem]
    var removeApp: Bool

    var id: String { app.path }
    var size: Int64 { leftovers.reduce(0) { $0 + $1.size } + (removeApp ? (app.size ?? 0) : 0) }
    var itemCount: Int { leftovers.count + (removeApp ? 1 : 0) }
    var paths: [String] { leftovers.flatMap(\.allPaths) + (removeApp ? [app.path] : []) }
}

/// Prépare le contenu du panier avant nettoyage : les désinstallations passent en premier
/// (l'app doit partir avant ses restes) et aucun chemin n'est traité deux fois.
enum CartPlanner {
    struct Plan: Sendable {
        var jobs: [UninstallJob]
        var items: [CleanupItem]

        var size: Int64 { jobs.reduce(0) { $0 + $1.size } + items.distinctSize }
        var count: Int { jobs.reduce(0) { $0 + $1.itemCount } + items.count }
        var isEmpty: Bool { count == 0 }
        /// Une partie au moins passe par la Corbeille : l'espace n'est rendu qu'une fois celle-ci vidée.
        /// Les désinstallations n'y passent jamais (voir AppUninstaller.uninstall).
        var usesTrash: Bool { items.contains(where: \.method.isRestorable) }
    }

    static func plan(items: [CleanupItem], jobs: [UninstallJob]) -> Plan {
        func overlaps(_ a: String, _ b: String) -> Bool { a == b || a.hasPrefix(b + "/") }

        // Entre deux apps : un même reste (conteneur partagé…) n'est gardé qu'une fois.
        var seen: [String] = []
        var cleanJobs: [UninstallJob] = []
        for job in jobs.sorted(by: { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }) {
            var j = job
            if j.removeApp { seen.append(j.app.path) }
            j.leftovers = j.leftovers.filter { item in
                guard let p = item.path else { return true }
                if seen.contains(where: { overlaps(p, $0) }) { return false }
                seen.append(p)
                return true
            }
            if j.itemCount > 0 { cleanJobs.append(j) }
        }

        // Un élément d'analyse déjà couvert par une désinstallation (même dossier ou dossier inclus) est retiré.
        let jobPaths = cleanJobs.flatMap(\.paths)
        let rest = items.filter { item in
            !item.allPaths.contains { p in jobPaths.contains { overlaps(p, $0) } }
        }
        return Plan(jobs: cleanJobs, items: rest)
    }
}
