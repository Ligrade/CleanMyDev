import Foundation

/// Lecture seule de l'état d'un dépôt git.
struct GitStatus: Sendable, Hashable, Codable {
    var branch: String?
    var uncommittedCount: Int
    var aheadCount: Int?      // nil = pas de branche distante suivie
    var hasRemote: Bool
    var lastCommitDate: Date?
    var lastCommitSubject: String?

    /// Un dépôt est « à protéger » s'il a du travail non sauvegardé ailleurs.
    var hasUnsavedWork: Bool {
        uncommittedCount > 0 || (aheadCount ?? 0) > 0
    }

    var summary: String {
        var parts: [String] = []
        if let branch { parts.append(branch) }
        if uncommittedCount > 0 { parts.append("\(uncommittedCount) modif. non commitée(s)") }
        if let ahead = aheadCount, ahead > 0 { parts.append("\(ahead) commit(s) non poussé(s)") }
        if !hasRemote { parts.append("sans dépôt distant") }
        return parts.joined(separator: " · ")
    }
}

struct GitWorktree: Sendable, Hashable {
    var path: String
    var branch: String?
    var head: String?
    var isMain: Bool
    var isPrunable: Bool
    var isLocked: Bool
}

enum GitInspector {
    static var gitPath: String { Shell.which("git") ?? "/usr/bin/git" }

    /// Options de chaque appel : la configuration d'un dépôt cloné ne doit lancer aucune commande
    /// (fsmonitor, hooks, vérification de signature, maintenance automatique, pager).
    static let safeOptions = ["--no-pager", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                              "-c", "log.showSignature=false", "-c", "gc.auto=0", "-c", "maintenance.auto=false",
                              "-c", "core.untrackedCache=false", "-c", "submodule.recurse=false"]

    /// git dans `directory`, avec les options sûres. `filters` : neutralise aussi les filtres du dépôt
    /// (clean, smudge, process), que `status` et `worktree remove` lanceraient sur les fichiers modifiés.
    /// Si la liste des filtres ne peut pas être lue, git n'est pas lancé (échec).
    /// `filterSources` : autres dossiers dont les filtres comptent aussi (ex. le worktree, qui peut avoir sa propre configuration).
    static func run(_ arguments: [String], in directory: String, filters: Bool = false, filterSources: [String] = [],
                    timeout: TimeInterval = 30) -> Shell.Output {
        var environment: [String: String] = [:]
        if filters {
            var overrides: [(key: String, value: String)] = []
            for source in [directory] + filterSources {
                guard let found = filterOverrides(in: source) else { return Shell.Output(status: -1, stdout: "", stderr: "Configuration git illisible.") }
                overrides += found.filter { new in !overrides.contains { $0.key == new.key } }
            }
            // Passés par l'environnement : clé et valeur exactes, quel que soit le nom du filtre. Hérités par les git enfants.
            environment["GIT_CONFIG_COUNT"] = String(overrides.count)
            for (i, override) in overrides.enumerated() {
                environment["GIT_CONFIG_KEY_\(i)"] = override.key
                environment["GIT_CONFIG_VALUE_\(i)"] = override.value
            }
        }
        return Shell.run(gitPath, safeOptions + ["-C", directory] + arguments, environment: environment, timeout: timeout)
    }

