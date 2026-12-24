import Foundation

/// Dernier rempart avant toute suppression : refuse tout chemin hors du dossier
/// personnel, les racines importantes et les données sensibles de Claude.
struct PathGuard: Sendable {
    let home: String
    let extraAllowedRoots: [String]
    /// Disques externes autorisés (SSD…) : on peut y nettoyer, jamais leur racine ni leurs dossiers système.
    let volumeRoots: [String]
    /// Apps que l'utilisateur a choisi de désinstaller (chemins exacts de .app, disque interne).
    let allowedAppBundles: Set<String>
    /// Dossier Partagé, seulement pour les restes d'apps qui s'y trouvent (nil : refusé comme tout ce qui est hors du dossier personnel).
    let shared: SharedFolder?

    init(home: String = Paths.home, extraAllowedRoots: [String] = Paths.isOverridden ? [] : AppSettings.extraRoots,
         volumeRoots: [String] = Volumes.enabledRoots, allowedAppBundles: [String] = [], shared: SharedFolder? = nil) {
        self.shared = shared
        self.allowedAppBundles = Set(allowedAppBundles.map { ($0 as NSString).standardizingPath })
        self.home = (home as NSString).standardizingPath
        self.extraAllowedRoots = extraAllowedRoots.map { ($0 as NSString).standardizingPath }
        self.volumeRoots = volumeRoots.map { ($0 as NSString).standardizingPath }
    }

    enum Verdict: Equatable, Sendable {
        case allowed
        case refused(String)

        var isAllowed: Bool { self == .allowed }
    }

    /// Dossiers qui ne doivent jamais être supprimés en entier.
    private var protectedRoots: Set<String> {
        let names = [
            "", "Library", "Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures",
            "Public", "Applications", "Developer", "Projects", "code", ".Trash", ".ssh", ".gnupg",
            ".config", ".local", ".local/share", ".cache",
            "Library/Caches", "Library/Application Support", "Library/Preferences", "Library/Containers",
            "Library/Group Containers", "Library/Logs", "Library/Developer", "Library/Developer/Xcode",
            "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Mobile Documents",
            "Library/CloudStorage", "Library/Safari", "Library/Cookies", "Library/Accounts",
            ".claude", ".claude/projects", "Library/Application Support/Claude",
        ]
        return Set(names.map { $0.isEmpty ? home : home + "/" + $0 })
    }

    /// Fragments de chemin interdits n'importe où sous ces racines.
    private var forbiddenPrefixes: [String] {
        [
            home + "/Library/Keychains",
            home + "/Library/Mobile Documents",
            home + "/Library/CloudStorage",
            home + "/Library/Mail",
            home + "/Library/Messages",
            home + "/Library/Accounts",
            home + "/Library/Cookies",
            home + "/.ssh",
            home + "/.gnupg",
            home + "/.claude/plugins",
            home + "/.claude/skills",
            home + "/.claude/agents",
            home + "/.claude/commands",
        ]
    }

    func check(_ rawPath: String) -> Verdict {
        guard rawPath.hasPrefix("/") else { return .refused("Chemin relatif refusé.") }
        let path = (rawPath as NSString).standardizingPath
        if path.contains("/../") || path.hasSuffix("/..") { return .refused("Chemin ambigu refusé.") }

        // 0. Une app explicitement choisie pour être désinstallée.
        if allowedAppBundles.contains(path) { return AppUninstaller.checkBundle(path, home: home) }

        // 0 bis. Un reste d'app rangé directement dans le dossier Partagé.
        if let shared, shared.isUserFolder(path) { return .allowed }

        // 1. Sous le dossier personnel (ou une racine autorisée explicitement).
        let roots = [home] + extraAllowedRoots + volumeRoots
        guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else {
            if volumeRoots.contains(path) || path.hasPrefix("/Volumes/") {
                return .refused(volumeRoots.contains(path) ? "Racine du disque externe protégée." : "Disque externe non autorisé dans les réglages.")
            }
            return .refused("Hors du dossier personnel.")
        }

        // 1 bis. Sur un disque externe : ni ses dossiers système, ni ses dossiers de premier niveau
        // qui ressemblent à un système (Users, Library…).
        if let volume = volumeRoots.first(where: { path.hasPrefix($0 + "/") }) {
            let first = String(path.dropFirst(volume.count + 1).split(separator: "/").first ?? "")
            if Volumes.systemEntries.contains(first) { return .refused("Dossier système du disque externe.") }
        }

        // 2. Le parent réel (liens résolus) doit rester sous la même racine :
        //    empêche de passer par un dossier lien symbolique vers l'extérieur.
        let parent = (path as NSString).deletingLastPathComponent
        let realParent = (parent as NSString).resolvingSymlinksInPath
        let realRoot = (root as NSString).resolvingSymlinksInPath
        if realParent != realRoot && !realParent.hasPrefix(realRoot + "/") {
            return .refused("Le dossier parent pointe hors du dossier personnel.")
        }

        // 3. Racines protégées et zones interdites.
        if protectedRoots.contains(path) { return .refused("Dossier racine protégé.") }
        if let hit = forbiddenPrefixes.first(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            return .refused("Zone protégée : \(Paths.abbreviate(hit, home: home)).")
        }

        // 4. Données sensibles de Claude Code.
        let name = (path as NSString).lastPathComponent
        if path.hasPrefix(home + "/.claude/") {
            if path.contains("/memory") && path.hasPrefix(home + "/.claude/projects/") {
                return .refused("Mémoire de Claude Code : jamais supprimée.")
            }
            if name.hasPrefix("settings") || name == "CLAUDE.md" || name == ".credentials.json" || name == "keybindings.json" {
                return .refused("Réglages de Claude Code : jamais supprimés.")
            }
        }
        if name == "CLAUDE.md" || name == ".git" { return .refused("Fichier de projet protégé.") }
        // Un dossier de projet Claude qui contient une mémoire ne part jamais en entier.
        if (parent as NSString).standardizingPath == home + "/.claude/projects", Paths.lexists(path + "/memory") {
            return .refused("Ce dossier contient la mémoire de Claude Code.")
        }

        return .allowed
    }
}
