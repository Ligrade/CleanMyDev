import AppKit
import Foundation

/// Une app installée sur le disque interne, candidate à la désinstallation.
struct InstalledApp: Identifiable, Sendable, Hashable {
    var path: String
    var name: String
    var bundleID: String
    var version: String?
    var executable: String?
    var teamID: String?
    /// Identifiants des apps et services embarqués (helpers, extensions…).
    var embeddedBundleIDs: [String]
    var isAppStore: Bool
    var size: Int64?
    var lastUsed: Date?
    /// Identité du dossier de l'app relevée à la lecture de la liste, revérifiée à la désinstallation.
    var identity: FileIdentity? = nil

    var id: String { path }
    var allBundleIDs: [String] { [bundleID] + embeddedBundleIDs }
}

/// Désinstallation façon Pearcleaner : l'app et tous les fichiers qu'elle a laissés dans ~/Library.
/// Limité au disque interne : apps de /Applications et ~/Applications, restes dans la bibliothèque du Mac.
enum AppUninstaller {
    // MARK: Liste des apps

    static func appRoots(home: String = Paths.home) -> [String] {
        Paths.isOverridden ? [home + "/Applications"] : ["/Applications", home + "/Applications"]
    }

    static func listApps(home: String = Paths.home) -> [InstalledApp] {
        var apps: [InstalledApp] = []
        var seen = Set<String>()
        let fm = FileManager.default
        func visit(_ dir: String, depth: Int) {
            guard let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for child in children where !child.hasPrefix(".") {
                let full = dir + "/" + child
                if Paths.isSymlink(full) || !Paths.isDirectory(full) { continue }
                if child.hasSuffix(".app") {
                    if let app = inspect(full, home: home), seen.insert(app.path).inserted { apps.append(app) }
                } else if depth < 1 {
                    visit(full, depth: depth + 1) // ex. /Applications/Utilities, dossiers d'éditeurs
                }
            }
        }
        for root in appRoots(home: home) { visit(root, depth: 0) }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Lit les informations d'une app. Nil si elle ne peut pas être désinstallée ici.
    static func inspect(_ path: String, home: String = Paths.home) -> InstalledApp? {
        guard case .allowed = checkBundle(path, home: home), let bundle = Bundle(path: path),
              let id = bundle.bundleIdentifier else { return nil }
        let info = bundle.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var embedded = Set<String>()
        let fm = FileManager.default
        for sub in ["Contents/Library/LoginItems", "Contents/Library/LaunchServices", "Contents/Helpers",
                    "Contents/PlugIns", "Contents/Library/SystemExtensions", "Contents/Frameworks", "Contents/XPCServices"] {
            for e in (try? fm.contentsOfDirectory(atPath: path + "/" + sub)) ?? [] {
                guard e.hasSuffix(".app") || e.hasSuffix(".appex") || e.hasSuffix(".xpc") || e.hasSuffix(".systemextension") else { continue }
                if let sid = Bundle(path: path + "/" + sub + "/" + e)?.bundleIdentifier, sid.lowercased() != id.lowercased() {
                    embedded.insert(sid)
                }
            }
        }
        let lastUsed = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate
        return InstalledApp(path: path, name: name, bundleID: id,
                            version: info["CFBundleShortVersionString"] as? String,
                            executable: info["CFBundleExecutable"] as? String,
                            teamID: teamIdentifier(of: path), embeddedBundleIDs: embedded.sorted(),
                            isAppStore: Paths.lexists(path + "/Contents/_MASReceipt/receipt"),
                            size: nil, lastUsed: lastUsed, identity: FileIdentity.of(path))
    }

    /// Garde-fou propre aux apps : une vraie .app du disque interne, hors système, ni Apple, ni CleanMyDev.
    static func checkBundle(_ rawPath: String, home: String = Paths.home) -> PathGuard.Verdict {
        let path = (rawPath as NSString).standardizingPath
        guard path.hasSuffix(".app") else { return .refused("Ce n'est pas une application.") }
        guard appRoots(home: home).contains(where: { path.hasPrefix($0 + "/") }) else {
            return .refused("Seules les apps du disque interne (/Applications, ~/Applications) sont désinstallables ici.")
        }
        if path.hasPrefix("/Volumes/") || path.hasPrefix("/System/") { return .refused("App système ou sur un disque externe.") }
        guard !Paths.isSymlink(path), Paths.isDirectory(path) else { return .refused("Lien ou élément introuvable.") }
        // Le chemin réel doit être le même (pas de lien dans le parent vers ailleurs).
        let realParent = Paths.canonical((path as NSString).deletingLastPathComponent)
        guard appRoots(home: home).map(Paths.canonical).contains(where: { realParent == $0 || realParent.hasPrefix($0 + "/") }) else {
            return .refused("Le chemin réel de l'app est ailleurs.")
        }
        guard let id = Bundle(path: path)?.bundleIdentifier?.lowercased() else { return .refused("App sans identifiant.") }
        if id.hasPrefix("com.apple.") { return .refused("App Apple : elle fait partie de macOS.") }
        if id == Bundle.main.bundleIdentifier?.lowercased() || id == "fr.dynamicpage.cleanmydev" {
            return .refused("CleanMyDev ne se désinstalle pas lui-même.")
        }
        return .allowed
    }

    static func teamIdentifier(of path: String) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: Fichiers restants

    /// Noms trop génériques pour identifier une app à eux seuls.
    static let genericNames: Set<String> = [
        "google", "microsoft", "apple", "adobe", "mozilla", "common", "shared", "electron", "helper", "helpers",
        "update", "updater", "app", "application", "support", "cache", "caches", "data", "logs", "temp", "tmp",
        "plugins", "default", "user", "users", "settings", "preferences", "crashpad", "sentry", "squirrel",
    ]

    /// Mots courants : même présents dans l'identifiant (« com.test.app »), ils ne prouvent pas à qui est un dossier.
    static let commonWords: Set<String> = genericNames.union([
        "test", "tests", "testing", "demo", "example", "sample", "main", "run", "runner", "start", "launch", "launcher",
        "player", "viewer", "editor", "browser", "client", "server", "service", "agent", "daemon", "desktop", "game", "games",
        "install", "installer", "setup", "uninstaller", "tool", "tools", "utility", "manager", "monitor", "studio", "project",
        "java", "javaapplicationstub", "python", "node", "ruby", "applet", "droplet", "swift", "unity", "wrapper", "stub",
    ])

    /// Restes trouvés par le nom seul, sans preuve que ce sont ceux de l'app : jamais cochés d'office.
    static let nameOnlyRuleID = "uninstall-name-only"

    struct Location: Sendable {
        var path: String
        var label: String
        var filesOnly: Bool = false
        /// Les apps y choisissent le nom de leur dossier (« Discord »). Ailleurs, macOS le nomme d'après l'identifiant :
        /// un simple nom y désigne un autre programme, sans rapport avec l'app.
        var freeNames: Bool = false
        /// Partagé entre plusieurs apps d'un même éditeur : à vérifier, jamais coché d'office.
        var shared: Bool = false
        /// Dossier système (/Library) : suppression avec un mot de passe administrateur, non gérée ici.
        var system: Bool = false
    }

    static func locations(home: String = Paths.home) -> [Location] {
        let lib = home + "/Library"
        var list = [
            Location(path: lib + "/Application Support", label: "Données de l'app", freeNames: true),
            Location(path: lib + "/Caches", label: "Cache", freeNames: true),
            Location(path: lib + "/Preferences", label: "Préférences", filesOnly: true),
            Location(path: lib + "/Preferences/ByHost", label: "Préférences", filesOnly: true),
            Location(path: lib + "/Containers", label: "Conteneur"),
            Location(path: lib + "/Group Containers", label: "Conteneur partagé", shared: true),
            Location(path: lib + "/Saved Application State", label: "État des fenêtres"),
            Location(path: lib + "/HTTPStorages", label: "Stockage web"),
            Location(path: lib + "/WebKit", label: "Données WebKit"),
            Location(path: lib + "/Logs", label: "Journaux", freeNames: true),
            Location(path: lib + "/Logs/DiagnosticReports", label: "Rapports de plantage", filesOnly: true),
            Location(path: lib + "/Application Scripts", label: "Scripts de l'app"),
            Location(path: lib + "/LaunchAgents", label: "Lancement automatique", filesOnly: true),
        ]
        if !Paths.isOverridden {
            list += [
                Location(path: "/Library/Application Support", label: "Données partagées (système)", freeNames: true, system: true),
                Location(path: "/Library/Caches", label: "Cache (système)", freeNames: true, system: true),
                Location(path: "/Library/Preferences", label: "Préférences (système)", filesOnly: true, system: true),
                Location(path: "/Library/LaunchAgents", label: "Lancement automatique (système)", filesOnly: true, system: true),
                Location(path: "/Library/LaunchDaemons", label: "Service système", filesOnly: true, system: true),
                Location(path: "/Library/PrivilegedHelperTools", label: "Outil privilégié", filesOnly: true, system: true),
            ]
        }
        return list
    }

    /// Le nom d'une entrée de bibliothèque correspond-il à cette app ? Renvoie la longueur de l'identifiant ou du nom
    /// reconnu (nil sinon) : entre deux apps, l'entrée revient à la correspondance la plus longue.
    static func matchLength(_ rawName: String, app: InstalledApp, location: Location) -> Int? {
        let name = baseName(rawName)
        var lengths = [identifierMatchLength(rawName, app: app)].compactMap { $0 }
        // Rapports de plantage : « NomExécutable-2026-11-29-101010 ».
        if location.label == "Rapports de plantage" {
            lengths += appNames(app).filter { name.hasPrefix($0 + "-") || name.hasPrefix($0 + "_") }.map(\.count)
        }
        // Dossier nommé comme l'app (« Application Support/Discord »).
        if location.freeNames, appNames(app).contains(name) { lengths.append(name.count) }
        return lengths.max()
    }

    private static func baseName(_ rawName: String) -> String {
        let name = rawName.lowercased()
        for suffix in [".plist", ".savedstate", ".binarycookies", ".ips", ".crash", ".diag"] where name.hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    /// Correspondance par l'identifiant de l'app ou celui de son équipe, une preuve à elle seule.
    private static func identifierMatchLength(_ rawName: String, app: InstalledApp) -> Int? {
        let name = baseName(rawName)
        let ids = app.allBundleIDs.map { $0.lowercased() }
        var lengths: [Int] = []
        // ByHost : « com.editeur.app.<UUID-machine> »
        for id in ids where name == id || name.hasPrefix(id + ".") || name == "group." + id || name.hasPrefix("group." + id + ".") {
            lengths.append(id.count)
        }
        // Conteneurs partagés « TEAMID.com.editeur.app » ou « TEAMID.app ».
        if let team = app.teamID?.lowercased(), name.hasPrefix(team + ".") {
            var rest = String(name.dropFirst(team.count + 1))
            if rest.hasPrefix("group.") { rest = String(rest.dropFirst(6)) } // « TEAMID.group.com.editeur.app »
            for id in ids {
                if rest == id || rest.hasPrefix(id + ".") { lengths.append(id.count) }
                if id.hasPrefix(rest + ".") { lengths.append(rest.count) }
            }
            if appNames(app).contains(rest) { lengths.append(rest.count) }
        }
        return lengths.max()
    }

    /// Ce reste est-il sûrement celui de l'app ? Un nom identique ne suffit pas : il faut l'identifiant de l'app dans le nom,
    /// dans le rapport de plantage, ou un nom distinctif repris par l'identifiant (« Discord » pour « com.hnc.Discord »).
    static func isProven(_ path: String, app: InstalledApp, location: Location) -> Bool {
        let rawName = (path as NSString).lastPathComponent
        if identifierMatchLength(rawName, app: app) != nil { return true }
        if location.label == "Rapports de plantage" {
            guard let handle = FileHandle(forReadingAtPath: path) else { return false }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self).lowercased()
            // « "bundleID":"com.editeur.app" » (.ips) ou « Identifier: com.editeur.app » (.crash) : l'identifiant entier.
            let tokens = Set(head.split { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }.map(String.init))
            return app.allBundleIDs.contains { tokens.contains($0.lowercased()) }
        }
        func plain(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let name = plain(rawName)
        guard name.count >= 3, !commonWords.contains(name) else { return false }
        // « logioptionsplus » pour « com.logi.optionsplus » : un ou plusieurs morceaux entiers qui se suivent.
        let parts = app.bundleID.split(separator: ".").dropFirst().map { plain(String($0)) }
        return parts.indices.contains { start in
            var joined = ""
            return parts[start...].contains { joined += $0; return joined == name }
        }
    }

    /// Motif de protection si ce reste sert aussi à une autre app installée (ex. « com.google.Chrome.canary »
    /// quand on retire « com.google.Chrome »), ou nil. Les copies de la même app sont traitées par `otherCopies`.
    static func otherOwnerReason(of path: String, app: InstalledApp, installed: [InstalledApp], home: String = Paths.home) -> String? {
        let parent = (path as NSString).deletingLastPathComponent
        let rawName = (path as NSString).lastPathComponent
        guard let location = locations(home: home).first(where: { $0.path == parent }),
              let own = matchLength(rawName, app: app, location: location) else { return nil }
        let other = installed.first { candidate in
            candidate.path != app.path && candidate.bundleID.lowercased() != app.bundleID.lowercased()
                && (matchLength(rawName, app: candidate, location: location) ?? 0) >= own
        }?.name ?? registeredOwner(of: rawName, longerThan: own, app: app, home: home)
        return other.map { "Sert à " + $0 + ", toujours installée" }
    }

    /// App connue de macOS hors des dossiers d'apps (disque externe, Téléchargements…) dont l'identifiant, plus long
    /// que celui de l'app retirée, commence ce nom.
    private static func registeredOwner(of rawName: String, longerThan length: Int, app: InstalledApp, home: String) -> String? {
        guard !Paths.isOverridden else { return nil }
        var parts = rawName.split(separator: ".").map(String.init)
        if let first = parts.first?.lowercased(), first == "group" || first == app.teamID?.lowercased() { parts.removeFirst() }
        while parts.count > 1, parts.joined(separator: ".").count > length {
            let urls = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: parts.joined(separator: "."))
            if !urls.isEmpty {
                let readOnly = readOnlyVolumes()
                if let url = urls.first(where: { isOtherInstall($0.path, of: app.path, home: home, readOnlyVolumes: readOnly) }) {
                    return url.deletingPathExtension().lastPathComponent
                }
            }
            parts.removeLast()
        }
        return nil
    }

    /// Restes cochés d'office : tout ce qui peut partir, sauf les conteneurs partagés entre apps d'un même éditeur
    /// et ce qui n'est rattaché à l'app que par son nom.
    static func preselection(_ leftovers: [CleanupItem]) -> Set<String> {
        let shared = Set(locations().filter(\.shared).map(\.label))
        return Set(leftovers.filter { $0.isSelectable && !shared.contains($0.group) && $0.ruleID != nameOnlyRuleID }.map(\.id))
    }

    static func appNames(_ app: InstalledApp) -> Set<String> {
        let candidates = [app.name, app.executable, ((app.path as NSString).lastPathComponent as NSString).deletingPathExtension]
        return Set(candidates.compactMap { $0?.lowercased() }.filter { $0.count >= 3 && !genericNames.contains($0) })
    }

    /// Dossiers de compilation : une app qui s'y trouve est une copie de travail, pas une installation.
    static let buildFolderNames: Set<String> = ["build", "Build", "build.noindex", ".build", "DerivedData", "Products",
                                                "Intermediates.noindex", "dist", "out", "target"]

    /// `candidate` (même identifiant que l'app) est-il une autre installation de l'app ? Fonction pure.
    /// Écarte : une app embarquée dans un autre bundle (ex. helper d'Amphetamine dans son propre bundle),
    /// une app rangée dans ~/Library (ex. Discord et Voicemod dans Application Support/…/app-*/),
    /// une app sur image disque montée ou en lecture seule, une app « transloquée » par Gatekeeper,
    /// une app dans un dossier de compilation (build.noindex, DerivedData…) et une app à la Corbeille.
    static func isOtherInstall(_ candidate: String, of appPath: String, home: String, readOnlyVolumes: [String] = []) -> Bool {
        let path = (candidate as NSString).standardizingPath
        let own = (appPath as NSString).standardizingPath
        if path == own || path.hasPrefix(own + "/") { return false }
        if path.hasPrefix(home + "/Library/") { return false }
        if path.contains("/AppTranslocation/") || path.contains("/.Trash/") || path.contains("/.Trashes/") { return false }
        if readOnlyVolumes.contains(where: { path.hasPrefix($0 + "/") }) { return false }
        let parents = (path as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        if parents.contains(where: { $0.hasSuffix(".app") }) { return false }
        if parents.contains(where: buildFolderNames.contains) { return false }
        return true
    }

    /// Volumes montés en lecture seule sous /Volumes (images disque .dmg, en pratique).
    static func readOnlyVolumes() -> [String] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsReadOnlyKey], options: []) ?? []
        return urls.compactMap { url in
            guard url.path.hasPrefix("/Volumes/"),
                  (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true else { return nil }
            return url.path
        }
    }

