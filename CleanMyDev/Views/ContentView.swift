import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmEmptyTrash = false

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
                case .icloud: ICloudView()
                case .history: HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Pastille de confirmation, au-dessus du bac, sans bloquer les clics.
            .overlay(alignment: .bottom) {
                ZStack {
                    if let toast = model.toast {
                        ToastView(toast: toast)
                            .id(toast.id)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
                    }
                }
                .padding(.bottom, Theme.Space.xxl)
                .allowsHitTesting(false)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.3), value: model.toast?.id)
            }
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
                Button("Vider la Corbeille", systemImage: model.trashSize == 0 ? "trash" : "trash.fill") {
                    confirmEmptyTrash = true
                }
                .help(trashHelp)
                // Taille inconnue (sans Accès complet au disque) : le bouton reste utilisable.
                .disabled(model.trashSize == 0 || model.isEmptyingTrash || model.isCleaning)
            }
        }
        .confirmationDialog("Vider la Corbeille ?", isPresented: $confirmEmptyTrash, titleVisibility: .visible) {
            Button("Vider la Corbeille", role: .destructive) { model.emptyTrash() }
        } message: {
            Text(trashMessage)
        }
        // Chaque écran porte déjà son titre : pas de doublon dans la barre d'outils.
        .toolbar(removing: .title)
        .sheet(isPresented: $model.showingCart) { CartSheet() }
    }

    private var trashHelp: String {
        if model.trashSize == 0 { return "La Corbeille est vide" }
        return "Vider la Corbeille" + (model.trashSize.map { " · \($0.formattedBytes)" } ?? "")
    }

    private var trashMessage: String {
        let size = model.trashSize.map { "Ses \($0.formattedBytes) seront effacés définitivement." }
            ?? "Son contenu sera effacé définitivement."
        return size + " Ce qui s'y trouve ne pourra plus être remis en place depuis l'Historique."
    }

    /// Le bac reste au même endroit dès qu'il y a quelque chose à montrer.
    private var showsCartBar: Bool {
        // iCloud Drive déplace, il ne nettoie pas : sa propre barre remplace le bac.
        if model.destination == .icloud { return false }
        return model.phase != .idle || !model.cart.isEmpty || model.isCleaning
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    // Sections repliables, mémorisées d'un lancement à l'autre.
    @AppStorage("sidebar.devExpanded") private var devExpanded = true
    @AppStorage("sidebar.macExpanded") private var macExpanded = true
    @AppStorage("sidebar.followExpanded") private var followExpanded = true

    var body: some View {
        @Bindable var model = model
        List(selection: $model.destination) {
            Section {
                Label {
                    Text("Vue d'ensemble")
                } icon: {
                    Image(systemName: "gauge.with.dots.needle.50percent").foregroundStyle(Theme.accent)
                }
                .tag(SidebarDestination.overview)
                Label {
                    Text("Tout le classement")
                } icon: {
                    Image(systemName: "list.number").foregroundStyle(Theme.accent2)
                }
                .tag(SidebarDestination.all)
            }
            Section("Développement", isExpanded: $devExpanded) {
                row(.projects)
                row(.aiTools)
                row(.xcode)
                row(.devCaches)
            }
            Section("Mac", isExpanded: $macExpanded) {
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
                if Preferences.shared.scansICloud {
                    HStack {
                        Label {
                            Text("iCloud Drive")
                        } icon: {
                            Image(systemName: "icloud").foregroundStyle(Theme.accent)
                        }
                        Spacer()
                        if model.isScanningICloud {
                            ProgressView().controlSize(.mini)
                        } else if Preferences.shared.showsSidebarSizes, !model.icloudFiles.isEmpty {
                            Text(model.icloudFiles.reduce(Int64(0)) { $0 + $1.size }.formattedBytes)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tag(SidebarDestination.icloud)
                }
            }
            Section("Suivi", isExpanded: $followExpanded) {
                HStack {
                    Label {
                        Text("Simulateurs / émulateurs en cours")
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

    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.8"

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
