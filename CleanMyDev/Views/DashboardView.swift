import SwiftUI

/// Vue d'ensemble : l'état du Mac, ses disques, et des raccourcis vers chaque catégorie.
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    // Repliées par défaut : c'est à l'utilisateur de les ouvrir.
    @AppStorage("overview.freedExpanded") private var freedExpanded = false
    @AppStorage("overview.runningExpanded") private var runningExpanded = false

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
                    breakdown
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: Theme.Space.l) { freedCard; runningCard }
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: Theme.Space.l) { freedCard; runningCard }
                    }
                }
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.top, Theme.Space.xs)
            .padding(.bottom, Theme.Space.xl + 4)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        // Un halo de couleur remonte sous la barre d'outils : le haut de l'écran n'est plus une marge vide.
        .background(alignment: .top) { if model.phase != .idle { Halo() } }
        .background(.background)
        // Pas de filet sous la barre d'outils : le halo continue jusqu'en haut de la fenêtre.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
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
            Text("CleanMyDev lit votre Mac sans rien toucher : caches de dev, worktrees de Claude, dépendances, restes d'apps. Chaque trouvaille est expliquée et classée par risque. Vous choisissez ce qui part, et ce qui est définitif est signalé avant.")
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
            .disabled(model.isCleaning)
            .padding(.top, Theme.Space.xs)
        }
    }

    private var principles: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            principle("arrow.uturn.backward.circle", "La Corbeille d'abord",
                      "Les fichiers y vont et reviennent en un clic depuis l'Historique. Désinstaller une app et passer par une commande officielle (worktree git, simulateur, Homebrew…) est définitif : l'app le dit avant de confirmer.")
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

    /// Le logo et l'état de la dernière analyse ; l'analyse se relance depuis la barre d'outils.
    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.m) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 40, height: 40)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    .accessibilityHidden(true)
                Text("Votre Mac").font(.title2.weight(.semibold)).foregroundStyle(.secondary)
                if model.isScanning { ProgressView().controlSize(.small) }
                Text("· " + statusText)
                    .foregroundStyle(model.volumesChangedSinceScan && !model.isScanning ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
                    .lineLimit(1)
            }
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

    /// Le tri de l'analyse : ce qui part sans réfléchir, puis ce qui demande une décision.
    private var purgeCard: some View {
        let safe = model.items.values.filter { $0.isPreselected && $0.category != .largeFiles }.distinctSize
        let toReview = max(0, model.grandTotal - safe)
        let ranked = Ranking.recommendations(from: model.items.values, limit: 40).filter { $0.safety != .safe }
        let picks = Array((ranked.filter { model.blockingApps(for: $0).isEmpty } + ranked.filter { !model.blockingApps(for: $0).isEmpty }).prefix(4))
        return OverviewCard(title: "À trier", symbol: "line.3.horizontal.decrease.circle", tint: .green,
                            actionLabel: "Tout le classement", action: { model.destination = .all }) {
            if safe > 0 {
                BigFigure(value: safe.formattedBytes, caption: "à purger sans risque")
            } else {
                BigFigure(value: "0 octet", caption: "rien à purger sans risque")
            }
            if toReview > 0 {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("À vérifier").font(.subheadline.weight(.semibold))
                        Spacer(minLength: 4)
                        Text(toReview.formattedBytes).font(.subheadline.monospacedDigit()).foregroundStyle(.orange)
                    }
                    Text("Gardez ce qui sert encore, jetez le reste.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 2) {
                        ForEach(picks) { item in
                            CompactRow(category: item.category, title: item.title, size: item.size,
                                       help: item.group) { model.destination = .category(item.category) }
                        }
                    }
                }
            } else if safe == 0 {
                Text("Rien de superflu pour l'instant.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Bas de page

    /// Où part l'espace récupérable : une mosaïque aux couleurs des catégories.
    private var breakdown: some View {
        // Mêmes règles que « À purger » : les gros fichiers personnels n'en font pas partie.
        let parts = CleanupCategory.allCases
            .filter { $0 != .largeFiles }
            .map { ($0, model.total(of: $0)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
        let sum = max(1, parts.reduce(Int64(0)) { $0 + $1.1 })
        return Group {
            if !parts.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    HStack(alignment: .firstTextBaseline) {
                        Label {
                            Text("Où part l'espace").font(.headline)
                        } icon: {
                            Image(systemName: "chart.bar.xaxis").foregroundStyle(Theme.accent)
                        }
                        Spacer()
                        Text(Int64(sum).formattedBytes + " au total").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        let widths = Self.tileWidths(parts.map(\.1), total: geo.size.width, gap: 3)
                        HStack(spacing: 3) {
                            ForEach(Array(parts.enumerated()), id: \.element.0) { index, part in
                                let (category, size) = part
                                MosaicTile(category: category, size: size, width: widths[index]) {
                                    model.destination = .category(category)
                                }
                            }
                        }
                    }
                    .frame(height: 56)
                    // Légende : chaque catégorie, sa couleur et sa part.
                    FlowLegend(parts: parts, sum: sum) { model.destination = .category($0) }
                }
                .padding(Theme.Space.l + 2)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius + 4, style: .continuous))
            }
        }
    }

    /// Largeurs proportionnelles, avec un minimum pour les petites parts, sans jamais dépasser la place.
    static func tileWidths(_ sizes: [Int64], total: CGFloat, gap: CGFloat, minimum: CGFloat = 8) -> [CGFloat] {
        let usable = max(0, total - gap * CGFloat(max(0, sizes.count - 1)))
        let sum = Double(max(1, sizes.reduce(0, +)))
        var widths = sizes.map { usable * CGFloat(Double($0) / sum) }
        let small = widths.indices.filter { widths[$0] < minimum }
        guard !small.isEmpty else { return widths }
        let reserved = minimum * CGFloat(small.count)
        let bigSum = widths.indices.filter { !small.contains($0) }.reduce(CGFloat(0)) { $0 + widths[$1] }
        let scale = bigSum > 0 ? max(0, usable - reserved) / bigSum : 0
        for i in widths.indices { widths[i] = small.contains(i) ? minimum : widths[i] * scale }
        return widths
    }

    private var freedCard: some View {
        let done = model.history.filter { $0.succeeded && !$0.restored }
        let total = done.reduce(Int64(0)) { $0 + $1.size }
        let last = done.map(\.date).max()
        let recent = Array(done.filter { $0.size > 0 }.sorted { $0.date > $1.date }.prefix(3))
        return OverviewCard(title: "Déjà libéré", symbol: "clock.arrow.circlepath", tint: .green,
                            actionLabel: "Historique", action: { model.destination = .history },
                            expanded: $freedExpanded, summary: total > 0 ? total.formattedBytes : "0 o") {
            BigFigure(value: total > 0 ? total.formattedBytes : "0 o",
                      caption: total > 0 ? "depuis le début · " + plural(done.count, "élément") : "aucun nettoyage pour l'instant",
                      detail: last.map { "dernier nettoyage " + $0.relativeFrench })
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(recent) { entry in
                        HStack(spacing: Theme.Space.s) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green.opacity(0.8)).font(.caption)
                            Text(entry.title).font(.callout).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(entry.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var runningCard: some View {
        let tasks = model.runningTasks
        let memory = tasks.reduce(Int64(0)) { $0 + $1.memory }
        return OverviewCard(title: "Émulateurs en cours", symbol: "play.rectangle.on.rectangle", tint: Theme.accent2,
                            actionLabel: "Voir les émulateurs", action: { model.destination = .running },
                            expanded: $runningExpanded, summary: tasks.isEmpty ? "Rien" : plural(tasks.count, "machine")) {
            BigFigure(value: tasks.isEmpty ? "Rien" : plural(tasks.count, "machine"),
                      caption: tasks.isEmpty ? "aucun simulateur ni émulateur ne tourne" : memory.formattedBytes + " de mémoire occupée")
            if !tasks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(tasks.sorted { $0.memory > $1.memory }.prefix(3)) { task in
                        HStack(spacing: Theme.Space.s) {
                            Image(systemName: task.kind.symbol).foregroundStyle(Theme.accent2).frame(width: 18)
                            Text(task.name).font(.callout).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(task.memory.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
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

/// Des taches de couleur aux teintes de l'app, en dégradés radiaux, derrière le haut de l'écran.
private struct Halo: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                spot(Theme.accent, 0.30, x: w * 0.12, y: -20, r: 300)
                spot(Theme.accent2, 0.26, x: w * 0.55, y: -60, r: 320)
                spot(.green, 0.14, x: w * 0.92, y: -10, r: 260)
            }
        }
        .frame(height: 300)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func spot(_ color: Color, _ opacity: Double, x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: .center, startRadius: 0, endRadius: r)
            .frame(width: r * 2, height: r * 2)
            .position(x: x, y: y)
    }
}

/// Une tuile de la mosaïque : sa largeur dit la part de la catégorie.
private struct MosaicTile: View {
    let category: CleanupCategory
    let size: Int64
    let width: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let tint = Theme.color(for: category)
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(hovering ? 1 : 0.85), tint.opacity(hovering ? 0.8 : 0.6)],
                                         startPoint: .top, endPoint: .bottom))
                if width > 70 {
                    VStack(spacing: 2) {
                        Image(systemName: category.symbol).font(.callout.weight(.semibold))
                        Text(size.formattedBytes).font(.caption.weight(.bold).monospacedDigit()).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(6)
                }
            }
            .frame(width: width)
            .scaleEffect(y: hovering ? 1.06 : 1, anchor: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.2), value: hovering)
        .help("\(category.title) · \(size.formattedBytes)")
        .accessibilityLabel("\(category.title), \(size.formattedBytes)")
    }
}

