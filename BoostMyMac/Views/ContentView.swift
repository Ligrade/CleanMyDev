import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } detail: {
            Group {
                switch model.destination ?? .overview {
                case .overview: DashboardView()
                case .all: ItemBrowser(scope: nil)
                case .category(.projects): ProjectsView()
                case let .category(category): CategoryView(category: category)
                case .apps: AppsView()
                case .running: RunningView()
                case .history: HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if showsCartBar { CartBar() }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.isScanning {
                    Button("Arrêter l'analyse", systemImage: "stop.fill") { model.cancelScan() }
                } else {
                    Button("Analyser", systemImage: "arrow.clockwise") { model.scanAll() }
                        .help("Analyser le Mac (⌘R)")
                        .disabled(model.isCleaning)
                }
            }
        }
        // Chaque écran porte déjà son titre : pas de doublon dans la barre d'outils.
        .toolbar(removing: .title)
        .sheet(isPresented: $model.showingCart) { CartSheet() }
        .sheet(item: $model.lastOutcome) { OutcomeSheet(outcome: $0) }
    }

    /// Le bac reste au même endroit dès qu'il y a quelque chose à montrer.
    private var showsCartBar: Bool {
        model.phase != .idle || !model.cart.isEmpty || model.isCleaning
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.destination) {
            Section {
                Label("Vue d'ensemble", systemImage: "gauge.with.dots.needle.50percent")
                    .tag(SidebarDestination.overview)
                Label("Tout le classement", systemImage: "list.number")
                    .tag(SidebarDestination.all)
            }
            Section("Développement") {
                row(.projects)
                row(.aiTools)
                row(.xcode)
                row(.devCaches)
            }
            Section("Mac") {
                HStack {
                    Label {
                        Text("Applications")
                    } icon: {
                        Image(systemName: "app.badge.checkmark").foregroundStyle(Theme.accent)
                    }
                    Spacer()
                    if !model.uninstallJobs.isEmpty {
                        Image(systemName: "tray.full.fill").font(.caption).foregroundStyle(Theme.accent)
                            .help("Des apps sont dans le bac")
                    }
                }
                .tag(SidebarDestination.apps)
                row(.orphans)
                row(.systemJunk)
                row(.largeFiles)
            }
            Section("Suivi") {
                HStack {
                    Label {
                        Text("Simulateurs en cours")
                    } icon: {
                        Image(systemName: "play.rectangle.on.rectangle").foregroundStyle(Theme.accent)
                    }
                    Spacer()
                    if !model.runningTasks.isEmpty {
                        Text("\(model.runningTasks.count)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .tag(SidebarDestination.running)
                Label("Historique", systemImage: "clock.arrow.circlepath")
                    .tag(SidebarDestination.history)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if let disk = model.disk {
                    diskRow(name: disk.volumeName, symbol: "internaldrive", available: disk.available,
                            used: disk.used, total: disk.total, tint: Theme.accent)
                }
                ForEach(model.volumes) { volume in
                    diskRow(name: volume.name, symbol: "externaldrive", available: volume.available,
                            used: volume.used, total: volume.total, tint: Theme.accent2, dimmed: !volume.isEnabled)
                }
                Text("by Ligrade · version \(Self.version)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, Theme.Space.xs)
            }
            .padding(Theme.Space.m)
        }
    }

    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.1"

    private func diskRow(name: String, symbol: String, available: Int64, used: Int64, total: Int64,
                         tint: Color, dimmed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.caption).foregroundStyle(.secondary)
                Text(name).font(.caption.weight(.medium)).lineLimit(1)
                Spacer()
                Text(available.formattedBytes + " libres").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            StorageBar(used: used, total: total, tint: tint)
        }
        .opacity(dimmed ? 0.45 : 1)
        .help(dimmed ? "Disque non analysé (activez-le dans les Réglages)." : "")
    }

    private func row(_ category: CleanupCategory) -> some View {
        HStack {
            Label {
                Text(category.title)
            } icon: {
                Image(systemName: category.symbol).foregroundStyle(Theme.color(for: category))
            }
            Spacer()
            if model.scanningCategories.contains(category) {
                ProgressView().controlSize(.mini)
            } else if Preferences.shared.showsSidebarSizes {
                let total = model.total(of: category)
                if total > 0 {
                    Text(total.formattedBytes)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .tag(SidebarDestination.category(category))
    }
}
