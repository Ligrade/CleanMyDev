import AppKit
import Foundation

enum RunningApps {
    static func bundleIDs() -> [String] {
        NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
    }

    static func names(for bundleIDs: [String]) -> [String] {
        let wanted = Set(bundleIDs.map { $0.lowercased() })
        return NSWorkspace.shared.runningApplications
            .filter { app in app.bundleIdentifier.map { wanted.contains($0.lowercased()) } ?? false }
            .compactMap(\.localizedName)
    }
}

/// Exécute le nettoyage. Chaque élément est revérifié juste avant l'action.
enum Cleaner {
    typealias Trasher = @Sendable (URL) throws -> URL?

    static let systemTrash: Trasher = { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }

    /// Suppression immédiate, sans passer par la Corbeille.
    static let permanentDelete: Trasher = { url in
        try FileManager.default.removeItem(at: url)
        return nil
    }

    /// Supprime avec le mot de passe administrateur (fenêtre de macOS). Renvoie un motif d'échec, ou nil.
    /// Le chemin est passé en argument, jamais collé dans le script : pas d'injection possible.
    static func removeAsAdmin(_ path: String) -> String? {
        let r = Shell.run("/usr/bin/osascript", [
            "-e", "on run argv",
            "-e", "do shell script \"/bin/rm -rf \" & quoted form of (item 1 of argv) with administrator privileges",
            "-e", "end run", path,
        ], timeout: 300)
        if r.succeeded && !Paths.lexists(path) { return nil }
        if r.stderr.contains("-128") { return "Suppression annulée." }
        if r.stderr.localizedCaseInsensitiveContains("not permitted") || Paths.lexists(path) {
            return "macOS bloque la suppression : autorisez CleanMyDev dans Réglages Système › Confidentialité et sécurité › Gestion des apps."
        }
        return r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func clean(_ items: [CleanupItem], home: String = Paths.home,
                      runningBundleIDs: [String] = RunningApps.bundleIDs(),
                      trash: Trasher = systemTrash,
                      allowedAppBundles: [String] = [],
                      progress: (@Sendable (String) -> Void)? = nil) -> CleanupOutcome {
        var outcome = CleanupOutcome()
        let guardrail = PathGuard(home: home, allowedAppBundles: allowedAppBundles)
        let running = Set(runningBundleIDs.map { $0.lowercased() })

        // Les worktrees d'abord : leurs artefacts disparaissent avec eux.
        let ordered = items.sorted { lhs, rhs in
            let l = { if case .gitWorktreeRemove = lhs.method { return 0 } else { return 1 } }()
            let r = { if case .gitWorktreeRemove = rhs.method { return 0 } else { return 1 } }()
            return l < r
        }

        for item in ordered {
            progress?(item.title)
            func fail(_ reason: String) {
                outcome.failures.append((item, reason))
                outcome.entries.append(entry(for: item, succeeded: false, message: reason))
            }
            if let reason = item.protectedReason { fail("Protégé : " + reason); continue }
            let blocking = item.owningBundleIDs.filter { owner in
                let o = owner.lowercased()
                return running.contains { $0 == o || o.hasPrefix($0 + ".") }
            }
            if !blocking.isEmpty {
                let names = RunningApps.names(for: blocking)
                fail("Fermez d'abord " + (names.isEmpty ? blocking.joined(separator: ", ") : names.joined(separator: ", ")))
                continue
            }

            switch item.method {
            case .displayOnly:
                fail("Élément affiché pour information uniquement.")

            case .trash:
                let paths = item.allPaths
                guard !paths.isEmpty else { fail("Chemin manquant."); continue }
                if let refused = paths.lazy.compactMap({ p -> String? in
                    if case let .refused(reason) = guardrail.check(p) { return reason } else { return nil }
                }).first {
                    fail("Refusé : " + refused)
                    continue
                }
                var errors: [String] = []
                var entries: [HistoryEntry] = []
                for path in paths {
                    // Déjà parti (ex. supprimé avec son worktree) : rien à faire.
                    guard Paths.lexists(path) else { continue }
                    do {
                        let resulting = try trash(URL(fileURLWithPath: path))
                        var e = entry(for: item, succeeded: true, message: nil)
                        e.originalPath = path
                        e.trashedPath = resulting?.path
                        if resulting == nil { e.method = "Suppression définitive" }
                        if paths.count > 1 {
                            e.title = item.title + " · " + (path as NSString).lastPathComponent
                            e.size = 0
                        }
                        entries.append(e)
                    } catch {
                        errors.append((path as NSString).lastPathComponent + " : " + describe(error))
                    }
                }
                if paths.count > 1, var first = entries.first {
                    first.size = item.size
                    entries[0] = first
                }
                outcome.entries.append(contentsOf: entries)
                if errors.isEmpty {
                    outcome.freed += item.size
                    outcome.succeeded.append(item)
                } else {
                    fail(errors.joined(separator: "\n"))
                }

            case let .gitWorktreeRemove(repository):
                guard let path = item.path else { fail("Chemin manquant."); continue }
                if case let .refused(reason) = guardrail.check(path) { fail("Refusé : " + reason); continue }
                // Revérification juste avant : aucune modification non commitée.
                if let status = GitInspector.status(of: path), status.uncommittedCount > 0 {
                    fail("Le worktree contient des modifications non commitées.")
                    continue
                }
                // Sans --force : git refuse lui-même un worktree modifié ou verrouillé.
                let r = Shell.run(GitInspector.gitPath, ["-C", repository, "worktree", "remove", path], timeout: 120)
                if r.succeeded {
                    _ = Shell.run(GitInspector.gitPath, ["-C", repository, "worktree", "prune"], timeout: 30)
                    outcome.freed += item.size
                    outcome.succeeded.append(item)
                    outcome.entries.append(entry(for: item, succeeded: true, message: "La branche reste dans le dépôt."))
                } else {
                    fail(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
                }

            case let .command(executable, arguments):
                let r = Shell.run(executable, arguments, timeout: 300)
                if r.succeeded {
                    outcome.freed += item.size
                    outcome.succeeded.append(item)
                    outcome.entries.append(entry(for: item, succeeded: true, message: nil))
                } else {
                    let message = (r.stderr.isEmpty ? r.stdout : r.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
                    fail(message.isEmpty ? "La commande a échoué (code \(r.status))." : message)
                }
            }
        }
        return outcome
    }

    static func entry(for item: CleanupItem, succeeded: Bool, message: String?) -> HistoryEntry {
        HistoryEntry(id: UUID(), date: Date(), title: item.title, originalPath: item.path, trashedPath: nil,
                     size: item.size, method: item.method.label, succeeded: succeeded, message: message)
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && (ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError) {
            return "Permission refusée (accordez l'Accès complet au disque)."
        }
        return ns.localizedDescription
    }

    /// Remet un élément de la Corbeille à son emplacement d'origine.
    static func restore(_ entry: HistoryEntry) -> String? {
        guard let trashed = entry.trashedPath, let original = entry.originalPath else { return "Rien à restaurer." }
        guard Paths.lexists(trashed) else { return "L'élément n'est plus dans la Corbeille." }
        guard !Paths.lexists(original) else { return "Un élément existe déjà à l'emplacement d'origine." }
        do {
            try FileManager.default.createDirectory(atPath: (original as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            try FileManager.default.moveItem(atPath: trashed, toPath: original)
            return nil
        } catch {
            return describe(error)
        }
    }
}

/// Historique persistant des nettoyages (~/Library/Application Support/CleanMyDev/history.json).
enum HistoryStore {
    static var fileURL: URL {
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/CleanMyDev")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(Paths.isOverridden ? "history-test.json" : "history.json")
    }

    static func load() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [HistoryEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(Array(entries.prefix(2000))) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
