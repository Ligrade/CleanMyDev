import AppKit
import Foundation

/// Explorateur de disque : où part la place, un niveau à la fois. Lecture seule.
/// Comme `SizeCalculator` : taille allouée, aucun lien suivi (FTS_PHYSICAL), liens physiques comptés une fois.
/// Jamais d'autre volume : un point de montage rencontré n'est ni parcouru ni compté.
enum DiskExplorer {
    struct Node: Identifiable, Sendable, Hashable {
        var path: String
        var name: String
        var size: Int64
        var isDirectory: Bool
        var isSymlink: Bool
        /// Point de montage d'un autre volume : affiché, ni compté ni parcouru.
        var isOtherVolume: Bool
        /// Entrées illisibles à l'intérieur (sans Accès complet au disque…) : la taille est alors un minimum.
        var unreadable: Int
        /// Identité relevée pendant le calcul, revérifiée avant la mise à la Corbeille.
        var identity: FileIdentity?

        var id: String { path }
        var canOpen: Bool { isDirectory && !isSymlink && !isOtherVolume }
    }

    struct Listing: Sendable {
        var path: String
        /// Du plus lourd au plus léger.
        var nodes: [Node]
        var total: Int64
        var unreadable: Int
        /// Calcul interrompu : incomplet, jamais gardé.
        var cancelled: Bool
    }

    /// Taille de chaque élément de `path`, en un seul parcours. Annulable (`Task.isCancelled`).
    /// `progress` reçoit de temps en temps le total déjà compté.
    static func list(_ path: String, progress: (@Sendable (Int64) -> Void)? = nil) -> Listing {
        var listing = Listing(path: path, nodes: [], total: 0, unreadable: 0, cancelled: false)
        var rootStat = stat()
        guard lstat(path, &rootStat) == 0, (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            listing.unreadable = 1
            return listing
        }
        let device = rootStat.st_dev
        guard let cPath = strdup(path) else { return listing }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return listing }
        defer { fts_close(fts) }

        var nodes: [Node] = []
        var current = -1
        var seenInodes = Set<UInt64>()
        var counted: Int64 = 0
        var counter = 0
        while let entry = fts_read(fts) {
            counter += 1
            if counter & 0x3FF == 0 {
                if Task.isCancelled { listing.cancelled = true; break }
                if counter & 0x3FFF == 0 { progress?(counted) }
            }
            let info = Int32(entry.pointee.fts_info)
            let level = entry.pointee.fts_level
            if info == FTS_DP { continue } // sortie de dossier : déjà compté à l'entrée
            if level == 0 {
                if info == FTS_DNR || info == FTS_ERR { listing.unreadable += 1 }
                continue
            }
            // Parcours en préordre : tout ce qui suit un élément de premier niveau lui appartient, jusqu'au suivant.
            if level == 1 {
                let childPath = String(cString: entry.pointee.fts_path)
                var node = Node(path: childPath, name: (childPath as NSString).lastPathComponent, size: 0,
                                isDirectory: false, isSymlink: false, isOtherVolume: false, unreadable: 0, identity: nil)
                if info != FTS_NS, let st = entry.pointee.fts_statp?.pointee {
                    let type = st.st_mode & S_IFMT
                    node.isDirectory = type == S_IFDIR
                    node.isSymlink = type == S_IFLNK
                    node.isOtherVolume = st.st_dev != device
                    node.identity = FileIdentity(inode: UInt64(st.st_ino), type: UInt16(type))
                }
                nodes.append(node)
                current = nodes.count - 1
            }
            guard current >= 0 else { continue }
            if info == FTS_DNR || info == FTS_ERR || info == FTS_NS {
                nodes[current].unreadable += 1
                continue
            }
            guard let st = entry.pointee.fts_statp?.pointee else { continue }
            // Autre volume (disque monté dans un dossier) : jamais franchi.
            if st.st_dev != device {
                fts_set(fts, entry, FTS_SKIP)
                continue
            }
            if (st.st_mode & S_IFMT) == S_IFREG && st.st_nlink > 1 {
                let key = UInt64(UInt32(bitPattern: st.st_dev)) << 48 ^ UInt64(st.st_ino)
                if !seenInodes.insert(key).inserted { continue }
            }
            let bytes = Int64(st.st_blocks) * 512
            nodes[current].size += bytes
            counted += bytes
        }
        listing.nodes = nodes.sorted { $0.size != $1.size ? $0.size > $1.size : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        listing.total = counted
        listing.unreadable += nodes.reduce(0) { $0 + $1.unreadable }
        return listing
    }

    // MARK: Mise à la Corbeille

