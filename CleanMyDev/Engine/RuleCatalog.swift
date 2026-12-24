import Foundation

/// Catalogue des règles à chemins connus. L'ordre compte : les règles précises d'abord,
/// les règles génériques (caches et journaux d'apps) à la fin.
enum RuleCatalog {
    static let xcode = ["com.apple.dt.Xcode"]
    static let simulator = ["com.apple.iphonesimulator"]
    static let claudeDesktop = ["com.anthropic.claudefordesktop"]
    static let vscode = ["com.microsoft.VSCode"]
    static let cursor = ["com.todesktop.230313mzl4w4u92"]
    static let windsurf = ["com.exafunction.windsurf"]
    static let androidStudio = ["com.google.android.studio"]

    static func all() -> [CleanupRule] {
        xcodeRules() + devCacheRules() + aiRules() + systemRules()
    }

    // MARK: - Xcode & Apple

    static func xcodeRules() -> [CleanupRule] {
        [
            CleanupRule(id: "xcode-deriveddata", title: "DerivedData Xcode",
                        explanation: "Index et produits de compilation, recréés au prochain build.",
                        category: .xcode, group: "DerivedData", safety: .safe,
                        paths: ["~/Library/Developer/Xcode/DerivedData"], expansion: .children,
                        owningBundleIDs: xcode, excludedChildren: ["ModuleCache.noindex"]),
            CleanupRule(id: "xcode-modulecache", title: "Cache des modules Xcode",
                        explanation: "Modules Clang/Swift précompilés, recréés au besoin.",
                        category: .xcode, group: "DerivedData", safety: .safe,
                        paths: ["~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex"], owningBundleIDs: xcode),
            CleanupRule(id: "xcode-devicesupport", title: "Symboles d'appareils",
                        explanation: "Recopiés par Xcode au prochain branchement de l'appareil.",
                        category: .xcode, group: "Device Support", safety: .safe,
                        paths: ["~/Library/Developer/Xcode/*DeviceSupport"], expansion: .children, owningBundleIDs: xcode),
            CleanupRule(id: "xcode-archives", title: "Archive Xcode",
                        explanation: "Contient les dSYM des versions publiées (symbolisation des crashs).",
                        category: .xcode, group: "Archives", safety: .review,
                        paths: ["~/Library/Developer/Xcode/Archives/*/*.xcarchive"], regenerable: false),
            CleanupRule(id: "xcode-previews", title: "Simulateurs des aperçus SwiftUI",
                        explanation: "Recréés par Xcode à la prochaine prévisualisation.",
                        category: .xcode, group: "Aperçus & Playgrounds", safety: .safe,
                        paths: ["~/Library/Developer/Xcode/UserData/Previews"],
                        method: .command(executable: "/usr/bin/xcrun", arguments: ["simctl", "--set", "previews", "delete", "all"]),
                        owningBundleIDs: xcode),
            CleanupRule(id: "xcode-playgrounds", title: "Appareils des Playgrounds",
                        explanation: "Recréés au prochain lancement d'un Playground.",
                        category: .xcode, group: "Aperçus & Playgrounds", safety: .safe,
                        paths: ["~/Library/Developer/XCPGDevices"], owningBundleIDs: xcode),
            CleanupRule(id: "coresim-caches", title: "Caches CoreSimulator",
                        explanation: "Cache dyld des simulateurs, régénéré au démarrage.",
                        category: .xcode, group: "Simulateurs", safety: .safe,
                        paths: ["~/Library/Developer/CoreSimulator/Caches"], owningBundleIDs: simulator + xcode),
            CleanupRule(id: "coresim-logs", title: "Journaux des simulateurs",
                        explanation: "Journaux de CoreSimulator.",
                        category: .xcode, group: "Simulateurs", safety: .safe,
                        paths: ["~/Library/Logs/CoreSimulator"], owningBundleIDs: simulator),
            CleanupRule(id: "xcode-caches", title: "Cache de Xcode",
                        explanation: "Cache interne de Xcode.",
                        category: .xcode, group: "Caches Xcode", safety: .safe,
                        paths: ["~/Library/Caches/com.apple.dt.Xcode"], owningBundleIDs: xcode),
            CleanupRule(id: "xcode-doccache", title: "Cache de documentation",
                        explanation: "Documentation téléchargée, récupérée au besoin.",
                        category: .xcode, group: "Caches Xcode", safety: .safe,
                        paths: ["~/Library/Developer/Xcode/DocumentationCache"], owningBundleIDs: xcode),
            CleanupRule(id: "xcode-products", title: "Produits Xcode",
                        explanation: "Produits exportés par Xcode.",
                        category: .xcode, group: "Caches Xcode", safety: .review,
                        paths: ["~/Library/Developer/Xcode/Products"], owningBundleIDs: xcode, regenerable: false),
            CleanupRule(id: "xcode-dvtdownloads", title: "Téléchargements Xcode",
                        explanation: "Composants téléchargés par Xcode.",
                        category: .xcode, group: "Caches Xcode", safety: .review,
                        paths: ["~/Library/Developer/DVTDownloads"], owningBundleIDs: xcode),
            CleanupRule(id: "swiftpm-cache", title: "Cache Swift Package Manager",
                        explanation: "Dépôts de paquets clonés, re-téléchargés au besoin.",
                        category: .xcode, group: "Swift Package Manager", safety: .safe,
                        paths: ["~/Library/Caches/org.swift.swiftpm"], owningBundleIDs: xcode),
            CleanupRule(id: "cocoapods-cache", title: "Cache CocoaPods",
                        explanation: "Pods téléchargés, récupérés par pod install.",
                        category: .xcode, group: "CocoaPods & Carthage", safety: .safe,
                        paths: ["~/Library/Caches/CocoaPods"]),
            CleanupRule(id: "carthage-cache", title: "Cache Carthage",
                        explanation: "Dépendances téléchargées par Carthage.",
                        category: .xcode, group: "CocoaPods & Carthage", safety: .safe,
                        paths: ["~/Library/Caches/org.carthage.CarthageKit"]),
        ]
    }

