import AppKit
import Foundation

/// Réglages persistants.
enum AppSettings {
    static let extraRootsKey = "extraProjectRoots"

    /// Dossiers de projets ajoutés par l'utilisateur (ex. un SSD externe).
    static var extraRoots: [String] {
        get { UserDefaults.standard.stringArray(forKey: extraRootsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: extraRootsKey) }
    }

    static let ignoredFoldersKey = "ignoredFolders"

    /// Dossiers que l'analyse ne parcourt jamais (Réglages › Dossiers ignorés).
    static var ignoredFolders: [String] {
        get { UserDefaults.standard.stringArray(forKey: ignoredFoldersKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: ignoredFoldersKey) }
    }

    /// Vrai si l'un des chemins est un dossier ignoré ou se trouve dedans.
    static func isIgnored(_ paths: [String], in folders: [String] = ignoredFolders) -> Bool {
        guard !folders.isEmpty else { return false }
        return paths.contains { path in
            folders.contains { folder in path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }
        }
    }

    static let ignoredReason = "Dossier ignoré dans les Réglages"
    static let containsIgnoredReason = "Contient un dossier ignoré dans les Réglages"

    /// Motif de protection si l'un des chemins est dans un dossier ignoré, ou en contient un (il partirait avec lui).
    static func ignoredReason(for paths: [String], in folders: [String] = ignoredFolders) -> String? {
        if isIgnored(paths, in: folders) { return ignoredReason }
        let holds = paths.contains { path in folders.contains { $0.hasPrefix(path.hasSuffix("/") ? path : path + "/") } }
        return holds ? containsIgnoredReason : nil
    }

    /// Refuse les racines dangereuses comme dossier de projets supplémentaire.
    static func validateExtraRoot(_ path: String) -> String? {
        let p = (path as NSString).standardizingPath
        let forbidden = ["/", "/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/private", "/Users",
                         "/Volumes", "/opt", NSHomeDirectory(), NSHomeDirectory() + "/Library"]
        if forbidden.contains(p) { return "Ce dossier est trop large ou protégé." }
        if p.hasPrefix("/System/") || p.hasPrefix(NSHomeDirectory() + "/Library/") { return "Dossier système refusé." }
        if p.split(separator: "/").count < 2 { return "Choisissez un dossier plus précis." }
        return nil
    }
}

/// Espace disque du volume de démarrage.
struct DiskInfo: Sendable, Equatable {
    var total: Int64
    var available: Int64
    var availableImportant: Int64
    var volumeName: String

    var used: Int64 { max(0, total - available) }
    var purgeable: Int64 { max(0, availableImportant - available) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func current() -> DiskInfo? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]
        guard let values = try? url.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity else { return nil }
        let available = Int64(values.volumeAvailableCapacity ?? 0)
        return DiskInfo(total: Int64(total), available: available,
                        availableImportant: values.volumeAvailableCapacityForImportantUsage ?? available,
                        volumeName: values.volumeLocalizedName ?? "Macintosh HD")
    }
}

/// Détection de l'Accès complet au disque (TCC) : on tente de lire un dossier protégé.
enum FullDiskAccess {
    static var probes: [String] {
        let home = NSHomeDirectory()
        return [home + "/Library/Safari", home + "/Library/Containers/com.apple.stocks",
                home + "/Library/Containers/com.apple.Safari", home + "/.Trash",
                home + "/Library/Application Support/com.apple.TCC", home + "/Library/Mail"]
    }

    static var isGranted: Bool {
        for probe in probes {
            if (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil { return true }
        }
        return false
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Taille de la Corbeille (lisible seulement avec l'Accès complet au disque).
enum TrashInfo {
    static func size() -> Int64? {
        let path = NSHomeDirectory() + "/.Trash"
        guard (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil else { return nil }
        var total = SizeCalculator.size(of: path).bytes
        // Corbeilles des disques externes (les fichiers supprimés d'un SSD restent sur le SSD).
        for volume in Volumes.mounted() {
            let volumeTrash = volume.path + "/.Trashes/\(getuid())"
            if (try? FileManager.default.contentsOfDirectory(atPath: volumeTrash)) != nil {
                total += SizeCalculator.size(of: volumeTrash).bytes
            }
        }
        return total
    }
}

/// L'app tourne-t-elle depuis un emplacement translocalisé (quarantaine) ?
enum AppLocation {
    static var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    /// Relance l'app : macOS n'applique l'Accès complet au disque qu'au lancement suivant.
    @MainActor static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
