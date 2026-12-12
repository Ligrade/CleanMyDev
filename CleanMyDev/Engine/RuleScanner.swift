import Foundation

/// Règle déclarative : un ou plusieurs chemins et la façon de les présenter et de les nettoyer.
struct CleanupRule: Sendable, Identifiable {
    enum Expansion: Sendable {
        /// Chaque chemin trouvé devient un élément.
        case whole
        /// Chaque enfant direct du chemin trouvé devient un élément.
        case children
    }

    var id: String
    var title: String
    var explanation: String
    var category: CleanupCategory
    var group: String
    var safety: Safety
    var paths: [String]
    var expansion: Expansion = .whole
    var method: CleanupMethod = .trash
    var owningBundleIDs: [String] = []
    var regenerable: Bool = true
    /// En dessous de cette taille, l'élément n'est pas affiché.
    var minimumSize: Int64 = 1_000_000
    /// Les enfants à ignorer en mode `.children`.
    var excludedChildren: Set<String> = []
    /// Préfixes d'enfants ignorés en mode `.children` (ex. « com.apple. »).
    var excludedChildPrefixes: [String] = []
    /// En mode `.children`, le nom de l'enfant est aussi l'identifiant de l'app propriétaire.
    var childOwnsBundleID: Bool = false
    /// Ne garder que les enfants plus anciens que ce nombre de jours.
    var olderThanDays: Int?
    /// Dernier filtre, après l'âge et la taille (ex. ne garder que les ZIP qui contiennent un installeur).
    var accepts: (@Sendable (String) -> Bool)? = nil
}

/// Dossiers de cache dont le nom n'est pas l'identifiant de l'app propriétaire.
let cacheOwnerAliases: [String: [String]] = [
    "BraveSoftware": ["com.brave.Browser"], "Google": ["com.google.Chrome"], "Firefox": ["org.mozilla.firefox"],
    "Mozilla": ["org.mozilla.firefox"], "Microsoft Edge": ["com.microsoft.edgemac"], "Spotify": ["com.spotify.client"],
    "Slack": ["com.tinyspeck.slackmacgap"], "discord": ["com.hnc.Discord"], "Claude": ["com.anthropic.claudefordesktop"],
    "Zed": ["dev.zed.Zed"], "JetBrains": ["com.jetbrains.intellij", "com.jetbrains.pycharm", "com.google.android.studio"],
    "Steam": ["com.valvesoftware.steam"], "Arc": ["company.thebrowser.Browser"],
]

/// ZIP d'installation : une archive dont le premier niveau ne contient qu'une app, un paquet ou une image disque.
enum InstallerArchive {
    static let installerExtensions: Set<String> = ["app", "pkg", "mpkg", "dmg"]

    /// Lit l'index de l'archive (`zipinfo -1`), sans rien extraire. Illisible, trop lent ou douteux : non.
    static func isInstallerZip(_ path: String) -> Bool {
        let r = Shell.run("/usr/bin/zipinfo", ["-1", path], timeout: 10)
        guard r.status == 0 else { return false }
        return listsOnlyInstallers(r.stdout)
    }

    /// Les entrées de premier niveau (hors __MACOSX et .DS_Store) sont toutes des installeurs, et il y en a au moins un.
    static func listsOnlyInstallers(_ listing: String) -> Bool {
        var top = Set<String>()
        for line in listing.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let first = line.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init),
                  !first.isEmpty, first != "__MACOSX", first != ".DS_Store" else { continue }
            top.insert(first)
        }
        return !top.isEmpty && top.allSatisfy { installerExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }
}

enum RuleScanner {
    /// Exécute toutes les règles en parallèle et retourne les éléments trouvés.
    static func scan(rules: [CleanupRule], home: String = Paths.home,
                     progress: (@Sendable (String) -> Void)? = nil) async -> [CleanupItem] {
        await withTaskGroup(of: [CleanupItem].self) { group in
            for rule in rules {
                group.addTask {
                    progress?(rule.title)
                    return scan(rule: rule, home: home)
                }
            }
            var all: [CleanupItem] = []
            for await items in group { all.append(contentsOf: items) }
            // Un même chemin peut être visé par une règle précise et une règle générique :
            // on garde la règle la plus précise (la première du catalogue).
            let order = Dictionary(rules.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            all.sort { (order[$0.ruleID] ?? .max) < (order[$1.ruleID] ?? .max) }
            var claimed = Set<String>()
            return all.filter { item in
                guard let path = item.path else { return true }
                return claimed.insert(path).inserted
            }
        }
    }

    static func scan(rule: CleanupRule, home: String) -> [CleanupItem] {
        var seen = Set<String>()
        var targets: [String] = []
        for pattern in rule.paths {
            for match in Paths.glob(pattern, home: home) {
                switch rule.expansion {
                case .whole:
                    if seen.insert(match).inserted { targets.append(match) }
                case .children:
                    guard Paths.isDirectory(match),
                          let children = try? FileManager.default.contentsOfDirectory(atPath: match) else { continue }
                    for child in children where !rule.excludedChildren.contains(child) && child != ".DS_Store"
                        && !rule.excludedChildPrefixes.contains(where: { child.hasPrefix($0) }) {
                        let full = (match as NSString).appendingPathComponent(child)
                        if seen.insert(full).inserted { targets.append(full) }
                    }
                }
            }
        }

        let cutoff = rule.olderThanDays.map { Date().addingTimeInterval(-Double($0) * 86_400) }
        let guardrail = PathGuard(home: home)
        var items: [CleanupItem] = []
        for path in targets {
            if Task.isCancelled { break }
            // Un lien symbolique n'est jamais suivi : on ignore les cibles qui en sont.
            if Paths.isSymlink(path) { continue }
            let modified = Paths.modificationDate(path)
            if let cutoff, let modified, modified > cutoff { continue }
            let size = SizeCalculator.size(of: path)
            guard size.bytes >= rule.minimumSize else { continue }
            if let accepts = rule.accepts, !accepts(path) { continue }

            var protectedReason: String?
            if case .trash = rule.method, case let .refused(reason) = guardrail.check(path) {
                protectedReason = reason
            }
            let name = (path as NSString).lastPathComponent
            let title = rule.expansion == .children ? name : rule.title
            // Un dossier sans identifiant d'app (ex. « SiriEntityCache ») peut appartenir au système :
            // on ne le présélectionne jamais.
            var safety = rule.safety
            if rule.childOwnsBundleID, !name.contains("."), cacheOwnerAliases[name] == nil, safety == .safe {
                safety = .review
            }
            items.append(CleanupItem(
                id: rule.id + "|" + path,
                title: title,
                detail: rule.expansion == .children ? rule.title : rule.explanation,
                path: path,
                size: size.bytes,
                safety: safety,
                category: rule.category,
                group: rule.group,
                method: rule.method,
                ruleID: rule.id,
                lastModified: modified,
                protectedReason: protectedReason,
                owningBundleIDs: rule.owningBundleIDs + (rule.childOwnsBundleID ? [name] + (cacheOwnerAliases[name] ?? []) : []),
                regenerable: rule.regenerable
            ))
        }
        return items
    }
}
