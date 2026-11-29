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

    static func isRepositoryRoot(_ path: String) -> Bool {
        Paths.lexists(path + "/.git")
    }

    static func status(of path: String) -> GitStatus? {
        let out = Shell.run(gitPath, ["-C", path, "status", "--porcelain=v1", "--branch", "--untracked-files=normal"], timeout: 20)
        guard out.succeeded else { return nil }
        var branch: String?
        var ahead: Int?
        var hasUpstream = false
        var count = 0
        for line in out.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("## ") {
                let header = String(line.dropFirst(3))
                // Formats : "main...origin/main [ahead 2]", "main", "No commits yet on main", "HEAD (no branch)"
                let namePart = header.components(separatedBy: " [").first ?? header
                if let range = namePart.range(of: "...") {
                    branch = String(namePart[..<range.lowerBound])
                    hasUpstream = true
                } else {
                    branch = namePart.replacingOccurrences(of: "No commits yet on ", with: "")
                }
                if let r = header.range(of: #"ahead (\d+)"#, options: .regularExpression) {
                    ahead = Int(header[r].split(separator: " ").last ?? "0")
                } else if hasUpstream {
                    ahead = 0
                }
            } else {
                count += 1
            }
        }
        let remotes = Shell.run(gitPath, ["-C", path, "remote"], timeout: 10)
        let hasRemote = remotes.succeeded && !remotes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // Sans branche suivie, on compte les commits absents de tous les remotes.
        if !hasUpstream {
            if hasRemote {
                let r = Shell.run(gitPath, ["-C", path, "rev-list", "--count", "HEAD", "--not", "--remotes"], timeout: 10)
                ahead = r.succeeded ? Int(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            } else {
                ahead = nil
            }
        }

        let log = Shell.run(gitPath, ["-C", path, "log", "-1", "--format=%ct%x09%s"], timeout: 10)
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

    static func worktrees(of path: String) -> [GitWorktree] {
        let out = Shell.run(gitPath, ["-C", path, "worktree", "list", "--porcelain"], timeout: 15)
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

    /// La branche est-elle déjà fusionnée dans la branche principale du dépôt ?
    static func isMerged(branch: String, in repository: String) -> Bool {
        for base in ["main", "master"] {
            let exists = Shell.run(gitPath, ["-C", repository, "rev-parse", "--verify", "--quiet", base], timeout: 10)
            guard exists.succeeded else { continue }
            let r = Shell.run(gitPath, ["-C", repository, "merge-base", "--is-ancestor", branch, base], timeout: 10)
            return r.status == 0
        }
        return false
    }
}
