import SwiftUI

/// Vue d'ensemble : l'état du Mac, ses disques, et des raccourcis vers chaque catégorie.
struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                if model.phase != .idle { header }
                if !model.hasFullDiskAccess { FullDiskAccessBanner() }
                if Paths.isOverridden {
                    Label("Mode test : dossier personnel simulé → \(Paths.home)", systemImage: "testtube.2")
                        .font(.callout)
                        .padding(Theme.Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.radius))
                }
                if model.phase == .idle {
                    welcome
                    storage
                    principles
                } else {
                    cards
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.xl + 4)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(.background)
        .navigationTitle("Vue d'ensemble")
    }

    // MARK: Première ouverture

    private var welcome: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Libérez de l'espace sans casser vos projets")
                .font(.largeTitle.weight(.semibold))
            Text("CleanMyDev lit votre Mac sans rien toucher : caches de dev, worktrees de Claude, dépendances, restes d'apps. Chaque trouvaille est expliquée et classée par risque. Vous choisissez ce qui part, et tout passe par la Corbeille.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 640, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button { model.scanAll() } label: {
                Label("Analyser mon Mac", systemImage: "sparkle.magnifyingglass").padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.extraLarge)
            .padding(.top, Theme.Space.xs)
        }
    }

    private var principles: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            principle("arrow.uturn.backward.circle", "Tout se restaure",
                      "Les éléments vont à la Corbeille et reviennent en un clic depuis l'Historique. Les rares commandes définitives sont signalées.")
            principle("lock.shield", "Votre travail est protégé",
                      "Un projet ou un worktree avec du travail non commité ou non poussé ne peut pas être coché. La mémoire de Claude Code n'est jamais touchée.")
            principle("checkmark.circle", "Rien n'est coché d'office",
                      "Le sans-risque est signalé en vert. Vous choisissez ce qui part dans le bac.")
        }
    }

    private func principle(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    // MARK: En-tête

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Votre Mac").font(.largeTitle.weight(.semibold))
                HStack(spacing: Theme.Space.s) {
                    if model.isScanning { ProgressView().controlSize(.small) }
                    Text(statusText)
                        .foregroundStyle(model.volumesChangedSinceScan && !model.isScanning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Space.m)
            Button { model.scanAll() } label: {
                Label(model.isScanning ? "Analyse…" : "Analyser à nouveau", systemImage: "arrow.clockwise")
            }
            .controlSize(.large)
            .disabled(model.isScanning || model.isCleaning)
        }
    }

    private var statusText: String {
        switch model.phase {
        case .idle: return ""
        case .scanning: return "Analyse en cours, en lecture seule"
        case let .finished(date):
            if model.volumesChangedSinceScan { return "Disques modifiés depuis la dernière analyse" }
            return "Dernière analyse \(date.relativeFrench)"
        }
    }

    // MARK: Disques

    private var storage: some View {
        GroupedBlock {
            if let disk = model.disk {
                DiskLine(name: disk.volumeName, kind: "Ce Mac", symbol: "internaldrive", used: disk.used, total: disk.total,
                         available: disk.available,
                         reclaimable: model.phase == .idle ? nil : model.reclaimable(onVolume: nil),
                         enabled: true, tint: Theme.accent)
            }
            ForEach(model.volumes) { volume in
                BlockDivider()
                DiskLine(name: volume.name, kind: "Disque externe", symbol: "externaldrive", used: volume.used, total: volume.total,
                         available: volume.available,
                         reclaimable: model.phase == .idle ? nil : model.reclaimable(onVolume: volume.path),
                         enabled: volume.isEnabled, tint: Theme.accent2,
                         onToggle: { model.setVolume(volume, enabled: $0) })
            }
            BlockDivider()
            ICloudLine()
            if let trash = model.trashSize, trash > 0 {
                BlockDivider()
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: "trash").foregroundStyle(.secondary).frame(width: 22)
                    Text("Corbeille")
                    Text("à vider pour libérer vraiment l'espace").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Text(trash.formattedBytes).monospacedDigit().foregroundStyle(.secondary)
                    Button("Ouvrir") { model.openTrash() }.buttonStyle(.link)
                }
                .padding(.horizontal, Theme.Space.l)
                .padding(.vertical, Theme.Space.m)
            }
        }
    }

    // MARK: Les trois cartes

    /// Les trois choses à savoir, côte à côte ; empilées quand la fenêtre est étroite.
    private var cards: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Theme.Space.l) { storageCard; purgeCard; categoriesCard }
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Theme.Space.l) { storageCard; purgeCard; categoriesCard }
        }
    }

    private var storageCard: some View {
        OverviewCard(title: "Stockage", symbol: "internaldrive", tint: Theme.accent) {
            BigFigure(value: model.disk?.available.formattedBytes ?? "—", caption: "libres sur ce Mac")
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if let disk = model.disk {
                    MiniDisk(name: disk.volumeName, available: disk.available, used: disk.used, total: disk.total,
                             reclaimable: model.reclaimable(onVolume: nil), tint: Theme.accent)
                }
                ForEach(model.volumes) { volume in
                    MiniDisk(name: volume.name, available: volume.available, used: volume.used, total: volume.total,
                             reclaimable: volume.isEnabled ? model.reclaimable(onVolume: volume.path) : 0,
                             tint: Theme.accent2, enabled: volume.isEnabled,
                             onToggle: { model.setVolume(volume, enabled: $0) })
                }
                MiniICloud()
                if let trash = model.trashSize, trash > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "trash").foregroundStyle(.secondary)
                        Text("Corbeille").font(.callout)
                        Spacer(minLength: 4)
                        Text(trash.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        Button("Ouvrir") { model.openTrash() }.buttonStyle(.link).font(.callout)
                    }
                }
            }
        }
    }

    private var purgeCard: some View {
        let ranked = Ranking.recommendations(from: model.items.values, limit: 40)
        let picks = Array((ranked.filter { model.blockingApps(for: $0).isEmpty } + ranked.filter { !model.blockingApps(for: $0).isEmpty }).prefix(4))
        let safe = model.safeGrandTotal
        return OverviewCard(title: "À purger", symbol: "sparkles", tint: .green,
                            actionLabel: "Tout le classement", action: { model.destination = .all }) {
            BigFigure(value: model.grandTotal.formattedBytes, caption: "récupérables",
                      detail: safe > 0 ? "dont \(safe.formattedBytes) sans risque" : nil)
            if picks.isEmpty {
                Text("Rien de superflu pour l'instant.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(picks) { item in
                        CompactRow(category: item.category, title: item.title, size: item.size,
                                   help: item.group) { model.destination = .category(item.category) }
                    }
                }
            }
        }
    }

    private var categoriesCard: some View {
        let filled = CleanupCategory.allCases
            .map { ($0, model.total(of: $0)) }
            .filter { $0.1 > 0 || model.scanningCategories.contains($0.0) }
            .sorted { $0.1 > $1.1 }
        return OverviewCard(title: "Catégories", symbol: "square.grid.2x2", tint: Theme.accent2) {
            if filled.isEmpty {
                Text("Rien à signaler.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(filled, id: \.0) { category, total in
                        CompactRow(category: category, title: category.title, size: total,
                                   loading: model.scanningCategories.contains(category),
                                   help: category.subtitle) { model.destination = .category(category) }
                    }
                }
            }
        }
    }
}

