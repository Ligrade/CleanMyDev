import AppKit
import Foundation
import Observation

/// État de l'écran « Applications » (désinstallation avec recherche des restes).
@MainActor
@Observable
final class UninstallerModel {
    enum SortOrder: String, CaseIterable, Identifiable {
        case name = "Nom"
        case size = "Taille"
        case lastUsed = "Dernière ouverture"
        var id: String { rawValue }
    }

    private(set) var apps: [InstalledApp] = []
    private(set) var isLoading = false
    var search = ""
    var sort: SortOrder = .name
    var selectedPath: String?

    private(set) var leftovers: [CleanupItem] = []
    /// Fichiers de configuration qui citent encore l'app (fichier et ligne seulement, lecture seule).
    private(set) var references: [ConfigReference] = []
    private(set) var isSearchingLeftovers = false
    /// Ce qui partira à la suppression : tout ce qui peut partir est coché d'office.
    private(set) var leftoverSelection: Set<String> = []
    var removeApp = true
    var dropError: String?

    weak var owner: AppModel?

    private var leftoverTask: Task<Void, Never>?

    var selectedApp: InstalledApp? { apps.first { $0.path == selectedPath } }

    var visibleApps: [InstalledApp] {
        let filtered = search.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.bundleID.localizedCaseInsensitiveContains(search)
        }
        switch sort {
        case .name: return filtered
        case .size: return filtered.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        case .lastUsed: return filtered.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    var selectedLeftovers: [CleanupItem] { leftovers.filter { leftoverSelection.contains($0.id) } }

    var totalToFree: Int64 {
        selectedLeftovers.reduce(0) { $0 + $1.size } + (removeApp ? (selectedApp?.size ?? 0) : 0)
    }

    // MARK: Chargement

    func loadIfNeeded() {
        guard apps.isEmpty, !isLoading else { return }
        reload()
    }

    func reload() {
        isLoading = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let list = AppUninstaller.listApps()
            await self?.setApps(list)
            // Tailles calculées ensuite, sans bloquer l'affichage.
            for app in list {
                let size = SizeCalculator.size(of: app.path).bytes
                await self?.setSize(size, for: app.path)
            }
        }
    }

    private func setApps(_ list: [InstalledApp]) {
        let sizes = Dictionary(apps.compactMap { app in app.size.map { (app.path, $0) } }, uniquingKeysWith: { a, _ in a })
        apps = list.map { var a = $0; a.size = sizes[a.path]; return a }
        isLoading = false
        if let selectedPath, !apps.contains(where: { $0.path == selectedPath }) {
            self.selectedPath = nil
            leftovers = []
            references = []
        }
    }

    private func setSize(_ size: Int64, for path: String) {
        guard let i = apps.firstIndex(where: { $0.path == path }) else { return }
        apps[i].size = size
    }

    // MARK: Sélection d'une app

    func select(_ path: String?) {
        leftoverTask?.cancel()
        selectedPath = path
        leftovers = []
        references = []
        leftoverSelection = []
        guard let index = apps.firstIndex(where: { $0.path == path }) else {
            isSearchingLeftovers = false
            return
        }
        // Identité relevée maintenant : une app mise à jour depuis la lecture de la liste (nouveau dossier)
        // ne doit pas bloquer sa désinstallation jusqu'au prochain lancement.
        apps[index].identity = FileIdentity.of(apps[index].path)
        let app = apps[index]
        isSearchingLeftovers = true
        removeApp = true
        let installed = apps
        let kept = owner?.keptPaths ?? []
        leftoverTask = Task.detached(priority: .userInitiated) { [weak self] in
            let found = KeepStore.protecting(AppUninstaller.leftovers(for: app, installed: installed), kept: kept,
                                             ignored: AppSettings.ignoredFolders)
            let refs = ReferenceFinder.find(ReferenceFinder.terms(for: app), in: ReferenceFinder.configFiles())
            await self?.setLeftovers(found, references: refs, for: app.path)
        }
    }

    private func setLeftovers(_ found: [CleanupItem], references refs: [ConfigReference], for path: String) {
        guard path == selectedPath else { return }
        leftovers = found
        references = refs
        leftoverSelection = AppUninstaller.preselection(found)
        isSearchingLeftovers = false
    }

    /// Vrai quand l'app et tout ce qui peut partir avec elle sont cochés.
    var everythingSelected: Bool {
        removeApp && leftovers.filter(\.isSelectable).allSatisfy { leftoverSelection.contains($0.id) }
    }

    /// Coche ou décoche d'un coup l'app et tous ses fichiers.
    func selectEverything(_ on: Bool) {
        leftoverSelection = on ? Set(leftovers.filter(\.isSelectable).map(\.id)) : []
        removeApp = on
    }

    func toggle(_ item: CleanupItem) {
        guard item.isSelectable else { return }
        if leftoverSelection.contains(item.id) { leftoverSelection.remove(item.id) } else { leftoverSelection.insert(item.id) }
    }

    // MARK: Suppression

    /// Ce qui partira si l'on supprime maintenant.
    var draftJob: UninstallJob? {
        guard let app = selectedApp else { return nil }
        return UninstallJob(app: app, leftovers: selectedLeftovers, removeApp: removeApp)
    }

    /// Après un nettoyage : les apps parties quittent la liste, l'app affichée relance sa recherche.
    func didClean(_ removedAppPaths: [String]) {
        let gone = removedAppPaths.filter { !Paths.lexists($0) }
        apps.removeAll { gone.contains($0.path) }
        if let selectedPath, gone.contains(selectedPath) {
            self.selectedPath = nil
            leftovers = []
            references = []
            leftoverSelection = []
        } else if let selectedPath {
            select(selectedPath)
        }
    }

    /// Une app glissée sur la fenêtre : acceptée seulement si elle est sur le disque interne.
    func handleDrop(_ url: URL) {
        let path = url.standardizedFileURL.path
        if case let .refused(reason) = AppUninstaller.checkBundle(path) {
            dropError = reason
            return
        }
        dropError = nil
        if !apps.contains(where: { $0.path == path }), let app = AppUninstaller.inspect(path) {
            apps.append(app)
            apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        search = ""
        select(path)
    }

    // MARK: Désinstallation

    func blockingAppName(running: [(id: String, name: String)]) -> String? {
        guard let app = selectedApp else { return nil }
        let ids = Set(app.allBundleIDs.map { $0.lowercased() })
        return running.first { ids.contains($0.id) }?.name
    }
}