    // MARK: - Caches de dev

    static func devCacheRules() -> [CleanupRule] {
        var rules: [CleanupRule] = [
            CleanupRule(id: "npm-cacache", title: "Cache npm",
                        explanation: "Archives de paquets npm, re-téléchargées au besoin.",
                        category: .devCaches, group: "npm", safety: .safe, paths: ["~/.npm/_cacache"]),
            CleanupRule(id: "npm-npx", title: "Paquet lancé via npx",
                        explanation: "Paquets npx (dont serveurs MCP) : re-téléchargés au prochain lancement.",
                        category: .devCaches, group: "npm", safety: .review,
                        paths: ["~/.npm/_npx"], expansion: .children),
            CleanupRule(id: "npm-logs", title: "Journaux npm",
                        explanation: "Journaux de débogage npm.",
                        category: .devCaches, group: "npm", safety: .safe, paths: ["~/.npm/_logs"], minimumSize: 100_000),
            CleanupRule(id: "yarn-cache", title: "Cache Yarn",
                        explanation: "Paquets Yarn en cache.",
                        category: .devCaches, group: "Yarn, Bun, Deno", safety: .safe,
                        paths: ["~/Library/Caches/Yarn", "~/.yarn/berry/cache"]),
            CleanupRule(id: "bun-cache", title: "Cache Bun",
                        explanation: "Paquets Bun en cache.",
                        category: .devCaches, group: "Yarn, Bun, Deno", safety: .safe, paths: ["~/.bun/install/cache"]),
            CleanupRule(id: "deno-cache", title: "Cache Deno",
                        explanation: "Modules Deno en cache.",
                        category: .devCaches, group: "Yarn, Bun, Deno", safety: .safe, paths: ["~/Library/Caches/deno"]),
            CleanupRule(id: "node-gyp", title: "En-têtes node-gyp",
                        explanation: "En-têtes Node pour compiler les modules natifs.",
                        category: .devCaches, group: "Outils Node", safety: .safe,
                        paths: ["~/Library/Caches/node-gyp", "~/.node-gyp", "~/.electron-gyp"]),
            CleanupRule(id: "electron-cache", title: "Cache Electron",
                        explanation: "Binaires Electron téléchargés.",
                        category: .devCaches, group: "Outils Node", safety: .safe,
                        paths: ["~/Library/Caches/electron", "~/Library/Caches/electron-builder"]),
            CleanupRule(id: "typescript-cache", title: "Cache TypeScript",
                        explanation: "Définitions de types téléchargées.",
                        category: .devCaches, group: "Outils Node", safety: .safe, paths: ["~/Library/Caches/typescript"]),
            CleanupRule(id: "prisma-cache", title: "Moteurs Prisma",
                        explanation: "Moteurs Prisma téléchargés.",
                        category: .devCaches, group: "Outils Node", safety: .safe, paths: ["~/.cache/prisma"]),
            CleanupRule(id: "playwright", title: "Navigateur Playwright",
                        explanation: "Réinstallé par « playwright install ».",
                        category: .devCaches, group: "Navigateurs de test", safety: .safe,
                        paths: ["~/Library/Caches/ms-playwright"], expansion: .children),
            CleanupRule(id: "puppeteer", title: "Navigateur Puppeteer",
                        explanation: "Re-téléchargé par Puppeteer.",
                        category: .devCaches, group: "Navigateurs de test", safety: .safe,
                        paths: ["~/.cache/puppeteer"], expansion: .children),
            CleanupRule(id: "pip-cache", title: "Cache pip",
                        explanation: "Paquets Python téléchargés.",
                        category: .devCaches, group: "Python", safety: .safe,
                        paths: ["~/Library/Caches/pip", "~/.cache/pip"]),
            CleanupRule(id: "uv-cache", title: "Cache uv",
                        explanation: "Paquets Python en cache (les environnements existants restent intacts).",
                        category: .devCaches, group: "Python", safety: .safe, paths: ["~/.cache/uv"]),
            CleanupRule(id: "poetry-cache", title: "Cache Poetry",
                        explanation: "Paquets Poetry en cache.",
                        category: .devCaches, group: "Python", safety: .safe, paths: ["~/Library/Caches/pypoetry"]),
            CleanupRule(id: "conda-pkgs", title: "Paquets conda téléchargés",
                        explanation: "Archives conda ; les environnements gardent leurs fichiers.",
                        category: .devCaches, group: "Python", safety: .review,
                        paths: ["~/miniconda3/pkgs", "~/anaconda3/pkgs", "~/opt/miniconda3/pkgs", "~/miniforge3/pkgs"]),
            CleanupRule(id: "pyenv-versions", title: "Version Python (pyenv)",
                        explanation: "Interpréteur installé par pyenv : vérifiez qu'aucun projet ne l'utilise.",
                        category: .devCaches, group: "Python", safety: .review,
                        paths: ["~/.pyenv/versions"], expansion: .children, regenerable: false),
            CleanupRule(id: "cargo-registry", title: "Registre Cargo",
                        explanation: "Crates téléchargées, récupérées au prochain build.",
                        category: .devCaches, group: "Rust", safety: .safe,
                        paths: ["~/.cargo/registry/cache", "~/.cargo/registry/src", "~/.cargo/git/checkouts"]),
            CleanupRule(id: "go-build", title: "Cache de compilation Go",
                        explanation: "Recréé au prochain build.",
                        category: .devCaches, group: "Go", safety: .safe, paths: ["~/Library/Caches/go-build"]),
            CleanupRule(id: "gradle-caches", title: "Caches Gradle",
                        explanation: "Dépendances et builds Gradle, re-téléchargés au besoin.",
                        category: .devCaches, group: "Java & Android", safety: .safe,
                        paths: ["~/.gradle/caches"], owningBundleIDs: androidStudio),
            CleanupRule(id: "gradle-daemon", title: "Journaux des démons Gradle",
                        explanation: "Journaux et état des démons Gradle.",
                        category: .devCaches, group: "Java & Android", safety: .safe,
                        paths: ["~/.gradle/daemon"], owningBundleIDs: androidStudio),
            CleanupRule(id: "gradle-wrapper", title: "Distribution Gradle",
                        explanation: "Version de Gradle téléchargée par un wrapper ; re-téléchargée au besoin.",
                        category: .devCaches, group: "Java & Android", safety: .review,
                        paths: ["~/.gradle/wrapper/dists"], expansion: .children),
            CleanupRule(id: "maven-repo", title: "Dépôt Maven local",
                        explanation: "Dépendances Maven, re-téléchargées au besoin.",
                        category: .devCaches, group: "Java & Android", safety: .review, paths: ["~/.m2/repository"]),
            CleanupRule(id: "android-system-images", title: "Image système Android",
                        explanation: "Utilisée par les émulateurs : vérifiez qu'aucun AVD n'en dépend.",
                        category: .devCaches, group: "Java & Android", safety: .review,
                        paths: ["~/Library/Android/sdk/system-images"], expansion: .children, owningBundleIDs: androidStudio),
            CleanupRule(id: "android-avd", title: "Émulateur Android",
                        explanation: "Appareil virtuel et ses données.",
                        category: .devCaches, group: "Java & Android", safety: .review,
                        paths: ["~/.android/avd/*.avd"], owningBundleIDs: androidStudio, regenerable: false),
            CleanupRule(id: "android-cache", title: "Cache Android",
                        explanation: "Cache des outils Android.",
                        category: .devCaches, group: "Java & Android", safety: .safe, paths: ["~/.android/cache"]),
            CleanupRule(id: "pub-cache", title: "Cache Dart / Flutter",
                        explanation: "Paquets pub téléchargés.",
                        category: .devCaches, group: "Flutter", safety: .review, paths: ["~/.pub-cache"]),
            CleanupRule(id: "homebrew-cache", title: "Cache Homebrew",
                        explanation: "Bouteilles et sources téléchargées.",
                        category: .devCaches, group: "Homebrew", safety: .safe, paths: ["~/Library/Caches/Homebrew"]),
            CleanupRule(id: "homebrew-logs", title: "Journaux Homebrew",
                        explanation: "Journaux d'installation.",
                        category: .devCaches, group: "Homebrew", safety: .safe, paths: ["~/Library/Logs/Homebrew"]),
            CleanupRule(id: "ccache", title: "Cache de compilation C/C++",
                        explanation: "Recréé à la compilation.",
                        category: .devCaches, group: "C / C++", safety: .safe,
                        paths: ["~/Library/Caches/ccache", "~/.ccache", "~/Library/Caches/Mozilla.sccache"]),
            CleanupRule(id: "nvm-versions", title: "Version Node (nvm)",
                        explanation: "Version de Node installée par nvm.",
                        category: .devCaches, group: "Versions de Node", safety: .review,
                        paths: ["~/.nvm/versions/node", "~/.volta/tools/image/node", "~/Library/Application Support/fnm/node-versions"],
                        expansion: .children, regenerable: false),
            CleanupRule(id: "docker-disk", title: "Image disque Docker",
                        explanation: "Conteneurs, images et volumes : à nettoyer avec « docker system prune ».",
                        category: .devCaches, group: "Docker & VM", safety: .dangerous,
                        paths: ["~/Library/Containers/com.docker.docker/Data/vms/0/data"], method: .displayOnly, regenerable: false),
            CleanupRule(id: "orbstack", title: "Données OrbStack",
                        explanation: "Machines et conteneurs OrbStack : à gérer depuis OrbStack.",
                        category: .devCaches, group: "Docker & VM", safety: .dangerous,
                        paths: ["~/.orbstack", "~/.colima", "~/.lima"], method: .displayOnly, regenerable: false),
        ]

        // Outils qui exigent leur propre commande (hard links ou fichiers en lecture seule).
        if let pnpm = Shell.which("pnpm") {
            rules.append(CleanupRule(id: "pnpm-store", title: "Store pnpm (paquets non référencés)",
                                     explanation: "« pnpm store prune » retire uniquement les paquets qu'aucun projet n'utilise.",
                                     category: .devCaches, group: "pnpm", safety: .safe,
                                     paths: ["~/Library/pnpm/store", "~/.local/share/pnpm/store", "~/.pnpm-store"],
                                     method: .command(executable: pnpm, arguments: ["store", "prune"])))
        } else {
            rules.append(CleanupRule(id: "pnpm-store", title: "Store pnpm",
                                     explanation: "Les node_modules y pointent en liens physiques : ne pas supprimer à la main.",
                                     category: .devCaches, group: "pnpm", safety: .review,
                                     paths: ["~/Library/pnpm/store", "~/.local/share/pnpm/store", "~/.pnpm-store"], method: .displayOnly))
        }
        if let go = Shell.which("go") {
            rules.append(CleanupRule(id: "go-modcache", title: "Cache des modules Go",
                                     explanation: "« go clean -modcache » (fichiers en lecture seule).",
                                     category: .devCaches, group: "Go", safety: .safe,
                                     paths: ["~/go/pkg/mod"], method: .command(executable: go, arguments: ["clean", "-modcache"])))
        }
        return rules
    }

