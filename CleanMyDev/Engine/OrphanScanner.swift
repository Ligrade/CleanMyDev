import Foundation
import Security

/// Détecte les fichiers laissés par des apps qui ne sont plus installées.
/// Prudence maximale : toujours « à vérifier » (jamais présélectionné), jamais com.apple.*, et rien de ce qu'une app
/// installée peut revendiquer (identifiant, nom, éditeur, conteneur partagé déclaré dans sa signature).
enum OrphanScanner {
    struct Location: Sendable {
        var relativePath: String
        var label: String
        var stripsPlist: Bool = false
        var hasTeamPrefix: Bool = false
        /// Accepte aussi les dossiers au nom ordinaire (« Craft Fonts »), avec des preuves plus strictes.
        var allowsPlainNames: Bool = false
    }

    static let locations: [Location] = [
        Location(relativePath: "Library/Application Support", label: "Application Support", allowsPlainNames: true),
        Location(relativePath: "Library/Caches", label: "Caches"),
        Location(relativePath: "Library/Preferences", label: "Préférences", stripsPlist: true),
        Location(relativePath: "Library/Containers", label: "Conteneur"),
        Location(relativePath: "Library/Group Containers", label: "Conteneur partagé", hasTeamPrefix: true),
        Location(relativePath: "Library/Saved Application State", label: "État de fenêtres"),
        Location(relativePath: "Library/HTTPStorages", label: "Stockage HTTP"),
        Location(relativePath: "Library/WebKit", label: "Données WebKit"),
        Location(relativePath: "Library/Logs", label: "Journaux"),
        Location(relativePath: "Library/Application Scripts", label: "Scripts d'app", hasTeamPrefix: true),
    ]

    /// Préfixes d'identifiants système ou partagés qui ne doivent jamais être signalés.
    static let ignoredPrefixes = [
        "com.apple.", "group.com.apple.", "apple", "systemgroup.", "com.openssh.", "org.mozilla.crashreporter",
        "com.microsoft.autoupdate", "com.google.keystone", "com.google.googleupdater", "com.adobe.",
        "com.anthropic.claude", "fr.dynamicpage.cleanmydev", "com.crashlytics", "io.sentry", "com.segment",
        "com.plausiblelabs", "org.sparkle-project", "com.github.sparkle", "com.macpaw.", "net.whatsapp",
        "pbs", "com.bjango", "keychain", "loginwindow",
        // SDK, outils en ligne de commande et réglages système : pas d'app à associer.
        "org.swift.", "org.cups.", "com.firebase.", "com.google.gmp.", "com.google.firebase", "io.branch.",
        "com.android.", "com.google.chrome.for.testing", "org.python.", "org.nodejs.", "com.docker.cli",
        "org.webkit.playwright",
        "org.chromium.", "com.google.android.",
        // Composants partagés par plusieurs apps (Qt, installeur install4j) et conteneurs d'Apple sans « com.apple ».
        "io.qt.", "com.qtproject", "com.install4j.installations", "is.workflow.", "tvappservices.",
        "com.logi.lps", // Logi Plugin Service, installé avec Logi Options+
    ]

    /// Dossiers d'Application Support créés par macOS ou partagés entre apps : ils n'appartiennent à aucune app précise.
    /// Complété à l'analyse par les noms des composants de macOS (voir `systemNames`).
    static let sharedFolders: Set<String> = [
        "addressbook", "animoji", "appexit", "appstore", "assistant", "automator", "baseband", "callhistorydb",
        "callhistorytransactions", "campouiinternal", "categories", "cef", "clouddocs", "controlcenter", "crashreporter",
        "cycling74", // Max, embarqué dans Ableton Live
        "diskimages", "dock", "electron", "facetime", "fileprovider", "gamekit", "googleheartbeatstorage", "icdd", "icloud",
        "ilifemediabrowser", "isolatedstorage", "knowledge", "lifecycle", "locationaccessstored", "microsoft", "mobilesync",
        "music", "notallowedunattendedbugreports", "photos", "proapps", "quicklook", "sentry", "sparkle", "summaryevents",
        "syncservices", "videos", "voicetrigger", "btserver", "livefsd", "scripteditor",
        "max8", "max9", // Dossiers partagés de Max (Ableton Live)
    ]

    /// Un dossier au nom ordinaire n'est signalé que si rien n'y a changé depuis ce nombre de jours.
    static let plainNameQuietDays: Double = 30
    static let sharedRuleID = "orphan-shared"

    // MARK: Apps installées

