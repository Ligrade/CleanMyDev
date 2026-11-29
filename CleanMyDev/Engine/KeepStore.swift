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

    static func load(from url: URL = fileURL) -> [KeptEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([KeptEntry].self, from: data)) ?? []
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