    /// Clés `filter.<nom>.*` déclarées par le dépôt lui-même (portées local et worktree) remplacées par des valeurs
    /// vides (aucune commande), ou nil si illisibles. Les filtres de l'utilisateur (global, système, ex. git-lfs) restent.
    static func filterOverrides(in directory: String) -> [(key: String, value: String)]? {
        let r = Shell.run(gitPath, safeOptions + ["-C", directory, "config", "-z", "--show-scope", "--name-only", "--get-regexp", #"^filter\."#],
                          timeout: 10)
        // Code 1 : aucun filtre.
        guard r.succeeded || (r.status == 1 && !r.timedOut) else { return nil }
        // Sortie : portée NUL clé NUL, par paires.
        let fields = r.stdout.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var names = Set<String>()
        var i = 0
        while i + 1 < fields.count {
            let (scope, key) = (fields[i], fields[i + 1])
            i += 2
            guard scope == "local" || scope == "worktree" else { continue }
            // filter.<nom>.<variable> : le nom peut contenir des points.
            guard key.hasPrefix("filter."), let last = key.lastIndex(of: "."), last > key.index(key.startIndex, offsetBy: 6) else { continue }
            names.insert(String(key[key.index(key.startIndex, offsetBy: 7)..<last]))
        }
        return names.sorted().flatMap { name in
            ["clean", "smudge", "process"].map { (key: "filter." + name + "." + $0, value: "") } + [(key: "filter." + name + ".required", value: "false")]
        }
    }

    static func isRepositoryRoot(_ path: String) -> Bool {
        Paths.lexists(path + "/.git")
    }

    /// Ligne `## …` de `git status --porcelain --branch`. Formats : « main...origin/main [ahead 2] », « main »,
    /// « No commits yet on main », « HEAD (no branch) ». Une branche distante supprimée (« [gone] ») n'est pas
    /// une branche suivie : ses commits ne sont plus nulle part ailleurs, ils comptent comme non poussés.
    static func parseBranchHeader(_ header: String) -> (branch: String, hasUpstream: Bool, ahead: Int?) {
        let namePart = header.components(separatedBy: " [").first ?? header
        var branch = namePart.replacingOccurrences(of: "No commits yet on ", with: "")
        var hasUpstream = false
        if let range = namePart.range(of: "...") {
            branch = String(namePart[..<range.lowerBound])
            hasUpstream = !header.contains("[gone]")
        }
        var ahead: Int?
        if let r = header.range(of: #"ahead (\d+)"#, options: .regularExpression) {
            ahead = Int(header[r].split(separator: " ").last ?? "0")
        } else if hasUpstream {
            ahead = 0
        }
        return (branch, hasUpstream, ahead)
    }

    static func status(of path: String) -> GitStatus? {
        let out = run(["status", "--porcelain=v1", "--branch", "--untracked-files=normal", "--ignore-submodules=dirty"], in: path, filters: true, timeout: 20)
        guard out.succeeded else { return nil }
        var branch: String?
        var ahead: Int?
        var hasUpstream = false
        var count = 0
        for line in out.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("## ") {
                let parsed = parseBranchHeader(String(line.dropFirst(3)))
                branch = parsed.branch
                hasUpstream = parsed.hasUpstream
                ahead = parsed.ahead
            } else {
                count += 1
            }
        }
        // Sous-modules : leur travail non commité est relu dans chacun, avec les mêmes options sûres et leurs propres
        // filtres neutralisés (git ne lance pas lui-même de status dans un sous-module : --ignore-submodules=dirty).
        count += submoduleChanges(in: path, depth: 0)
        let remotes = run(["remote"], in: path, timeout: 10)
        let hasRemote = remotes.succeeded && !remotes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // Sans branche suivie, on compte les commits absents de tous les remotes.
        if !hasUpstream {
            if hasRemote {
                let r = run(["rev-list", "--count", "HEAD", "--not", "--remotes"], in: path, timeout: 10)
                ahead = r.succeeded ? Int(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            } else {
                ahead = nil
            }
        }

        let log = run(["log", "-1", "--no-show-signature", "--format=%ct%x09%s"], in: path, timeout: 10)
        var date: Date?
        var subject: String?
        if log.succeeded {
            let parts = log.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t", maxSplits: 1)
            if let ts = parts.first.flatMap({ TimeInterval($0) }) { date = Date(timeIntervalSince1970: ts) }
            if parts.count > 1 { subject = String(parts[1]) }
        }
        return GitStatus(branch: branch, uncommittedCount: count, aheadCount: ahead, hasRemote: hasRemote,
                         lastCommitDate: date, lastCommitSubject: subject)
    }

    /// Fichiers modifiés ou non suivis dans les sous-modules extraits de `path` (sur 3 niveaux au plus).
    /// Un sous-module illisible compte pour un changement : mieux vaut le signaler que le taire.
    static func submoduleChanges(in path: String, depth: Int) -> Int {
        let r = run(["ls-files", "-z", "--stage"], in: path, timeout: 20)
        guard r.succeeded else { return 1 }
        var count = 0
        for entry in r.stdout.split(separator: "\0") where entry.hasPrefix("160000 ") {
            guard let tab = entry.firstIndex(of: "\t") else { continue }
            let sub = path + "/" + entry[entry.index(after: tab)...]
            // Non extrait : rien sur le disque.
            guard Paths.lexists(sub + "/.git") else { continue }
            // Au-delà de 3 niveaux, on ne vérifie plus : signalé plutôt que tu.
            guard depth < 3 else { count += 1; continue }
            let out = run(["status", "--porcelain=v1", "-z", "--untracked-files=normal", "--ignore-submodules=dirty"],
                          in: sub, filters: true, timeout: 20)
            guard out.succeeded else { count += 1; continue }
            count += out.stdout.split(separator: "\0").filter { !$0.isEmpty }.count + submoduleChanges(in: sub, depth: depth + 1)
        }
        return count
    }

    static func worktrees(of path: String) -> [GitWorktree] {
        let out = run(["worktree", "list", "--porcelain"], in: path, timeout: 15)
        guard out.succeeded else { return [] }
        return parseWorktrees(out.stdout)
    }

    static func parseWorktrees(_ text: String) -> [GitWorktree] {
        var result: [GitWorktree] = []
        var current: GitWorktree?
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.isEmpty {
                if let c = current { result.append(c) }
                current = nil
                continue
            }
            if line.hasPrefix("worktree ") {
                if let c = current { result.append(c) }
                current = GitWorktree(path: String(line.dropFirst(9)), branch: nil, head: nil,
                                      isMain: result.isEmpty, isPrunable: false, isLocked: false)
            } else if line.hasPrefix("branch ") {
                current?.branch = String(line.dropFirst(7)).replacingOccurrences(of: "refs/heads/", with: "")
            } else if line.hasPrefix("HEAD ") {
                current?.head = String(line.dropFirst(5))
            } else if line.hasPrefix("prunable") {
                current?.isPrunable = true
            } else if line.hasPrefix("locked") {
                current?.isLocked = true
            }
        }
        if let c = current { result.append(c) }
        return result
    }

