import Foundation

/// Le dossier Partagé (/Users/Shared), hors du dossier personnel : macOS y laisse les fichiers qu'il met de côté à chaque
/// mise à jour, et des apps désinstallées y gardent des données. Tout le reste y est interdit de suppression.
struct SharedFolder: Sendable {
    var path = "/Users/Shared"
    /// Propriétaire des dossiers « Relocated Items » : root. Paramétrable pour les tests seulement.
    var relocatedOwner: uid_t = 0

    static let standard = SharedFolder()

    /// Dossiers de service (licences FairPlay, Adobe…) : jamais des restes, même vides.
    private static let reserved: Set<String> = ["scinfo", "adi", "adobe", "relocateditems", "previouslyrelocateditems"]

    /// « Relocated Items », « Previously Relocated Items », « Previously Relocated Items 7 ».
    static func isRelocatedName(_ name: String) -> Bool {
        name.range(of: #"^(Previously )?Relocated Items( [0-9]+)?$"#, options: .regularExpression) != nil
    }

    private func entry(_ path: String) -> (name: String, owner: uid_t)? {
        let name = (path as NSString).lastPathComponent
        var st = stat()
        guard path == self.path + "/" + name, !name.isEmpty, !name.hasPrefix("."),
              lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nil }
        return (name, st.st_uid)
    }

    /// Vrai pour un dossier « Relocated Items » créé par macOS, directement dans Partagé. Seuls ces dossiers-là
    /// peuvent être supprimés avec le mot de passe administrateur. Le dossier Partagé est « collant » :
    /// personne d'autre que root ne peut les remplacer entre la vérification et la suppression.
    func isRelocated(_ path: String) -> Bool {
        guard let e = entry(path) else { return false }
        return Self.isRelocatedName(e.name) && e.owner == relocatedOwner
    }

    /// Vrai pour un dossier de l'utilisateur, directement dans Partagé, qui peut aller à la Corbeille.
    func isUserFolder(_ path: String) -> Bool {
        guard let e = entry(path) else { return false }
        return e.owner == getuid() && !Self.isRelocatedName(e.name) && !Self.reserved.contains(OrphanScanner.key(e.name))
    }

    /// Fichiers mis de côté par macOS. Les anciens sont réunis sur une ligne.
    func relocatedItems() -> [CleanupItem] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { isRelocated(path + "/" + $0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let old = names.filter { $0.hasPrefix("Previously") }, latest = names.filter { !$0.hasPrefix("Previously") }
        func item(_ names: [String], title: String, detail: String) -> CleanupItem? {
            guard let first = names.first else { return nil }
            let paths = names.map { path + "/" + $0 }
            return CleanupItem(
                id: "relocated|" + first, title: title,
                detail: detail + " Suppression définitive, avec votre mot de passe. Regardez dedans si vous aviez modifié des réglages système (ssh…).",
                path: paths[0], size: paths.reduce(0) { $0 + SizeCalculator.size(of: $1).bytes }, safety: .review, category: .orphans,
                group: "Dossier Partagé", method: .adminDelete, ruleID: "relocated-items",
                lastModified: paths.compactMap(Paths.modificationDate).max(), regenerable: false, additionalPaths: Array(paths.dropFirst()))
        }
        return [
            item(old, title: old.count > 1 ? "Previously Relocated Items (\(old.count) dossiers)" : "Previously Relocated Items",
                 detail: "Fichiers mis de côté par d'anciennes mises à jour de macOS."),
            item(latest, title: "Relocated Items", detail: "Fichiers mis de côté par la dernière mise à jour de macOS."),
        ].compactMap { $0 }
    }
}
