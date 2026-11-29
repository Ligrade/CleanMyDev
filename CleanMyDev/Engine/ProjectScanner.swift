import Foundation

/// Un environnement de travail : dépôt principal, worktree (souvent créé par Claude Code) ou copie.
struct ProjectEnvironment: Identifiable, Sendable, Hashable, Codable {
    enum Kind: String, Sendable, Hashable, Codable {
        case repository
        case worktree
        case claudeWorktree
        case folder

        var label: String {
            switch self {
            case .repository: "Dépôt git"
            case .worktree: "Worktree git"
            case .claudeWorktree: "Worktree Claude"
            case .folder: "Dossier de projet"
            }
        }

        var symbol: String {
            switch self {
            case .repository: "arrow.triangle.branch"
            case .worktree: "square.stack.3d.down.right"
            case .claudeWorktree: "sparkles.rectangle.stack"
            case .folder: "folder"
            }
        }
    }

    var id: String { path }
    var path: String
    var name: String
    var kind: Kind
    var technologies: [String]
    var git: GitStatus?
    var mainRepository: String?
    var lastActivity: Date?
    var artifactsSize: Int64
    /// Identifiants des éléments nettoyables liés à cet environnement.
    var itemIDs: [String]
    var isMissing: Bool = false
}

/// Les environnements regroupés sous un même projet (versions, copies, worktrees).
struct ProjectFamily: Identifiable, Sendable, Hashable, Codable {
    var id: String
    var name: String
    var environments: [ProjectEnvironment]

    var totalArtifacts: Int64 { environments.reduce(0) { $0 + $1.artifactsSize } }
    var lastActivity: Date? { environments.compactMap(\.lastActivity).max() }
}

struct ProjectScanResult: Sendable {
    var families: [ProjectFamily] = []
    var items: [CleanupItem] = []
}

enum ProjectScanner {
    static var allRoots: [String] { defaultRoots + (Paths.isOverridden ? [] : AppSettings.extraRoots) + Volumes.enabledRoots }

    static let defaultRoots = ["~/Documents", "~/Developer", "~/Projects", "~/Projets", "~/code", "~/Code", "~/dev",
                               "~/src", "~/Sites", "~/GitHub", "~/repos", "~/Desktop", "~/workspace"]

    /// Fichiers qui signalent la racine d'un projet.
    static let projectMarkers: [String: String] = [
        "package.json": "Node", "Package.swift": "Swift", "pyproject.toml": "Python",
        "requirements.txt": "Python", "Cargo.toml": "Rust", "go.mod": "Go", "Gemfile": "Ruby",
        "build.gradle": "Gradle", "build.gradle.kts": "Gradle", "pom.xml": "Maven", "pubspec.yaml": "Flutter",
        "composer.json": "PHP", "wrangler.toml": "Cloudflare", "wrangler.jsonc": "Cloudflare",
        "project.yml": "XcodeGen", "deno.json": "Deno", "CLAUDE.md": "Claude",
    ]

    /// Dossiers jamais parcourus pendant la découverte.
    static let skippedDirectories: Set<String> = [
        "node_modules", ".git", "Library", ".build", "DerivedData", "Pods", ".venv", "venv", "target",
        "dist", "build", "build.noindex", ".next", "vendor", ".Trash", ".cache", "__pycache__", ".gradle", ".turbo",
        "Applications", "Photos Library.photoslibrary", ".npm", ".cargo", ".rustup",
        // Bibliothèques de jeux : jamais des projets, même avec un package.json.
        "steamapps", "SteamLibrary", "Steam", "Epic Games", "Backups.backupdb", "System", "Users",
    ]

    struct ArtifactSpec: Sendable {
        var name: String
        var label: String
        /// Le dossier parent doit contenir un de ces fichiers pour que l'élément soit reconnu.
        var requiredSiblings: [String]
        /// Un de ces fichiers permet de le régénérer (sinon : à vérifier).
        var lockfiles: [String]
        var safety: Safety
        /// Le dossier lui-même doit contenir ce fichier (ex. pyvenv.cfg).
        var requiredInside: String? = nil
        /// Nom trop générique : n'est retenu que s'il est ignoré par git.
        var requiresGitIgnored: Bool = false
        /// Autre façon de reconnaître le projet : un voisin qui finit par ce suffixe (ex. « .xcodeproj »).
        var requiredSiblingSuffixes: [String] = []
        /// Sortie de compilation : se recrée seule, donc sans risque dans un projet inactif.
        var isBuildOutput: Bool = false
    }

