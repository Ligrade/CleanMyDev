import AppKit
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
                case .localAlbums: LocalAlbumsView()
                case .explorer: ExplorerView()
                case .intel: IntelView()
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
        // Liste des éléments gardés illisible : rien ne se supprime avant que l'utilisateur l'ait lu.
        .alert("Liste des éléments gardés illisible", isPresented: .constant(model.keptStoreProblem != nil)) {
            Button("J'ai compris") { model.acknowledgeKeptStoreProblem() }
        } message: {
            Text(model.keptStoreProblem ?? "")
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
        // Albums sur ce Mac : sa propre barre, car le retrait passe d'abord par Musique.
        if model.destination == .localAlbums { return false }
        // Applications supprime directement : le bac n'y sert pas.
        if model.destination == .apps { return false }
        // Code Intel : sa propre barre, chaque app est remplacée par une copie allégée.
        if model.destination == .intel { return false }
        return model.phase != .idle || !model.cart.isEmpty || model.isCleaning
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    // Sections repliables, mémorisées d'un lancement à l'autre.
    @AppStorage("sidebar.devExpanded") private var devExpanded = true
    @AppStorage("sidebar.macExpanded") private var macExpanded = true
    // Clé renouvelée : « Suivi » démarre replié, même si l'ancienne valeur était enregistrée.
    @AppStorage("sidebar.followExpanded.v2") private var followExpanded = false
    /// Ordre des sections, choisi en glissant leur titre (ou par clic droit).
    @AppStorage("sidebar.order") private var orderRaw = "dev,mac,follow"
    @State private var dropTarget: SidebarGroup?

    enum SidebarGroup: String, CaseIterable {
        case dev, mac, follow
        var title: String {
            switch self {
            case .dev: "Développement"
            case .mac: "Mac"
            case .follow: "Suivi"
            }
        }
    }

    private var order: [SidebarGroup] {
        var list = orderRaw.split(separator: ",").compactMap { SidebarGroup(rawValue: String($0)) }
        for group in SidebarGroup.allCases where !list.contains(group) { list.append(group) }
        return list.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func move(_ group: SidebarGroup, before target: SidebarGroup?) {
        var list = order.filter { $0 != group }
        if let target, let i = list.firstIndex(of: target) { list.insert(group, at: i) } else { list.append(group) }
        withAnimation(.snappy) { orderRaw = list.map(\.rawValue).joined(separator: ",") }
    }

    private func expanded(_ group: SidebarGroup) -> Binding<Bool> {
        switch group {
        case .dev: $devExpanded
        case .mac: $macExpanded
        case .follow: $followExpanded
        }
    }

    var body: some View {
        @Bindable var model = model
        // Le bas (logo, disques) est posé sous la liste et non en encart : sinon le survol y tombe à côté.
        VStack(spacing: 0) {
        List(selection: $model.destination) {
            // Les deux vues d'ensemble ne sont pas des catégories : deux tuiles, côte à côte.
            HStack(spacing: Theme.Space.s) {
                HubTile(title: "Vue d'ensemble", symbol: "gauge.with.dots.needle.67percent",
                        colors: [Theme.accent, Theme.accent.opacity(0.7)],
                        isSelected: (model.destination ?? .overview) == .overview) {
                    model.destination = .overview
                }
                HubTile(title: "Classement", symbol: "list.number",
                        colors: [Theme.accent2, Theme.accent2.opacity(0.7)],
                        isSelected: model.destination == .all) {
                    model.destination = .all
                }
            }
            .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 6, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .selectionDisabled()
            ForEach(order, id: \.self) { group in
                Section(isExpanded: expanded(group)) {
                    groupContent(group)
                } header: {
                    groupHeader(group)
                }
            }
        }
        .listStyle(.sidebar)
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                SidebarMark()
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 40)
                if let disk = model.disk {
                    diskRow(name: disk.volumeName, path: "/", symbol: "internaldrive", available: disk.available,
                            used: disk.used, total: disk.total, tint: Theme.accent)
                }
                ForEach(model.volumes) { volume in
                    diskRow(name: volume.name, path: volume.path, symbol: "externaldrive", available: volume.available,
                            used: volume.used, total: volume.total, tint: Theme.accent2, dimmed: !volume.isEnabled)
                }
                Text("by Ligrade")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, Theme.Space.xs)
            }
            .padding(Theme.Space.m)
        }
    }

    @ViewBuilder
    private func groupContent(_ group: SidebarGroup) -> some View {
        switch group {
        case .dev:
        row(.projects)
        row(.aiTools)
        row(.xcode)
        row(.devCaches)
        case .mac:
        HStack {
            Label {
                Text("Applications")
            } icon: {
                Image(systemName: "app.badge.checkmark").foregroundStyle(Theme.accent)
            }
            Spacer()
        }
        .tag(SidebarDestination.apps)
        if IntelSlices.isAppleSilicon {
            Label {
                Text("Code Intel")
            } icon: {
                Image(systemName: "cpu").foregroundStyle(Theme.accent)
            }
            .tag(SidebarDestination.intel)
        }
        // Les écrans sans taille d'abord, puis les catégories chiffrées : pas de trous dans la colonne des tailles.
        Label {
            Text("Explorateur")
        } icon: {
            Image(systemName: "chart.bar.doc.horizontal").foregroundStyle(Theme.accent)
        }
        .tag(SidebarDestination.explorer)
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
        if Preferences.shared.showsLocalAlbums {
            HStack {
                Label {
                    Text("Albums sur ce Mac")
                } icon: {
                    Image(systemName: "music.note.list").foregroundStyle(Theme.accent)
                }
                Spacer()
                if model.isReadingLocalAlbums {
                    ProgressView().controlSize(.mini)
                } else if Preferences.shared.showsSidebarSizes, !model.localAlbums.isEmpty {
                    Text(model.localAlbums.reduce(Int64(0)) { $0 + $1.size }.formattedBytes)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .tag(SidebarDestination.localAlbums)
        }
        case .follow:
        HStack {
            Label {
                Text("Émulateurs en cours")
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

    /// Titre de section : on le glisse sur un autre titre pour réordonner.
    private func groupHeader(_ group: SidebarGroup) -> some View {
        let index = order.firstIndex(of: group) ?? 0
        return Text(group.title)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if dropTarget == group {
                    Capsule().fill(Theme.accent).frame(height: 2).offset(y: -4)
                }
            }
            .draggable(group.rawValue) {
                Label(group.title, systemImage: "line.3.horizontal")
                    .padding(6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
            .dropDestination(for: String.self) { items, _ in
                guard let moved = items.first.flatMap(SidebarGroup.init(rawValue:)), moved != group else { return false }
                move(moved, before: group)
                return true
            } isTargeted: { dropTarget = $0 ? group : (dropTarget == group ? nil : dropTarget) }
            .help("Glissez pour déplacer la section")
            .contextMenu {
                Button("Monter", systemImage: "arrow.up") { move(group, before: order[index - 1]) }
                    .disabled(index == 0)
                Button("Descendre", systemImage: "arrow.down") {
                    move(group, before: index + 2 < order.count ? order[index + 2] : nil)
                }
                .disabled(index == order.count - 1)
                Divider()
                Button("Ordre d'origine") { withAnimation(.snappy) { orderRaw = "dev,mac,follow" } }
            }
    }

    private func diskRow(name: String, path: String, symbol: String, available: Int64, used: Int64, total: Int64,
                         tint: Color, dimmed: Bool = false) -> some View {
        DiskButton(name: name, path: path, symbol: symbol, available: available, used: used, total: total,
                   tint: tint, dimmed: dimmed)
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

/// Disque de la barre latérale : un clic l'ouvre dans le Finder.
private struct DiskButton: View {
    let name: String
    let path: String
    let symbol: String
    let available: Int64
    let used: Int64
    let total: Int64
    let tint: Color
    let dimmed: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: symbol).font(.caption).foregroundStyle(hovering ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                    Text(name).font(.caption.weight(.medium)).lineLimit(1)
                    if hovering {
                        Image(systemName: "arrow.up.forward").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(available.formattedBytes + " libres").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                StorageBar(used: used, total: total, tint: tint)
            }
            .padding(6)
            .background(hovering ? Theme.hairline : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-6)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .opacity(dimmed ? 0.45 : 1)
        .help(dimmed ? "Disque non analysé (activez-le dans les Réglages). Clic : ouvrir dans le Finder." : "Ouvrir « \(name) » dans le Finder")
    }
}

/// Tuile de la barre latérale pour les vues qui ne sont pas des catégories.
private struct HubTile: View {
    let title: String
    let symbol: String
    let colors: [Color]
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(colors[0]) : AnyShapeStyle(.white))
                    .frame(width: 26, height: 26)
                    .background(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)),
                                in: Circle())
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .allowsTightening(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected
                          ? AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(hovering ? 0.09 : 0.05)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(isSelected ? 0.18 : 0), lineWidth: 1)
            }
            .shadow(color: isSelected ? colors[0].opacity(0.35) : .clear, radius: 8, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.2), value: isSelected)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Le logo, incrusté en filigrane au bas de la barre latérale : gris, fixe, il ne réagit pas à la souris.
private struct SidebarMark: View {
    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.4.1"

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 52, height: 52)
                .saturation(0)
                .opacity(0.28)
            Text("CleanMyDev")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
            Text("V.\(Self.version)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CleanMyDev, version \(Self.version)")
    }
}
