import Foundation

/// Détecte les fichiers laissés par des apps qui ne sont plus installées.
/// Prudence maximale : uniquement des noms au format identifiant de bundle (com.editeur.app),
/// jamais com.apple.*, et toujours « à vérifier » (jamais présélectionné).
enum OrphanScanner {
    struct Location: Sendable {
        var relativePath: String
        var label: String
        var stripsPlist: Bool = false
        var hasTeamPrefix: Bool = false
    }

    static let locations: [Location] = [
        Location(relativePath: "Library/Application Support", label: "Application Support"),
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
        "org.chromium.", "com.google.android.",
    ]

    /// Collecte les identifiants de bundle des apps installées (dossiers standards + Spotlight).
    static func installedBundleIDs(home: String = Paths.home) -> Set<String> {
        var ids = Set<String>()
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    "/System/Library/CoreServices", "/Library/Application Support", home + "/Applications",
                    "/System/Cryptexes/App/System/Applications"]
        let fm = FileManager.default
        func collect(_ dir: String, depth: Int) {
            guard depth <= 2, let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for child in children {
                let full = dir + "/" + child
                if child.hasSuffix(".app") {
                    if let id = Bundle(path: full)?.bundleIdentifier { ids.insert(id.lowercased()) }
                    // Apps embarquées (helpers) : Contents/Library/LoginItems, Contents/Helpers…
                    for sub in ["Contents/Library/LoginItems", "Contents/Helpers", "Contents/Applications", "Contents/PlugIns", "Contents/Library/LaunchServices"] {
                        if let embedded = try? fm.contentsOfDirectory(atPath: full + "/" + sub) {
                            for e in embedded {
                                if let id = Bundle(path: full + "/" + sub + "/" + e)?.bundleIdentifier { ids.insert(id.lowercased()) }
                            }
                        }
                    }
                } else if Paths.isDirectory(full) && !Paths.isSymlink(full) {
                    collect(full, depth: depth + 1)
                }
            }
        }
        for dir in dirs { collect(dir, depth: 0) }

        // Spotlight : apps installées ailleurs (disques, dossiers perso).
        let mdfind = Shell.run("/usr/bin/mdfind", ["kMDItemContentType == 'com.apple.application-bundle'"], timeout: 20)
        if mdfind.succeeded {
            for line in mdfind.stdout.split(separator: "\n") {
                if let id = Bundle(path: String(line))?.bundleIdentifier { ids.insert(id.lowercased()) }
            }
        }
        // Apps installées sur un SSD ou disque externe (même débranché, mémorisées au dernier passage).
        ids.formUnion(Volumes.knownExternalBundleIDs())
        // Agents de lancement installés : leurs identifiants sont aussi « vivants ».
        for dir in [home + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            for file in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where file.hasSuffix(".plist") {
                ids.insert(String(file.dropLast(6)).lowercased())
            }
        }
        return ids
    }

    /// Un nom ressemble-t-il à un identifiant de bundle (au moins deux points, format DNS inversé) ?
    static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        let tld = parts[0].lowercased()
        let known = ["com", "org", "net", "io", "fr", "de", "co", "app", "dev", "me", "uk", "ch", "jp", "us", "ru", "cn", "eu", "info", "tv", "ai"]
        guard known.contains(tld) else { return false }
        return name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    /// L'identifiant appartient-il à une app installée (égalité ou préfixe commun, ex. helper) ?
    static func isInstalled(_ id: String, installed: Set<String>) -> Bool {
        let lower = id.lowercased()
        if installed.contains(lower) { return true }
        for candidate in installed {
            if lower.hasPrefix(candidate + ".") || candidate.hasPrefix(lower + ".") { return true }
        }
        // Même éditeur + même nom de produit (com.editeur.produit.*)
        let parts = lower.split(separator: ".")
        if parts.count >= 3 {
            let product = parts.prefix(3).joined(separator: ".")
            if installed.contains(where: { $0.hasPrefix(product) }) { return true }
        }
        return false
    }

    static func scan(home: String = Paths.home, progress: (@Sendable (String) -> Void)? = nil) -> [CleanupItem] {
        progress?("Inventaire des apps installées…")
        let installed = installedBundleIDs(home: home)
        let running = Set(RunningApps.bundleIDs().map { $0.lowercased() })
        let guardrail = PathGuard(home: home)
        let fm = FileManager.default
        var items: [CleanupItem] = []

        for location in locations {
            if Task.isCancelled { break }
            progress?("Restes d'apps : " + location.label)
            let base = home + "/" + location.relativePath
            guard let children = try? fm.contentsOfDirectory(atPath: base) else { continue }
            for child in children {
                var id = child
                if location.stripsPlist {
                    guard child.hasSuffix(".plist") else { continue }
                    id = String(child.dropLast(6))
                }
                if location.hasTeamPrefix {
                    // « ABCDE12345.com.editeur.app » ou « group.com.editeur.app »
                    if id.hasPrefix("group.") { id = String(id.dropFirst(6)) }
                    else if let dot = id.firstIndex(of: "."), id[..<dot].count == 10,
                            id[..<dot].allSatisfy({ $0.isUppercase || $0.isNumber }) {
                        id = String(id[id.index(after: dot)...])
                    }
                }
                guard looksLikeBundleID(id) else { continue }
                let lower = id.lowercased()
                if ignoredPrefixes.contains(where: { lower.hasPrefix($0) }) { continue }
                if isInstalled(id, installed: installed) || running.contains(lower) { continue }

                let full = base + "/" + child
                if Paths.isSymlink(full) { continue }
                let size = SizeCalculator.size(of: full)
                guard size.bytes >= 4096 else { continue }
                var protectedReason: String?
                if case let .refused(reason) = guardrail.check(full) { protectedReason = reason }
                items.append(CleanupItem(
                    id: "orphan|" + full, title: id, detail: location.label + " · aucune app installée ne porte cet identifiant",
                    path: full, size: size.bytes, safety: .review, category: .orphans, group: id,
                    method: .trash, ruleID: "orphan", lastModified: Paths.modificationDate(full),
                    protectedReason: protectedReason, regenerable: false))
            }
        }
        return items
    }
}
