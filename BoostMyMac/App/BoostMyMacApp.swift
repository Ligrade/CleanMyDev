import SwiftUI

@main
struct BoostMyMacApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("BoostMyMac") {
            ContentView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 640)
                .tint(Theme.accent)
                .task {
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
                    .disabled(model.isScanning)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .tint(Theme.accent)
        }
    }
}