    static let artifacts: [ArtifactSpec] = [
        ArtifactSpec(name: "node_modules", label: "Dépendances Node", requiredSiblings: ["package.json"],
                     lockfiles: ["package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lockb", "bun.lock", "package.json"], safety: .safe),
        ArtifactSpec(name: ".venv", label: "Environnement Python", requiredSiblings: [],
                     lockfiles: ["pyproject.toml", "requirements.txt", "uv.lock", "poetry.lock", "Pipfile.lock"], safety: .safe, requiredInside: "pyvenv.cfg"),
        ArtifactSpec(name: "venv", label: "Environnement Python", requiredSiblings: [],
                     lockfiles: ["pyproject.toml", "requirements.txt", "uv.lock", "poetry.lock", "Pipfile.lock"], safety: .safe, requiredInside: "pyvenv.cfg"),
        ArtifactSpec(name: "target", label: "Compilation Rust", requiredSiblings: ["Cargo.toml"], lockfiles: ["Cargo.toml"], safety: .safe, requiredInside: "CACHEDIR.TAG"),
        ArtifactSpec(name: ".build", label: "Compilation SwiftPM", requiredSiblings: ["Package.swift"], lockfiles: ["Package.swift"], safety: .safe),
        ArtifactSpec(name: "Pods", label: "CocoaPods", requiredSiblings: ["Podfile"], lockfiles: ["Podfile.lock", "Podfile"], safety: .safe),
        ArtifactSpec(name: ".next", label: "Cache Next.js", requiredSiblings: ["package.json"], lockfiles: ["package.json"], safety: .safe),
        ArtifactSpec(name: ".nuxt", label: "Cache Nuxt", requiredSiblings: ["package.json"], lockfiles: ["package.json"], safety: .safe),
        ArtifactSpec(name: ".svelte-kit", label: "Cache SvelteKit", requiredSiblings: ["package.json"], lockfiles: ["package.json"], safety: .safe),
        ArtifactSpec(name: ".turbo", label: "Cache Turborepo", requiredSiblings: [], lockfiles: ["package.json", "turbo.json"], safety: .safe),
        ArtifactSpec(name: ".parcel-cache", label: "Cache Parcel", requiredSiblings: [], lockfiles: ["package.json"], safety: .safe),
        ArtifactSpec(name: ".vite", label: "Cache Vite", requiredSiblings: [], lockfiles: ["package.json"], safety: .safe),
        ArtifactSpec(name: ".angular", label: "Cache Angular", requiredSiblings: ["angular.json"], lockfiles: ["angular.json"], safety: .safe),
        ArtifactSpec(name: ".gradle", label: "Cache Gradle du projet", requiredSiblings: [], lockfiles: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"], safety: .safe),
        ArtifactSpec(name: ".dart_tool", label: "Outils Dart", requiredSiblings: ["pubspec.yaml"], lockfiles: ["pubspec.yaml"], safety: .safe),
        ArtifactSpec(name: ".pytest_cache", label: "Cache pytest", requiredSiblings: [], lockfiles: [], safety: .safe),
        ArtifactSpec(name: ".mypy_cache", label: "Cache mypy", requiredSiblings: [], lockfiles: [], safety: .safe),
        ArtifactSpec(name: ".ruff_cache", label: "Cache Ruff", requiredSiblings: [], lockfiles: [], safety: .safe),
        ArtifactSpec(name: "DerivedData", label: "DerivedData du projet", requiredSiblings: [], lockfiles: [], safety: .safe),
        ArtifactSpec(name: ".expo", label: "Cache Expo", requiredSiblings: ["package.json"], lockfiles: ["package.json"], safety: .safe),
        ArtifactSpec(name: ".uv-cache", label: "Cache uv du projet", requiredSiblings: [], lockfiles: ["pyproject.toml", "uv.lock", "requirements.txt"], safety: .safe),
        ArtifactSpec(name: ".tox", label: "Environnements tox", requiredSiblings: [], lockfiles: ["tox.ini", "pyproject.toml"], safety: .safe),
        ArtifactSpec(name: "build", label: "Dossier de build", requiredSiblings: ["project.yml", "build.gradle", "build.gradle.kts", "pubspec.yaml", "CMakeLists.txt", "Package.swift"], lockfiles: [], safety: .review, requiresGitIgnored: true, isBuildOutput: true),
        // Compilation Xcode avec -derivedDataPath build.noindex : contient des copies de l'app.
        ArtifactSpec(name: "build.noindex", label: "Compilation Xcode (copies de l'app)", requiredSiblings: ["project.yml", "Package.swift"], lockfiles: [], safety: .review,
                     requiredInside: "Build", requiresGitIgnored: true, requiredSiblingSuffixes: [".xcodeproj", ".xcworkspace"], isBuildOutput: true),
        ArtifactSpec(name: "dist", label: "Dossier dist", requiredSiblings: ["package.json", "pyproject.toml"], lockfiles: [], safety: .review, requiresGitIgnored: true, isBuildOutput: true),
        ArtifactSpec(name: "out", label: "Export statique", requiredSiblings: ["next.config.js", "next.config.mjs", "next.config.ts"], lockfiles: [], safety: .review, requiresGitIgnored: true, isBuildOutput: true),
        // .wrangler peut contenir les bases D1/KV locales : toujours à vérifier.
        ArtifactSpec(name: ".wrangler", label: "État local Wrangler (D1/KV locaux)", requiredSiblings: [], lockfiles: [], safety: .review),
    ]

    static let recentActivityDays: Double = 7
    /// Au-delà, le projet est considéré comme inactif (abandonné ou terminé).
    static let dormantDays: Double = 60

    /// « 2 mois », « 1 an »… pour dire depuis quand un projet dort.
    static func dormancy(since date: Date, now: Date = Date()) -> String {
        let days = Int(now.timeIntervalSince(date) / 86_400)
        if days >= 365 { let y = days / 365; return y > 1 ? "\(y) ans" : "1 an" }
        let months = max(1, days / 30)
        return "\(months) mois"
    }

    static func scan(roots: [String] = allRoots, home: String = Paths.home, maxDepth: Int = 4,
                     progress: (@Sendable (String) -> Void)? = nil) async -> ProjectScanResult {
        progress?("Recherche des projets…")
        let projectPaths = discoverProjects(roots: roots.map { Paths.expand($0, home: home) }, maxDepth: maxDepth)

        // Analyse de chaque projet en parallèle (git + artefacts).
        let analysed: [AnalysedProject] = await withTaskGroup(of: AnalysedProject?.self) { group in
            var iterator = projectPaths.makeIterator()
            var running = 0
            func addNext() -> Bool {
                guard let path = iterator.next() else { return false }
                group.addTask {
                    progress?("Projet : " + (path as NSString).lastPathComponent)
                    return analyse(projectAt: path, home: home)
                }
                return true
            }
            while running < 8, addNext() { running += 1 }
            var results: [AnalysedProject] = []
            for await result in group {
                if let result { results.append(result) }
                _ = addNext()
            }
            return results
        }

        var items: [CleanupItem] = []
        var environments: [ProjectEnvironment] = []
        var knownPaths = Set(analysed.map { Paths.canonical($0.environment.path) })
        for project in analysed {
            items.append(contentsOf: project.items)
            environments.append(project.environment)
        }

        // Worktrees déclarés par les dépôts principaux (y compris hors des dossiers parcourus).
        for project in analysed where project.environment.kind == .repository {
            let repo = project.environment.path
            for wt in GitInspector.worktrees(of: repo) where !wt.isMain {
                let canonical = Paths.canonical(wt.path)
                if knownPaths.contains(canonical) {
                    // Déjà trouvé pendant la découverte : on complète ses infos.
                    if let idx = environments.firstIndex(where: { Paths.canonical($0.path) == canonical }) {
                        environments[idx].mainRepository = repo
                        environments[idx].kind = isClaudeWorktree(path: wt.path, branch: wt.branch) ? .claudeWorktree : .worktree
                    }
                    continue
                }
                knownPaths.insert(canonical)
                progress?("Worktree : " + (wt.path as NSString).lastPathComponent)
                if wt.isPrunable || !Paths.lexists(wt.path) {
                    let item = CleanupItem(
                        id: "worktree-prune|" + repo,
                        title: "Worktrees fantômes de " + (repo as NSString).lastPathComponent,
                        detail: "Le dossier du worktree n'existe plus ; git garde une référence orpheline.",
                        path: nil, size: 0, safety: .safe, category: .projects,
                        group: (repo as NSString).lastPathComponent,
                        method: .command(executable: GitInspector.gitPath, arguments: ["-C", repo, "worktree", "prune"]),
                        ruleID: "git-worktree-prune", lastModified: nil, protectedReason: nil, regenerable: true)
                    if !items.contains(where: { $0.id == item.id }) { items.append(item) }
                    environments.append(ProjectEnvironment(
                        path: wt.path, name: (wt.path as NSString).lastPathComponent,
                        kind: isClaudeWorktree(path: wt.path, branch: wt.branch) ? .claudeWorktree : .worktree,
                        technologies: [], git: nil, mainRepository: repo, lastActivity: nil, artifactsSize: 0,
                        itemIDs: [item.id], isMissing: true))
                    continue
                }
                if var extra = analyse(projectAt: wt.path, home: home) {
                    extra.environment.mainRepository = repo
                    extra.environment.kind = isClaudeWorktree(path: wt.path, branch: wt.branch) ? .claudeWorktree : .worktree
                    items.append(contentsOf: extra.items)
                    environments.append(extra.environment)
                }
            }
        }

        // Élément « supprimer le worktree » pour chaque worktree.
        for index in environments.indices {
            let env = environments[index]
            guard env.kind == .worktree || env.kind == .claudeWorktree, !env.isMissing,
                  let repo = env.mainRepository else { continue }
            let item = worktreeItem(for: env, repository: repo)
            items.append(item)
            environments[index].itemIDs.insert(item.id, at: 0)
        }

        let families = groupIntoFamilies(environments)
        return ProjectScanResult(families: families, items: items)
    }

    // MARK: - Découverte

    static func discoverProjects(roots: [String], maxDepth: Int) -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        let fm = FileManager.default

        let ignored = AppSettings.ignoredFolders
        func visit(_ path: String, depth: Int) {
            if Task.isCancelled { return }
            if AppSettings.isIgnored([path], in: ignored) { return }
            guard let children = try? fm.contentsOfDirectory(atPath: path) else { return }
            let childSet = Set(children)
            let isProject = childSet.contains(".git") || children.contains { projectMarkers[$0] != nil }
                || children.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
            if isProject && depth > 0 {
                if seen.insert(path).inserted { found.append(path) }
                // Worktrees de Claude Code rangés dans le projet.
                let claudeWT = path + "/.claude/worktrees"
                if let wts = try? fm.contentsOfDirectory(atPath: claudeWT) {
                    for wt in wts where Paths.isDirectory(claudeWT + "/" + wt) {
                        let full = claudeWT + "/" + wt
                        if seen.insert(full).inserted { found.append(full) }
                    }
                }
                // Monorepo : on regarde les sous-dossiers directs qui sont aussi des projets git.
                for child in children where !child.hasPrefix(".") && !skippedDirectories.contains(child) {
                    let full = path + "/" + child
                    if Paths.isDirectory(full) && GitInspector.isRepositoryRoot(full), seen.insert(full).inserted {
                        found.append(full)
                    }
                }
                return
            }
            guard depth < maxDepth else { return }
            for child in children where !child.hasPrefix(".") && !skippedDirectories.contains(child) {
                let full = path + "/" + child
                if Paths.isSymlink(full) || !Paths.isDirectory(full) { continue }
                if child.hasSuffix(".app") || child.hasSuffix(".photoslibrary") || child.hasSuffix(".xcodeproj") { continue }
                visit(full, depth: depth + 1)
            }
        }

        for root in roots where Paths.isDirectory(root) && !Paths.isSymlink(root) {
            visit(root, depth: 0)
        }
        return found
    }

