import AppKit
import Foundation
import Observation
import SwiftUI

enum SidebarDestination: Hashable {
    case overview
    case all
    case category(CleanupCategory)
    case apps
    case running
    case icloud
    case localAlbums
    case explorer
    case intel
    case history
}

@MainActor
@Observable
final class AppModel {
    enum ScanPhase: Equatable {
        case idle
        case scanning
        case finished(Date)
    }

    // MARK: État

    var destination: SidebarDestination? = .overview
    /// Écran « Applications » : désinstallation avec recherche des restes.
    let uninstaller = UninstallerModel()
    /// Explorateur de disque : où part la place.
    let explorer = DiskExplorerModel()
    /// Retrait du code Intel des apps universelles.
    let intel = IntelSlicesModel()
    var phase: ScanPhase = .idle
    var progressText = ""
    var scanningCategories: Set<CleanupCategory> = []
    private(set) var items: [String: CleanupItem] = [:]
    /// Éléments vérifiés et gardés par l'utilisateur : hors des listes, des totaux et du bac.
    private(set) var keptItems: [String: CleanupItem] = [:]
    /// Mémoire des éléments gardés, d'une analyse à l'autre.
    private(set) var keptEntries: [KeptEntry] = []
    /// kept.json existe mais est illisible : rien n'est supprimé tant que l'utilisateur n'a pas pris connaissance.
    private(set) var keptStoreProblem: String?
    /// La copie de côté de kept.json illisible a échoué : il n'est plus réécrit pendant cette session.
    private var keptStoreReadOnly = false
    /// kept.json était illisible : les éléments gardés sont revenus, donc rien n'est coché d'office de la session.
    private var preselectionDisabled = false
    var selection: Set<String> = []
    private(set) var families: [ProjectFamily] = []
    private(set) var disk: DiskInfo? = DiskInfo.current()
    /// Disques externes branchés (SSD…).
    private(set) var volumes: [VolumeInfo] = Volumes.mounted()
    /// Volumes analysés lors de la dernière analyse, pour signaler un SSD branché ou débranché depuis.
    private(set) var scannedVolumeKeys: Set<String> = []
    private(set) var trashSize: Int64?
    private(set) var hasFullDiskAccess = FullDiskAccess.isGranted
    private(set) var history: [HistoryEntry] = HistoryStore.load()
    private(set) var runningApps: [(id: String, name: String)] = []

    /// Simulateurs, émulateurs et machines virtuelles qui tournent.
    private(set) var runningTasks: [RunningTask] = []
    private(set) var stoppingTaskIDs: Set<String> = []
    var runningTaskMessage: String?
    private var monitorTask: Task<Void, Never>?

