import Foundation

/// Un élément que l'utilisateur a vérifié et choisi de garder : il ne revient plus dans les listes.
struct KeptEntry: Codable, Sendable, Hashable, Identifiable {
    /// Clé stable : le ou les chemins de l'élément (l'identifiant pour un élément sans chemin).
    var key: String
    var title: String
    var date: Date
    var id: String { key }
}

/// Les éléments gardés, mémorisés d'une analyse à l'autre (Application Support/CleanMyDev/kept.json).
enum KeepStore {
    static var fileURL: URL {
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/CleanMyDev")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(Paths.isOverridden ? "kept-test.json" : "kept.json")
    }

    /// Clé d'un élément : ses chemins, triés. Un élément sans chemin (runtime de simulateur) garde son identifiant.
    static func key(for item: CleanupItem) -> String {
        let paths = item.allPaths
        return paths.isEmpty ? item.id : paths.sorted().joined(separator: "\n")
    }

    /// Lit la liste. Un fichier présent et illisible n'est pas pris pour une liste vide :
    /// il est copié de côté (jamais écrasé par le prochain enregistrement) et le problème est signalé.
    /// `backupFailed` : la copie de côté a échoué, l'original ne doit plus être réécrit pendant cette session.
    static func loadChecked(from url: URL = fileURL, now: Date = Date())
        -> (entries: [KeptEntry], problem: String?, backupFailed: Bool) {
        guard Paths.lexists(url.path) else { return ([], nil, false) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let entries = try? decoder.decode([KeptEntry].self, from: data) {
            return (entries, nil, false)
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
        let intro = "La liste des éléments gardés (\(url.lastPathComponent)) est illisible : ils réapparaissent dans les listes."
        do {
            try FileManager.default.copyItem(at: url, to: backup)
            return ([], intro + " Une copie est conservée dans " + Paths.abbreviate(backup.path, home: NSHomeDirectory())
                    + ". Vérifiez le bac avant de nettoyer. Une liste vide repart après confirmation.", false)
        } catch {
            return ([], intro + " Sa copie de côté a échoué : le fichier est laissé tel quel, sauvegardez " + url.path
                    + " vous-même. Garder un élément est impossible jusqu'au prochain lancement.", true)
        }
    }

    static func save(_ entries: [KeptEntry], to url: URL = fileURL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Ajoute l'élément (sans doublon) en tête de liste.
    static func adding(_ item: CleanupItem, to entries: [KeptEntry], date: Date = Date()) -> [KeptEntry] {
        let key = key(for: item)
        guard !entries.contains(where: { $0.key == key }) else { return entries }
        return [KeptEntry(key: key, title: item.title, date: date)] + entries
    }

    static func removing(key: String, from entries: [KeptEntry]) -> [KeptEntry] {
        entries.filter { $0.key != key }
    }

    static let containsReason = "Contient un élément que vous avez choisi de garder"

    /// L'un de ces chemins est-il un élément gardé, ou en contient-il un ?
    static func holdsKept(_ paths: [String], kept: [String]) -> Bool {
        paths.contains { path in kept.contains { $0 == path || $0.hasPrefix(path + "/") } }
    }

    /// Motif de protection venant des choix de l'utilisateur (élément gardé, dossier ignoré), ou nil.
    static func reason(for paths: [String], kept: [String], ignored: [String]) -> String? {
        holdsKept(paths, kept: kept) ? containsReason : AppSettings.ignoredReason(for: paths, in: ignored)
    }

    /// Protège les éléments qui contiennent un élément gardé ou un dossier ignoré, et libère ceux qui n'en contiennent plus.
    static func protecting(_ items: [CleanupItem], kept: [String], ignored: [String] = []) -> [CleanupItem] {
        let own = [containsReason, AppSettings.ignoredReason, AppSettings.containsIgnoredReason]
        return items.map { item in
            // Un autre motif (git, garde-fou…) reste prioritaire.
            if let current = item.protectedReason, !own.contains(current) { return item }
            var copy = item
            copy.protectedReason = reason(for: item.allPaths, kept: kept, ignored: ignored)
            return copy
        }
    }

    /// Sépare les éléments à montrer de ceux que l'utilisateur garde.
    static func partition(_ items: [CleanupItem], kept: Set<String>) -> (shown: [CleanupItem], kept: [CleanupItem]) {
        var shown: [CleanupItem] = []
        var hidden: [CleanupItem] = []
        for item in items {
            if kept.contains(key(for: item)) { hidden.append(item) } else { shown.append(item) }
        }
        return (shown, hidden)
    }
}