    // MARK: - Analyse d'un projet

    struct AnalysedProject: Sendable {
        var environment: ProjectEnvironment
        var items: [CleanupItem]
    }

    static func analyse(projectAt path: String, home: String) -> AnalysedProject? {
        guard Paths.isDirectory(path) else { return nil }
        let fm = FileManager.default
        let children = (try? fm.contentsOfDirectory(atPath: path)) ?? []
        var tech = Set<String>()
        for child in children {
            if let t = projectMarkers[child], t != "Claude" { tech.insert(t) }
            if child.hasSuffix(".xcodeproj") || child.hasSuffix(".xcworkspace") { tech.insert("Xcode") }
        }
        let isGit = children.contains(".git")
        let git = isGit ? GitInspector.status(of: path) : nil
        let name = (path as NSString).lastPathComponent
        let kind: ProjectEnvironment.Kind
        if path.contains("/.claude/worktrees/") {
            kind = .claudeWorktree
        } else if isGit && !Paths.isDirectory(path + "/.git") {
            kind = .worktree // .git est un fichier : c'est un worktree
        } else {
            kind = isGit ? .repository : .folder
        }

        let found = findArtifacts(in: path, maxDepth: 3)
        let guardrail = PathGuard(home: home)
        var dirMtime = Paths.modificationDate(path)
        if let commit = git?.lastCommitDate, commit > (dirMtime ?? .distantPast) { dirMtime = commit }
        let lastActivity = dirMtime
        let isRecent = lastActivity.map { Date().timeIntervalSince($0) < recentActivityDays * 86_400 } ?? false
        let dormantSince = lastActivity.flatMap { Date().timeIntervalSince($0) >= dormantDays * 86_400 ? $0 : nil }

        var items: [CleanupItem] = []
        for (artifactPath, spec) in found {
            if Task.isCancelled { break }
            let size = SizeCalculator.size(of: artifactPath)
            guard size.bytes >= 1_000_000 else { continue }
            let parent = (artifactPath as NSString).deletingLastPathComponent
            if spec.requiresGitIgnored {
                // Seulement dans un dépôt git, et seulement si git ignore ce dossier.
                guard isGit else { continue }
                let r = Shell.run(GitInspector.gitPath, ["-C", parent, "check-ignore", "-q", spec.name], timeout: 10)
                guard r.status == 0 else { continue }
            }
            let hasLock = spec.lockfiles.isEmpty || spec.lockfiles.contains { Paths.lexists(parent + "/" + $0) }
            var safety = spec.safety
            var detailParts = [spec.label]
            if !hasLock { safety = max(safety, .review); detailParts.append("aucun fichier de dépendances trouvé") }
            // Un dossier sans git sur un disque externe peut être une app ou un jeu : jamais présélectionné.
            if kind == .folder && Volumes.volumeName(for: path) != nil && safety == .safe {
                safety = .review
                detailParts.append("dossier sans git sur un disque externe")
            }
            if isRecent && safety == .safe {
                safety = .review
                detailParts.append("projet actif ces \(Int(recentActivityDays)) derniers jours")
            }
            if let dormantSince {
                detailParts.append("projet inactif depuis " + dormancy(since: dormantSince))
                // Sortie de compilation ignorée par git d'un projet qui dort : elle se recrée à la prochaine compilation.
                if spec.isBuildOutput && spec.requiresGitIgnored && safety == .review && hasLock
                    && !(kind == .folder && Volumes.volumeName(for: path) != nil) {
                    safety = .safe
                }
            }
            var protectedReason: String?
            if case let .refused(reason) = guardrail.check(artifactPath) { protectedReason = reason }
            let relative = artifactPath.hasPrefix(path + "/") ? String(artifactPath.dropFirst(path.count + 1)) : spec.name
            items.append(CleanupItem(
                id: "artifact|" + artifactPath, title: relative, detail: detailParts.joined(separator: " · "),
                path: artifactPath, size: size.bytes, safety: safety, category: .projects, group: name,
                method: .trash, ruleID: "artifact-" + spec.name, lastModified: Paths.modificationDate(artifactPath),
                protectedReason: protectedReason, regenerable: hasLock))
        }
        let env = ProjectEnvironment(
            path: path, name: name, kind: kind, technologies: tech.sorted(), git: git, mainRepository: nil,
            lastActivity: lastActivity, artifactsSize: items.reduce(0) { $0 + $1.size }, itemIDs: items.map(\.id))
        return AnalysedProject(environment: env, items: items)
    }

