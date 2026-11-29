import Foundation

/// Traces de Claude Code : transcripts de projets disparus et anciennes versions du binaire.
/// Le dossier `memory/` d'un projet n'est jamais proposé.
enum ClaudeScanner {
    /// Lit les `cwd` distincts d'un dossier de transcripts (le nom du dossier n'est pas décodable).
    static func workingDirectories(in projectDir: String, maxFiles: Int = 20) -> Set<String> {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: projectDir) else { return [] }
        var cwds = Set<String>()
        for file in files.filter({ $0.hasSuffix(".jsonl") }).prefix(maxFiles) {
            guard let handle = FileHandle(forReadingAtPath: projectDir + "/" + file) else { continue }
            let data = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
            try? handle.close()
            for line in data.split(separator: UInt8(ascii: "\n")).prefix(400) {
                guard line.count < 200_000,
                      let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let cwd = obj["cwd"] as? String else { continue }
                cwds.insert(cwd.precomposedStringWithCanonicalMapping)
            }
        }
        return cwds
    }

    enum Location: Equatable { case exists, missing, unmountedVolume }

    static func locate(_ path: String) -> Location {
        if Paths.lexists(path) || Paths.lexists(path.decomposedStringWithCanonicalMapping) { return .exists }
        if path.hasPrefix("/Volumes/") {
            let volume = "/Volumes/" + (path.dropFirst(9).split(separator: "/").first.map(String.init) ?? "")
            if !Paths.lexists(volume) { return .unmountedVolume }
        }
        return .missing
    }

    static func scan(home: String = Paths.home) -> [CleanupItem] {
        var items: [CleanupItem] = []
        let fm = FileManager.default
        let projectsDir = home + "/.claude/projects"
        let guardrail = PathGuard(home: home)

        for dir in (try? fm.contentsOfDirectory(atPath: projectsDir)) ?? [] {
            let full = projectsDir + "/" + dir
            guard Paths.isDirectory(full), !Paths.isSymlink(full) else { continue }
            let cwds = workingDirectories(in: full)
            guard !cwds.isEmpty else { continue }
            let locations = cwds.map(locate)
            // Un seul emplacement encore présent (ou sur un disque débranché) suffit à garder le dossier.
            guard !locations.contains(.exists), !locations.contains(.unmountedVolume) else { continue }

            let children = ((try? fm.contentsOfDirectory(atPath: full)) ?? []).filter { $0 != "memory" && $0 != ".DS_Store" }
            let paths = children.map { full + "/" + $0 }.filter { guardrail.check($0).isAllowed }
            guard !paths.isEmpty else { continue }
            let size = paths.reduce(Int64(0)) { $0 + SizeCalculator.size(of: $1).bytes }
            guard size > 0 else { continue }
            let hasMemory = Paths.lexists(full + "/memory")
            let cwd = cwds.sorted().first ?? dir
            let sessions = children.filter { $0.hasSuffix(".jsonl") }.count
            var detail = "\(sessions) session(s) · dossier disparu : " + Paths.abbreviate(cwd, home: home)
            if hasMemory { detail += " · la mémoire du projet est conservée" }
            items.append(CleanupItem(
                id: "claude-orphan|" + full, title: (cwd as NSString).lastPathComponent,
                detail: detail, path: paths.first, size: size, safety: .review, category: .aiTools,
                group: "Transcripts de projets disparus", method: .trash, ruleID: "claude-orphan-transcripts",
                lastModified: Paths.modificationDate(full), protectedReason: nil, regenerable: false,
                additionalPaths: Array(paths.dropFirst())))
        }

        // Anciennes versions du binaire Claude Code (on garde la plus récente).
        let versionDirs: [(String, String, [String])] = [
            (home + "/.local/share/claude/versions", "Claude Code (CLI)", []),
            (home + "/Library/Application Support/Claude/claude-code", "Claude Code (app Claude)", RuleCatalog.claudeDesktop),
            (home + "/Library/Application Support/Claude/claude-code-vm", "Claude Code (VM)", RuleCatalog.claudeDesktop),
        ]
        for (dir, label, owners) in versionDirs {
            let entries = ((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
                .filter { !$0.hasPrefix(".") }
                .map { dir + "/" + $0 }
                .filter { !Paths.isSymlink($0) }
                .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            guard entries.count > 1 else { continue }
            // La version vers laquelle pointe ~/.local/bin/claude est toujours gardée.
            let active = (home + "/.local/bin/claude" as NSString).resolvingSymlinksInPath
            for old in entries.dropFirst() where !active.hasPrefix(old) {
                let size = SizeCalculator.size(of: old).bytes
                guard size > 1_000_000 else { continue }
                items.append(CleanupItem(
                    id: "claude-version|" + old, title: label + " " + (old as NSString).lastPathComponent,
                    detail: "Ancienne version ; la plus récente est conservée.", path: old, size: size,
                    safety: .safe, category: .aiTools, group: "Claude Code", method: .trash,
                    ruleID: "claude-old-version", lastModified: Paths.modificationDate(old),
                    protectedReason: guardrail.check(old).isAllowed ? nil : "Chemin protégé",
                    owningBundleIDs: owners, regenerable: true))
            }
        }
        return items
    }
}