// MARK: Cartes

private struct OverviewCard<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Label {
                Text(title).font(.headline)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
            content()
            Spacer(minLength: 0)
            if let actionLabel, let action {
                Button(actionLabel, action: action).buttonStyle(.link)
            }
        }
        .padding(Theme.Space.l + 2)
        // Largeur idéale fixe : sinon un long titre empêche les cartes de tenir côte à côte.
        .frame(minWidth: 220, idealWidth: 220, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius + 4, style: .continuous))
    }
}

private struct BigFigure: View {
    let value: String
    let caption: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.callout).foregroundStyle(.secondary)
            if let detail { Text(detail).font(.caption).foregroundStyle(.green) }
        }
    }
}

private struct MiniDisk: View {
    let name: String
    let available: Int64
    let used: Int64
    let total: Int64
    let reclaimable: Int64
    let tint: Color
    var enabled = true
    var onToggle: ((Bool) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(name).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 4)
                Text(available.formattedBytes + " libres").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if let onToggle {
                    Toggle("Analyser", isOn: Binding(get: { enabled }, set: onToggle))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        .help(enabled ? "Ne plus analyser ce disque" : "Analyser aussi ce disque")
                }
            }
            StorageBar(used: used, total: total, reclaimable: reclaimable, tint: tint)
        }
        .opacity(enabled ? 1 : 0.55)
    }
}