    static func findArtifacts(in root: String, maxDepth: Int) -> [(String, ArtifactSpec)] {
        let specs = Dictionary(artifacts.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [(String, ArtifactSpec)] = []
        let fm = FileManager.default
        func visit(_ dir: String, depth: Int) {
            guard let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
            let childSet = Set(children)
            for child in children {
                let full = dir + "/" + child
                guard !Paths.isSymlink(full), Paths.isDirectory(full) else { continue }
                if let spec = specs[child] {
                    let siblingsOK = (spec.requiredSiblings.isEmpty && spec.requiredSiblingSuffixes.isEmpty)
                        || spec.requiredSiblings.contains { childSet.contains($0) }
                        || children.contains { name in spec.requiredSiblingSuffixes.contains { name.hasSuffix($0) } }
                    let insideOK = spec.requiredInside.map { Paths.lexists(full + "/" + $0) } ?? true
                    if siblingsOK && insideOK {
                        result.append((full, spec))
                        continue
                    }
                }
                if child == ".git" || child == ".claude" || skippedDirectories.contains(child) { continue }
                if depth < maxDepth && !child.hasPrefix(".") {
                    // Ne pas descendre dans un autre dépôt git imbriqué (il sera analysé à part).
                    if depth > 0 || !GitInspector.isRepositoryRoot(full) { visit(full, depth: depth + 1) }
                }
            }
        }
        visit(root, depth: 0)
        return result
    }

    // MARK: - Worktrees

    static func isClaudeWorktree(path: String, branch: String?) -> Bool {
        path.contains("/.claude/worktrees/") || (branch?.hasPrefix("claude/") ?? false)
    }

    static func worktreeItem(for env: ProjectEnvironment, repository: String) -> CleanupItem {
        let size = SizeCalculator.size(of: env.path)
        var protectedReason: String?
        var safety: Safety = .review
        var detail = env.kind.label
        if let git = env.git {
            detail += " · " + git.summary
            if git.uncommittedCount > 0 {
                protectedReason = "\(git.uncommittedCount) modification(s) non commitée(s)"
            } else if let ahead = git.aheadCount, ahead > 0,
                      let branch = git.branch, !GitInspector.isMerged(branch: branch, in: repository) {
                protectedReason = "\(ahead) commit(s) ni poussé(s) ni fusionné(s)"
            } else if let branch = git.branch, GitInspector.isMerged(branch: branch, in: repository) {
                detail += " · branche fusionnée"
                if let last = env.lastActivity, Date().timeIntervalSince(last) > 3 * 86_400 { safety = .safe }
            }
        } else {
            protectedReason = "État git illisible"
        }
        return CleanupItem(
            id: "worktree|" + env.path, title: "Worktree " + env.name, detail: detail,
            path: env.path, size: size.bytes, safety: safety, category: .projects,
            group: (repository as NSString).lastPathComponent,
            method: .gitWorktreeRemove(repository: repository), ruleID: "git-worktree",
            lastModified: env.lastActivity, protectedReason: protectedReason, regenerable: false)
    }

    // MARK: - Familles

    /// Nom normalisé pour regrouper « monsite », « monsite-v2 », « monsite copie »…
    static func familyKey(for name: String) -> String {
        var key = name.lowercased()
        let patterns = [
            #"\s*\(\d+\)$"#, #"[\s_-]*(copy|copie|copie \d+|copy \d+)$"#, #"[\s_-]*(old|ancien|backup|bak|save|archive)$"#,
            #"[\s_-]*(v|version)\s?\d+(\.\d+)*$"#, #"[\s_-]*(new|nouveau|wip|test|tests|dev|draft|demo|preview|staging|final)$"#,
            #"[\s_-]+\d+$"#, #"\s\d+$"#,
        ]
        var changed = true
        while changed {
            changed = false
            for pattern in patterns {
                if let range = key.range(of: pattern, options: .regularExpression), range.lowerBound > key.startIndex {
                    key.removeSubrange(range)
                    changed = true
                }
            }
        }
        return key.trimmingCharacters(in: .whitespaces)
    }

    static func groupIntoFamilies(_ environments: [ProjectEnvironment]) -> [ProjectFamily] {
        var byKey: [String: [ProjectEnvironment]] = [:]
        var mainOf: [String: String] = [:]
        for env in environments where env.kind == .repository {
            mainOf[env.path] = familyKey(for: env.name)
        }
        for env in environments {
            let key: String
            if let repo = env.mainRepository, let repoKey = mainOf[repo] {
                key = repoKey
            } else {
                key = familyKey(for: env.name)
            }
            byKey[key, default: []].append(env)
        }
        return byKey.map { key, envs in
            let sorted = envs.sorted { lhs, rhs in
                if lhs.kind == .repository && rhs.kind != .repository { return true }
                if rhs.kind == .repository && lhs.kind != .repository { return false }
                return (lhs.lastActivity ?? .distantPast) > (rhs.lastActivity ?? .distantPast)
            }
            let displayName = sorted.first(where: { $0.kind == .repository })?.name ?? sorted.first?.name ?? key
            return ProjectFamily(id: key, name: displayName, environments: sorted)
        }
        .sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
    }
}