    /// Ce que les apps installées peuvent revendiquer.
    struct Inventory: Sendable {
        /// Identifiants de bundle, en minuscules.
        var bundleIDs = Set<String>()
        /// Agents et services de lancement dont le programme existe, en minuscules.
        var agentIDs = Set<String>()
        var aliveIDs: Set<String> { bundleIDs.union(agentIDs) }
        /// Noms d'apps, d'exécutables et d'outils en ligne de commande, réduits par `key`.
        var names = Set<String>()
        /// Conteneurs partagés déclarés dans la signature des apps, en minuscules.
        var groups = Set<String>()
        /// Équipes des apps dont les conteneurs partagés n'ont pas pu être lus : tout ce qui porte leur préfixe est laissé.
        var unreadableTeams = Set<String>()
        /// Outils en ligne de commande et composants de macOS : seule l'égalité compte.
        var exactNames = Set<String>()

        /// Mots tirés des identifiants (« com.itfinance.ProRealTime » → « itfinance », « prorealtime »).
        var words: Set<String> {
            var result = names
            for id in aliveIDs where !id.hasPrefix("com.apple.") {
                for part in id.split(separator: ".").dropFirst() {
                    let word = OrphanScanner.key(String(part))
                    if word.count >= 4, !OrphanScanner.genericWords.contains(word) { result.insert(word) }
                }
            }
            return result
        }

        mutating func add(appAt path: String, readsSignature: Bool) {
            guard let bundle = Bundle(path: path) else { return }
            let info = bundle.infoDictionary ?? [:]
            if let id = bundle.bundleIdentifier { bundleIDs.insert(id.lowercased()) }
            let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            for name in [file, info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String, info["CFBundleExecutable"] as? String] {
                let key = OrphanScanner.key(name ?? "")
                if key.count >= 3, !OrphanScanner.genericWords.contains(key) { names.insert(key) }
            }
            var signed = [path]
            for sub in ["Contents/Library/LoginItems", "Contents/Helpers", "Contents/Applications", "Contents/PlugIns",
                        "Contents/Library/LaunchServices", "Contents/Library/SystemExtensions"] {
                for child in (try? FileManager.default.contentsOfDirectory(atPath: path + "/" + sub)) ?? [] {
                    let full = path + "/" + sub + "/" + child
                    guard let id = Bundle(path: full)?.bundleIdentifier else { continue }
                    bundleIDs.insert(id.lowercased())
                    signed.append(full)
                }
            }
            guard readsSignature else { return }
            for code in signed {
                let claims = OrphanScanner.signature(of: code)
                groups.formUnion(claims.groups)
                if let team = claims.team, !claims.readable { unreadableTeams.insert(team) }
            }
        }
    }

    /// Mots trop courants pour rattacher un dossier à une app.
    static let genericWords: Set<String> = AppUninstaller.genericNames.union([
        "desktop", "client", "launcher", "macos", "studio", "agent", "browser", "player", "music", "game", "games", "tools",
        "github", "gitlab", "software", "project", "example", "local", "installer", "uninstaller", "service", "extension", "javaapplicationstub",
    ])

