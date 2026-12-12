import SwiftUI
import UniformTypeIdentifiers

/// Désinstaller une app du disque interne avec tout ce qu'elle a laissé (préférences, caches, conteneurs…).
struct AppsView: View {
    @Environment(AppModel.self) private var model
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            appList
                .frame(minWidth: 250, idealWidth: 300, maxWidth: 340)
            Divider()
            detail
                .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .navigationTitle("Applications")
        .task { model.uninstaller.loadIfNeeded() }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.uninstaller.handleDrop(url) }
            }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(Label("Déposez une app pour trouver ses fichiers", systemImage: "arrow.down.app")
                        .font(.title3.weight(.semibold)))
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Liste

    private var appList: some View {
        @Bindable var u = model.uninstaller
        return VStack(spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Rechercher une app", text: $u.search).textFieldStyle(.plain)
                Picker("Tri", selection: $u.sort) {
                    ForEach(UninstallerModel.SortOrder.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 112)
            }
            .padding(.horizontal, Theme.Space.m)
            .padding(.vertical, Theme.Space.s + 2)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, Theme.Space.l)
            .padding(.top, Theme.Space.l)
            .padding(.bottom, Theme.Space.s)

            if u.isLoading && u.apps.isEmpty {
                Spacer()
                ProgressView("Recherche des applications…")
                Spacer()
            } else {
                List(selection: Binding(get: { u.selectedPath }, set: { u.select($0) })) {
                    ForEach(u.visibleApps) { app in
                        AppRow(app: app).tag(app.path)
                    }
                }
                .listStyle(.inset)
                // Un peu d'air sur les bords : la barre de défilement ne touche plus les tailles.
                .contentMargins(.horizontal, Theme.Space.s, for: .scrollContent)
                .contentMargins(.vertical, Theme.Space.s, for: .scrollContent)
            }
            if let error = u.dropError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .padding(10)
            }
            Text("\(plural(u.apps.count, "app")) sur le disque interne · glissez une app ici")
                .font(.caption).foregroundStyle(.tertiary)
                .padding(.top, Theme.Space.s)
                .padding(.bottom, Theme.Space.m)
        }
    }

    // MARK: Détail

    @ViewBuilder
    private var detail: some View {
        let u = model.uninstaller
        if let app = u.selectedApp {
            AppDetail(app: app)
        } else {
            VStack(spacing: 14) {
                Image(systemName: "app.badge.checkmark")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.accent)
                Text("Désinstaller proprement").font(.title2.weight(.semibold))
                Text("Choisissez une app ou glissez-la ici. CleanMyDev retrouve ses préférences, caches, conteneurs et agents de lancement sur le disque interne. Supprimez-la : l'app et toutes ses traces partent tout de suite.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 420)
            }
            .padding(40)
        }
    }
}

private struct AppRow: View {
    let app: InstalledApp

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).lineLimit(1)
                Text(app.lastUsed.map { "Ouverte " + $0.relativeFrench } ?? app.bundleID)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let size = app.size {
                Text(size.formattedBytes).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.vertical, Theme.Space.s - 2)
        .padding(.trailing, Theme.Space.s)
    }
}

