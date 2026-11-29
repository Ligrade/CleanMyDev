import SwiftUI

/// Vue d'ensemble : ce qu'on peut récupérer, où, et par quoi commencer.
struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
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
                    summary
                    storage
                    recommended
                    categories
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.xl + 4)
            .frame(maxWidth: 900)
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
            Text("BoostMyMac lit votre Mac sans rien toucher : caches de dev, worktrees de Claude, dépendances, restes d'apps. Chaque trouvaille est expliquée et classée par risque. Vous choisissez ce qui part, et tout passe par la Corbeille.")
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
            principle("checkmark.circle", "Seul le sans-risque est coché d'office",
                      "Ce qui se régénère tout seul part dans le bac. Le reste attend votre décision.")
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

    // MARK: Résumé

    private var summary: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(summaryTitle)
                .font(.largeTitle.weight(.semibold))
                .contentTransition(.numericText())
            Text(summaryText)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 680, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if model.volumesChangedSinceScan {
                Button("Disques modifiés depuis l'analyse : relancer", systemImage: "arrow.clockwise") { model.scanAll() }
                    .buttonStyle(.link)
                    .padding(.top, Theme.Space.xs)
            } else if model.isRestoredScan, !model.isCleaning {
                Button("Analyser à nouveau pour voir les nouveaux fichiers", systemImage: "arrow.clockwise") { model.scanAll() }
                    .buttonStyle(.link)
                    .padding(.top, Theme.Space.xs)
            }
        }
    }

    private var summaryTitle: String {
        switch model.phase {
        case .idle: ""
        case .scanning: model.grandTotal > 0 ? "\(model.grandTotal.formattedBytes) trouvés pour l'instant" : "Analyse en cours…"
        case .finished: model.grandTotal > 0 ? "Jusqu'à \(model.grandTotal.formattedBytes) à récupérer" : "Rien à récupérer"
        }
    }

    private var summaryText: String {
        let safe = model.safeGrandTotal
        let large = model.total(of: .largeFiles)
        var text = safe > 0
            ? "\(safe.formattedBytes) sans risque sont déjà dans le bac. Le reste attend votre décision."
            : "Rien de sans risque pour l'instant : chaque élément attend votre décision."
        if large > 0 { text += " \(large.formattedBytes) de gros fichiers personnels sont listés à part, jamais cochés." }
        switch model.phase {
        case .scanning: return "Lecture seule, rien n'est touché. " + text
        case let .finished(date):
            return text + (model.isRestoredScan ? " Dernière analyse \(date.relativeFrench), reprise au lancement." : " Analyse \(date.relativeFrench).")
        case .idle: return text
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

    // MARK: Recommandé

    private var recommended: some View {
        // Ce qui peut partir tout de suite d'abord ; ce qui attend qu'une app soit quittée ensuite.
        let ranked = Ranking.recommendations(from: model.items.values, limit: 40)
        let picks = Array((ranked.filter { model.blockingApps(for: $0).isEmpty } + ranked.filter { !model.blockingApps(for: $0).isEmpty }).prefix(8))
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("Par où commencer").font(.title3.weight(.semibold))
                Text("le sans-risque d'abord, puis le plus lourd").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Tout le classement") { model.destination = .all }.buttonStyle(.link)
            }
            if picks.isEmpty {
                Text(model.isScanning ? "Les recommandations arrivent au fil de l'analyse." : "Rien à recommander : votre Mac est propre.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.l)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            } else {
                GroupedBlock {
                    ForEach(Array(picks.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { BlockDivider(leading: 52) }
                        RecommendationRow(item: item)
                    }
                }
            }
        }
    }

    // MARK: Catégories

    private var categories: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Par catégorie").font(.title3.weight(.semibold))
            GroupedBlock {
                ForEach(Array(CleanupCategory.allCases.enumerated()), id: \.element) { index, category in
                    if index > 0 { BlockDivider(leading: 56) }
                    CategoryLine(category: category)
                }
            }
        }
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

private struct RecommendationRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem

    var body: some View {
        let blocking = model.blockingApps(for: item)
        HStack(spacing: Theme.Space.m) {
            Toggle(isOn: Binding(get: { model.selection.contains(item.id) }, set: { _ in model.toggle(item) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .accessibilityLabel("Bac : " + item.title)
            CategoryIcon(category: item.category, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    RiskTag(safety: item.safety)
                    Text(blocking.isEmpty ? Ranking.reason(for: item) + " · " + item.group
                                          : "Quittez " + blocking.joined(separator: ", ") + " avant le nettoyage")
                        .font(.caption)
                        .foregroundStyle(blocking.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Space.m)
            Text(item.size.formattedBytes).font(.callout.monospacedDigit().weight(.semibold))
            Button { model.destination = .category(item.category) } label: {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .buttonStyle(.borderless)
            .help("Voir dans « \(item.category.title) »")
            .accessibilityLabel("Voir dans \(item.category.title)")
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.s + 2)
        .contextMenu {
            if item.path != nil { Button("Afficher dans le Finder") { model.reveal(item) } }
        }
    }
}

private struct CategoryLine: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory
    @State private var hovering = false

    var body: some View {
        Button { model.destination = .category(category) } label: {
            HStack(spacing: Theme.Space.m) {
                CategoryIcon(category: category, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.title).foregroundStyle(.primary)
                    Text(category.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Theme.Space.m)
                if model.scanningCategories.contains(category) {
                    ProgressView().controlSize(.small)
                } else {
                    let total = model.total(of: category)
                    let safe = model.safeTotal(of: category)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(total > 0 ? total.formattedBytes : "Rien")
                            .font(.callout.monospacedDigit().weight(.semibold))
                            .foregroundStyle(total > 0 ? .primary : .tertiary)
                        if safe > 0 {
                            Text("\(safe.formattedBytes) sans risque").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.s + 2)
            .background(hovering ? Theme.hairline : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

struct FullDiskAccessBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Accès complet au disque non accordé").font(.headline)
                Text("Sans lui, la Corbeille, les conteneurs d'apps et certains caches restent invisibles. Ajoutez BoostMyMac dans Réglages Système › Confidentialité et sécurité › Accès complet au disque, puis relancez l'app. Déjà cochée ? Retirez-la avec « – », ajoutez-la de nouveau, puis relancez.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Ouvrir les Réglages") { FullDiskAccess.openSettings() }
                    Button("Relancer l'app") { AppLocation.relaunch() }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.l)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}