    /// Fichiers et dossiers ignorés par git (chemins relatifs ; un dossier ignoré en entier compte pour un). Nil si illisible.
    static func ignoredEntries(in path: String) -> [String]? {
        let r = run(["status", "--porcelain=v1", "-z", "--ignored=matching", "--untracked-files=all", "--ignore-submodules=dirty"],
                    in: path, filters: true, timeout: 20)
        guard r.succeeded else { return nil }
        return r.stdout.split(separator: "\0").filter { $0.hasPrefix("!! ") }.map { entry in
            let relative = entry.dropFirst(3)
            return String(relative.hasSuffix("/") ? relative.dropLast() : relative)
        }
    }

    /// HEAD détaché sur des commits qu'aucune branche, étiquette ni branche distante ne contient :
    /// supprimer le worktree les rendrait introuvables. Illisible : protégé par prudence.
    static func hasOrphanHead(_ path: String) -> Bool {
        let symbolic = run(["symbolic-ref", "-q", "HEAD"], in: path, timeout: 10)
        if symbolic.succeeded { return false }
        guard symbolic.status == 1, !symbolic.timedOut else { return true }
        let r = run(["for-each-ref", "--count=1", "--contains", "HEAD", "--format=%(refname)",
                     "refs/heads", "refs/tags", "refs/remotes"], in: path, timeout: 20)
        return !r.succeeded || r.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static let orphanHeadReason = "Commits sur aucune branche : créez-en une avant de supprimer"

    /// La branche est-elle déjà fusionnée dans la branche principale du dépôt ?
    static func isMerged(branch: String, in repository: String) -> Bool {
        for base in ["main", "master"] {
            let exists = run(["rev-parse", "--verify", "--quiet", base], in: repository, timeout: 10)
            guard exists.succeeded else { continue }
            let r = run(["merge-base", "--is-ancestor", branch, base], in: repository, timeout: 10)
            return r.status == 0
        }
        return false
    }
}
