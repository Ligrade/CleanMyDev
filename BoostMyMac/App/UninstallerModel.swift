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
    private(set) var isSearchingLeftovers = false
    /// Brouillon : ce qui partira si l'app est mise au panier. Regarder une app ne la met jamais au panier.
    private(set) var leftoverSelection: Set<String> = []
    var removeApp = true { didSet { syncCart() } }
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
        leftoverSelection = []
        guard let app = selectedApp else {
            isSearchingLeftovers = false
            return
        }
        // Pendant la recherche, le panier n'est pas resynchronisé (le brouillon est encore vide).
        isSearchingLeftovers = true
        removeApp = owner?.uninstallJobs[app.path]?.removeApp ?? true
        leftoverTask = Task.detached(priority: .userInitiated) { [weak self] in
            let found = AppUninstaller.leftovers(for: app)
            await self?.setLeftovers(found, for: app.path)
        }
    }

    private func setLeftovers(_ found: [CleanupItem], for path: String) {
        guard path == selectedPath else { return }
        leftovers = found
        if let job = owner?.uninstallJobs[path] {
            let ids = Set(job.leftovers.map(\.id))
            leftoverSelection = Set(found.filter { ids.contains($0.id) }.map(\.id))
        } else {
            leftoverSelection = Set(found.filter(\.isPreselected).map(\.id))
        }
        isSearchingLeftovers = false
    }

    /// Vrai quand l'app et tout ce qui peut partir avec elle sont cochés.
    var everythingSelected: Bool {
        removeApp && leftovers.filter(\.isSelectable).allSatisfy { leftoverSelection.contains($0.id) }
    }

    /// Coche ou décoche d'un coup l'app et tous ses fichiers.
    func selectEverything(_ on: Bool) {
        leftoverSelection = on ? Set(leftovers.filter(\.isSelectable).map(\.id)) : []
        removeApp = on // didSet resynchronise le bac
    }

    func toggle(_ item: CleanupItem) {
        guard item.isSelectable else { return }
        if leftoverSelection.contains(item.id) { leftoverSelection.remove(item.id) } else { leftoverSelection.insert(item.id) }
        syncCart()
    }

    // MARK: Panier

    var isInCart: Bool { selectedPath.map { owner?.uninstallJobs[$0] != nil } ?? false }

    private var draftJob: UninstallJob? {
        guard let app = selectedApp else { return nil }
        return UninstallJob(app: app, leftovers: selectedLeftovers, removeApp: removeApp)
    }

    /// Met l'app (et les restes cochés) au panier, ou l'en retire.
    func toggleCart() {
        guard let path = selectedPath else { return }
        owner?.setJob(isInCart ? nil : draftJob, for: path)
    }

    /// Une fois au panier, chaque case cochée ou décochée met le panier à jour.
    private func syncCart() {
        guard isInCart, !isSearchingLeftovers, let path = selectedPath else { return }
        owner?.setJob(draftJob, for: path)
    }

    /// Après un nettoyage : les apps parties quittent la liste, l'app affichée relance sa recherche.
    func didClean(_ removedAppPaths: [String]) {
        let gone = removedAppPaths.filter { !Paths.lexists($0) }
        apps.removeAll { gone.contains($0.path) }
        if let selectedPath, gone.contains(selectedPath) {
            self.selectedPath = nil
            leftovers = []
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