    /// Motif qui interdit de mettre `path` à la Corbeille, ou nil.
    /// Rapide : garde-fou, dossiers ignorés, éléments gardés. `deep` : en plus, git et clés (lent, hors du fil principal).
    /// `running` : apps ouvertes, identifiant → nom (voir `runningApps`).
    static func refusal(for path: String, guardrail: PathGuard, ignored: [String], kept: [String], deep: Bool,
                        home: String = Paths.home, running: [String: String] = [:]) -> String? {
        if case let .refused(reason) = guardrail.check(path) { return reason }
        if let reason = sensitiveReason(path, home: home, running: running) { return reason }
        // Dans les deux sens : dedans, ou le contient.
        if AppSettings.isIgnored([path], in: ignored) { return "Dossier ignoré dans les Réglages." }
        if ignored.contains(where: { ($0.hasSuffix("/") ? String($0.dropLast()) : $0).hasPrefix(path + "/") }) {
            return "Contient un dossier ignoré dans les Réglages."
        }
        if kept.contains(where: { $0 == path || path.hasPrefix($0 + "/") }) {
            return "Élément que vous avez choisi de garder."
        }
        if kept.contains(where: { $0.hasPrefix(path + "/") }) {
            return "Contient un élément que vous avez choisi de garder."
        }
        return deep ? gitAndKeyRefusal(path) : nil
    }

