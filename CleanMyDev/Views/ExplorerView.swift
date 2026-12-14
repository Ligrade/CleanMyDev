import AppKit
import SwiftUI

/// Où part la place : les dossiers du plus lourd au plus léger, un niveau à la fois.
/// Mise à la Corbeille d'un élément après confirmation, seulement si les garde-fous l'autorisent.
struct ExplorerView: View {
    @Environment(AppModel.self) private var model
    /// Vérification git et clés en cours avant de demander confirmation.
    @State private var checking: String?
    @State private var pending: DiskExplorer.Node?
    @State private var refused: (name: String, reason: String)?

    /// Au-delà, le reste est résumé en une ligne.
    private let shownLimit = 300

    var body: some View {
        let explorer = model.explorer
        VStack(spacing: 0) {
            ScreenHeader(title: "Explorateur", subtitle: "Où part la place, dossier par dossier",
                         symbol: "chart.bar.doc.horizontal") {
                if let listing = explorer.listing {
                    TrailingFigure(value: listing.total.formattedBytes, caption: "dans ce dossier")
                }
            }
            Divider()
            pathBar(explorer)
            Divider()
            content(explorer)
        }
        .background(.background)
        .navigationTitle("Explorateur")
        .task { model.explorer.start() }
        .confirmationDialog(pending.map { "Mettre « \($0.name) » à la Corbeille ?" } ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { node in
            Button("Mettre à la Corbeille", role: .destructive) { model.trashExplored(node) }
        } message: { node in
            Text("\(node.size.formattedBytes). Vous pourrez le remettre à sa place depuis l'Historique tant que la Corbeille n'est pas vidée.")
        }
        .alert(refused.map { "« \($0.name) » reste en place" } ?? "",
               isPresented: Binding(get: { refused != nil }, set: { if !$0 { refused = nil } })) {
            Button("OK") { refused = nil }
        } message: {
            Text(refused?.reason ?? "")
        }
    }

    // MARK: Fil d'Ariane

    private func pathBar(_ explorer: DiskExplorerModel) -> some View {
        HStack(spacing: Theme.Space.s) {
            Button { explorer.goUp() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless)
                .disabled(!explorer.canGoUp)
                .help("Dossier parent")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.xs) {
                    let trail = explorer.trail
                    ForEach(Array(trail.enumerated()), id: \.element.path) { index, step in
                        if index > 0 {
                            Image(systemName: "chevron.compact.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        Button(step.name) { explorer.open(step.path) }
                            .buttonStyle(.plain)
                            .foregroundStyle(index == trail.count - 1 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .fontWeight(index == trail.count - 1 ? .medium : .regular)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: Theme.Space.s)
            let roots = explorer.roots
            if roots.count > 1 {
                Menu {
                    ForEach(roots) { root in
                        Button(root.name, systemImage: root.isVolume ? "externaldrive" : "house") { explorer.select(root) }
                    }
                } label: {
                    Label(explorer.root?.name ?? "Disque", systemImage: explorer.root?.isVolume == true ? "externaldrive" : "house")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            Button { explorer.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .disabled(explorer.isLoading)
                .help("Recalculer ce dossier")
        }
        .font(.callout)
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.s)
    }

    // MARK: Contenu

    @ViewBuilder
    private func content(_ explorer: DiskExplorerModel) -> some View {
        if explorer.isLoading {
            VStack(spacing: Theme.Space.m) {
                ProgressView().controlSize(.small)
                Text(explorer.countedBytes > 0 ? explorer.countedBytes.formattedBytes + " comptés…" : "Calcul des tailles…")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Button("Arrêter") { explorer.cancel() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let listing = explorer.listing {
            if listing.nodes.isEmpty {
                NothingHereView(symbol: "folder", detail: listing.unreadable > 0 ? "Ce dossier est illisible sans l'Accès complet au disque." : "Ce dossier est vide.")
            } else {
                list(listing, explorer: explorer)
            }
        } else {
            // Calcul arrêté avant la fin.
            VStack(spacing: Theme.Space.m) {
                NothingHereView(symbol: "chart.bar.doc.horizontal", detail: "Le calcul a été arrêté.").frame(maxHeight: 220)
                Button("Calculer") { explorer.refresh() }
                Spacer()
            }
        }
    }

    private func list(_ listing: DiskExplorer.Listing, explorer: DiskExplorerModel) -> some View {
        let shown = listing.nodes.prefix(shownLimit)
        let rest = listing.nodes.dropFirst(shownLimit)
        let largest = max(listing.nodes.first?.size ?? 0, 1)
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                GroupedBlock {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, node in
                            if index > 0 { BlockDivider(leading: 48) }
                            ExplorerRow(node: node, share: listing.total > 0 ? Double(node.size) / Double(listing.total) : 0,
                                        barFraction: Double(node.size) / Double(largest),
                                        refusal: explorer.refusals[node.path], isChecking: checking == node.path,
                                        canTrash: !model.isCleaning && model.keptStoreProblem == nil && checking == nil,
                                        open: { explorer.open(node.path) },
                                        reveal: { model.reveal(path: node.path) },
                                        trash: { check(node) })
                        }
                        if !rest.isEmpty {
                            BlockDivider(leading: 48)
                            HStack {
                                Text("Et \(plural(rest.count, "autre élément", "autres éléments"))").foregroundStyle(.secondary)
                                Spacer()
                                Text(rest.reduce(Int64(0)) { $0 + $1.size }.formattedBytes)
                                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, Theme.Space.l)
                            .padding(.vertical, Theme.Space.m)
                        }
                    }
                }
                Text(footnote(listing))
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Space.xl)
        }
    }

    private func footnote(_ listing: DiskExplorer.Listing) -> String {
        var text = "Taille occupée sur le disque. Les liens ne sont pas suivis et les autres disques ne sont pas comptés."
        if listing.unreadable > 0 {
            text += " \(plural(listing.unreadable, "élément illisible", "éléments illisibles")) : les tailles sont des minimums, l'Accès complet au disque les complète."
        }
        return text
    }

    /// Git et clés vérifiés hors du fil principal, puis confirmation ou motif du refus.
    private func check(_ node: DiskExplorer.Node) {
        checking = node.path
        let ignored = AppSettings.ignoredFolders
        let kept = model.keptPaths
        Task {
            let reason = await Task.detached(priority: .userInitiated) {
                DiskExplorer.refusal(for: node.path, guardrail: PathGuard(), ignored: ignored, kept: kept, deep: true,
                                      running: DiskExplorer.runningApps())
            }.value
            checking = nil
            if let reason { refused = (node.name, reason) } else { pending = node }
        }
    }
}

private struct ExplorerRow: View {
    let node: DiskExplorer.Node
    /// Part du dossier affiché.
    let share: Double
    /// Longueur de la barre, relative au plus gros élément.
    let barFraction: Double
    let refusal: String?
    let isChecking: Bool
    let canTrash: Bool
    let open: () -> Void
    let reveal: () -> Void
    let trash: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: node.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    if let note { Text(note).font(.caption).foregroundStyle(.tertiary).fixedSize() }
                }
                GeometryReader { geo in
                    Capsule()
                        .fill(Theme.accent.opacity(0.7))
                        .frame(width: max(2, geo.size.width * barFraction))
                }
                .frame(height: 4)
                .frame(maxWidth: 320)
                .accessibilityHidden(true)
            }
            Spacer(minLength: Theme.Space.s)
            if hovering || isChecking { actions }
            VStack(alignment: .trailing, spacing: 1) {
                Text(node.size.formattedBytes).font(.callout.monospacedDigit())
                Text(share >= 0.001 ? share.formatted(.percent.precision(.fractionLength(share < 0.1 ? 1 : 0)).locale(Locale(identifier: "fr_FR"))) : "")
                    .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
            }
            .frame(minWidth: 72, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .opacity(node.canOpen ? 1 : 0)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.s + 2)
        .background(hovering && node.canOpen ? Theme.hairline : .clear)
        .contentShape(Rectangle())
        .onTapGesture { if node.canOpen { open() } }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(node.name), \(node.size.formattedBytes)")
        .accessibilityAddTraits(node.canOpen ? .isButton : [])
        .contextMenu {
            if node.canOpen { Button("Ouvrir", action: open) }
            Button("Afficher dans le Finder", action: reveal)
            Divider()
            Button("Mettre à la Corbeille…", action: trash).disabled(refusal != nil || !canTrash)
        }
    }

    private var note: String? {
        if node.isOtherVolume { return "autre disque" }
        if node.isSymlink { return "lien" }
        if node.unreadable > 0 { return "en partie illisible" }
        return nil
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.s) {
            Button(action: reveal) { Image(systemName: "arrow.up.forward.app") }
                .buttonStyle(.borderless)
                .help("Afficher dans le Finder")
            if isChecking {
                ProgressView().controlSize(.mini).help("Vérification de git et des clés…")
            } else if let refusal {
                Image(systemName: "lock")
                    .foregroundStyle(.secondary)
                    .help(refusal)
                    .accessibilityLabel("Protégé : " + refusal)
            } else {
                Button(action: trash) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .disabled(!canTrash)
                    .help("Mettre à la Corbeille…")
            }
        }
    }
}
