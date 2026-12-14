import Foundation
import Observation

/// État de l'écran « Code Intel » : apps universelles, choix de l'utilisateur (rien d'office).
@MainActor
@Observable
final class IntelSlicesModel {
    private(set) var candidates: [IntelCandidate] = []
    private(set) var excluded: [IntelExclusion] = []
    private(set) var isLoading = false
    private(set) var loadedAt: Date?
    /// Chemin de lipo ; nil sans les outils de développement d'Apple.
    private(set) var lipo: String?
    /// Apps choisies (chemins). Jamais rempli d'office.
    var selection: Set<String> = []

    weak var owner: AppModel?

    var chosen: [IntelCandidate] { candidates.filter { selection.contains($0.id) } }

    func loadIfNeeded() {
        guard loadedAt == nil, !isLoading else { return }
        reload()
    }

    func reload() {
        guard !isLoading, IntelSlices.isAppleSilicon else { return }
        isLoading = true
        let running = RunningApps.bundleIDs()
        let runningPaths = IntelSlices.runningAppPaths()
        Task.detached(priority: .userInitiated) { [weak self] in
            let lipo = IntelSlices.lipoPath()
            let result = IntelSlices.scan(running: running, runningPaths: runningPaths)
            await self?.finish(result, lipo: lipo)
        }
    }

    private func finish(_ result: (candidates: [IntelCandidate], excluded: [IntelExclusion]), lipo: String?) {
        candidates = result.candidates
        excluded = result.excluded
        self.lipo = lipo
        selection.formIntersection(candidates.map(\.id))
        isLoading = false
        loadedAt = Date()
    }
}
