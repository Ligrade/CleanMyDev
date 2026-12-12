import AppKit
import SwiftUI

/// Mode diagnostic : `CleanMyDev --scan-report <dossier>` lance une analyse en lecture seule,
/// écrit un résumé texte et des captures de l'interface rendues hors écran, puis quitte.
/// Aucun nettoyage n'est jamais effectué dans ce mode.
@MainActor
enum ScanReport {
    static var outputDirectory: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--scan-report") else { return nil }
        return i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory()
    }

    static func run(model: AppModel, to directory: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let start = Date()
        model.scanAll()
        Task { @MainActor in
            while model.isScanning { try? await Task.sleep(for: .milliseconds(200)) }
            let elapsed = Date().timeIntervalSince(start)
            var lines = ["Analyse terminée en \(String(format: "%.1f", elapsed)) s",
                         "Total : \(model.grandTotal.formattedBytes) · sans risque : \(model.safeGrandTotal.formattedBytes)",
                         "Accès complet au disque : \(model.hasFullDiskAccess ? "oui" : "non")"]
            for probe in FullDiskAccess.probes {
                do { _ = try FileManager.default.contentsOfDirectory(atPath: probe); lines.append("  sonde OK : \(probe)") }
                catch { lines.append("  sonde refusée : \(probe) — \((error as NSError).localizedDescription)") }
            }
            lines.append("")
            for category in CleanupCategory.allCases {
                lines.append("## \(category.title) — \(model.total(of: category).formattedBytes)")
                for group in model.groups(in: category) {
                    lines.append("  [\(group.name)] \(group.total.formattedBytes)")
                    for item in group.items.prefix(12) {
                        var flags = [item.safety.label]
                        if model.selection.contains(item.id) { flags.append("présélectionné") }
                        if let p = item.protectedReason { flags.append("PROTÉGÉ: " + p) }
                        if !item.method.isRestorable { flags.append(item.method.label) }
                        lines.append("    - \(item.title) · \(item.size.formattedBytes) · \(flags.joined(separator: ", ")) · \(item.path.map { Paths.abbreviate($0) } ?? "")")
                    }
                    if group.items.count > 12 { lines.append("    … \(group.items.count - 12) de plus") }
                }
            }
            lines.append("")
            lines.append("## Familles de projets")
            for family in model.families {
                lines.append("  \(family.name) (\(family.environments.count) env.) \(family.totalArtifacts.formattedBytes)")
                for env in family.environments {
                    lines.append("    · \(env.kind.label) \(Paths.abbreviate(env.path)) — \(env.git?.summary ?? "pas de git")")
                }
            }
            lines.append("")
            lines.append("## Applications (disque interne) — restes trouvés, lecture seule")
            let apps = AppUninstaller.listApps()
            lines.append("  \(apps.count) apps désinstallables")
            for app in apps {
                let found = AppUninstaller.leftovers(for: app, installed: apps)
                let total = found.reduce(0) { $0 + $1.size }
                lines.append("  \(app.name) [\(app.bundleID)] team=\(app.teamID ?? "-") · \(found.count) restes · \(total.formattedBytes)")
                for item in found.prefix(8) {
                    lines.append("      - \(item.size.formattedBytes) · \(item.safety.label)\(item.method.isActionable ? "" : " · affichage seul") · \(Paths.abbreviate(item.path ?? ""))")
                }
            }
            try? lines.joined(separator: "\n").write(toFile: directory + "/rapport.txt", atomically: true, encoding: .utf8)

            // iCloud Drive : liste en lecture seule (aucun déplacement en mode captures), réglage remis ensuite.
            let scansICloud = Preferences.shared.scansICloud
            Preferences.shared.scansICloud = true
            model.scanICloud()
            try? await Task.sleep(for: .milliseconds(300))
            while model.isScanningICloud { try? await Task.sleep(for: .milliseconds(200)) }
            model.destination = .icloud
            await snapshot(model: model, to: directory + "/23-icloud.png")
            model.destination = .overview
            await snapshot(model: model, to: directory + "/24-vue-ensemble-icloud.png")
            await snapshot(AnyView(CategoryInfoCard(info: .icloud).background(.background)), size: NSSize(width: 320, height: 320), to: directory + "/25-fiche-icloud.png")
            Preferences.shared.scansICloud = scansICloud
            let shots: [(String, SidebarDestination)] = [
                ("1-vue-ensemble", .overview), ("2-projets", .category(.projects)), ("3-ia-claude", .category(.aiTools)),
                ("4-xcode", .category(.xcode)), ("5-caches-dev", .category(.devCaches)), ("6-restes-apps", .category(.orphans)),
                ("7-historique", .history), ("8-applications", .apps), ("9-tout-le-classement", .all), ("22-outils-polices", .category(.installed)),
            ]
            model.uninstaller.reload()
            while model.uninstaller.apps.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            if let discord = model.uninstaller.apps.first(where: { $0.name.localizedCaseInsensitiveContains("Brave") }) ?? model.uninstaller.apps.first {
                model.uninstaller.select(discord.path)
                while model.uninstaller.isSearchingLeftovers { try? await Task.sleep(for: .milliseconds(100)) }
            }
            for (name, destination) in shots {
                model.destination = destination
                await snapshot(model: model, to: directory + "/\(name).png")
            }
            // Le récapitulatif du panier (une feuille, donc rendu à part) et la vue d'ensemble en sombre.
            await snapshot(AnyView(CartSheet().environment(model)), size: NSSize(width: 600, height: 640), to: directory + "/10-bac.png")
            model.destination = .overview
            await snapshot(model: model, to: directory + "/11-vue-ensemble-sombre.png", dark: true)
            // Fenêtre à sa largeur minimale : rien ne doit s'écraser.
            for (name, destination) in [("11b-etroit-vue-ensemble", SidebarDestination.overview), ("12-etroit-applications", .apps), ("13-etroit-classement", .all), ("14-etroit-projets", .category(.projects))] {
                model.destination = destination
                await snapshot(model: model, to: directory + "/\(name).png", dark: true, width: 980)
            }
            await model.refreshRunningTasks()
            model.destination = .running
            await snapshot(model: model, to: directory + "/16-simulateurs-en-cours.png")
            await snapshot(AnyView(CategoryInfoCard(category: .projects).background(.background)), size: NSSize(width: 320, height: 300), to: directory + "/17-fiche-projets.png")
            await snapshot(AnyView(SettingsView().environment(model)), size: NSSize(width: 600, height: 560), to: directory + "/15-reglages.png")
            // Gros fichiers (ligne « Garder ») et état vide léger, rendu seul.
            model.destination = .category(.largeFiles)
            await snapshot(model: model, to: directory + "/20-gros-fichiers.png")
            await snapshot(AnyView(NothingHereView(detail: "Changez les filtres ou la recherche.").background(.background)),
                           size: NSSize(width: 600, height: 320), to: directory + "/21-etat-vide.png")
            // Pastilles de confirmation, rendues seules (aucun nettoyage ni vidage réel).
            let toasts: [(String, AppModel.Toast, Bool)] = [
                ("30-pastille-nettoyage", AppModel.Toast(symbol: "checkmark.circle.fill", title: "4,08 Go à la Corbeille"), false),
                ("31-pastille-ignores", AppModel.Toast(symbol: "exclamationmark.circle.fill", title: "3,2 Go à la Corbeille",
                                                       detail: "2 ignorés · voir l'Historique", isWarning: true), false),
                ("32-pastille-corbeille-sombre", AppModel.Toast(symbol: "checkmark.circle.fill", title: "Corbeille vidée · 12,4 Go libérés"), true),
            ]
            for (name, toast, dark) in toasts {
                await snapshot(AnyView(ToastView(toast: toast).padding(40).frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)),
                               size: NSSize(width: 520, height: 180), to: directory + "/\(name).png", dark: dark)
            }
            NSApp.terminate(nil)
        }
    }

    private static func snapshot(model: AppModel, to path: String, dark: Bool = false, width: CGFloat = 1320) async {
        await snapshot(AnyView(ContentView().environment(model)), size: NSSize(width: width, height: 860), to: path, dark: dark)
    }

    private static func snapshot(_ view: AnyView, size: NSSize, to path: String, dark: Bool = false) async {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(900))
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        window.orderOut(nil)
    }
}