    /// Autres copies installées de la même app (même identifiant, autre chemin) : elles partagent ses données.
    /// `installed` évite de relire toutes les apps quand l'appelant a déjà la liste.
    static func otherCopies(of app: InstalledApp, installed: [InstalledApp]? = nil, home: String = Paths.home) -> [String] {
        let id = app.bundleID.lowercased()
        let own = Paths.canonical(app.path)
        // Même dossier vu par un autre chemin (firmlink /System/Volumes/Data…) : même fichier, ce n'est pas une copie.
        var ownStat = stat()
        let hasOwnStat = lstat(app.path, &ownStat) == 0
        func isSelf(_ path: String) -> Bool {
            if Paths.canonical(path) == own { return true }
            var st = stat()
            return hasOwnStat && lstat(path, &st) == 0 && st.st_dev == ownStat.st_dev && st.st_ino == ownStat.st_ino
        }
        var candidates: [String]
        if let installed {
            candidates = installed.filter { $0.bundleID.lowercased() == id }.map(\.path)
        } else {
            // Lecture légère de l'Info.plist seulement, y compris des apps que listApps écarte.
            candidates = []
            let fm = FileManager.default
            func visit(_ dir: String, depth: Int) {
                for child in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !child.hasPrefix(".") {
                    let full = dir + "/" + child
                    if Paths.isSymlink(full) || !Paths.isDirectory(full) { continue }
                    if child.hasSuffix(".app") {
                        let info = NSDictionary(contentsOfFile: full + "/Contents/Info.plist")
                        if (info?["CFBundleIdentifier"] as? String)?.lowercased() == id { candidates.append(full) }
                    } else if depth < 1 {
                        visit(full, depth: depth + 1)
                    }
                }
            }
            for root in appRoots(home: home) { visit(root, depth: 0) }
        }
        // Copies hors des dossiers d'apps connues de macOS (ex. ~/Downloads).
        if !Paths.isOverridden {
            candidates += NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID).map(\.path)
        }
        let readOnly = readOnlyVolumes()
        var copies: [String] = []
        for path in candidates where Paths.isDirectory(path) && !isSelf(path)
            && isOtherInstall(path, of: app.path, home: home, readOnlyVolumes: readOnly) {
            let canonical = Paths.canonical(path)
            if !copies.contains(where: { Paths.canonical($0) == canonical }) { copies.append(path) }
        }
        return copies
    }

    /// Cherche tout ce que l'app a laissé sur le disque interne.
    static func leftovers(for app: InstalledApp, installed: [InstalledApp]? = nil, home: String = Paths.home) -> [CleanupItem] {
        let fm = FileManager.default
        let guardrail = PathGuard(home: home)
        // Une autre copie de l'app est installée : ses données sont aussi les siennes, seule cette copie peut partir.
        let copies = otherCopies(of: app, installed: installed, home: home)
        let sharedReason = copies.first.map { "Données partagées avec une autre copie de l'app (" + Paths.abbreviate($0, home: home) + ")" }
        let others = installed ?? listApps(home: home)
        var items: [CleanupItem] = []
        var seen = Set<String>()
        for location in locations(home: home) {
            guard let children = try? fm.contentsOfDirectory(atPath: location.path) else { continue }
            for child in children where !child.hasPrefix(".") {
                let full = location.path + "/" + child
                if location.filesOnly && Paths.isDirectory(full) { continue }
                guard matchLength(child, app: app, location: location) != nil, seen.insert(full).inserted else { continue }
                if Paths.isSymlink(full) && !location.filesOnly { continue }
                let size = SizeCalculator.size(of: full).bytes
                var protectedReason: String?
                var method: CleanupMethod = .trash
                var safety: Safety = location.shared ? .review : .safe
                var detail = location.label
                let proven = isProven(full, app: app, location: location)
                if !proven {
                    safety = .review
                    detail += " · trouvé par son nom seulement : vérifiez qu'il est bien à cette app"
                }
                // Gros dossier de données (jeux Steam, projets, sauvegardes…) : décision de l'utilisateur.
                if !location.filesOnly && !location.label.hasPrefix("Cache") && size >= 100_000_000 {
                    safety = .review
                    detail += " · volumineux : vérifiez qu'il n'y a rien à garder"
                }
                if location.system {
                    method = .displayOnly
                    safety = .review
                } else if case let .refused(reason) = guardrail.check(full) {
                    protectedReason = reason
                } else if let sharedReason {
                    protectedReason = sharedReason
                } else {
                    protectedReason = otherOwnerReason(of: full, app: app, installed: others, home: home)
                }
                items.append(CleanupItem(
                    id: "leftover|" + full, title: child,
                    detail: detail + (location.system ? " · nécessite un mot de passe administrateur" : ""),
                    path: full, size: size, safety: safety, category: .orphans, group: location.label,
                    method: method, ruleID: proven ? "uninstall-leftover" : nameOnlyRuleID, lastModified: Paths.modificationDate(full),
                    protectedReason: protectedReason, owningBundleIDs: app.allBundleIDs, regenerable: false).stampingIdentities())
            }
        }
        return items.sorted { $0.size > $1.size }
    }

    /// L'élément « application » lui-même.
    static func bundleItem(for app: InstalledApp) -> CleanupItem {
        var item = CleanupItem(id: "app|" + app.path, title: app.name, detail: "Application", path: app.path,
                    size: app.size ?? SizeCalculator.size(of: app.path).bytes, safety: .safe, category: .orphans,
                    group: "Application", method: .trash, ruleID: "uninstall-app",
                    lastModified: Paths.modificationDate(app.path), owningBundleIDs: app.allBundleIDs, regenerable: false)
        // Identité relevée quand l'app a été listée, pas maintenant : une app remplacée depuis est refusée.
        if let identity = app.identity { item.identities = [app.path: identity] }
        return item
    }

    /// Désinstalle tout de suite, sans Corbeille : l'app d'abord (si elle refuse de partir, rien d'autre
    /// n'est touché), puis ses restes. Une app qui appartient à root (App Store, installeur) est supprimée
    /// avec le mot de passe administrateur, comme le fait le Finder.
    static func uninstall(_ app: InstalledApp, leftovers: [CleanupItem], removeApp: Bool = true, home: String = Paths.home,
                          runningBundleIDs: [String] = RunningApps.bundleIDs(),
                          trash: Cleaner.Trasher = Cleaner.permanentDelete,
                          adminRemove: @Sendable (String, FileIdentity?) -> String? = { Cleaner.removeAsAdmin($0, expected: $1) },
                          installed: [InstalledApp]? = nil, kept: [String] = [],
                          ignored: [String] = AppSettings.ignoredFolders) -> CleanupOutcome {
        var outcome = CleanupOutcome()
        // Rien ne passe par la Corbeille ici : l'Historique et la pastille ne doivent pas l'annoncer, même après un
        // passage en administrateur ou un échec. Seul un élément qui y est vraiment (`trashedPath`) garde ce libellé.
        func relabeled(_ outcome: CleanupOutcome) -> CleanupOutcome {
            var copy = outcome
            for i in copy.entries.indices where copy.entries[i].trashedPath == nil && copy.entries[i].method == CleanupMethod.trash.label {
                copy.entries[i].method = CleanupMethod.adminDelete.label
            }
            return copy
        }
        // Revérifié maintenant : une autre copie a pu être installée depuis la recherche des restes.
        // Ses données sont partagées, donc seuls les restes partent avec la dernière copie.
        let copies = otherCopies(of: app, installed: installed, home: home)
        var leftovers = KeepStore.protecting(leftovers, kept: kept, ignored: ignored)
        // Même revérification pour une autre app qui se servirait de ces fichiers.
        let others = leftovers.isEmpty ? [] : installed ?? listApps(home: home)
        leftovers = leftovers.map { leftover in
            var l = leftover
            l.protectedReason = l.protectedReason ?? l.path.flatMap { otherOwnerReason(of: $0, app: app, installed: others, home: home) }
            return l
        }
        if let copy = copies.first {
            let reason = "Données partagées avec une autre copie de l'app (" + Paths.abbreviate(copy, home: home) + ")"
            leftovers = leftovers.map { var l = $0; l.protectedReason = l.protectedReason ?? reason; return l }
        }
        if removeApp {
            let item = bundleItem(for: app)
            var appOutcome = Cleaner.clean([item], home: home, runningBundleIDs: runningBundleIDs,
                                           trash: trash, allowedAppBundles: [app.path], ignored: [])
            // Refus du système de fichiers (dossier de root) : on retente en administrateur.
            // Décidé d'après l'erreur du système, pas d'après le texte du motif (le nom de l'app peut contenir « Permission »).
            // L'identité relevée à la lecture de la liste est revérifiée après la saisie du mot de passe.
            if appOutcome.permissionDeniedIDs.contains(item.id), Paths.lexists(app.path) {
                if let reason = adminRemove(app.path, item.identities?[app.path]) {
                    appOutcome.failures = [(item, reason)]
                    appOutcome.entries = [Cleaner.entry(for: item, succeeded: false, message: reason)]
                } else {
                    appOutcome = CleanupOutcome()
                    appOutcome.freed = item.size
                    appOutcome.succeeded = [item]
                    appOutcome.entries = [Cleaner.entry(for: item, succeeded: true, message: "Supprimée avec le mot de passe administrateur.")]
                }
            }
            outcome.freed += appOutcome.freed
            outcome.succeeded += appOutcome.succeeded
            outcome.entries += appOutcome.entries
            if let failure = appOutcome.failures.first {
                outcome.failures.append(failure)
                return relabeled(outcome)
            }
        }
        let rest = Cleaner.clean(leftovers.filter(\.method.isActionable), home: home,
                                 runningBundleIDs: runningBundleIDs, trash: trash, ignored: ignored)
        outcome.freed += rest.freed
        outcome.succeeded += rest.succeeded
        outcome.failures += rest.failures
        outcome.entries += rest.entries
        return relabeled(outcome)
    }
}