    /// Nom réduit à ses lettres et chiffres, sans accents, casse ni forme juridique (« Sandbox Interactive GmbH » → « sandboxinteractive »).
    static func key(_ name: String) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var words = plain.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        while words.count > 1, ["gmbh", "inc", "ltd", "llc", "corp", "co", "sa", "sas", "ab", "bv"].contains(words.last ?? "") { words.removeLast() }
        return words.joined()
    }

    /// Équipe et conteneurs partagés inscrits dans la signature d'une app. `readable` est faux si on n'a pas pu les lire.
    static func signature(of path: String) -> (team: String?, groups: Set<String>, readable: Bool) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return (nil, [], false) }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess, let dict = info as? [String: Any] else { return (nil, [], false) }
        let team = (dict[kSecCodeInfoTeamIdentifier as String] as? String)?.lowercased()
        // Des droits signés mais illisibles ne valent pas « aucun conteneur ».
        let hasRaw = dict[kSecCodeInfoEntitlements as String] != nil
        guard let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return (team, [], !hasRaw) }
        let groups = entitlements["com.apple.security.application-groups"] as? [String] ?? []
        return (team, Set(groups.map { $0.lowercased() }), true)
    }

    /// Apps des dossiers standards, de Spotlight et des disques externes, agents de lancement et outils en ligne de commande.
    static func inventory(home: String = Paths.home) -> Inventory {
        var result = Inventory()
        let fm = FileManager.default
        var seen = Set<String>()
        func add(_ path: String) {
            guard !path.contains("/.Trash"), seen.insert(path).inserted else { return }
            result.add(appAt: path, readsSignature: !path.hasPrefix("/System/"))
        }
        func collect(_ dir: String, depth: Int) {
            guard depth <= 2, let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for child in children {
                let full = dir + "/" + child
                if child.hasSuffix(".app") { add(full) }
                else if Paths.isDirectory(full), !Paths.isSymlink(full) { collect(full, depth: depth + 1) }
            }
        }
        for dir in ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    "/System/Library/CoreServices", "/Library/Application Support", home + "/Applications", "/Users/Shared",
                    "/System/Cryptexes/App/System/Applications"] { collect(dir, depth: 0) }
        // Spotlight : apps installées ailleurs (disques, dossiers perso).
        let mdfind = Shell.run("/usr/bin/mdfind", ["kMDItemContentType == 'com.apple.application-bundle'"], timeout: 20)
        if mdfind.succeeded { mdfind.stdout.split(separator: "\n").forEach { add(String($0)) } }
        // Apps installées sur un SSD ou disque externe (même débranché, mémorisées au dernier passage).
        let external = Volumes.knownExternalApps()
        result.bundleIDs.formUnion(external.bundleIDs)
        result.names.formUnion(external.names.map(key).filter { $0.count >= 3 && !genericWords.contains($0) })
        for path in external.paths { add(path) }
        // Agents de lancement : vivants seulement si leur programme existe encore.
        for dir in [home + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            for file in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where file.hasSuffix(".plist") {
                if missingProgram(ofAgent: dir + "/" + file) == nil { result.agentIDs.insert(String(file.dropLast(6)).lowercased()) }
            }
        }
        for dir in ["/opt/homebrew/Cellar", "/opt/homebrew/Caskroom", "/usr/local/Cellar", "/usr/local/Caskroom", "/opt/homebrew/bin",
                    "/usr/local/bin", home + "/.local/bin", home + "/.cargo/bin", home + "/.bun/bin", home + "/go/bin"] {
            result.exactNames.formUnion(((try? fm.contentsOfDirectory(atPath: dir)) ?? []).map(key))
        }
        result.exactNames.formUnion(systemNames())
        return result
    }

    /// Noms des composants de macOS : leurs dossiers ne sont jamais des restes d'apps.
    static func systemNames() -> Set<String> {
        var names = Set<String>()
        for dir in ["/usr/libexec", "/usr/sbin", "/System/Library/Frameworks", "/System/Library/PrivateFrameworks", "/System/Library/CoreServices"] {
            for child in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
                names.insert(key((child as NSString).deletingPathExtension))
            }
        }
        // Services de macOS : « com.apple.homeenergyd.plist » → « homeenergyd ».
        for dir in ["/System/Library/LaunchAgents", "/System/Library/LaunchDaemons"] {
            for child in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
                names.insert(key(String((child as NSString).deletingPathExtension.split(separator: ".").last ?? "")))
            }
        }
        return names
    }

    static func program(ofAgent path: String) -> String? {
        guard let plist = NSDictionary(contentsOfFile: path) else { return nil }
        return (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
    }

    /// Programme introuvable d'un agent de lancement, ou nil s'il existe, si on ne peut pas le dire
    /// (chemin relatif, agent illisible) ou s'il est sur un disque externe peut-être débranché.
    static func missingProgram(ofAgent path: String) -> String? {
        guard let program = program(ofAgent: path), program.hasPrefix("/"), !program.hasPrefix("/Volumes/") else { return nil }
        var st = stat()
        guard stat(program, &st) != 0, errno == ENOENT || errno == ENOTDIR else { return nil }
        return program
    }

    // MARK: Correspondances

    /// Un nom ressemble-t-il à un identifiant de bundle (au moins deux points, format DNS inversé) ?
    static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        let tld = parts[0].lowercased()
        let known = ["com", "org", "net", "io", "fr", "de", "co", "app", "dev", "me", "uk", "ch", "jp", "us", "ru", "cn", "eu", "info", "tv", "ai"]
        guard known.contains(tld) else { return false }
        return name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    /// Identifiant porté par une entrée : sans « .plist », « .savedState », « .binarycookies », ni « ÉQUIPE. » et « group. ».
    static func identifier(of entry: String, in location: Location) -> (id: String, team: String?)? {
        var id = entry
        if location.stripsPlist {
            guard id.hasSuffix(".plist") else { return nil }
            id = String(id.dropLast(6))
        }
        for suffix in [".savedState", ".binarycookies"] where id.hasSuffix(suffix) { id = String(id.dropLast(suffix.count)) }
        var team: String?
        if location.hasTeamPrefix {
            if let dot = id.firstIndex(of: "."), id[..<dot].count == 10, id[..<dot].allSatisfy({ $0.isUppercase || $0.isNumber }) {
                team = id[..<dot].lowercased()
                id = String(id[id.index(after: dot)...])
            }
            // Les deux préfixes peuvent se suivre : « ABCDE12345.group.com.editeur.app ».
            if id.hasPrefix("group.") { id = String(id.dropFirst(6)) }
        }
        return id.isEmpty ? nil : (id, team)
    }

    /// L'identifiant appartient-il à une app installée (égalité ou préfixe commun, ex. helper) ?
    static func isInstalled(_ id: String, installed: Set<String>) -> Bool {
        let lower = id.lowercased()
        if installed.contains(lower) { return true }
        for candidate in installed {
            if lower.hasPrefix(candidate + ".") || candidate.hasPrefix(lower + ".") { return true }
        }
        // Même éditeur + même nom de produit (com.editeur.produit.*, io.github.compte.produit.*), au mot près.
        let parts = lower.split(separator: ".")
        let length = ["io.github", "com.github"].contains(parts.prefix(2).joined(separator: ".")) ? 4 : 3
        guard parts.count >= length else { return false }
        let product = parts.prefix(length).joined(separator: ".")
        return installed.contains { candidate in
            guard candidate.hasPrefix(product) else { return false }
            guard let next = candidate.dropFirst(product.count).first else { return true }
            return !next.isLetter && !next.isNumber
        }
    }

    /// Un dossier au nom ordinaire peut-il appartenir à une app installée ? Large exprès : au moindre doute, il n'est pas signalé.
    /// `children` : ses sous-dossiers (« Feral Interactive/Sleeping Dogs », « Splice/Ableton Live »).
    static func isClaimed(_ name: String, children: [String], words: Set<String>, inventory: Inventory) -> Bool {
        let own = key(name)
        guard own.count >= 3, !sharedFolders.contains(own), !genericWords.contains(own), !inventory.exactNames.contains(own) else { return true }
        func matches(_ a: String, _ candidates: Set<String>) -> Bool {
            candidates.contains(a) || candidates.contains { min(a.count, $0.count) >= 5 && (a.hasPrefix($0) || $0.hasPrefix(a)) }
        }
        if matches(own, words) { return true }
        // « unity.Sandbox Interactive GmbH.Albion Online Client » : un identifiant avec des espaces, comparé mot à mot.
        let parts = name.split(separator: ".").map { key(String($0)) }
        if parts.count > 1, isInstalled(name, installed: inventory.aliveIDs)
            || parts.contains(where: { $0.count >= 5 && !genericWords.contains($0) && matches($0, words) }) { return true }
        return children.contains { child in
            let k = key(child)
            return k.count >= 5 && !genericWords.contains(k) && matches(k, inventory.names)
        }
    }

    /// Une app est-elle rangée dans ce dossier (jeu ou lanceur installé dans Application Support) ? Illisible : oui, par prudence.
    static func containsApp(_ path: String, maxDepth: Int = 4) -> Bool {
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: path) else { return true }
        for child in children {
            let full = path + "/" + child
            guard Paths.isDirectory(full) else { continue }
            if child.hasSuffix(".app") || (maxDepth > 0 && containsApp(full, maxDepth: maxDepth - 1)) { return true }
        }
        return false
    }

    // MARK: Analyse

    static func scan(home: String = Paths.home, inventory known: Inventory? = nil, now: Date = Date(),
                     shared: SharedFolder? = nil, progress: (@Sendable (String) -> Void)? = nil) -> [CleanupItem] {
        progress?("Inventaire des apps installées…")
        let inventory = known ?? inventory(home: home)
        let words = inventory.words
        let alive = inventory.aliveIDs
        let running = Set(RunningApps.bundleIDs().map { $0.lowercased() })
        // Le vrai dossier Partagé n'est lu que pour le vrai dossier personnel (pas pour un dossier de test).
        let shared = shared ?? (home == NSHomeDirectory() ? .standard : nil)
        let guardrail = PathGuard(home: home, shared: shared)
        let fm = FileManager.default
        var items: [CleanupItem] = []

        /// Dossier au nom ordinaire que rien d'installé ne revendique et qui ne bouge plus.
        func addPlainFolder(_ full: String, label: String, ruleID: String = "orphan") {
            let name = (full as NSString).lastPathComponent
            let inside = ((try? fm.contentsOfDirectory(atPath: full)) ?? []).filter { Paths.isDirectory(full + "/" + $0) }
            if isClaimed(name, children: inside, words: words, inventory: inventory) || containsApp(full) { return }
            let size = SizeCalculator.size(of: full, trackNewest: true)
            // Encore écrit récemment, ou en partie illisible : quelque chose s'en sert peut-être.
            guard size.unreadable == 0, let newest = size.newestModification,
                  now.timeIntervalSince(newest) >= plainNameQuietDays * 86_400 else { return }
            add(full, title: name, detail: label + " · aucune app installée ne porte ce nom · rien de modifié depuis "
                + ProjectScanner.dormancy(since: newest, now: now) + " · peut contenir des sauvegardes ou des réglages", size: size, ruleID: ruleID)
        }

        func add(_ full: String, title: String, detail: String, size: SizeCalculator.Result, ruleID: String = "orphan") {
            let note = size.unreadable > 0 ? " · contenu en partie illisible" : size.bytes == 0 ? " · vide" : ""
            var protectedReason: String?
            if case let .refused(reason) = guardrail.check(full) { protectedReason = reason }
            items.append(CleanupItem(
                id: "orphan|" + full, title: title, detail: detail + note,
                path: full, size: size.bytes, safety: .review, category: .orphans, group: title,
                method: .trash, ruleID: ruleID, lastModified: Paths.modificationDate(full),
                protectedReason: protectedReason, regenerable: false))
        }

        for location in locations {
            if Task.isCancelled { break }
            progress?("Restes d'apps : " + location.label)
            let base = home + "/" + location.relativePath
            guard let children = try? fm.contentsOfDirectory(atPath: base) else { continue }
            for child in children where !child.hasPrefix(".") {
                if Task.isCancelled { break }
                let full = base + "/" + child
                if Paths.isSymlink(full) { continue }
                let isDirectory = Paths.isDirectory(full)
                guard let (id, team) = identifier(of: child, in: location) else { continue }
                // Un préfixe d'équipe désigne à coup sûr un éditeur tiers : l'identifiant peut alors être court.
                if looksLikeBundleID(id) || team != nil {
                    let lower = id.lowercased()
                    if lower.contains("com.apple.") || ignoredPrefixes.contains(where: { lower.hasPrefix($0) }) { continue }
                    if isInstalled(id, installed: alive) || running.contains(lower) { continue }
                    if inventory.groups.contains(child.lowercased()) { continue }
                    if let team, inventory.unreadableTeams.contains(team) { continue }
                    // Un dossier vide compte aussi : c'est un reste, même s'il ne pèse rien.
                    let size = SizeCalculator.size(of: full)
                    guard isDirectory || size.bytes >= 4096 else { continue }
                    add(full, title: id, detail: location.label + " · aucune app installée ne porte cet identifiant", size: size)
                } else if location.allowsPlainNames, isDirectory {
                    addPlainFolder(full, label: location.label)
                }
            }
        }

        // Agents de lancement dont le programme a disparu : macOS essaie encore de les lancer.
        let agents = home + "/Library/LaunchAgents"
        for file in (try? fm.contentsOfDirectory(atPath: agents)) ?? [] where file.hasSuffix(".plist") && !file.lowercased().hasPrefix("com.apple.") {
            let full = agents + "/" + file
            guard !Paths.isSymlink(full), let program = missingProgram(ofAgent: full) else { continue }
            add(full, title: String(file.dropLast(6)), detail: "Lancement automatique · programme introuvable : " + Paths.abbreviate(program, home: home),
                size: SizeCalculator.size(of: full))
        }

        // Dossier Partagé : fichiers mis de côté par macOS, puis restes d'apps.
        if let shared, !Task.isCancelled {
            progress?("Restes d'apps : dossier Partagé")
            items += shared.relocatedItems()
            for child in ((try? fm.contentsOfDirectory(atPath: shared.path)) ?? []) where shared.isUserFolder(shared.path + "/" + child) {
                addPlainFolder(shared.path + "/" + child, label: "Dossier Partagé", ruleID: sharedRuleID)
            }
        }
        // Bibliothèque du Mac (/Library), commune à tous les comptes.
        if home == NSHomeDirectory(), !Task.isCancelled {
            progress?("Restes d'apps : Bibliothèque du Mac")
            items += SystemLibrary(inventory: inventory).leftovers(now: now)
        }
        return items
    }
}