    static func runningApps() -> [String: String] {
        var apps: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier else { continue }
            apps[id] = app.localizedName ?? id
        }
        return apps
    }

    /// Ce que l'explorateur ne met jamais à la Corbeille, même hors du garde-fou : apps (Applications s'en charge,
    /// restes compris), données de CleanMyDev, données d'Apple partagées, photothèques, données d'une app ouverte.
    static func sensitiveReason(_ path: String, home: String, running: [String: String]) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        if let app = parts.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) {
            // Applications ne liste que /Applications et ~/Applications : ailleurs, on ne promet rien.
            let listed = path.hasPrefix(home + "/Applications/") || path.hasPrefix("/Applications/")
            let route = listed ? " : passez par Applications, qui retire aussi ses fichiers." : " : à mettre à la Corbeille depuis le Finder."
            return (app == parts.count - 1 ? "Application" : "Fait partie d'une application") + route
        }
        if parts.contains(where: { $0.lowercased().hasSuffix(".photoslibrary") }) { return "Photothèque : à gérer depuis Photos." }
        if path == home + "/.config/solana" || path.hasPrefix(home + "/.config/solana/") {
            return "Clés de portefeuille Solana : irremplaçables."
        }
        let library = home + "/Library/"
        guard path.hasPrefix(library) else { return nil }
        let inLibrary = Array(path.dropFirst(library.count).split(separator: "/").map(String.init))
        let own = Bundle.main.bundleIdentifier ?? "com.cleanmydev"
        if inLibrary.starts(with: ["Application Support", "CleanMyDev"]) || inLibrary.dropFirst().first.map({ isData($0, of: own) }) == true {
            return "Données de CleanMyDev (Historique, éléments gardés)."
        }
        if let area = inLibrary.first, let entry = inLibrary.dropFirst().first, ["Group Containers", "Containers"].contains(area),
           entry.lowercased().hasPrefix("group.com.apple.") || entry.lowercased().hasPrefix("com.apple.") || entry.lowercased().contains(".com.apple.") {
            return "Données d'Apple partagées entre ses apps."
        }
        // Données personnelles gérées par les apps d'Apple : contacts, calendriers, réglages, mails, messages.
        if let area = inLibrary.first {
            if ["Calendars", "Mail", "Messages", "Safari"].contains(area) { return "Données d'une app d'Apple (" + area + ")." }
            if let entry = inLibrary.dropFirst().first,
               (area == "Application Support" && (entry == "AddressBook" || entry.lowercased().hasPrefix("com.apple.")))
                || (area == "Preferences" && entry.lowercased().hasPrefix("com.apple.")) {
                return "Données d'une app d'Apple (" + entry + ")."
            }
        }
        // Données d'une app ouverte, à n'importe quel niveau sous ~/Library/<dossier>/.
        for component in inLibrary.dropFirst() {
            if let name = running.first(where: { isData(component, of: $0.key) || component.lowercased() == $0.value.lowercased() })?.value {
                return "Données de " + name + ", ouverte : quittez-la d'abord."
            }
        }
        // Un dossier de ~/Library (ex. HTTPStorages) qui contient les données d'une app ouverte.
        if inLibrary.count == 1, let children = try? FileManager.default.contentsOfDirectory(atPath: path),
           let name = children.lazy.compactMap({ child in
               running.first { isData(child, of: $0.key) || child.lowercased() == $0.value.lowercased() }?.value
           }).first {
            return "Contient les données de " + name + ", ouverte : quittez-la d'abord."
        }
        return nil
    }

    /// Nom d'un dossier ou fichier de données de l'app `id` : « id », « id.plist », « id.savedState », « ÉQUIPE.id ».
    static func isData(_ component: String, of id: String) -> Bool {
        let c = component.lowercased()
        let i = id.lowercased()
        return c == i || c.hasPrefix(i + ".") || c.hasSuffix("." + i)
    }

    /// Travail git ou clé à l'intérieur : fichiers suivis ou non commités du dépôt qui contient le chemin,
    /// dépôt git (ou clé, .env) dedans. Recherche bornée : tronquée, elle protège. Le contenu n'est jamais lu.
    static func gitAndKeyRefusal(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        if ProjectScanner.isInsideGitRepository(parent) {
            if let reason = ProjectScanner.trackedFilesReason(name: name, parent: parent, inRepository: true) { return reason }
            // Fichiers ni suivis ni ignorés : du travail pas encore commité.
            let r = GitInspector.run(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=dirty",
                                      "--", ":(literal)" + name], in: parent, filters: true, timeout: 20)
            guard r.status == 0 else { return "Impossible de vérifier l'état git" }
            let count = r.stdout.split(separator: "\0").count
            if count > 0 {
                return "\(count) fichier\(count > 1 ? "s" : "") non commité\(count > 1 ? "s" : "") à l'intérieur"
            }
        }
        guard Paths.isDirectory(path) else {
            return ProjectScanner.isKeyFile(name) || ProjectScanner.isEnvFile(name) ? ProjectScanner.keyReason(name) : nil
        }
        // Rien de sauté hormis l'intérieur des dépôts et les caches de compilation : un dépôt ou un .env peut
        // se trouver dans vendor, checkouts, node_modules ou un venv.
        let search = ProjectScanner.keyFiles(
            in: path, skipping: ProjectScanner.keylessDirectories.subtracting(["checkouts"]),
            maxEntries: 300_000, maxFiles: 1, includeDirectories: true, matchingRelative: protectsTrash)
        if let hit = search.files.first {
            let hitName = (hit as NSString).lastPathComponent.lowercased()
            if hitName.hasSuffix(".photoslibrary") { return "Contient une photothèque (" + hit + ")." }
            if hitName.hasSuffix(".app") { return "Contient une application (" + hit + ") : mettez-la à part d'abord." }
            guard hitName == ".git" else { return ProjectScanner.keyReason(hit) }
            let repository = (hit as NSString).deletingLastPathComponent
            return (repository.isEmpty ? "Dépôt git" : "Contient un dépôt git (" + repository + ")")
                + " : passez par Projets, qui vérifie le travail non sauvegardé"
        }
        if !search.complete {
            return "Dossier trop vaste ou en partie illisible : impossible de vérifier qu'il ne contient ni dépôt git ni clé"
        }
        return nil
    }

    /// Ce qui bloque la Corbeille, d'après le chemin relatif : un dépôt git ou un .env partout ; une clé hors
    /// des dépendances (les paquets tiers embarquent des clés et certificats de test).
    static func protectsTrash(_ relative: String) -> Bool {
        let parts = relative.split(separator: "/").map(String.init)
        guard let name = parts.last else { return false }
        // Une app à l'intérieur (ouverte, CleanMyDev elle-même ou non) : Applications ou le Finder s'en chargent.
        if name == ".git" || name.lowercased().hasSuffix(".photoslibrary") || name.lowercased().hasSuffix(".app") { return true }
        // Portefeuille Solana par défaut, dans un dossier parent (~/.config).
        if parts.suffix(2) == ["solana", "id.json"] { return true }
        let inDependency = parts.dropLast().contains { ProjectScanner.dependencyDirectories.contains($0) || $0 == "checkouts" }
        if ProjectScanner.isEnvFile(name) {
            // Modèles livrés avec les paquets (.env.example…) : pas des secrets.
            let templates = [".example", ".sample", ".template", ".dist", ".defaults"]
            return !inDependency || !templates.contains { name.hasSuffix($0) }
        }
        return !inDependency && ProjectScanner.isKeyFile(name)
    }

    /// L'élément à confier à `Cleaner` : PathGuard, identité et Historique y sont repris tels quels.
    static func item(for node: Node, home: String = Paths.home) -> CleanupItem {
        var item = CleanupItem(id: "explorer|" + node.path, title: node.name,
                               detail: Paths.abbreviate((node.path as NSString).deletingLastPathComponent, home: home),
                               path: node.path, size: node.size, safety: .review, category: .largeFiles,
                               group: "Explorateur", method: .trash, ruleID: "explorer",
                               lastModified: Paths.modificationDate(node.path), regenerable: false)
        if let identity = node.identity { item.identities = [node.path: identity] }
        return item
    }
}