    // MARK: - IA & Claude

    static func aiRules() -> [CleanupRule] {
        let claudeSupport = "~/Library/Application Support/Claude"
        var rules: [CleanupRule] = []
        for (name, label) in [("Cache", "Cache web"), ("Code Cache", "Cache de code"), ("GPUCache", "Cache GPU"),
                              ("DawnGraphiteCache", "Cache graphique"), ("DawnWebGPUCache", "Cache WebGPU"),
                              ("Crashpad", "Rapports de plantage")] {
            rules.append(CleanupRule(id: "claude-desktop-" + name.lowercased().replacingOccurrences(of: " ", with: "-"),
                                     title: "Claude : " + label,
                                     explanation: "Cache Electron de l'app Claude, recréé au lancement.",
                                     category: .aiTools, group: "App Claude", safety: .safe,
                                     paths: [claudeSupport + "/" + name], owningBundleIDs: claudeDesktop))
        }
        for name in ["Cache", "Code Cache", "GPUCache"] {
            rules.append(CleanupRule(id: "claude-partition-" + name.lowercased().replacingOccurrences(of: " ", with: "-"),
                                     title: "Claude : " + name + " de session",
                                     explanation: "Cache d'une partition web de Claude (les connexions sont conservées).",
                                     category: .aiTools, group: "App Claude", safety: .safe,
                                     paths: [claudeSupport + "/Partitions/*/" + name], owningBundleIDs: claudeDesktop))
        }
        rules += [
            CleanupRule(id: "claude-vm", title: "Machine virtuelle de Claude (Cowork)",
                        explanation: "Image de la VM de Claude : re-téléchargée (~10 Go) à la prochaine utilisation.",
                        category: .aiTools, group: "App Claude", safety: .review,
                        paths: [claudeSupport + "/vm_bundles"], owningBundleIDs: claudeDesktop),
            CleanupRule(id: "claude-cli-cache", title: "Cache de Claude Code (CLI)",
                        explanation: "Cache par projet de Claude Code.",
                        category: .aiTools, group: "Claude Code", safety: .safe,
                        paths: ["~/Library/Caches/claude-cli-nodejs"]),
            CleanupRule(id: "claude-shell-snapshots", title: "Instantanés de shell Claude Code",
                        explanation: "Copies de l'environnement du shell, recréées à chaque session.",
                        category: .aiTools, group: "Claude Code", safety: .safe,
                        paths: ["~/.claude/shell-snapshots"], minimumSize: 100_000),
            CleanupRule(id: "claude-debug", title: "Journaux de débogage Claude Code",
                        explanation: "Journaux de débogage et télémétrie en échec.",
                        category: .aiTools, group: "Claude Code", safety: .safe,
                        paths: ["~/.claude/debug", "~/.claude/statsig", "~/.claude/telemetry"], minimumSize: 100_000),
            CleanupRule(id: "claude-file-history", title: "Historique d'édition Claude Code",
                        explanation: "Permet d'annuler les modifications de fichiers des anciennes sessions.",
                        category: .aiTools, group: "Claude Code", safety: .review,
                        paths: ["~/.claude/file-history"], regenerable: false),
            CleanupRule(id: "huggingface-models", title: "Modèle Hugging Face",
                        explanation: "Modèle téléchargé : re-téléchargé à la prochaine utilisation.",
                        category: .aiTools, group: "Modèles locaux", safety: .review,
                        paths: ["~/.cache/huggingface/hub/models--*", "~/.cache/huggingface/hub/datasets--*"]),
            CleanupRule(id: "huggingface-xet", title: "Cache Xet Hugging Face",
                        explanation: "Cache de transfert Hugging Face.",
                        category: .aiTools, group: "Modèles locaux", safety: .safe, paths: ["~/.cache/huggingface/xet"]),
            CleanupRule(id: "ollama-models", title: "Modèles Ollama",
                        explanation: "À supprimer avec « ollama rm <modèle> ».",
                        category: .aiTools, group: "Modèles locaux", safety: .review,
                        paths: ["~/.ollama/models"], method: .displayOnly),
            CleanupRule(id: "lmstudio-models", title: "Modèles LM Studio",
                        explanation: "À gérer depuis LM Studio.",
                        category: .aiTools, group: "Modèles locaux", safety: .review,
                        paths: ["~/.lmstudio/models", "~/.cache/lm-studio"], method: .displayOnly),
            CleanupRule(id: "hyperframes-cache", title: "Cache HyperFrames",
                        explanation: "Navigateur, modèles et historique de rendu HyperFrames.",
                        category: .aiTools, group: "Outils de génération", safety: .review,
                        paths: ["~/.cache/hyperframes"], expansion: .children),
            CleanupRule(id: "codex-logs", title: "Journaux Codex",
                        explanation: "Journaux de Codex CLI.",
                        category: .aiTools, group: "Autres assistants", safety: .safe, paths: ["~/.codex/log"]),
        ]
        for (app, bundle, folder) in [("VS Code", vscode, "Code"), ("Cursor", cursor, "Cursor"), ("Windsurf", windsurf, "Windsurf")] {
            rules.append(CleanupRule(id: "editor-cache-" + folder.lowercased(), title: app + " : caches",
                                     explanation: "Caches Electron et données mises en cache, recréés au lancement.",
                                     category: .aiTools, group: "Éditeurs", safety: .safe,
                                     paths: ["Cache", "CachedData", "CachedExtensionVSIXs", "Code Cache", "GPUCache", "CachedProfilesData"]
                                        .map { "~/Library/Application Support/\(folder)/\($0)" },
                                     owningBundleIDs: bundle))
            rules.append(CleanupRule(id: "editor-workspaces-" + folder.lowercased(), title: "État d'espace de travail",
                                     explanation: "\(app) : état d'un dossier ouvert un jour (historique local, index).",
                                     category: .aiTools, group: "Éditeurs", safety: .review,
                                     paths: ["~/Library/Application Support/\(folder)/User/workspaceStorage"], expansion: .children,
                                     owningBundleIDs: bundle, regenerable: false, olderThanDays: 60))
        }
        return rules
    }

