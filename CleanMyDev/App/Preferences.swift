import AppKit
import Observation
import SwiftUI

/// Réglages de personnalisation, gardés dans les préférences de l'utilisateur.
@MainActor
@Observable
final class Preferences {
    static let shared = Preferences()

    enum Accent: String, CaseIterable, Identifiable {
        case indigo, blue, violet, pink, orange, green, graphite
        var id: String { rawValue }

        var name: String {
            switch self {
            case .indigo: "Indigo"
            case .blue: "Bleu"
            case .violet: "Violet"
            case .pink: "Rose"
            case .orange: "Orange"
            case .green: "Vert"
            case .graphite: "Graphite"
            }
        }

        var color: Color {
            switch self {
            case .indigo: Color(red: 0.36, green: 0.42, blue: 1.0)
            case .blue: Color(red: 0.0, green: 0.48, blue: 1.0)
            case .violet: Color(red: 0.62, green: 0.40, blue: 0.96)
            case .pink: Color(red: 0.96, green: 0.33, blue: 0.56)
            case .orange: Color(red: 0.98, green: 0.55, blue: 0.16)
            case .green: Color(red: 0.20, green: 0.70, blue: 0.40)
            case .graphite: Color(red: 0.52, green: 0.54, blue: 0.58)
            }
        }
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }

        var name: String {
            switch self {
            case .system: "Automatique"
            case .light: "Clair"
            case .dark: "Sombre"
            }
        }

        var nsAppearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    enum LaunchScan: String, CaseIterable, Identifiable {
        case keep, ifOld, always
        var id: String { rawValue }

        var name: String {
            switch self {
            case .keep: "Reprendre la dernière analyse"
            case .ifOld: "Relancer si elle date de plus d'un jour"
            case .always: "Toujours relancer"
            }
        }
    }

    var accent: Accent { didSet { save(accent.rawValue, "accent") } }
    var appearance: Appearance { didSet { save(appearance.rawValue, "appearance"); applyAppearance() } }
    var defaultSort: ItemSort { didSet { save(defaultSort.rawValue, "defaultSort") } }
    var launchScan: LaunchScan { didSet { save(launchScan.rawValue, "launchScan") } }
    var showsSidebarSizes: Bool { didSet { save(showsSidebarSizes, "showsSidebarSizes") } }
    /// Rien n'est coché d'office (nouvelle clé : l'ancien réglage, activé par défaut, est ignoré).
    var preselectsSafe: Bool { didSet { save(preselectsSafe, "preselectsSafe2") } }
    /// Lister les plus gros fichiers d'iCloud Drive (désactivé par défaut).
    var scansICloud: Bool { didSet { save(scansICloud, "scansICloud") } }
    /// Lister les albums de Musique dont les fichiers sont sur ce Mac (désactivé par défaut).
    var showsLocalAlbums: Bool { didSet { save(showsLocalAlbums, "showsLocalAlbums") } }

    private let defaults = UserDefaults.standard
    private static let prefix = "pref."

    private init() {
        let d = UserDefaults.standard
        func string(_ key: String) -> String? { d.string(forKey: Self.prefix + key) }
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: Self.prefix + key) as? Bool ?? fallback }
        accent = string("accent").flatMap(Accent.init) ?? .indigo
        appearance = string("appearance").flatMap(Appearance.init) ?? .system
        defaultSort = string("defaultSort").flatMap(ItemSort.init) ?? .recommended
        launchScan = string("launchScan").flatMap(LaunchScan.init) ?? .keep
        showsSidebarSizes = bool("showsSidebarSizes", true)
        preselectsSafe = bool("preselectsSafe2", false)
        scansICloud = bool("scansICloud", false)
        showsLocalAlbums = bool("showsLocalAlbums", false)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: Self.prefix + key)
    }

    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }

    func resetPersonalization() {
        accent = .indigo
        appearance = .system
        defaultSort = .recommended
        showsSidebarSizes = true
        preselectsSafe = false
    }
}