private struct AppDetail: View {
    @Environment(AppModel.self) private var model
    let app: InstalledApp
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    contents
                }
                .padding(28)
            }
            Divider()
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 18) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.title.weight(.semibold))
                Text([app.version.map { "Version \($0)" }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if app.isAppStore {
                        Label("App Store", systemImage: "bag").font(.caption).foregroundStyle(.secondary)
                    }
                    if let last = app.lastUsed {
                        Label("Ouverte " + last.relativeFrench, systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Afficher dans le Finder") { model.reveal(path: app.path) }
                        .buttonStyle(.link).font(.caption)
                }
            }
            Spacer()
        }
    }

    /// Tout ce qui peut partir : l'app d'abord, puis chaque famille de fichiers qu'elle a laissés.
    private var contents: some View {
        let u = model.uninstaller
        let groups = Dictionary(grouping: u.leftovers, by: \.group)
            .sorted { $0.value.reduce(0) { $0 + $1.size } > $1.value.reduce(0) { $0 + $1.size } }
        let total = (app.size ?? 0) + u.leftovers.reduce(0) { $0 + $1.size }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tout ce que \(app.name) occupe").font(.headline)
                    Text(u.isSearchingLeftovers ? "Recherche des fichiers laissés…"
                         : "\(plural(u.leftovers.count + 1, "élément")) · \(total.formattedBytes)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                if !u.isSearchingLeftovers {
                    Button(u.everythingSelected ? "Tout décocher" : "Tout cocher") {
                        u.selectEverything(!u.everythingSelected)
                    }
                    .buttonStyle(.link)
                }
            }

            section("Application") { AppBundleRow(app: app) }

            if u.isSearchingLeftovers {
                HStack(spacing: Theme.Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Recherche des préférences, caches et conteneurs…").foregroundStyle(.secondary)
                }
                .padding(.top, Theme.Space.xs)
            } else if u.leftovers.isEmpty {
                Label("Aucun autre fichier trouvé : l'app ne laisse rien d'autre sur le disque interne.",
                      systemImage: "checkmark.seal")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(groups, id: \.key) { group, items in
                    section(group) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { BlockDivider(leading: 40) }
                            LeftoverRow(item: item)
                        }
                    }
                }
            }

            // Fichiers de configuration qui citent encore l'app : signalés seulement, rien n'est modifié.
            if !u.isSearchingLeftovers && !u.references.isEmpty {
                section("Encore cité dans") {
                    ForEach(Array(u.references.prefix(ReferenceFinder.displayLimit).enumerated()), id: \.element.id) { index, reference in
                        if index > 0 { BlockDivider(leading: 40) }
                        ConfigReferenceRow(reference: reference)
                    }
                    MoreReferencesRow(total: u.references.count)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let body = content()
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            GroupedBlock { body }
        }
    }

    /// Ce que fera la suppression, en une phrase.
    private var summary: String {
        let u = model.uninstaller
        let files = u.selectedLeftovers.count
        switch (u.removeApp, files) {
        case (true, _) where u.everythingSelected && files > 0: return "Désinstallation complète"
        case (true, 0): return "L'app seule"
        case (true, _): return "L'app et " + plural(files, "fichier")
        case (false, 0): return "Rien de coché"
        case (false, _): return plural(files, "fichier") + ", l'app reste"
        }
    }

    private var footer: some View {
        @Bindable var u = model.uninstaller
        let blocking = u.blockingAppName(running: model.runningApps)
        let count = u.selectedLeftovers.count + (u.removeApp ? 1 : 0)
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let blocking {
                Label("Quittez \(blocking) avant le nettoyage, sinon ses fichiers seront ignorés.",
                      systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(summary).font(.headline)
                        .foregroundStyle(u.removeApp ? .primary : .secondary)
                    Text("\(u.totalToFree.formattedBytes) · \(plural(count, "élément"))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)
                Spacer(minLength: Theme.Space.s)
                Button(role: .destructive) {
                    confirming = true
                } label: {
                    Label(model.isCleaning ? "Suppression…" : "Supprimer", systemImage: "trash")
                        .lineLimit(1)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .fixedSize()
                .disabled(u.isSearchingLeftovers || count == 0 || model.isCleaning)
                .help("Supprime tout de suite ce qui est coché, sans passer par la Corbeille")
                .confirmationDialog("Supprimer définitivement \(plural(count, "élément")) ?",
                                    isPresented: $confirming, titleVisibility: .visible) {
                    Button("Supprimer \(u.totalToFree.formattedBytes)", role: .destructive) {
                        if let job = u.draftJob { model.uninstallNow(job) }
                    }
                } message: {
                    Text("\(summary) de \(app.name). Rien ne passe par la Corbeille : impossible de revenir en arrière."
                         + (u.removeApp && app.isAppStore ? " macOS peut demander le mot de passe administrateur pour l'app." : ""))
                }
            }
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
    }
}

/// L'application elle-même, première ligne de ce qui part.
private struct AppBundleRow: View {
    @Environment(AppModel.self) private var model
    let app: InstalledApp

    var body: some View {
        @Bindable var u = model.uninstaller
        HStack(spacing: 10) {
            Toggle(isOn: $u.removeApp) { EmptyView() }
                .toggleStyle(.checkbox)
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text((app.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(u.removeApp ? "L'application elle-même" : "Conservée : seuls ses fichiers partiront")
                    .font(.caption).foregroundStyle(u.removeApp ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                Text(Paths.abbreviate(app.path)).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let size = app.size {
                Text(size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.mini)
            }
            Button { model.reveal(path: app.path) } label: { Image(systemName: "arrow.up.forward.app") }
                .buttonStyle(.borderless).help("Afficher dans le Finder")
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.s + 2)
    }
}

/// « et N autres » sous une liste de références plafonnée ; rien si tout est affiché.
struct MoreReferencesRow: View {
    let total: Int

    var body: some View {
        let more = total - ReferenceFinder.displayLimit
        if more > 0 {
            Text("et \(more) autre\(more > 1 ? "s" : "")")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, Theme.Space.m)
                .padding(.vertical, Theme.Space.s)
        }
    }
}

/// Un fichier de configuration qui cite encore une app ou un paquet : fichier, ligne et terme, jamais le contenu.
struct ConfigReferenceRow: View {
    @Environment(AppModel.self) private var model
    let reference: ConfigReference

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text").foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Paths.abbreviate(reference.path)) · ligne \(reference.line)")
                    .lineLimit(1).truncationMode(.middle)
                Text("Cite « \(Paths.abbreviate(reference.term)) » : à retirer à la main si besoin")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button { model.reveal(path: reference.path) } label: { Image(systemName: "arrow.up.forward.app") }
                .buttonStyle(.borderless).help("Afficher dans le Finder")
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.s + 2)
    }
}

private struct LeftoverRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanupItem

    var body: some View {
        let u = model.uninstaller
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { u.leftoverSelection.contains(item.id) }, set: { _ in u.toggle(item) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .disabled(!item.isSelectable)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).lineLimit(1).truncationMode(.middle)
                    RiskTag(safety: item.safety)
                }
                Text(item.protectedReason ?? item.detail)
                    .font(.caption).foregroundStyle(item.protectedReason == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                Text(Paths.abbreviate(item.path ?? "")).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(item.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button { model.reveal(item) } label: { Image(systemName: "arrow.up.forward.app") }
                .buttonStyle(.borderless).help("Afficher dans le Finder")
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.s + 2)
    }
}
