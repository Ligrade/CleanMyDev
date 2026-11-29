import SwiftUI

/// Liste d'éléments classés, filtrés et regroupés. Sert pour chaque catégorie et pour « Tout le classement ».
struct ItemBrowser: View {
    @Environment(AppModel.self) private var model
    /// nil = toutes les catégories.
    let scope: CleanupCategory?

    @State private var sort: ItemSort = Preferences.shared.defaultSort
    @State private var risk: RiskFilter = .all
    @State private var disk: DiskFilter = .all
    @State private var grouping: ItemGrouping
    @State private var search = ""
    @State private var collapsed: Set<String> = []

    init(scope: CleanupCategory?) {
        self.scope = scope
        _grouping = State(initialValue: scope == nil ? .none : .tool)
    }

    private var groupings: [ItemGrouping] {
        scope == nil ? ItemGrouping.allCases : [.tool, .disk, .none]
    }

    var body: some View {
        let visible = visibleItems
        let groups = group(visible)
        VStack(spacing: 0) {
            header(visible)
            if hasAnything { filterBar(visible) }
            Divider()
            if visible.isEmpty {
                if !hasAnything {
                    EmptyCategoryView(category: scope)
                } else {
                    ContentUnavailableView("Aucun élément ne correspond", systemImage: "line.3.horizontal.decrease.circle",
                                           description: Text("Changez les filtres ou la recherche."))
                }
            } else {
                List {
                    ForEach(groups, id: \.name) { group in
                        if group.name.isEmpty {
                            ForEach(group.items) { ItemRow(item: $0, showsCategory: scope == nil) }
                        } else {
                            Section {
                                if !collapsed.contains(group.name) {
                                    ForEach(group.items) { ItemRow(item: $0, showsCategory: scope == nil && grouping != .category) }
                                }
                            } header: {
                                GroupHeader(name: group.name, items: group.items, isCollapsed: collapsed.contains(group.name)) {
                                    if collapsed.contains(group.name) { collapsed.remove(group.name) } else { collapsed.insert(group.name) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .background(.background)
        .searchable(text: $search, placement: .toolbar, prompt: "Rechercher")
        .navigationTitle(scope?.title ?? "Tout le classement")
    }

    /// Sans rien à classer, les tris et filtres n'ont pas lieu d'être.
    private var hasAnything: Bool {
        !(scope.map { model.items(in: $0).isEmpty } ?? model.items.isEmpty)
    }

    private func header(_ visible: [CleanupItem]) -> some View {
        let all = scope.map { model.items(in: $0) } ?? model.allItems
        // Sur « Tout », le total exclut les gros fichiers personnels, comme la vue d'ensemble.
        let total = scope == nil ? model.grandTotal : all.filter(\.method.isActionable).reduce(0) { $0 + $1.size }
        let safe = all.filter(\.isPreselected).reduce(0) { $0 + $1.size }
        return ScreenHeader(title: scope?.title ?? "Tout le classement",
                            subtitle: scope?.subtitle ?? "Tout ce que l'analyse a trouvé, du plus utile au moins sûr",
                            category: scope, symbol: scope == nil ? "list.number" : nil) {
            if total > 0 {
                TrailingFigure(value: total.formattedBytes,
                               caption: (scope == nil ? "hors gros fichiers · " : "")
                                   + (safe > 0 ? "dont \(safe.formattedBytes) sans risque" : "rien de sans risque"))
            }
        }
    }

    /// Une ligne quand la fenêtre est large, deux quand elle est étroite : jamais de texte écrasé.
    private func filterBar(_ visible: [CleanupItem]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.s) {
                pickers
                Spacer(minLength: Theme.Space.m)
                visibleCount(visible)
                binMenu(visible)
            }
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(spacing: Theme.Space.s) { pickers }
                HStack(spacing: Theme.Space.s) {
                    visibleCount(visible)
                    Spacer(minLength: Theme.Space.m)
                    binMenu(visible)
                }
            }
        }
        .pickerStyle(.menu)
        .padding(.horizontal, Theme.Space.xl)
        .padding(.bottom, Theme.Space.m)
    }

    @ViewBuilder private var pickers: some View {
        Picker("Trier", selection: $sort) {
            ForEach(ItemSort.allCases) { Text($0.rawValue).help($0.help).tag($0) }
        }
        .fixedSize()
        Picker("Risque", selection: $risk) {
            ForEach(RiskFilter.allCases) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        if !model.diskFilters.isEmpty {
            Picker("Disque", selection: $disk) {
                ForEach(model.diskFilters) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
        Picker("Regrouper", selection: $grouping) {
            ForEach(groupings) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func visibleCount(_ visible: [CleanupItem]) -> some View {
        Text(plural(visible.count, "élément") + " · " + visible.reduce(0) { $0 + $1.size }.formattedBytes)
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    private func binMenu(_ visible: [CleanupItem]) -> some View {
        Menu {
            Button("Mettre le sans-risque affiché dans le bac") {
                model.setSelection(visible.filter(\.isPreselected).map(\.id), selected: true)
            }
            Button("Mettre tout l’affiché dans le bac") {
                model.setSelection(visible.map(\.id), selected: true)
            }
            Divider()
            Button("Retirer l’affiché du bac") {
                model.setSelection(visible.map(\.id), selected: false)
            }
        } label: {
            Label("Bac", systemImage: "tray")
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Mettre dans le bac ou en retirer d'un coup les éléments affichés")
    }

    private var visibleItems: [CleanupItem] {
        let base = scope.map { model.items(in: $0) } ?? model.allItems
        let filtered = base.filter { item in
            risk.accepts(item) && disk.accepts(item) && (search.isEmpty || matches(item))
        }
        return Ranking.sorted(filtered, by: sort)
    }

    private func matches(_ item: CleanupItem) -> Bool {
        item.title.localizedCaseInsensitiveContains(search) || item.detail.localizedCaseInsensitiveContains(search)
            || item.group.localizedCaseInsensitiveContains(search) || (item.path ?? "").localizedCaseInsensitiveContains(search)
    }

    private func group(_ items: [CleanupItem]) -> [(name: String, items: [CleanupItem])] {
        let key: (CleanupItem) -> String
        switch grouping {
        case .none: return [("", items)]
        case .tool: key = \.group
        case .category: key = { $0.category.title }
        case .disk: key = { $0.path.flatMap(Volumes.volumeName(for:)).map { "Disque « \($0) »" } ?? "Ce Mac" }
        case .project:
            let index = model.projectIndex()
            key = { index[$0.id] ?? "Hors projet" }
        }
        var order: [String] = []
        var buckets: [String: [CleanupItem]] = [:]
        for item in items {
            let k = key(item)
            if buckets[k] == nil { order.append(k) }
            buckets[k, default: []].append(item)
        }
        // Les groupes suivent le tri choisi : le premier élément de chaque groupe décide de sa place,
        // sauf pour « Taille » où c'est le total du groupe. « Hors projet » toujours en dernier.
        var result = order.map { ($0, buckets[$0] ?? []) }
        if sort == .size || sort == .recommended {
            result.sort { lhs, rhs in
                lhs.1.reduce(0) { $0 + $1.size } > rhs.1.reduce(0) { $0 + $1.size }
            }
        }
        if let i = result.firstIndex(where: { $0.0 == "Hors projet" }) { result.append(result.remove(at: i)) }
        return result.map { (name: $0.0, items: $0.1) }
    }
}

/// Une catégorie : la liste classée, partagée avec « Tout le classement ».
struct CategoryView: View {
    let category: CleanupCategory
    var body: some View { ItemBrowser(scope: category).id(category) }
}

struct GroupHeader: View {
    @Environment(AppModel.self) private var model
    let name: String
    let items: [CleanupItem]
    let isCollapsed: Bool
    let toggle: () -> Void

    var body: some View {
        let selectable = items.filter(\.isSelectable)
        let selectedCount = selectable.filter { model.selection.contains($0.id) }.count
        HStack(spacing: Theme.Space.s) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCollapsed ? "Déplier \(name)" : "Replier \(name)")
            Toggle(isOn: Binding(
                get: { !selectable.isEmpty && selectedCount == selectable.count },
                set: { model.setSelection(selectable.map(\.id), selected: $0) }
            )) { EmptyView() }
                .toggleStyle(.checkbox)
                .disabled(selectable.isEmpty)
                .help(selectedCount == 0 ? "Tout mettre dans le bac" : "Tout retirer du bac")
            Text(name).font(.headline).foregroundStyle(.primary).lineLimit(1)
            Text(selectedCount > 0 ? "\(selectedCount)/\(items.count)" : "\(items.count)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Text(items.reduce(0) { $0 + $1.size }.formattedBytes)
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// Un élément : case du bac, nom, pourquoi il est là, où il est, combien il pèse.
struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem
    var showsCategory = false
    @State private var hovering = false

    var body: some View {
        let blocking = model.blockingApps(for: item)
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Toggle(isOn: Binding(get: { model.selection.contains(item.id) }, set: { _ in model.toggle(item) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .disabled(!item.isSelectable)
                .padding(.top, 1)
                .accessibilityLabel("Bac : " + item.title)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Theme.Space.s) {
                    if showsCategory { CategoryIcon(category: item.category, size: 18) }
                    Text(item.title).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    RiskTag(safety: item.safety)
                    if let path = item.path, let volume = Volumes.volumeName(for: path) {
                        VolumeBadge(name: volume)
                    }
                    if !item.method.isRestorable && item.method.isActionable {
                        Label("Définitif", systemImage: "terminal")
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                            .help("Nettoyé par « \(item.method.label) » : ne passe pas par la Corbeille.")
                    }
                }
                Text(item.detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if let reason = item.protectedReason {
                    Label(reason, systemImage: "lock.fill").font(.caption).foregroundStyle(.orange)
                } else if !blocking.isEmpty {
                    Label("Quittez " + blocking.joined(separator: ", ") + " avant le nettoyage",
                          systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                }
                if let path = item.path {
                    Text(Paths.abbreviate(path)).font(.caption.monospaced()).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: Theme.Space.m)
            VStack(alignment: .trailing, spacing: 3) {
                Text(item.size.formattedBytes).font(.callout.monospacedDigit().weight(.semibold))
                if let date = item.lastModified {
                    Text(date.relativeFrench).font(.caption).foregroundStyle(.tertiary)
                }
                if item.path != nil {
                    Button { model.reveal(item) } label: { Image(systemName: "arrow.up.forward.app") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Afficher dans le Finder")
                        .opacity(hovering ? 1 : 0)
                        .accessibilityLabel("Afficher dans le Finder")
                }
            }
        }
        .padding(.vertical, 6)
        .opacity(item.isSelectable ? 1 : 0.6)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { model.reveal(item) }
        .contextMenu {
            if item.isSelectable {
                Button(model.selection.contains(item.id) ? "Retirer du bac" : "Mettre dans le bac") { model.toggle(item) }
                Divider()
            }
            if item.path != nil {
                Button("Afficher dans le Finder") { model.reveal(item) }
                Button("Copier le chemin") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.allPaths.joined(separator: "\n"), forType: .string)
                }
            }
            Text("Méthode : " + item.method.label)
        }
    }
}

struct EmptyCategoryView: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory?

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            if category.map({ model.scanningCategories.contains($0) }) ?? model.isScanning {
                ProgressView().controlSize(.small)
                Text("Analyse en cours…").foregroundStyle(.secondary)
            } else if model.phase == .idle {
                Text("Pas encore analysé").font(.title3.weight(.semibold))
                Text("Une analyse, en lecture seule, remplit cette liste en quelques secondes.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Analyser mon Mac") { model.scanAll() }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .controlSize(.large)
                    .padding(.top, Theme.Space.xs)
            } else {
                Image(systemName: "checkmark.circle").font(.system(size: 40, weight: .light)).foregroundStyle(.green)
                Text("Rien à nettoyer ici").font(.title3.weight(.semibold))
                if let category { Text(category.subtitle).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
