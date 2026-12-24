import Foundation

/// Un disque externe branché (SSD, disque USB…) que CleanMyDev peut analyser.
struct VolumeInfo: Identifiable, Sendable, Hashable {
    var path: String
    var name: String
    /// Identifiant stable du volume (UUID), pour mémoriser les réglages même s'il change de nom.
    var key: String
    var total: Int64
    var available: Int64
    var isEnabled: Bool

    var id: String { key }
    var used: Int64 { max(0, total - available) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

enum Volumes {
    static let disabledKey = "disabledVolumes"
    static let knownAppsKey = "volumeBundleIDs"
    private static let knownAppNamesKey = "volumeAppNames"

    /// Dossiers système d'un volume, jamais parcourus ni supprimés.
    static let systemEntries: Set<String> = [
        ".Spotlight-V100", ".fseventsd", ".Trashes", ".DocumentRevisions-V100", ".TemporaryItems",
        ".PKInstallSandboxManager", ".PKInstallSandboxManager-SystemSoftware", ".MobileBackups",
        ".HFS+ Private Directory Data\r", ".vol", ".VolumeIcon.icns", ".com.apple.timemachine.donotpresent",
        "Backups.backupdb", "System", "Library", "Applications", "Users", "private", "usr", "bin", "sbin", "cores",
    ]

    /// Volumes locaux, modifiables, hors disque de démarrage. Vide en mode test (CLEANMYDEV_HOME)
    /// sauf si CLEANMYDEV_VOLUMES liste des dossiers (séparés par « : »).
    static func mounted() -> [VolumeInfo] {
        if Paths.isOverridden {
            let list = ProcessInfo.processInfo.environment["CLEANMYDEV_VOLUMES"] ?? ""
            return list.split(separator: ":").map(String.init).filter(Paths.isDirectory).map {
                VolumeInfo(path: $0, name: ($0 as NSString).lastPathComponent, key: $0, total: 0, available: 0, isEnabled: true)
            }
        }
        let keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeIsRootFileSystemKey, .volumeIsReadOnlyKey,
                                      .volumeIsBrowsableKey, .volumeLocalizedNameKey, .volumeUUIDStringKey,
                                      .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        let disabled = Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? [])
        return urls.compactMap { url in
            let path = url.path
            guard path.hasPrefix("/Volumes/"), let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            guard v.volumeIsLocal == true, v.volumeIsRootFileSystem != true, v.volumeIsReadOnly != true,
                  v.volumeIsBrowsable != false else { return nil }
            // Un clone système (« Macintosh HD - Data » d'un autre Mac…) n'est pas un disque de données.
            if Paths.isDirectory(path + "/System/Library/CoreServices") { return nil }
            let key = v.volumeUUIDString ?? path
            return VolumeInfo(path: path, name: v.volumeLocalizedName ?? url.lastPathComponent, key: key,
                              total: Int64(v.volumeTotalCapacity ?? 0), available: Int64(v.volumeAvailableCapacity ?? 0),
                              isEnabled: !disabled.contains(key))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Racines des volumes que l'utilisateur laisse analyser.
    static var enabledRoots: [String] { mounted().filter(\.isEnabled).map(\.path) }

    static func setEnabled(_ enabled: Bool, key: String) {
        var disabled = Set(UserDefaults.standard.stringArray(forKey: disabledKey) ?? [])
        if enabled { disabled.remove(key) } else { disabled.insert(key) }
        UserDefaults.standard.set(Array(disabled).sorted(), forKey: disabledKey)
    }

    /// Volume externe qui contient ce chemin (nom affiché), ou nil s'il est sur le Mac.
    static func volumeName(for path: String) -> String? {
        guard path.hasPrefix("/Volumes/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        return parts.count >= 2 ? String(parts[1]) : nil
    }

    // MARK: Apps installées sur les disques externes

    /// Apps rangées sur un volume (jusqu'à 4 niveaux), sans entrer dans les dossiers système.
    static func appPaths(onVolume root: String, maxDepth: Int = 4) -> [String] {
        var paths: [String] = []
        let fm = FileManager.default
        func visit(_ dir: String, depth: Int) {
            guard let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for child in children {
                if depth == 0 && child == "Backups.backupdb" { continue }
                if child.hasPrefix(".") || child == "node_modules" { continue }
                let full = dir + "/" + child
                if Paths.isSymlink(full) || !Paths.isDirectory(full) { continue }
                if child.hasSuffix(".app") {
                    paths.append(full)
                    continue
                }
                if depth < maxDepth { visit(full, depth: depth + 1) }
            }
        }
        visit(root, depth: 0)
        return paths
    }

    static func appBundleIDs(onVolume root: String, maxDepth: Int = 4) -> Set<String> {
        Set(appPaths(onVolume: root, maxDepth: maxDepth).compactMap { Bundle(path: $0)?.bundleIdentifier?.lowercased() })
    }

    /// Apps vues sur les volumes, y compris ceux débranchés aujourd'hui (identifiants et noms mémorisés).
    /// Évite de prendre pour « restes » les réglages d'une app installée sur un SSD non branché.
    /// `paths` : seulement celles des volumes branchés.
    static func knownExternalApps() -> (bundleIDs: Set<String>, names: Set<String>, paths: [String]) {
        let defaults = UserDefaults.standard
        var ids = Paths.isOverridden ? [:] : (defaults.dictionary(forKey: knownAppsKey) as? [String: [String]]) ?? [:]
        var names = Paths.isOverridden ? [:] : (defaults.dictionary(forKey: knownAppNamesKey) as? [String: [String]]) ?? [:]
        var paths: [String] = []
        for volume in mounted() {
            let apps = appPaths(onVolume: volume.path)
            paths += apps
            ids[volume.key] = Set(apps.compactMap { Bundle(path: $0)?.bundleIdentifier?.lowercased() }).sorted()
            names[volume.key] = Set(apps.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }).sorted()
        }
        if !Paths.isOverridden {
            defaults.set(ids, forKey: knownAppsKey)
            defaults.set(names, forKey: knownAppNamesKey)
        }
        return (Set(ids.values.flatMap { $0 }), Set(names.values.flatMap { $0 }), paths)
    }
}
