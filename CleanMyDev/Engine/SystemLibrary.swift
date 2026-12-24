import Foundation

/// La Bibliothèque du Mac (/Library), commune à tous les comptes. Seuls quelques emplacements sont lus, et rien n'y est
/// supprimé sans mot de passe ni nouvelle recherche au moment de nettoyer.
/// Jamais touchés : extensions noyau, pilotes audio, imprimantes, polices, trousseaux, réglages réseau, Apple.
struct SystemLibrary: Sendable {
    var path = "/Library"
    /// Propriétaire attendu : root. Paramétrable pour les tests seulement.
    var owner: uid_t = 0
    /// Apps installées ; relues sur le Mac quand ce n'est pas précisé.
    var inventory: OrphanScanner.Inventory? = nil

    static let standard = SystemLibrary()

    /// Moteurs installés sans app, utilisés en ligne de commande ou par d'autres programmes.
    private static let runtimes = ["org.python.", "org.mono-project", "com.xamarin", "org.libsdl", "org.gstreamer", "org.freedesktop.gstreamer",
                                   "org.ruby-lang", "org.r-project", "org.tug", "com.github.osxfuse", "io.macfuse", "com.oracle.", "net.java."]

    /// Éditeur d'un identifiant : « com.blackmagic-design.X » → « com.blackmagic-design », « io.github.compte.x » → « io.github.compte ».
    static func vendor(of id: String) -> String {
        let parts = id.lowercased().split(separator: ".")
        let two = parts.prefix(2).joined(separator: ".")
        return ["io.github", "com.github"].contains(two) ? parts.prefix(3).joined(separator: ".") : two
    }

    /// Ici, une seule app installée du même éditeur suffit à écarter le fichier.
    private func isForeign(_ id: String, installed: Set<String>) -> Bool {
        let lower = id.lowercased(), vendor = Self.vendor(of: id)
        let known = ["com", "org", "net", "io", "fr", "de", "co", "app", "dev", "me", "uk", "ch", "jp", "us", "ru", "cn", "eu", "info", "tv", "ai"]
        guard let tld = lower.split(separator: ".").first.map(String.init), known.contains(tld), lower.split(separator: ".").count >= 2,
              !lower.contains("com.apple"), !(OrphanScanner.ignoredPrefixes + Self.runtimes).contains(where: { lower.hasPrefix($0) }) else { return false }
        return !installed.contains { $0 == vendor || $0.hasPrefix(vendor + ".") }
    }

    /// Vrai si l'entrée est un vrai fichier ou dossier de root, visible et non verrouillé par macOS.
    private func isRemovable(_ full: String) -> Bool {
        var st = stat()
        guard lstat(full, &st) == 0, st.st_uid == owner, !(full as NSString).lastPathComponent.hasPrefix(".") else { return false }
        let type = st.st_mode & S_IFMT
        // SF_RESTRICTED (protégé par SIP), SF_NOUNLINK et SF_IMMUTABLE.
        return (type == S_IFDIR || type == S_IFREG) && st.st_flags & (0x0008_0000 | 0x0010_0000 | 0x0002_0000) == 0
    }

    func leftovers(now: Date = Date()) -> [CleanupItem] {
        let inventory = inventory ?? OrphanScanner.inventory()
        let alive = inventory.aliveIDs
        let words = inventory.words
        let fm = FileManager.default
        var items: [CleanupItem] = []

        func children(_ dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: path + "/" + dir)) ?? []).sorted().filter { isRemovable(path + "/" + dir + "/" + $0) }
        }
        func add(_ paths: [String], title: String, group: String, detail: String, quiet: Bool = true) {
            let sizes = paths.map { SizeCalculator.size(of: $0, trackNewest: true) }
            // Encore écrit récemment, ou illisible : quelque chose s'en sert peut-être.
            if quiet {
                guard sizes.allSatisfy({ $0.unreadable == 0 }), let newest = sizes.compactMap(\.newestModification).max(),
                      now.timeIntervalSince(newest) >= OrphanScanner.plainNameQuietDays * 86_400 else { return }
            }
            items.append(CleanupItem(
                id: "system|" + paths[0], title: title, detail: detail + " · suppression définitive, avec votre mot de passe",
                path: paths[0], size: sizes.reduce(0) { $0 + $1.bytes }, safety: .review, category: .orphans, group: group,
                method: .adminDelete, ruleID: "system-library", lastModified: Paths.modificationDate(paths[0]), regenerable: false,
                additionalPaths: Array(paths.dropFirst())))
        }

        // Données partagées entre comptes.
        for name in children("Application Support") {
            let full = path + "/Application Support/" + name
            guard Paths.isDirectory(full) else { continue }
            if OrphanScanner.looksLikeBundleID(name) {
                guard isForeign(name, installed: alive) else { continue }
            } else {
                let inside = ((try? fm.contentsOfDirectory(atPath: full)) ?? []).filter { Paths.isDirectory(full + "/" + $0) }
                if OrphanScanner.isClaimed(name, children: inside, words: words, inventory: inventory) { continue }
            }
            if OrphanScanner.containsApp(full) { continue }
            add([full], title: name, group: name, detail: "Bibliothèque du Mac, Application Support · aucune app installée ne correspond")
        }
        for name in children("Preferences") where name.hasSuffix(".plist") {
            let id = String(name.dropLast(6))
            guard isForeign(id, installed: alive) else { continue }
            add([path + "/Preferences/" + name], title: id, group: Self.vendor(of: id),
                detail: "Bibliothèque du Mac, Préférences · aucune app de cet éditeur n'est installée")
        }
        for name in children("Frameworks") where name.hasSuffix(".framework") {
            let full = path + "/Frameworks/" + name
            let hasTools = ((try? fm.contentsOfDirectory(atPath: full + "/Versions")) ?? []).contains { Paths.lexists(full + "/Versions/" + $0 + "/bin") }
            guard !hasTools, let id = Bundle(path: full)?.bundleIdentifier, isForeign(id, installed: alive) else { continue }
            add([full], title: name, group: Self.vendor(of: id),
                detail: "Bibliothèque du Mac, composant de " + Self.vendor(of: id) + " · aucune app de cet éditeur n'est installée, mais un outil sans app peut s'en servir")
        }

        // Lancements automatiques dont le programme a disparu.
        let agents = ["LaunchAgents", "LaunchDaemons"].flatMap { dir in children(dir).filter { $0.hasSuffix(".plist") }.map { path + "/" + dir + "/" + $0 } }
        for full in agents {
            let name = String((full as NSString).lastPathComponent.dropLast(6))
            guard !name.lowercased().hasPrefix("com.apple."), let program = OrphanScanner.missingProgram(ofAgent: full) else { continue }
            add([full], title: name, group: Self.vendor(of: name), detail: "Lancement automatique du Mac · programme introuvable : " + program, quiet: false)
        }
        // Outil privilégié d'une app disparue, avec le service qui le lance (ce service ne prouve pas que l'app existe).
        for name in children("PrivilegedHelperTools") where isForeign(name, installed: inventory.bundleIDs) {
            let full = path + "/PrivilegedHelperTools/" + name
            let services = agents.filter { OrphanScanner.program(ofAgent: $0) == full }
            add([full] + services, title: name, group: Self.vendor(of: name),
                detail: "Outil privilégié" + (services.isEmpty ? "" : " et son lancement automatique") + " · aucune app de cet éditeur n'est installée")
        }
        return items
    }
}