    /// L'analyse affichée vient du disque (lancement précédent), pas d'une analyse faite pendant cette session.
    private(set) var isRestoredScan = false
    var isCleaning = false
    /// Apps mises dans le panier pour être désinstallées (clé : chemin de l'app).
    private(set) var uninstallJobs: [String: UninstallJob] = [:]
    /// Récapitulatif du panier affiché.
    var showingCart = false
    var restoreMessage: String?
    /// Pastille de confirmation (fin de nettoyage, Corbeille vidée) : disparaît seule.
    private(set) var toast: Toast?
    /// Vidage de la Corbeille en cours.
    private(set) var isEmptyingTrash = false

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var symbol: String
        var title: String
        var detail: String?
        var isWarning = false
    }

    /// Plus gros fichiers d'iCloud Drive présents sur ce Mac (si l'option est activée).
    private(set) var icloudFiles: [ICloudFile] = []
    private(set) var isScanningICloud = false
    private(set) var icloudScannedAt: Date?
    /// Albums de Musique dont des fichiers sont sur ce Mac (si l'option est activée).
    private(set) var localAlbums: [LocalAlbum] = []
    private(set) var isReadingLocalAlbums = false
    private(set) var localAlbumsReadAt: Date?
    /// Bibliothèque Musique illisible : dit à l'écran, avec l'endroit où autoriser l'accès.
    private(set) var localAlbumsProblem: String?
    /// Fichiers iCloud en cours de déplacement.
    private(set) var movingICloudIDs: Set<String> = []

    private var scanTask: Task<Void, Never>?
    private var scanCancelled = false

    init() {
        uninstaller.owner = self
        explorer.owner = self
        intel.owner = self
        // Avant de restaurer l'analyse : elle a besoin de savoir ce qui est gardé.
        (keptEntries, keptStoreProblem, keptStoreReadOnly) = KeepStore.loadChecked()
        preselectionDisabled = keptStoreProblem != nil
        refreshSystemInfo()
        restoreLastScan()
        // Les apps ouvertes/fermées changent l'état « Fermez … avant de nettoyer ».
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunningApps() }
            }
        }
        // Espace disque en temps réel tant que l'app est au premier plan.
        startLiveStorage()
        for (name, active) in [(NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if active { self?.startLiveStorage() } else { self?.stopLiveStorage() } }
            }
        }
        // Branchement ou retrait d'un SSD.
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.volumes = Volumes.mounted() }
            }
        }
    }

    // MARK: Lecture

    func items(in category: CleanupCategory) -> [CleanupItem] {
        items.values.filter { $0.category == category }.sorted { $0.size > $1.size }
    }

    func groups(in category: CleanupCategory) -> [(name: String, items: [CleanupItem], total: Int64)] {
        let grouped = Dictionary(grouping: items(in: category), by: \.group)
        return grouped.map { name, list in (name, list.sorted { $0.size > $1.size }, list.distinctSize) }
            .sorted { $0.total > $1.total }
    }

    func total(of category: CleanupCategory) -> Int64 {
        items.values.filter { $0.category == category }.reclaimableSize
    }

    func safeTotal(of category: CleanupCategory) -> Int64 {
        items.values.filter { $0.category == category && $0.isPreselected }.distinctSize
    }

    /// Espace récupérable, hors gros fichiers personnels (films, archives…) : ceux-là sont un choix, pas du superflu.
    var grandTotal: Int64 { items.values.filter { $0.category != .largeFiles }.reclaimableSize }
    var safeGrandTotal: Int64 { items.values.filter(\.isPreselected).distinctSize }

    func selectedItems(in category: CleanupCategory? = nil) -> [CleanupItem] {
        selection.compactMap { items[$0] }.filter { category == nil || $0.category == category }
    }

    func selectedTotal(in category: CleanupCategory? = nil) -> Int64 {
        selectedItems(in: category).distinctSize
    }

    func item(_ id: String) -> CleanupItem? { items[id] }

    // MARK: Éléments gardés

    func keptItems(in category: CleanupCategory?) -> [CleanupItem] {
        keptItems.values.filter { category == nil || $0.category == category }.sorted { $0.size > $1.size }
    }

    func isKept(_ item: CleanupItem) -> Bool { keptItems[item.id] != nil }

    private var keptKeys: Set<String> { Set(keptEntries.map(\.key)) }

    /// Chemins des éléments gardés (une clé peut en réunir plusieurs).
    var keptPaths: [String] { keptEntries.flatMap { $0.key.split(separator: "\n").map(String.init) }.filter { $0.hasPrefix("/") } }

    /// L'utilisateur a lu l'avertissement sur la liste des éléments gardés : le nettoyage redevient possible.
    /// La copie de côté existe : on repart d'un fichier propre, sinon l'alerte et la copie reviendraient à chaque lancement.
    func acknowledgeKeptStoreProblem() {
        keptStoreProblem = nil
        // Ce qui a pu être coché d'office avant l'avertissement est décoché : l'utilisateur choisit lui-même.
        selection = []
        if !keptStoreReadOnly { KeepStore.save(keptEntries) }
    }

    /// L'utilisateur a vérifié l'élément et le garde : il disparaît, à cette analyse et aux suivantes.
    func keep(_ item: CleanupItem) {
        guard !isCleaning, keptStoreProblem == nil, !keptStoreReadOnly else { return }
        keptEntries = KeepStore.adding(item, to: keptEntries)
        KeepStore.save(keptEntries)
        withAnimation {
            items[item.id] = nil
            keptItems[item.id] = item
            selection.remove(item.id)
            refreshKeptProtection()
            pruneFamilies(removedRoots: [])
        }
        persistScan()
    }

    /// L'élément revient dans les listes (s'il figure dans l'analyse affichée).
    func unkeep(key: String) {
        guard !isCleaning, keptStoreProblem == nil, !keptStoreReadOnly else { return }
        keptEntries = KeepStore.removing(key: key, from: keptEntries)
        KeepStore.save(keptEntries)
        withAnimation {
            for (id, item) in keptItems where KeepStore.key(for: item) == key {
                keptItems[id] = nil
                items[id] = item
            }
            dedupeNestedPaths()
            refreshKeptProtection()
            pruneFamilies(removedRoots: [])
        }
        persistScan()
    }

    /// Un élément qui contient un élément gardé ou un dossier ignoré ne peut pas partir : il l'emporterait avec lui.
    private func refreshKeptProtection() {
        for item in KeepStore.protecting(Array(items.values), kept: keptPaths, ignored: AppSettings.ignoredFolders)
            where item.protectedReason != items[item.id]?.protectedReason {
            items[item.id] = item
            if !item.isSelectable { selection.remove(item.id) }
        }
    }

    func unkeep(_ item: CleanupItem) { unkeep(key: KeepStore.key(for: item)) }

    func unkeepAll() {
        guard !isCleaning, keptStoreProblem == nil, !keptStoreReadOnly else { return }
        keptEntries = []
        KeepStore.save(keptEntries)
        withAnimation {
            for (id, item) in keptItems { items[id] = item }
            keptItems = [:]
            dedupeNestedPaths()
            refreshKeptProtection()
            pruneFamilies(removedRoots: [])
        }
        persistScan()
    }

    var allItems: [CleanupItem] { Array(items.values) }

    /// Projet auquel appartient chaque élément (artefacts, worktrees), pour le regroupement « Par projet ».
    func projectIndex() -> [String: String] {
        var map: [String: String] = [:]
        for family in families {
            for env in family.environments {
                for id in env.itemIDs { map[id] = family.name }
            }
        }
        let roots = families.flatMap { f in f.environments.map { ($0.path, f.name) } }
        for item in items.values where map[item.id] == nil {
            guard let p = item.path, let match = roots.first(where: { p == $0.0 || p.hasPrefix($0.0 + "/") }) else { continue }
            map[item.id] = match.1
        }
        return map
    }

    /// Disques sur lesquels l'analyse a trouvé quelque chose.
    var diskFilters: [DiskFilter] {
        let names = Set(items.values.compactMap { $0.path.flatMap(Volumes.volumeName(for:)) }).sorted()
        return names.isEmpty ? [] : [.all, .mac] + names.map { .volume($0) }
    }

    var isScanning: Bool { phase == .scanning }

    /// Les disques à analyser ont changé depuis la dernière analyse (SSD branché, retiré ou activé).
    var volumesChangedSinceScan: Bool {
        guard case .finished = phase else { return false }
        return Set(volumes.filter(\.isEnabled).map(\.key)) != scannedVolumeKeys
    }

    func setVolume(_ volume: VolumeInfo, enabled: Bool) {
        Volumes.setEnabled(enabled, key: volume.key)
        volumes = Volumes.mounted()
        // Un disque retiré de l'analyse sort aussitôt des listes et du bac ; l'activer demande une nouvelle analyse.
        guard !enabled, !isScanning, !isCleaning else { return }
        let root = volume.path + "/"
        for (id, item) in items where item.allPaths.contains(where: { $0.hasPrefix(root) }) {
            items[id] = nil
            selection.remove(id)
        }
        for (id, item) in keptItems where item.allPaths.contains(where: { $0.hasPrefix(root) }) {
            keptItems[id] = nil
        }
        scannedVolumeKeys.remove(volume.key)
        pruneFamilies(removedRoots: families.flatMap(\.environments).map(\.path).filter { $0.hasPrefix(root) })
        persistScan()
    }

    /// Espace récupérable sur un disque donné (nil = disque du Mac).
    func reclaimable(onVolume root: String?) -> Int64 {
        items.values.filter { item in
            guard item.category != .largeFiles else { return false }
            // Sans chemin (simulateurs, runtimes…), l'élément est sur le Mac.
            guard let path = item.path else { return root == nil }
            if let root { return path.hasPrefix(root + "/") }
            return !path.hasPrefix("/Volumes/")
        }.reclaimableSize
    }

    // MARK: Sélection

    func toggle(_ item: CleanupItem) {
        guard item.isSelectable else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func selectSafe(in category: CleanupCategory) {
        for item in items(in: category) where item.isPreselected { selection.insert(item.id) }
    }

    func setSelection(_ ids: [String], selected: Bool) {
        for id in ids {
            guard let item = items[id], item.isSelectable else { continue }
            if selected { selection.insert(id) } else { selection.remove(id) }
        }
    }

    func deselectAll(in category: CleanupCategory) {
        for item in items(in: category) { selection.remove(item.id) }
    }

    // MARK: Analyse

    /// Apps ouvertes qui empêchent de nettoyer cet élément.
    func blockingApps(for item: CleanupItem) -> [String] {
        guard !item.owningBundleIDs.isEmpty else { return [] }
        let owners = item.owningBundleIDs.map { $0.lowercased() }
        return runningApps.filter { app in
            owners.contains { $0 == app.id || $0.hasPrefix(app.id + ".") }
        }.map(\.name)
    }

    func refreshRunningApps() {
        runningApps = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier else { return nil }
            return (id.lowercased(), app.localizedName ?? id)
        }
    }

    // MARK: Stockage en temps réel

    private var liveStorageTask: Task<Void, Never>?

    /// Relit l'espace libre toutes les 3 secondes (lecture du système de fichiers, quasi gratuite).
    func startLiveStorage() {
        guard liveStorageTask == nil else { return }
        refreshStorage()
        liveStorageTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.refreshStorage()
            }
        }
    }

    func stopLiveStorage() {
        liveStorageTask?.cancel()
        liveStorageTask = nil
    }

    /// N'écrit que si quelque chose a changé, pour ne pas redessiner l'écran pour rien.
    private func refreshStorage() {
        let newDisk = DiskInfo.current()
        let newVolumes = Volumes.mounted()
        guard newDisk != disk || newVolumes != volumes else { return }
        withAnimation(.smooth(duration: 0.5)) {
            if newDisk != disk { disk = newDisk }
            if newVolumes != volumes { volumes = newVolumes }
        }
    }

    func refreshSystemInfo() {
        refreshRunningApps()
        disk = DiskInfo.current()
        volumes = Volumes.mounted()
        hasFullDiskAccess = FullDiskAccess.isGranted
        Task.detached(priority: .utility) { [weak self] in
            let size = TrashInfo.size()
            await MainActor.run { self?.trashSize = size }
        }
    }

    func scanAll() {
        guard !isScanning, !isCleaning else { return }
        scanTask?.cancel()
        phase = .scanning
        isRestoredScan = false
        scanCancelled = false
        items = [:]
        keptItems = [:]
        selection = []
        families = []
        scanningCategories = Set(CleanupCategory.allCases)
        refreshSystemInfo()
        scannedVolumeKeys = Set(volumes.filter(\.isEnabled).map(\.key))
        if Preferences.shared.scansICloud { scanICloud() }
        if Preferences.shared.showsLocalAlbums { readLocalAlbums() }

        let report: @Sendable (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.progressText = text }
        }

        scanTask = Task { [weak self] in
            await withTaskGroup(of: ScanBatch.self) { group in
                group.addTask {
                    let rules = RuleCatalog.all()
                    let found = await RuleScanner.scan(rules: rules, progress: report)
                    return ScanBatch(categories: [.xcode, .devCaches, .aiTools, .systemJunk], items: found, families: nil, partial: true)
                }
                group.addTask {
                    report("Simulateurs et runtimes…")
                    return ScanBatch(categories: [], items: XcodeScanner.scan(), families: nil, partial: true)
                }
                group.addTask {
                    report("Traces de Claude Code…")
                    return ScanBatch(categories: [], items: ClaudeScanner.scan(), families: nil, partial: true)
                }
                group.addTask {
                    let result = await ProjectScanner.scan(progress: report)
                    return ScanBatch(categories: [.projects], items: result.items, families: result.families, partial: false)
                }
                group.addTask {
                    ScanBatch(categories: [.orphans], items: OrphanScanner.scan(progress: report) + MusicScanner.scan(progress: report),
                              families: nil, partial: false)
                }
                group.addTask {
                    ScanBatch(categories: [.largeFiles], items: LargeFileScanner.scan(progress: report), families: nil, partial: false)
                }
                group.addTask {
                    ScanBatch(categories: [.installed], items: InstalledScanner.scan(progress: report), families: nil, partial: false)
                }
                // Analyse annulée : ses lots en retard ne se mélangent pas à la suivante.
                for await batch in group where !Task.isCancelled {
                    self?.apply(batch)
                }
            }
            // Déjà terminée par `cancelScan` ; la conclure ici finirait l'analyse relancée entre-temps.
            guard !Task.isCancelled else { return }
            self?.finishScan()
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanCancelled = true
        finishScan()
    }

    private func apply(_ batch: ScanBatch) {
        let kept = keptKeys
        let ignored = AppSettings.ignoredFolders
        for scanned in batch.items {
            // Identité de chaque chemin relevée maintenant : un chemin remplacé d'ici la suppression sera refusé.
            let item = scanned.stampingIdentities()
            // Dossier ignoré dans les Réglages : l'analyse fait comme s'il n'existait pas.
            if AppSettings.isIgnored(item.allPaths, in: ignored) { continue }
            // Un élément gardé par l'utilisateur reste à l'écart : ni listé, ni compté, ni coché.
            if kept.contains(KeepStore.key(for: item)) {
                if keptItems[item.id] == nil { keptItems[item.id] = item }
                continue
            }
            // En cas de doublon de chemin entre scanners, la première trouvaille l'emporte.
            if items[item.id] == nil { items[item.id] = item }
            if item.isPreselected && Preferences.shared.preselectsSafe && !preselectionDisabled { selection.insert(item.id) }
        }
        if let families = batch.families {
            self.families = families.compactMap { family in
                var f = family
                f.environments = f.environments.filter { !AppSettings.isIgnored([$0.path], in: ignored) }
                return f.environments.isEmpty ? nil : f
            }
        }
        // Les catégories « IA » et « Xcode » reçoivent plusieurs lots : on ne les marque prêtes qu'à la fin.
        for category in batch.categories where !batch.partial { scanningCategories.remove(category) }
    }

    private func finishScan() {
        scanningCategories = []
        progressText = ""
        phase = .finished(Date())
        dedupeNestedPaths()
        refreshKeptProtection()
        // Le total de chaque projet, sans ce qui est gardé ou protégé.
        pruneFamilies(removedRoots: [])
        persistScan()
    }

    // MARK: Dernière analyse

    /// Reprend l'analyse du lancement précédent, sans ce qui a disparu du disque depuis.
    private func restoreLastScan() {
        guard ScanReport.outputDirectory == nil, let snapshot = ScanStore.load() else { return }
        // L'analyse enregistrée peut dater d'avant un changement de réglage : ce qui est ignoré ou sur un disque exclu n'en revient pas.
        let excluded = Volumes.mounted().filter { !$0.isEnabled }
        let outside = AppSettings.ignoredFolders + excluded.map(\.path)
        let split = KeepStore.partition(ScanStore.stillPresent(snapshot.items, outside: outside), kept: keptKeys)
        let present = split.shown
        items = Dictionary(present.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        keptItems = Dictionary(split.kept.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        selection = Preferences.shared.preselectsSafe && !preselectionDisabled ? Set(present.filter(\.isPreselected).map(\.id)) : []
        families = snapshot.families
        scannedVolumeKeys = Set(snapshot.volumeKeys).subtracting(excluded.map(\.key))
        pruneFamilies(removedRoots: snapshot.families.flatMap(\.environments).map(\.path).filter { !Paths.lexists($0) || AppSettings.isIgnored([$0], in: outside) })
        refreshKeptProtection()
        phase = .finished(snapshot.date)
        isRestoredScan = true
    }

    private func persistScan() {
        // Une analyse interrompue reste incomplète, même après un tri ou un nettoyage : la précédente reste sur le disque.
        guard case let .finished(date) = phase, !scanCancelled, ScanReport.outputDirectory == nil else { return }
        // Les éléments gardés sont enregistrés aussi : « Ne plus garder » doit pouvoir les ramener après un relancement.
        let snapshot = ScanSnapshot(date: date, items: Array(items.values) + Array(keptItems.values), families: families,
                                    volumeKeys: Array(scannedVolumeKeys))
        Task.detached(priority: .utility) { ScanStore.save(snapshot) }
    }

    /// Date de l'analyse affichée, si elle est terminée.
    var lastScanDate: Date? {
        if case let .finished(date) = phase { return date }
        return nil
    }

    /// Relance l'analyse au démarrage selon le réglage choisi.
    func scanOnLaunchIfNeeded() {
        guard ScanReport.outputDirectory == nil, !isScanning else { return }
        // Après une mise à jour, l'analyse enregistrée vient de l'ancienne version : on la refait.
        let defaults = UserDefaults.standard
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let previous = defaults.string(forKey: "pref.lastLaunchVersion")
        defaults.set(version, forKey: "pref.lastLaunchVersion")
        let updated = previous != version // sans valeur : version antérieure à ce réglage
        switch Preferences.shared.launchScan {
        case .keep: return
        case .always: scanAll()
        case .ifOld:
            if updated, lastScanDate != nil { scanAll(); return }
            if let date = lastScanDate, Date().timeIntervalSince(date) < 86_400 { return }
            if lastScanDate != nil { scanAll() }
        }
    }

    /// Oublie la dernière analyse : l'app repart comme au premier lancement.
    func forgetLastScan() {
        guard !isScanning, !isCleaning else { return }
        ScanStore.clear()
        items = [:]
        keptItems = [:]
        selection = []
        families = []
        scannedVolumeKeys = []
        isRestoredScan = false
        phase = .idle
    }

    /// Retire les éléments déjà couverts par un autre élément listé (évite de compter deux fois).
    private func dedupeNestedPaths() {
        for id in Self.redundantIDs(in: Array(items.values)) {
            items[id] = nil
            selection.remove(id)
        }
    }

    /// Éléments contenus dans un autre, ou de même chemin. À chemin égal reste l'élément protégé, sinon le « sans risque »
    /// (cache d'une app désinstallée), sinon le plus précis (un installeur plutôt qu'un gros fichier).
    static func redundantIDs(in items: [CleanupItem]) -> Set<String> {
        let withPaths = items.compactMap { item -> (String, CleanupItem)? in
            guard let p = item.path, case .trash = item.method, item.additionalPaths.isEmpty else { return nil }
            return (p, item)
        }.sorted { a, b in
            if a.0.count != b.0.count { return a.0.count < b.0.count }
            let ranks = [a.1, b.1].map { $0.protectedReason != nil ? 0 : $0.isPreselected ? 1 : $0.category != .largeFiles ? 2 : 3 }
            if ranks[0] != ranks[1] { return ranks[0] < ranks[1] }
            return a.1.id < b.1.id
        }
        var kept: [String] = []
        var redundant: Set<String> = []
        for (path, item) in withPaths {
            if kept.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                redundant.insert(item.id)
            } else {
                kept.append(path)
            }
        }
        return redundant
    }

    // MARK: Panier

    /// Contenu du panier prêt à nettoyer : désinstallations d'abord, sans doublon de chemin.
    var cart: CartPlanner.Plan {
        CartPlanner.plan(items: selectedItems().filter(\.isSelectable), jobs: Array(uninstallJobs.values))
    }

    func setJob(_ job: UninstallJob?, for path: String) {
        if let job, job.itemCount > 0 { uninstallJobs[path] = job } else { uninstallJobs[path] = nil }
    }

    func removeFromCart(_ ids: [String]) {
        for id in ids { selection.remove(id) }
    }

    func emptyCart() {
        selection = []
        uninstallJobs = [:]
    }

    func openCart() {
        guard !cart.isEmpty, !isCleaning, keptStoreProblem == nil else { return }
        showingCart = true
    }

    /// Nettoie tout le panier : les apps d'abord (chacune avant ses restes), puis le reste.
    func cleanCart() {
        let plan = cart
        guard !plan.isEmpty, !isCleaning, keptStoreProblem == nil else { return }
        showingCart = false
        isCleaning = true
        let kept = keptPaths
        let report: @Sendable (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.progressText = text }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            var outcome = CleanupOutcome()
            for job in plan.jobs {
                report("Désinstallation de \(job.app.name)…")
                let result = AppUninstaller.uninstall(job.app, leftovers: job.leftovers, removeApp: job.removeApp, kept: kept)
                outcome.freed += result.freed
                outcome.succeeded += result.succeeded
                outcome.failures += result.failures
                outcome.entries += result.entries
            }
            if !plan.items.isEmpty {
                let result = Cleaner.clean(plan.items, kept: kept, progress: report)
                outcome.freed += result.freed
                outcome.succeeded += result.succeeded
                outcome.failures += result.failures
                outcome.entries += result.entries
            }
            await self?.finishClean(outcome, jobs: plan.jobs)
        }
    }

    /// Désinstalle tout de suite l'app affichée et ce qui est coché, sans passer par le bac ni la Corbeille.
    func uninstallNow(_ job: UninstallJob) {
        guard job.itemCount > 0, !isCleaning, keptStoreProblem == nil else { return }
        isCleaning = true
        progressText = "Suppression de \(job.app.name)…"
        let kept = keptPaths
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = AppUninstaller.uninstall(job.app, leftovers: job.leftovers, removeApp: job.removeApp, kept: kept)
            await self?.finishClean(outcome, jobs: [job])
        }
    }

    private func finishClean(_ outcome: CleanupOutcome, jobs: [UninstallJob], explorerUpdated: Bool = false) {
        if !explorerUpdated { explorer.invalidate() }
        for job in jobs { uninstallJobs[job.app.path] = nil }
        uninstaller.didClean(jobs.filter(\.removeApp).map(\.app.path))
        // Un reste d'app également listé par l'analyse disparaît des deux côtés.
        let cleanedPaths = Set(outcome.succeeded.compactMap(\.path))
        for (id, item) in items where item.path.map(cleanedPaths.contains) ?? false {
            items[id] = nil
            selection.remove(id)
        }
        for item in outcome.succeeded {
            items[item.id] = nil
            selection.remove(item.id)
        }
        // Les artefacts d'un worktree supprimé disparaissent avec lui.
        let removedRoots = outcome.succeeded.compactMap { item -> String? in
            if case .gitWorktreeRemove = item.method { return item.path }
            return nil
        }
        for (id, item) in items {
            if let p = item.path, removedRoots.contains(where: { p.hasPrefix($0 + "/") }) {
                items[id] = nil
                selection.remove(id)
            }
        }
        // Un worktree dont le node_modules vient de partir est plus léger : son ancienne taille gonflerait les totaux.
        for item in Array(items.values).subtracting(removed: outcome.succeeded) where item.size != items[item.id]?.size { items[item.id] = item }
        pruneFamilies(removedRoots: removedRoots)
        persistScan()
        // Analyse interrompue : la précédente, toujours sur le disque, oublie au moins ce qui vient de partir.
        if scanCancelled, ScanReport.outputDirectory == nil {
            let removed = Set(outcome.succeeded.map(\.id))
            Task.detached(priority: .utility) { ScanStore.forget(removed) }
        }

        history.insert(contentsOf: outcome.entries.reversed(), at: 0)
        HistoryStore.save(history)
        showToast(Self.cleanToast(for: outcome))
        isCleaning = false
        progressText = ""
        refreshSystemInfo()
    }

    /// Texte de la pastille de fin de nettoyage. Les échecs sont détaillés dans l'Historique.
    static func cleanToast(for outcome: CleanupOutcome) -> Toast {
        let ignored = outcome.failures.count
        let ignoredText = ignored > 0 ? "\(ignored) ignoré\(ignored > 1 ? "s" : "") · voir l'Historique" : nil
        guard !outcome.succeeded.isEmpty else {
            // Musique a été modifiée même si aucun fichier n'est parti : ce n'est pas « rien ».
            if outcome.removedFromMusic > 0 {
                return Toast(symbol: "exclamationmark.circle.fill", title: "Retiré de Musique",
                             detail: "Des fichiers sont restés en place · voir l'Historique", isWarning: true)
            }
            return Toast(symbol: "exclamationmark.circle.fill", title: "Rien n'a bougé", detail: ignoredText, isWarning: true)
        }
        let allTrashed = !outcome.entries.contains { $0.succeeded && $0.method == "Suppression définitive" }
            && outcome.succeeded.allSatisfy { if case .trash = $0.method { true } else { false } }
        let title = outcome.freed > 0
            ? outcome.freed.formattedBytes + (allTrashed ? " à la Corbeille" : " libérés")
            : "C'est fait"
        return Toast(symbol: ignored > 0 ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                     title: title, detail: ignoredText, isWarning: ignored > 0)
    }

    func showToast(_ toast: Toast) {
        self.toast = toast
        AccessibilityNotification.Announcement(toast.title + (toast.detail.map { ", " + $0 } ?? "")).post()
        let id = toast.id
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(toast.isWarning ? 3.5 : 1.8))
            // Une pastille plus récente reste affichée.
            if self?.toast?.id == id { self?.toast = nil }
        }
    }

    // MARK: Albums sur ce Mac

    func setShowsLocalAlbums(_ enabled: Bool) {
        Preferences.shared.showsLocalAlbums = enabled
        if enabled {
            readLocalAlbums()
        } else {
            localAlbums = []
            localAlbumsReadAt = nil
            localAlbumsProblem = nil
            if destination == .localAlbums { destination = .overview }
        }
    }

    func readLocalAlbums() {
        guard !isReadingLocalAlbums else { return }
        isReadingLocalAlbums = true
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                LocalAlbums.readLibrary().map { LocalAlbums.albums(from: $0) }
            }.value
            guard let self else { return }
            self.isReadingLocalAlbums = false
            guard Preferences.shared.showsLocalAlbums else { return }
            switch result {
            case let .success(albums):
                self.localAlbums = albums
                self.localAlbumsProblem = nil
            case let .failure(.unreadable(message)):
                self.localAlbums = []
                self.localAlbumsProblem = message
            }
            self.localAlbumsReadAt = Date()
        }
    }

    /// Retire ces albums de Musique puis met leurs fichiers à la Corbeille (après confirmation dans l'écran).
    func removeLocalAlbums(_ albums: [LocalAlbum]) {
        guard !albums.isEmpty, !isCleaning, keptStoreProblem == nil, ScanReport.outputDirectory == nil else { return }
        isCleaning = true
        progressText = "Retrait de Musique…"
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = LocalAlbums.remove(albums)
            await self?.finishRemovingLocalAlbums(outcome)
        }
    }

    // MARK: Explorateur de disque

    /// Met un élément de l'explorateur à la Corbeille (après confirmation dans l'écran). Juste avant :
    /// git et clés revérifiés, puis `Cleaner` (garde-fou, identité relevée au calcul, Historique).
    func trashExplored(_ node: DiskExplorer.Node) {
        guard !isCleaning, keptStoreProblem == nil, ScanReport.outputDirectory == nil else { return }
        isCleaning = true
        progressText = "Mise à la Corbeille de « \(node.name) »…"
        let ignored = AppSettings.ignoredFolders
        let kept = keptPaths
        Task.detached(priority: .userInitiated) { [weak self] in
            var item = DiskExplorer.item(for: node)
            item.protectedReason = DiskExplorer.refusal(for: node.path, guardrail: PathGuard(), ignored: ignored, kept: kept, deep: true,
                                                        running: DiskExplorer.runningApps())
            let outcome = Cleaner.clean([item])
            await self?.finishTrashExplored(outcome, node: node)
        }
    }

    private func finishTrashExplored(_ outcome: CleanupOutcome, node: DiskExplorer.Node) {
        if !outcome.succeeded.isEmpty {
            explorer.didTrash(node)
            // Ce que l'analyse listait dedans est parti avec lui.
            for (id, item) in items where item.allPaths.contains(where: { $0 == node.path || $0.hasPrefix(node.path + "/") }) {
                items[id] = nil
                selection.remove(id)
            }
        }
        finishClean(outcome, jobs: [], explorerUpdated: true)
    }

    // MARK: Code Intel

    /// Retire le code Intel de ces apps, une à une, sur une copie (après confirmation dans l'écran).
    func stripIntel(_ candidates: [IntelCandidate]) {
        guard !candidates.isEmpty, !isCleaning, keptStoreProblem == nil, ScanReport.outputDirectory == nil,
              let lipo = intel.lipo else { return }
        isCleaning = true
        let report: @Sendable (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.progressText = text }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            var outcome = CleanupOutcome()
            for candidate in candidates {
                report("Code Intel de \(candidate.app.name)…")
                let result = IntelSlices.strip(candidate, tools: IntelSlices.Tools(lipo: lipo))
                outcome.freed += result.freed
                outcome.succeeded += result.succeeded
                outcome.failures += result.failures
                outcome.entries += result.entries
                // Historique enregistré après chaque app : un original à la Corbeille n'est jamais perdu de vue.
                await self?.record(result.entries)
            }
            await self?.finishStripIntel(outcome)
        }
    }

    private func finishStripIntel(_ outcome: CleanupOutcome) {
        explorer.invalidate()
        intel.selection.subtract(outcome.succeeded.compactMap(\.path))
        // La place n'est rendue qu'une fois la Corbeille vidée : les originaux y sont. Un échec peut avoir laissé
        // l'app allégée en place (voir l'Historique) : la pastille ne promet pas « intacte ».
        let done = outcome.succeeded.count
        let failed = outcome.failures.count
        let failures = plural(failed, "échec", "échecs") + " · voir l'Historique"
        let keptAside = outcome.entries.contains { $0.succeeded && ($0.trashedPath?.contains("/CleanMyDev/Originaux/") ?? false) }
        if done == 0 {
            showToast(Toast(symbol: "exclamationmark.circle.fill", title: "Code Intel non retiré", detail: failures, isWarning: true))
        } else {
            let warn = failed > 0 || keptAside
            showToast(Toast(symbol: warn ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                            title: "Code Intel retiré · \(outcome.freed.formattedBytes)",
                            detail: failed > 0 ? failures
                                : keptAside ? "Un original est rangé hors de la Corbeille · voir l'Historique"
                                : "Originaux à la Corbeille : la place revient en la vidant",
                            isWarning: warn))
        }
        isCleaning = false
        progressText = ""
        refreshSystemInfo()
        intel.reload()
        if !uninstaller.apps.isEmpty { uninstaller.reload() }
    }

    private func finishRemovingLocalAlbums(_ outcome: CleanupOutcome) {
        let gone = Set(outcome.succeeded.map(\.id))
        localAlbums.removeAll { gone.contains($0.id) }
        finishClean(outcome, jobs: [])
        // Après un échec, Musique a pu changer en partie : la liste est relue plutôt que devinée.
        if !outcome.failures.isEmpty { readLocalAlbums() }
    }

    // MARK: iCloud Drive

    func setScansICloud(_ enabled: Bool) {
        Preferences.shared.scansICloud = enabled
        if enabled {
            scanICloud()
        } else {
            icloudFiles = []
            icloudScannedAt = nil
            if destination == .icloud { destination = .overview }
        }
    }

    func scanICloud() {
        guard !isScanningICloud else { return }
        isScanningICloud = true
        Task { [weak self] in
            let files = await Task.detached(priority: .utility) { ICloudScanner.scan() }.value
            guard let self else { return }
            self.isScanningICloud = false
            guard Preferences.shared.scansICloud else { return }
            self.icloudFiles = files
            self.icloudScannedAt = Date()
        }
    }

    /// Sort ces fichiers d'iCloud Drive vers `directory` (dossier du Mac ou d'un SSD).
    func moveICloud(_ files: [ICloudFile], to directory: String) {
        // Garde-fou : jamais pendant le mode captures.
        guard ScanReport.outputDirectory == nil else { return }
        let files = files.filter { !movingICloudIDs.contains($0.id) }
        guard !files.isEmpty else { return }
        movingICloudIDs.formUnion(files.map(\.id))
        Task { [weak self] in
            let results = await Task.detached(priority: .userInitiated) { () -> [(ICloudFile, String?)] in
                files.map { file in
                    do {
                        try ICloudScanner.move(file, to: directory)
                        return (file, nil)
                    } catch {
                        return (file, error.localizedDescription)
                    }
                }
            }.value
            guard let self else { return }
            let moved = results.filter { $0.1 == nil }.map(\.0)
            let failed = results.compactMap { $0.1 }
            self.movingICloudIDs.subtract(files.map(\.id))
            self.icloudFiles.removeAll { file in moved.contains { $0.id == file.id } }
            self.volumes = Volumes.mounted()
            self.refreshSystemInfo()
            let place = Volumes.volumeName(for: directory).map { "sur « \($0) »" } ?? "sur ce Mac"
            if failed.isEmpty {
                self.showToast(Toast(symbol: "checkmark.circle.fill",
                                     title: moved.reduce(Int64(0)) { $0 + $1.size }.formattedBytes + " sortis d'iCloud",
                                     detail: "Rangés " + place))
            } else {
                self.showToast(Toast(symbol: "exclamationmark.circle.fill",
                                     title: moved.isEmpty ? "Rien n'a bougé" : plural(moved.count, "fichier déplacé", "fichiers déplacés"),
                                     detail: failed.first, isWarning: true))
            }
        }
    }

    // MARK: Corbeille

    /// Vide la Corbeille en passant par le Finder (`osascript`, hors du fil principal).
    /// Pourquoi le Finder plutôt que FileManager sur ~/.Trash : pas besoin de l'Accès complet
    /// au disque, les éléments verrouillés et les Corbeilles des disques externes (.Trashes)
    /// sont gérés comme avec « Vider la Corbeille » du Finder. Seule l'autorisation
    /// d'Automatisation (piloter le Finder) est demandée, une fois.
    func emptyTrash() {
        guard !isEmptyingTrash, !isCleaning, keptStoreProblem == nil else { return }
        // Garde-fou : jamais pendant les tests, les fixtures ou le mode captures.
        guard !Paths.isOverridden, ScanReport.outputDirectory == nil else { return }
        isEmptyingTrash = true
        let before = trashSize
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Shell.run("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"], timeout: 600)
            }.value
            guard let self else { return }
            self.isEmptyingTrash = false
            if result.succeeded {
                let freed = before.map { " · \($0.formattedBytes) libérés" } ?? ""
                self.showToast(Toast(symbol: "checkmark.circle.fill", title: "Corbeille vidée" + freed))
            } else if result.stderr.contains("-128") {
                // Annulé dans le Finder : rien à signaler.
            } else {
                // -1743 : Automatisation refusée. Le Finder reste la voie de secours.
                self.openTrash()
                self.showToast(Toast(symbol: "exclamationmark.circle.fill", title: "Corbeille non vidée",
                                     detail: result.stderr.contains("-1743")
                                        ? "Autorisez CleanMyDev à piloter le Finder, ou videz-la depuis le Finder."
                                        : "Videz-la depuis le Finder.",
                                     isWarning: true))
            }
            self.refreshSystemInfo()
            // APFS met à jour l'espace libre avec un léger retard.
            try? await Task.sleep(for: .seconds(1.5))
            self.refreshSystemInfo()
        }
    }

    /// La liste des dossiers ignorés a changé : ce qu'ils contiennent quitte tout de suite les listes et le bac,
    /// et ce qui contient l'un d'eux est protégé (ou libéré s'il n'est plus ignoré).
    func dropIgnoredItems() {
        let ignored = AppSettings.ignoredFolders
        let gone = items.values.filter { AppSettings.isIgnored($0.allPaths, in: ignored) }.map(\.id)
        let goneEnvs = families.flatMap(\.environments).map(\.path).filter { AppSettings.isIgnored([$0], in: ignored) }
        localAlbums.removeAll { AppSettings.isIgnored($0.item.allPaths, in: ignored) }
        for id in gone { items[id] = nil; selection.remove(id) }
        refreshKeptProtection()
        pruneFamilies(removedRoots: goneEnvs)
        persistScan()
    }

    /// Recalcule les projets après la disparition d'éléments ou d'environnements.
    private func pruneFamilies(removedRoots: [String]) {
        families = families.map { family in
            var f = family
            f.environments = f.environments.map { env in
                var e = env
                // Un élément gardé reste rattaché à son projet, pour revenir s'il n'est plus gardé.
                e.itemIDs = e.itemIDs.filter { items[$0] != nil || keptItems[$0] != nil }
                e.artifactsSize = e.itemIDs.compactMap { items[$0] }.filter { $0.ruleID.hasPrefix("artifact-") }.reclaimableSize
                return e
            }.filter { !removedRoots.contains($0.path) }
            return f
        }.filter { !$0.environments.isEmpty }
    }

    func restore(_ entry: HistoryEntry) {
        if let error = Cleaner.restore(entry) {
            restoreMessage = error
            return
        }
        if let index = history.firstIndex(where: { $0.id == entry.id }) {
            history[index].restored = true
            HistoryStore.save(history)
        }
        restoreMessage = "« \(entry.title) » a été remis à sa place."
        explorer.invalidate()
        refreshSystemInfo()
    }

    /// Ajoute des entrées à l'historique (désinstallations…).
    func record(_ entries: [HistoryEntry]) {
        guard !entries.isEmpty else { return }
        history.insert(contentsOf: entries.reversed(), at: 0)
        HistoryStore.save(history)
        refreshSystemInfo()
    }

    func clearHistory() {
        history = []
        HistoryStore.save(history)
    }

    // MARK: Simulateurs et machines virtuelles

    func refreshRunningTasks() async {
        let (procs, sims) = await Task.detached(priority: .utility) { () -> ([VirtualizationMonitor.ProcessInfoLine], [VirtualizationMonitor.BootedSimulator]) in
            let procs = VirtualizationMonitor.processes()
            return (procs, VirtualizationMonitor.bootedSimulators(processes: procs))
        }.value
        runningTasks = VirtualizationMonitor.snapshot(processes: procs, simulators: sims)
        stoppingTaskIDs.formIntersection(runningTasks.map(\.id))
    }

    /// Surveille en continu, plus souvent quand l'écran est ouvert.
    func startMonitoringRunningTasks() {
        guard monitorTask == nil, ScanReport.outputDirectory == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshRunningTasks()
                let fast = self?.destination == .running
                try? await Task.sleep(for: .seconds(fast ? 3 : 15))
            }
        }
    }

    func stop(_ task: RunningTask) {
        guard !stoppingTaskIDs.contains(task.id) else { return }
        stoppingTaskIDs.insert(task.id)
        runningTaskMessage = nil
        if case let .quitApp(bundleID) = task.stop {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { app.terminate() }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                await self?.refreshRunningTasks()
                try? await Task.sleep(for: .seconds(4))
                await self?.refreshRunningTasks()
                guard let self, self.runningTasks.contains(where: { $0.id == task.id }) else { return }
                self.stoppingTaskIDs.remove(task.id)
                self.runningTaskMessage = "« \(task.name) » n'a pas encore quitté : il attend peut-être une réponse dans sa fenêtre."
            }
            return
        }
        let stop = task.stop
        let name = task.name
        Task { [weak self] in
            let error = await Task.detached(priority: .userInitiated) { VirtualizationMonitor.stop(stop) }.value
            if let error, !error.isEmpty {
                self?.runningTaskMessage = "« \(name) » n'a pas pu être arrêté : \(error)"
                self?.stoppingTaskIDs.remove(task.id)
            }
            try? await Task.sleep(for: .seconds(1))
            await self?.refreshRunningTasks()
        }
    }

    func stopAllSimulators() {
        for task in runningTasks where task.kind == .simulator { if case .simctl = task.stop { stop(task) } }
    }

    // MARK: Finder

    func reveal(_ item: CleanupItem) {
        guard let path = item.path else { return }
        reveal(path: path)
    }

    func reveal(path: String) {
        if Paths.lexists(path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            let parent = (path as NSString).deletingLastPathComponent
            NSWorkspace.shared.open(URL(fileURLWithPath: parent))
        }
    }

    func openTrash() {
        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
    }
}

struct ScanBatch: Sendable {
    var categories: [CleanupCategory]
    var items: [CleanupItem]
    var families: [ProjectFamily]?
    var partial: Bool
}
