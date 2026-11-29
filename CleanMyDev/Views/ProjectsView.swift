import SwiftUI

struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<String> = []
    @State private var search = ""
    @State private var filter: Filter = .all
    @State private var sort: Sort = .size

    enum Sort: String, CaseIterable, Identifiable {
        case size = "Taille"
        case activity = "Inactivité"
        case name = "Nom"
        var id: String { rawValue }
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Tous"
        case withVersions = "Plusieurs copies"
        case worktrees = "Worktrees"
        case unsaved = "Non sauvegardé"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: CleanupCategory.projects.title, subtitle: CleanupCategory.projects.subtitle, category: .projects) {
                let total = model.total(of: .projects)
                if total > 0 {
                    TrailingFigure(value: total.formattedBytes,
                                   caption: "\(plural(model.families.count, "projet")) · \(plural(model.families.reduce(0) { $0 + $1.environments.count }, "environnement"))")
                }
            }
            if !model.families.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.m) { filterPicker(.segmented); Spacer(minLength: Theme.Space.s); sortPicker }
                    HStack(spacing: Theme.Space.m) { filterPicker(.menu); Spacer(minLength: Theme.Space.s); sortPicker }
                }
                .padding(.horizontal, Theme.Space.xl)
                .padding(.bottom, Theme.Space.m)
            }
            Divider()

            let families = filteredFamilies
            if families.isEmpty {
                if model.families.isEmpty {
                    EmptyCategoryView(category: .projects)
                } else {
                    NothingHereView(detail: search.isEmpty ? "Aucun projet dans ce filtre." : "Aucun projet ne correspond à la recherche.")
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(families) { family in
                            FamilyCard(family: family, isExpanded: expanded.contains(family.id)) {
                                if expanded.contains(family.id) { expanded.remove(family.id) } else { expanded.insert(family.id) }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        // Le contenu reste ancré en haut, quel que soit le filtre choisi.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.background)
        .searchable(text: $search, placement: .toolbar, prompt: "Chercher un projet")
        .navigationTitle("Projets & environnements")
    }

    private func filterPicker<S: PickerStyle>(_ style: S) -> some View {
        Picker("Afficher", selection: $filter) {
            ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(style)
        .labelsHidden()
        .fixedSize()
    }

    private var sortPicker: some View {
        Picker("Trier par", selection: $sort) {
            ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.menu)
        .fixedSize()
        .help("Taille récupérable, projets les moins actifs d'abord, ou ordre alphabétique")
    }

    private var filteredFamilies: [ProjectFamily] {
        let list = model.families.filter { family in
            if !search.isEmpty && !family.name.localizedCaseInsensitiveContains(search)
                && !family.environments.contains(where: { $0.path.localizedCaseInsensitiveContains(search) }) { return false }
            switch filter {
            case .all: return true
            case .withVersions: return family.environments.count > 1
            case .worktrees: return family.environments.contains { $0.kind == .worktree || $0.kind == .claudeWorktree }
            case .unsaved: return family.environments.contains { $0.git?.hasUnsavedWork ?? false }
            }
        }
        switch sort {
        case .size: return list.sorted { $0.totalArtifacts > $1.totalArtifacts }
        case .activity: return list.sorted { ($0.lastActivity ?? .distantPast) < ($1.lastActivity ?? .distantPast) }
        case .name: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}

struct FamilyCard: View {
    @Environment(AppModel.self) private var model
    let family: ProjectFamily
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 14) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    // Un dossier dessiné à la main : la lettre est centrée dans le corps du dossier.
                    let tint = Theme.color(for: .projects)
                    ZStack(alignment: .topLeading) {
                        UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous)
                            .fill(tint.opacity(0.7))
                            .frame(width: 15, height: 8)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tint.gradient)
                            .frame(width: 34, height: 26)
                            .overlay {
                                Text(String(family.name.prefix(1)).uppercased())
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                            }
                            .offset(y: 5)
                    }
                    .frame(width: 34, height: 31, alignment: .topLeading)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(family.name).font(.headline)
                            if !badges.isEmpty {
                                Text(badges.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if hasUnsaved {
                        Label("Travail non sauvegardé", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                            .labelStyle(.iconOnly)
                            .help("Au moins un environnement a des modifications non commitées ou des commits non poussés.")
                    }
                    VStack(alignment: .trailing, spacing: 1) {
                        if family.totalArtifacts > 0 {
                            Text(family.totalArtifacts.formattedBytes).font(.headline.monospacedDigit())
                            Text("récupérables").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Rien à libérer").font(.callout).foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().padding(.horizontal, 14)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(family.environments) { env in
                        EnvironmentSection(environment: env)
                        if env.id != family.environments.last?.id { Divider().padding(.leading, 54) }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    private var hasUnsaved: Bool { family.environments.contains { $0.git?.hasUnsavedWork ?? false } }

    private var badges: [String] {
        var result: [String] = []
        let claude = family.environments.filter { $0.kind == .claudeWorktree }.count
        let worktrees = family.environments.filter { $0.kind == .worktree }.count
        let copies = family.environments.filter { $0.kind == .repository || $0.kind == .folder }.count
        if claude > 0 { result.append(plural(claude, "worktree Claude", "worktrees Claude")) }
        if worktrees > 0 { result.append(plural(worktrees, "worktree")) }
        if copies > 1 { result.append(plural(copies, "version")) }
        return result
    }

    private var subtitle: String {
        var parts: [String] = []
        let tech = Set(family.environments.flatMap(\.technologies)).sorted()
        if !tech.isEmpty { parts.append(tech.joined(separator: ", ")) }
        if let last = family.lastActivity { parts.append("actif " + last.relativeFrench) }
        if let main = family.environments.first { parts.append(Paths.abbreviate(main.path)) }
        return parts.joined(separator: " · ")
    }
}

struct EnvironmentSection: View {
    @Environment(AppModel.self) private var model
    let environment: ProjectEnvironment

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: environment.kind.symbol)
                    .foregroundStyle(environment.kind == .claudeWorktree ? Theme.accent2 : .secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(environment.name).font(.callout.weight(.semibold))
                        Text(environment.kind.label).font(.caption2).foregroundStyle(.secondary)
                        if environment.isMissing {
                            Text("dossier disparu").font(.caption2).foregroundStyle(.orange)
                        }
                    }
                    HStack(spacing: 6) {
                        if let git = environment.git {
                            if git.hasUnsavedWork {
                                Image(systemName: "lock.fill").foregroundStyle(.orange).font(.caption2)
                            }
                            Text(git.summary).font(.caption).foregroundStyle(git.hasUnsavedWork ? .orange : .secondary)
                        }
                        if let date = environment.git?.lastCommitDate {
                            Text("· dernier commit " + date.relativeFrench).font(.caption).foregroundStyle(.secondary)
                        } else if let date = environment.lastActivity {
                            Text("· modifié " + date.relativeFrench).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text(Paths.abbreviate(environment.path)).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button { model.reveal(path: environment.path) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("Ouvrir dans le Finder")
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            let items = environment.itemIDs.compactMap { model.item($0) }
            if items.isEmpty {
                Text("Aucune dépendance volumineuse à nettoyer.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .padding(.leading, 54).padding(.bottom, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        ItemRow(item: item)
                            .padding(.leading, 40)
                            .padding(.trailing, 14)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}