private struct MiniICloud: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let enabled = Preferences.shared.scansICloud
        let size = model.icloudFiles.reduce(Int64(0)) { $0 + $1.size }
        HStack(spacing: 6) {
            Image(systemName: "icloud").foregroundStyle(Theme.accent)
            if enabled && size > 0 {
                Button("iCloud Drive") { model.destination = .icloud }.buttonStyle(.link).font(.callout)
            } else {
                Text("iCloud Drive").font(.callout)
            }
            Spacer(minLength: 4)
            if model.isScanningICloud {
                ProgressView().controlSize(.mini)
            } else if enabled {
                Text(size > 0 ? size.formattedBytes + " à ranger" : "Rien à ranger")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Toggle("Analyser", isOn: Binding(get: { enabled }, set: { model.setScansICloud($0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                .help(enabled ? "Ne plus lister iCloud Drive" : "Lister aussi les gros fichiers d'iCloud Drive")
        }
        .opacity(enabled ? 1 : 0.7)
    }
}

/// Ligne compacte cliquable : icône de catégorie, titre, taille.
private struct CompactRow: View {
    let category: CleanupCategory
    let title: String
    let size: Int64
    var loading = false
    var help = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                CategoryIcon(category: category, size: 22)
                Text(title).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if loading {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(size.formattedBytes).font(.callout.monospacedDigit().weight(.semibold))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(hovering ? Theme.hairline : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -6)
        .onHover { hovering = $0 }
        .help(help)
    }
}

// MARK: Lignes

private struct DiskLine: View {
    let name: String
    let kind: String
    let symbol: String
    let used: Int64
    let total: Int64
    let available: Int64
    let reclaimable: Int64?
    let enabled: Bool
    let tint: Color
    /// Disque externe : interrupteur d'analyse directement sur la ligne.
    var onToggle: ((Bool) -> Void)? = nil

    var body: some View {
        content
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m + 2)
    }

    private var content: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(tint).frame(width: 22)
                .opacity(enabled ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    Text(name).font(.headline).opacity(enabled ? 1 : 0.6)
                    Text(kind).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(available.formattedBytes) libres sur \(total.formattedBytes)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                StorageBar(used: used, total: total, reclaimable: enabled ? (reclaimable ?? 0) : 0, tint: tint).opacity(enabled ? 1 : 0.6)
                HStack(alignment: .center, spacing: Theme.Space.s) {
                    status
                    Spacer(minLength: Theme.Space.s)
                    // Disque externe : l'interrupteur se range sous la barre pour que toutes les barres gardent la même largeur.
                    if let onToggle {
                        Toggle(isOn: Binding(get: { enabled }, set: onToggle)) {
                            Text("Analyser").font(.caption).foregroundStyle(.secondary)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .help(enabled ? "Ne plus analyser ce disque" : "Analyser aussi ce disque")
                    }
                }
                .frame(minHeight: 16)
            }
        }
    }

    private var status: some View {
                Group {
                    if !enabled {
                        Text(onToggle == nil ? "Non analysé · à activer dans les Réglages (⌘,)" : "Non analysé · activez l'interrupteur pour l'inclure")
                    } else if let reclaimable {
                        if reclaimable > 0 {
                            Text("\(reclaimable.formattedBytes) récupérables").foregroundStyle(.green)
                        } else {
                            Text("Rien à récupérer ici")
                        }
                    } else {
                        Text("Pas encore analysé")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .opacity(enabled ? 1 : 0.8)
    }
}

/// iCloud Drive dans le bloc des disques : interrupteur et accès à la liste.
private struct ICloudLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let enabled = Preferences.shared.scansICloud
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "icloud").font(.system(size: 17)).foregroundStyle(Theme.accent).frame(width: 22)
                .opacity(enabled ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 2) {
                Text("iCloud Drive").font(.headline).opacity(enabled ? 1 : 0.6)
                Group {
                    if !enabled {
                        Text("Non analysé · activez l'interrupteur pour voir ses gros fichiers")
                    } else if model.isScanningICloud {
                        Text("Lecture en cours…")
                    } else if model.icloudFiles.isEmpty {
                        Text("Aucun gros fichier téléchargé")
                    } else {
                        Text("\(model.icloudFiles.reduce(Int64(0)) { $0 + $1.size }.formattedBytes) en gros fichiers, à ranger ailleurs")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if enabled && !model.icloudFiles.isEmpty {
                Button("Voir") { model.destination = .icloud }.buttonStyle(.link)
            }
            Toggle(isOn: Binding(get: { enabled }, set: { model.setScansICloud($0) })) {
                Text("Analyser").font(.caption).foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(enabled ? "Ne plus lister iCloud Drive" : "Lister aussi les gros fichiers d'iCloud Drive")
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
    }
}

struct FullDiskAccessBanner: View {
    @State private var showsHelp = false

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 17))
                .foregroundStyle(.orange)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text("Accès complet au disque requis").font(.headline)
                Text("Pour voir la Corbeille, les conteneurs d'apps et certains caches.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: Theme.Space.s)
            Button { showsHelp.toggle() } label: {
                Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Comment l'accorder")
            .accessibilityLabel("Comment l'accorder")
            .popover(isPresented: $showsHelp, arrowEdge: .bottom) {
                Text("Réglages Système › Confidentialité et sécurité › Accès complet au disque : ajoutez CleanMyDev, puis relancez l'app. Déjà cochée ? Retirez-la avec « – », ajoutez-la de nouveau, puis relancez.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Theme.Space.l)
                    .frame(width: 300, alignment: .leading)
            }
            Button("Réglages") { FullDiskAccess.openSettings() }
            Button("Relancer") { AppLocation.relaunch() }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}
