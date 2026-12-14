import AppKit
import SwiftUI

/// Les apps universelles embarquent une version pour les Mac Intel, inutile sur un Mac à puce Apple.
/// Rien n'est coché d'office. Chaque app choisie est allégée sur une copie, vérifiée, puis remplace l'original.
struct IntelView: View {
    @Environment(AppModel.self) private var model
    @State private var pending: [IntelCandidate]?

    var body: some View {
        let intel = model.intel
        VStack(spacing: 0) {
            ScreenHeader(title: "Code Intel", subtitle: "La version Intel des apps universelles, inutile sur ce Mac",
                         symbol: "cpu") {
                HStack(spacing: Theme.Space.l) {
                    if !intel.candidates.isEmpty {
                        TrailingFigure(value: "≈ " + intel.candidates.reduce(Int64(0)) { $0 + $1.intelBytes }.formattedBytes,
                                       caption: plural(intel.candidates.count, "app universelle", "apps universelles"))
                    }
                    Button { intel.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .disabled(intel.isLoading || model.isCleaning)
                        .help("Relire la liste")
                }
            }
            Divider()
            content(intel)
        }
        .background(.background)
        .navigationTitle("Code Intel")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let chosen = intel.chosen
            if model.isCleaning {
                progressBar
            } else if !chosen.isEmpty {
                selectionBar(chosen)
            }
        }
        .task { model.intel.loadIfNeeded() }
        .confirmationDialog(pending.map(confirmTitle) ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { list in
            Button("Retirer le code Intel") { model.stripIntel(list) }
        } message: { _ in
            Text("Chaque app est copiée, la copie est allégée sans être re-signée, puis sa signature et Gatekeeper sont vérifiés. "
                 + "Alors seulement elle remplace l'app, dont l'original part à la Corbeille. Au moindre échec, l'app reste telle quelle.\n\n"
                 + "Une mise à jour de l'app remet le code Intel. Ouvrez ensuite chaque app pour vérifier qu'elle fonctionne.")
        }
    }

    @ViewBuilder
    private func content(_ intel: IntelSlicesModel) -> some View {
        if !IntelSlices.isAppleSilicon {
            NothingHereView(symbol: "cpu", detail: "Réservé aux Mac à puce Apple : sur un Mac Intel, ce code est celui qui sert.")
        } else if intel.isLoading && intel.loadedAt == nil {
            VStack(spacing: Theme.Space.s) {
                ProgressView().controlSize(.small)
                Text("Lecture des applications…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    if intel.loadedAt != nil && intel.lipo == nil {
                        Label("Il faut les outils de développement d'Apple : dans le Terminal, « xcode-select --install », puis relisez la liste.",
                              systemImage: "wrench.and.screwdriver")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    if intel.candidates.isEmpty {
                        NothingHereView(symbol: "cpu", detail: "Aucune app universelle à alléger sur le disque interne.")
                            .frame(minHeight: 220)
                    } else {
                        GroupedBlock {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(intel.candidates.enumerated()), id: \.element.id) { index, candidate in
                                    if index > 0 { BlockDivider(leading: 76) }
                                    row(candidate, intel: intel)
                                }
                            }
                        }
                        Text("Tailles estimées d'après les binaires universels. Certains fichiers doivent rester intacts pour la signature : le gain réel, parfois moindre, s'affiche dans l'Historique.")
                            .font(.caption).foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !intel.excluded.isEmpty { excludedBlock(intel.excluded) }
                }
                .padding(Theme.Space.xl)
            }
        }
    }

    private func row(_ candidate: IntelCandidate, intel: IntelSlicesModel) -> some View {
        let app = candidate.app
        let chosen = intel.selection.contains(candidate.id)
        return HStack(spacing: Theme.Space.m) {
            Toggle(isOn: Binding(get: { chosen }, set: { on in
                if on { intel.selection.insert(candidate.id) } else { intel.selection.remove(candidate.id) }
            })) { EmptyView() }
                .toggleStyle(.checkbox)
                .disabled(model.isCleaning || intel.lipo == nil)
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).lineLimit(1)
                Text([app.version.map { "Version " + $0 }, Paths.abbreviate((app.path as NSString).deletingLastPathComponent)]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: Theme.Space.s)
            Text("≈ " + candidate.intelBytes.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            Button { model.reveal(path: app.path) } label: { Image(systemName: "arrow.up.forward.app") }
                .buttonStyle(.borderless).help("Afficher dans le Finder")
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
    }

    private func excludedBlock(_ excluded: [IntelExclusion]) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ForEach(excluded) { app in
                    HStack(alignment: .firstTextBaseline) {
                        Text(app.name)
                        Spacer(minLength: Theme.Space.m)
                        Text(app.reason).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                    .font(.callout)
                }
            }
            .padding(.top, Theme.Space.s)
        } label: {
            Text("\(plural(excluded.count, "app universelle laissée", "apps universelles laissées")) telle\(excluded.count > 1 ? "s" : "") quelle\(excluded.count > 1 ? "s" : "")")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.top, Theme.Space.s)
    }

    private var progressBar: some View {
        HStack(spacing: Theme.Space.m) {
            ProgressView().controlSize(.small)
            Text(model.progressText.isEmpty ? "Retrait du code Intel…" : model.progressText)
                .lineLimit(1).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func selectionBar(_ chosen: [IntelCandidate]) -> some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text(plural(chosen.count, "app choisie", "apps choisies")).font(.headline)
                Text("≈ " + chosen.reduce(Int64(0)) { $0 + $1.intelBytes }.formattedBytes)
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Tout décocher") { model.intel.selection = [] }.buttonStyle(.link)
            Button("Retirer le code Intel…") { pending = chosen }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(model.isCleaning || model.keptStoreProblem != nil || model.intel.lipo == nil)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func confirmTitle(_ list: [IntelCandidate]) -> String {
        list.count == 1 ? "Retirer le code Intel de « \(list[0].app.name) » ?" : "Retirer le code Intel de \(list.count) apps ?"
    }
}
