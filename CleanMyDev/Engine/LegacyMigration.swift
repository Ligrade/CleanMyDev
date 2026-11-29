import Foundation

/// L'app s'appelait BoostMyMac. Au premier lancement sous le nouveau nom, on reprend
/// sa dernière analyse, son historique et ses réglages, puis on retire l'ancien nom du disque.
enum LegacyMigration {
    static let oldBundleID = "fr.dynamicpage.BoostMyMac"

    static func run() {
        guard !Paths.isOverridden else { return }
        let fm = FileManager.default
        let support = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let old = support.appendingPathComponent("BoostMyMac")
        let new = support.appendingPathComponent("CleanMyDev")

        if fm.fileExists(atPath: old.path) {
            try? fm.createDirectory(at: new, withIntermediateDirectories: true)
            for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] {
                let target = new.appendingPathComponent(name)
                if !fm.fileExists(atPath: target.path) {
                    try? fm.moveItem(at: old.appendingPathComponent(name), to: target)
                }
            }
            if ((try? fm.contentsOfDirectory(atPath: old.path)) ?? []).isEmpty {
                try? fm.removeItem(at: old)
            }
        }

        let defaults = UserDefaults.standard
        if let legacy = defaults.persistentDomain(forName: oldBundleID) {
            for (key, value) in legacy where key.hasPrefix("pref.") && defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
            defaults.removePersistentDomain(forName: oldBundleID)
        }
    }
}
