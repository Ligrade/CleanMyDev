import Foundation
import Observation

/// État de l'explorateur de disque : dossier affiché, calcul en cours (annulable) et niveaux déjà calculés.
@MainActor
@Observable
final class DiskExplorerModel {
    struct Root: Identifiable, Hashable {
        var path: String
        var name: String
        var isVolume: Bool
        var id: String { path }
    }

    private(set) var root: Root?
    /// Dossier affiché.
    private(set) var path: String?
    /// Ses éléments, une fois calculés.
    private(set) var listing: DiskExplorer.Listing?
    /// Motif qui interdit la Corbeille, par chemin (garde-fou, dossiers ignorés, éléments gardés).
    private(set) var refusals: [String: String] = [:]
    private(set) var isLoading = false
    /// Total déjà compté pendant le calcul.
    private(set) var countedBytes: Int64 = 0

    private var cache: [String: (listing: DiskExplorer.Listing, refusals: [String: String])] = [:]
    /// Le disque a changé ailleurs (nettoyage, restauration) : le dossier affiché est recalculé à la prochaine visite.
    private var isStale = false
    private var task: Task<Void, Never>?
    weak var owner: AppModel?

    /// Le dossier personnel, puis les disques externes que l'utilisateur laisse analyser
    /// (liste tenue à jour par `AppModel`, jamais relue ici).
    var roots: [Root] {
        let volumes = (owner?.volumes ?? []).filter(\.isEnabled)
        return [Root(path: Paths.home, name: "Dossier personnel", isVolume: false)]
            + volumes.map { Root(path: $0.path, name: $0.name, isVolume: true) }
    }

    func start() {
        // Un disque désactivé ou débranché depuis : retour au dossier personnel.
        if let root, roots.contains(root), path != nil {
            if isStale { refresh() }
            return
        }
        select(roots[0])
    }

    /// Après un nettoyage ou une restauration ailleurs dans l'app : plus rien du cache n'est sûr.
    func invalidate() {
        cache = [:]
        isStale = true
    }

    func select(_ root: Root) {
        self.root = root
        cache = [:]
        isStale = false
        open(root.path)
    }

    /// Du disque au dossier affiché, pour le fil d'Ariane.
    var trail: [(name: String, path: String)] {
        guard let root, let path else { return [] }
        var list = [(root.name, root.path)]
        guard path.hasPrefix(root.path + "/") else { return list }
        var current = root.path
        for part in path.dropFirst(root.path.count + 1).split(separator: "/") {
            current += "/" + part
            list.append((String(part), current))
        }
        return list
    }

    var canGoUp: Bool { trail.count > 1 }

    func goUp() {
        guard canGoUp, let path else { return }
        open((path as NSString).deletingLastPathComponent)
    }

    func open(_ path: String) {
        task?.cancel()
        task = nil
        self.path = path
        if let cached = cache[path] {
            listing = cached.listing
            refusals = cached.refusals
            isLoading = false
            return
        }
        listing = nil
        refusals = [:]
        compute(path)
    }

    /// Arrête le calcul en cours : le dossier reste à calculer.
    func cancel() {
        task?.cancel()
        task = nil
        isLoading = false
    }

    /// Recalcule le dossier affiché ; les autres niveaux le seront à la prochaine visite.
    func refresh() {
        guard let path else { return }
        cache = [:]
        isStale = false
        listing = nil
        open(path)
    }

    private func compute(_ path: String) {
        isLoading = true
        countedBytes = 0
        let ignored = AppSettings.ignoredFolders
        let kept = owner?.keptPaths ?? []
        let progress: @Sendable (Int64) -> Void = { [weak self] bytes in
            Task { @MainActor in if self?.path == path, self?.isLoading == true { self?.countedBytes = bytes } }
        }
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let listing = DiskExplorer.list(path, progress: progress)
            guard !listing.cancelled, !Task.isCancelled else { return }
            let guardrail = PathGuard()
            let running = DiskExplorer.runningApps()
            var refusals: [String: String] = [:]
            for node in listing.nodes {
                refusals[node.path] = DiskExplorer.refusal(for: node.path, guardrail: guardrail, ignored: ignored, kept: kept, deep: false,
                                                           running: running)
            }
            await self?.finish(listing, refusals: refusals)
        }
    }

    private func finish(_ listing: DiskExplorer.Listing, refusals: [String: String]) {
        cache[listing.path] = (listing, refusals)
        guard listing.path == path else { return }
        self.listing = listing
        self.refusals = refusals
        isLoading = false
        task = nil
    }

    /// Après une mise à la Corbeille : l'élément quitte son dossier et sa taille quitte chaque niveau au-dessus.
    func didTrash(_ node: DiskExplorer.Node) {
        for (key, entry) in cache {
            if key == node.path || key.hasPrefix(node.path + "/") { cache[key] = nil; continue }
            guard node.path.hasPrefix(key + "/") else { continue }
            var updated = entry.listing
            if let i = updated.nodes.firstIndex(where: { node.path == $0.path || node.path.hasPrefix($0.path + "/") }) {
                if updated.nodes[i].path == node.path {
                    updated.nodes.remove(at: i)
                } else {
                    updated.nodes[i].size = max(0, updated.nodes[i].size - node.size)
                    updated.nodes.sort { $0.size > $1.size }
                }
                updated.total = max(0, updated.total - node.size)
            }
            cache[key] = (updated, entry.refusals)
        }
        if let path, let cached = cache[path] {
            listing = cached.listing
            refusals = cached.refusals
        }
    }
}
