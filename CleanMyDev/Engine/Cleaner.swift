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
    /// Avec `expected` (dossier ou lien), l'inode est revérifié par root après la saisie du mot de passe.
    /// Script de `removeAsAdmin`, ligne par ligne (vérifié par `osacompile` dans les tests, sans l'exécuter).
    static let adminScript = [
        "on run argv",
        "set p to quoted form of (item 1 of argv)",
        "set i to item 2 of argv",
        "if i is \"\" then",
        "do shell script \"/bin/rm -rf \" & p with administrator privileges",
        "else",
        #"do shell script "[ \"$(/usr/bin/stat -f %i " & p & ")\" = " & quoted form of i & " ] && /bin/rm -rf " & p with administrator privileges"#,
        "end if",
        "end run",
    ]

    static func removeAsAdmin(_ path: String, expected: FileIdentity? = nil) -> String? {
        let inode = expected.flatMap { $0.type == UInt16(S_IFREG) ? nil : String($0.inode) } ?? ""
        let r = Shell.run("/usr/bin/osascript", adminScript.flatMap { ["-e", $0] } + [path, inode], timeout: 300)
        // Le chemin a disparu : c'est le résultat voulu, quel que soit le code de retour.
        if !Paths.lexists(path) { return nil }
        if r.timedOut { return "Délai dépassé : la suppression avec le mot de passe administrateur n'a pas abouti en 5 minutes." }
        if r.stderr.contains("-128") { return "Suppression annulée." }
        if let expected, let current = FileIdentity.of(path), !expected.isSameItem(as: current) {
            return changedMessage(path)
        }
        return adminFailure(r.stderr)
    }

    /// Message d'un échec : « macOS bloque » seulement si c'est le cas, sinon la vraie erreur.
    static func adminFailure(_ stderr: String) -> String {
        if stderr.localizedCaseInsensitiveContains("not permitted") {
            return "macOS bloque la suppression : autorisez CleanMyDev dans Réglages Système › Confidentialité et sécurité › Gestion des apps."
        }
        let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "La suppression avec le mot de passe administrateur n'a pas abouti." : message
    }

    /// Suppression de plusieurs dossiers avec un seul mot de passe (chemins passés en arguments, jamais collés dans le script).
    static let adminDeleteScript = [
        "on run argv",
        "set c to \"/bin/rm -rf\"",
        "repeat with p in argv",
        "set c to c & \" \" & quoted form of (contents of p)",
        "end repeat",
        "do shell script c with administrator privileges",
        "end run",
    ]

    static func deleteAsAdmin(_ paths: [String]) -> String? {
        guard !paths.isEmpty else { return nil }
        let r = Shell.run("/usr/bin/osascript", adminDeleteScript.flatMap { ["-e", $0] } + paths, timeout: 300)
        if !paths.contains(where: Paths.lexists) { return nil }
        if r.timedOut { return "Délai dépassé : la suppression avec le mot de passe administrateur n'a pas abouti en 5 minutes." }
        if r.stderr.contains("-128") { return "Suppression annulée." }
        let message = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "Une partie des dossiers n'a pas pu être supprimée." : message
    }

    static func clean(_ items: [CleanupItem], home: String = Paths.home,
                      runningBundleIDs: [String] = RunningApps.bundleIDs(),
                      trash: Trasher = systemTrash,
                      allowedAppBundles: [String] = [],
                      kept: [String] = [],
                      ignored: [String] = AppSettings.ignoredFolders,
                      shared: SharedFolder = .standard,
                      system: SystemLibrary = .standard,
                      adminDelete: @Sendable ([String]) -> String? = { deleteAsAdmin($0) },
                      progress: (@Sendable (String) -> Void)? = nil) -> CleanupOutcome {
        var outcome = CleanupOutcome()
        let guardrail = PathGuard(home: home, allowedAppBundles: allowedAppBundles)
        let sharedGuardrail = PathGuard(home: home, shared: shared)
        let running = Set(runningBundleIDs.map { $0.lowercased() })

        // Suppressions administrateur, réunies à la fin pour ne demander le mot de passe qu'une fois.
        var adminItems: [(item: CleanupItem, paths: [String])] = []
        var systemLeftovers: Set<String>?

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
            if let reason = KeepStore.reason(for: item.allPaths, kept: kept, ignored: ignored) { fail("Protégé : " + reason); continue }
            // Le chemin a été remplacé depuis l'analyse (autre dossier au même endroit) : on n'y touche pas.
            if let changed = changedSinceScan(item) {
                fail(changedMessage(changed))
                continue
            }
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
                    let verdict = (item.ruleID == OrphanScanner.sharedRuleID ? sharedGuardrail : guardrail).check(p)
                    if case let .refused(reason) = verdict { return reason } else { return nil }
                }).first {
                    fail("Refusé : " + refused)
                    continue
                }
                // Artefact de projet : fichiers suivis par git et clés revérifiés juste avant (ils ont pu apparaître).
                if item.ruleID.hasPrefix("artifact-"), let path = item.path, Paths.lexists(path),
                   let reason = ProjectScanner.artifactCheck(path).reason {
                    fail("Protégé : " + reason)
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
                        e.setTrashed(resulting?.path)
                        if resulting == nil { e.method = "Suppression définitive" }
                        if paths.count > 1 {
                            e.title = item.title + " · " + (path as NSString).lastPathComponent
                            e.size = 0
                        }
                        entries.append(e)
                    } catch {
                        if isPermissionError(error) { outcome.permissionDeniedIDs.insert(item.id) }
                        errors.append((path as NSString).lastPathComponent + " : " + describe(error))
                    }
                }
                if paths.count > 1, var first = entries.first {
                    first.size = item.size
                    entries[0] = first
                }
                outcome.entries.append(contentsOf: entries)
                if errors.isEmpty {
                    // Déjà disparu en entier : rien n'a été libéré ici.
                    if !entries.isEmpty { outcome.freed += item.size }
                    outcome.succeeded.append(item)
                } else {
                    fail(errors.joined(separator: "\n"))
                }

            case let .gitWorktreeRemove(repository):
                guard let path = item.path else { fail("Chemin manquant."); continue }
                if case let .refused(reason) = guardrail.check(path) { fail("Refusé : " + reason); continue }
                // Revérification juste avant : aucune modification non commitée.
                // État illisible : on ne supprime pas à l'aveugle.
                guard let status = GitInspector.status(of: path) else { fail("État git illisible."); continue }
                if status.uncommittedCount > 0 {
                    fail("Le worktree contient des modifications non commitées.")
                    continue
                }
                if GitInspector.hasOrphanHead(path) { fail("Protégé : " + GitInspector.orphanHeadReason); continue }
                // git efface définitivement les fichiers ignorés du worktree : une clé ou un .env non suivi serait perdu.
                if let reason = ProjectScanner.worktreeKeyCheck(path, repository: repository).reason {
                    fail("Protégé : " + reason)
                    continue
                }
                // Bases locales et autres données ignorées : seulement si l'analyse les a signalées à l'utilisateur.
                if let note = ProjectScanner.worktreeDataNote(path, repository: repository), !item.detail.contains(note) {
                    fail("Non signalé à l'analyse. " + note + ". Relancez l'analyse.")
                    continue
                }
                // Sans --force : git refuse lui-même un worktree modifié ou verrouillé.
                let r = GitInspector.run(["worktree", "remove", path], in: repository, filters: true, filterSources: [path], timeout: 120)
                if r.succeeded {
                    _ = GitInspector.run(["worktree", "prune"], in: repository, timeout: 30)
                    outcome.freed += item.size
                    outcome.succeeded.append(item)
                    outcome.entries.append(entry(for: item, succeeded: true, message: "La branche reste dans le dépôt."))
                } else {
                    fail(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
                }

            case .adminDelete:
                let paths = item.allPaths.filter(Paths.lexists)
                // Droits root : rien d'autre que les dossiers mis de côté par macOS, et les restes de /Library que
                // la recherche, refaite maintenant, trouve encore (une app a pu être installée depuis l'analyse).
                if !paths.allSatisfy(shared.isRelocated) {
                    let found = systemLeftovers ?? Set(system.leftovers().flatMap(\.allPaths))
                    systemLeftovers = found
                    guard paths.allSatisfy(found.contains) else {
                        fail("Refusé : ce n'est plus un reste d'app reconnu. Relancez l'analyse.")
                        continue
                    }
                }
                adminItems.append((item, paths))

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
        if !adminItems.isEmpty {
            let reason = adminDelete(adminItems.flatMap(\.paths))
            for (item, paths) in adminItems {
                if paths.contains(where: Paths.lexists) {
                    let message = reason ?? "Une partie des fichiers n'a pas pu être supprimée."
                    outcome.failures.append((item, message))
                    outcome.entries.append(entry(for: item, succeeded: false, message: message))
                } else {
                    if !paths.isEmpty { outcome.freed += item.size }
                    outcome.succeeded.append(item)
                    outcome.entries.append(entry(for: item, succeeded: true, message: "Supprimé avec le mot de passe administrateur."))
                }
            }
        }
        return outcome
    }

    /// Premier chemin encore présent qui n'est plus l'élément relevé à l'analyse (voir `FileIdentity.isSameItem`).
    /// Sans identité enregistrée (ancienne analyse), pas de vérification ; un chemin disparu est géré plus loin.
    /// `strict` : l'inode compte aussi pour les fichiers ordinaires (ex. morceaux de Musique).
    static func changedSinceScan(_ item: CleanupItem, strict: Bool = false) -> String? {
        guard let identities = item.identities else { return nil }
        return item.allPaths.first { path in
            guard let expected = identities[path], let current = FileIdentity.of(path) else { return false }
            return strict ? expected != current : !expected.isSameItem(as: current)
        }
    }

    static func entry(for item: CleanupItem, succeeded: Bool, message: String?) -> HistoryEntry {
        HistoryEntry(id: UUID(), date: Date(), title: item.title, originalPath: item.path, trashedPath: nil,
                     size: item.size, method: item.method.label, succeeded: succeeded, message: message)
    }

    static func changedMessage(_ path: String) -> String {
        "« \((path as NSString).lastPathComponent) » a changé depuis l'analyse, relancez l'analyse."
    }

    /// Refus du système de fichiers (droits), d'après l'erreur elle-même et non son texte.
    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && (ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError) {
            return true
        }
        let posix = (ns.userInfo[NSUnderlyingErrorKey] as? NSError) ?? ns
        return posix.domain == NSPOSIXErrorDomain && (posix.code == Int(EACCES) || posix.code == Int(EPERM))
    }

    static func describe(_ error: Error) -> String {
        if isPermissionError(error) {
            return "Permission refusée (accordez l'Accès complet au disque)."
        }
        let ns = error as NSError
        return ns.localizedDescription
    }

    /// L'élément rangé à `path` est-il bien celui de l'entrée ? Une fois la Corbeille vidée, un autre peut porter son nom.
    /// Entrée d'avant l'identité : on compare la date d'arrivée dans la Corbeille à celle du nettoyage.
    static func isStillTrashed(_ entry: HistoryEntry, at path: String) -> Bool {
        if let expected = entry.trashedIdentity { return FileIdentity.of(path) == expected }
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.addedToDirectoryDateKey])
        guard let added = values?.addedToDirectoryDate else { return false }
        return abs(added.timeIntervalSince(entry.date)) < 120
    }

    /// Remet un élément de la Corbeille à son emplacement d'origine.
    static func restore(_ entry: HistoryEntry) -> String? {
        guard let trashed = entry.trashedPath, let original = entry.originalPath else { return "Rien à restaurer." }
        guard Paths.lexists(trashed) else { return "L'élément n'est plus dans la Corbeille." }
        guard !Paths.lexists(original) else { return "Un élément existe déjà à l'emplacement d'origine." }
        guard isStillTrashed(entry, at: trashed) else {
            return "La Corbeille contient maintenant un autre élément du même nom, ou celui-ci n'est plus vérifiable. Rien n'a été déplacé : vérifiez dans la Corbeille."
        }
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

    /// Un fichier présent mais illisible n'est pas pris pour un historique vide : il est copié de côté
    /// avant que le prochain enregistrement ne l'écrase (sinon les chemins de la Corbeille seraient perdus).
    static func load(from url: URL = fileURL, now: Date = Date()) -> [HistoryEntry] {
        guard Paths.lexists(url.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let entries = try? decoder.decode([HistoryEntry].self, from: data) {
            return entries
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dir = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent + "-illisible-" + formatter.string(from: now)
        var backup = dir.appendingPathComponent(base + ".json")
        var n = 2
        while Paths.lexists(backup.path) {
            backup = dir.appendingPathComponent(base + "-\(n).json")
            n += 1
        }
        try? FileManager.default.copyItem(at: url, to: backup)
        return []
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
