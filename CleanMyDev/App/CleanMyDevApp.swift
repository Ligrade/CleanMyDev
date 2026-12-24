import AppKit
import SwiftUI

/// Refuse de quitter pendant un nettoyage : une app à moitié remplacée ou un Historique non écrit ne doit pas arriver.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.isCleaning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Nettoyage en cours"
        alert.informativeText = "CleanMyDev pourra quitter une fois le nettoyage terminé."
        alert.addButton(withTitle: "OK")
        alert.runModal()
        return .terminateCancel
    }
}

@main
struct CleanMyDevApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        // Avant tout chargement : reprendre les données de l'ancien nom (BoostMyMac).
        LegacyMigration.run()
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup("CleanMyDev") {
            ContentView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 640)
                .tint(Theme.accent)
                .task {
                    delegate.model = model
                    Preferences.shared.applyAppearance()
                    model.startMonitoringRunningTasks()
                    if let dir = ScanReport.outputDirectory {
                        ScanReport.run(model: model, to: dir)
                    } else {
                        model.scanOnLaunchIfNeeded()
                    }
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Analyser") { model.scanAll() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isScanning || model.isCleaning)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .tint(Theme.accent)
        }
    }
}