    // MARK: - Caches & journaux génériques

    static func systemRules() -> [CleanupRule] {
        [
            CleanupRule(id: "diagnostic-reports", title: "Rapports de plantage",
                        explanation: "Rapports de diagnostic des apps.",
                        category: .systemJunk, group: "Journaux", safety: .safe,
                        paths: ["~/Library/Logs/DiagnosticReports"], minimumSize: 100_000),
            CleanupRule(id: "ios-backups", title: "Sauvegarde iPhone / iPad",
                        explanation: "Sauvegarde locale d'un appareil : irremplaçable si c'est la seule.",
                        category: .systemJunk, group: "Sauvegardes d'appareils", safety: .dangerous,
                        paths: ["~/Library/Application Support/MobileSync/Backup"], expansion: .children, regenerable: false),
            CleanupRule(id: "old-installers", title: "Installeur téléchargé",
                        explanation: "Image disque, paquet ou ZIP d'installation de plus de 14 jours.",
                        category: .systemJunk, group: "Installeurs téléchargés", safety: .review,
                        paths: ["~/Downloads", "~/Desktop"].flatMap { dir in
                            ["dmg", "pkg", "mpkg", "xip", "iso", "zip"].map { dir + "/*." + $0 }
                        },
                        regenerable: false, olderThanDays: 14,
                        // Un ZIP n'est retenu que s'il ne contient qu'une app, un paquet ou une image disque.
                        accepts: { !$0.lowercased().hasSuffix(".zip") || InstallerArchive.isInstallerZip($0) }),
            // Génériques en dernier : un chemin déjà pris par une règle précise est ignoré ici.
            CleanupRule(id: "user-caches", title: "Cache d'app",
                        explanation: "Cache d'application, recréé au besoin.",
                        category: .systemJunk, group: "Caches d'apps", safety: .safe,
                        paths: ["~/Library/Caches"], expansion: .children,
                        // Exclus : caches de services Apple sans identifiant d'app (Siri, Photos partagées, Game Center,
                        // Memoji, iCloud, Plans, Wallet, Spotlight). macOS les recrée aussitôt : les vider ne libère rien
                        // de durable et peut ralentir le service concerné. Les autres caches d'apps restent proposés.
                        excludedChildren: ["com.apple.nsurlsessiond", "CleanMyDev", "fr.dynamicpage.CleanMyDev",
                                           "CloudKit", "FamilyCircle", "GeoServices", "PassKit", "Metadata",
                                           "SiriEntityCache", "SharedImageCache", "GameStoreKit", "Animoji",
                                           // Détaillé navigateur par navigateur par la règle « playwright ».
                                           "ms-playwright"],
                        excludedChildPrefixes: ["com.apple.", "PFScene", "com.crashlytics"], childOwnsBundleID: true),
            CleanupRule(id: "user-logs", title: "Journaux d'app",
                        explanation: "Journaux d'application.",
                        category: .systemJunk, group: "Journaux", safety: .safe,
                        paths: ["~/Library/Logs"], expansion: .children, minimumSize: 500_000,
                        excludedChildren: ["DiagnosticReports", "CoreSimulator", "Homebrew"],
                        excludedChildPrefixes: ["com.apple."], childOwnsBundleID: true),
        ]
    }
}