/// Légende de la mosaïque, en lignes qui passent à la ligne.
private struct FlowLegend: View {
    let parts: [(CleanupCategory, Int64)]
    let sum: Int64
    let open: (CleanupCategory) -> Void

    var body: some View {
        LegendFlow(spacing: Theme.Space.m) {
            ForEach(parts, id: \.0) { category, size in
                Button { open(category) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.color(for: category)).frame(width: 8, height: 8)
                        Text(category.title).font(.caption)
                        let percent = Double(size) / Double(sum) * 100
                        Text(percent < 1 ? "< 1 %" : "\(Int(percent.rounded())) %")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Disposition en ligne qui revient à la ligne quand la place manque.
private struct LegendFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing / 2 * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing / 2
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let added = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += added
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

private struct OverviewCard<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil
    /// Carte repliable : l'en-tête devient un bouton et montre un résumé quand elle est fermée.
    var expanded: Binding<Bool>? = nil
    var summary: String? = nil
    @ViewBuilder var content: () -> Content

    private var isOpen: Bool { expanded?.wrappedValue ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            titleRow
            if isOpen {
                content()
                Spacer(minLength: 0)
                if let actionLabel, let action {
                    Button(actionLabel, action: action).buttonStyle(.link)
                }
            }
        }
        .padding(Theme.Space.l + 2)
        // Largeur idéale fixe : sinon un long titre empêche les cartes de tenir côte à côte.
        .frame(minWidth: 220, idealWidth: 220, maxWidth: .infinity, maxHeight: isOpen ? .infinity : nil, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius + 4, style: .continuous))
    }

    @ViewBuilder
    private var titleRow: some View {
        let label = Label {
            Text(title).font(.headline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        if let expanded {
            Button {
                withAnimation(.snappy(duration: 0.25)) { expanded.wrappedValue.toggle() }
            } label: {
                HStack {
                    label
                    Spacer()
                    if !expanded.wrappedValue, let summary {
                        Text(summary).font(.callout.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded.wrappedValue ? "Replier" : "Déplier")
        } else {
            label
        }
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
