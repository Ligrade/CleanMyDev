import Foundation

/// La dernière analyse, gardée sur le disque pour la retrouver au prochain lancement.
struct ScanSnapshot: Codable, Sendable {
    /// 2 : identité des chemins relevée à l'analyse ; les analyses plus anciennes sont refaites.
    static let currentVersion = 2
    var version = ScanSnapshot.currentVersion
    var date: Date
    var items: [CleanupItem]
    var families: [ProjectFamily]
    var volumeKeys: [String]
}

enum ScanStore {
    static var fileURL: URL {
        let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/CleanMyDev")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(Paths.isOverridden ? "last-scan-test.json" : "last-scan.json")
    }

    static func load() -> ScanSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(ScanSnapshot.self, from: data),
              snapshot.version == ScanSnapshot.currentVersion else { return nil }
        return snapshot
    }

    static func save(_ snapshot: ScanSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Retire des éléments nettoyés de l'analyse enregistrée, sans changer sa date. Utile pour ceux sans chemin
    /// (simulateurs, commandes), que `stillPresent` ne peut pas reconnaître comme disparus.
    static func forget(_ ids: Set<String>) {
        guard !ids.isEmpty, let snapshot = load() else { return }
        save(removing(ids, from: snapshot))
    }

    static func removing(_ ids: Set<String>, from snapshot: ScanSnapshot) -> ScanSnapshot {
        var copy = snapshot
        copy.items.removeAll { ids.contains($0.id) }
        return copy
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Ce qui existe encore sur le disque : un élément dont tous les chemins ont disparu n'est pas restauré.
    /// `outside` : dossiers ignorés et disques exclus depuis l'analyse, dont rien ne revient.
    static func stillPresent(_ items: [CleanupItem], outside: [String] = []) -> [CleanupItem] {
        items.filter { ($0.allPaths.isEmpty || $0.allPaths.contains(where: Paths.lexists)) && !AppSettings.isIgnored($0.allPaths, in: outside) }
    }
}
