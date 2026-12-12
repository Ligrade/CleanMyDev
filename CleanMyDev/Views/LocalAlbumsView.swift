import AppKit
import SwiftUI

/// Les albums de la bibliothèque Musique dont les fichiers sont sur le disque interne, du plus lourd au plus léger.
/// Rien n'est coché d'office. Un album choisi est retiré de Musique, puis ses fichiers vont à la Corbeille.
struct LocalAlbumsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<String> = []
    @State private var pending: [LocalAlbum]?

    var body: some View {
        let albums = model.localAlbums
        VStack(spacing: 0) {
            ScreenHeader(title: "Albums sur ce Mac",
                         subtitle: "Les albums de Musique dont les fichiers occupent le disque interne",
                         symbol: "music.note.list") {
                if !albums.isEmpty {
                    TrailingFigure(value: albums.reduce(Int64(0)) { $0 + $1.size }.formattedBytes,
                                   caption: "sur ce Mac · " + plural(albums.count, "album"))
                }
            }
            Divider()
            content(albums)
        }
        .background(.background)
        .navigationTitle("Albums sur ce Mac")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let chosen = albums.filter { selection.contains($0.id) }
            if model.isCleaning {
                progressBar
            } else if !chosen.isEmpty {
                selectionBar(chosen)
            }
        }
        .task {
            if model.localAlbumsReadAt == nil { model.readLocalAlbums() }
        }
        .onChange(of: model.localAlbums) { _, albums in
            selection.formIntersection(albums.map(\.id))
        }
        .confirmationDialog(pending.map(confirmTitle) ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { albums in
            Button("Retirer de Musique et mettre à la Corbeille", role: .destructive) {
                model.removeLocalAlbums(albums)
                selection.subtract(albums.map(\.id))
            }
        } message: { albums in
            Text(confirmMessage(albums))
        }
    }

    @ViewBuilder
    private func content(_ albums: [LocalAlbum]) -> some View {
        if albums.isEmpty && model.isReadingLocalAlbums {
            VStack(spacing: Theme.Space.s) {
                ProgressView().controlSize(.small)
                Text("Lecture de la bibliothèque Musique…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let problem = model.localAlbumsProblem {
            VStack(spacing: Theme.Space.m) {
                NothingHereView(symbol: "lock", detail: problem).frame(maxHeight: 260)
                HStack(spacing: Theme.Space.m) {
                    Button("Ouvrir les Réglages Système") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Media") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button("Relire") { model.readLocalAlbums() }
                }
                Spacer()
            }
        } else if albums.isEmpty {
            NothingHereView(symbol: "music.note",
                            detail: "Aucun album de la bibliothèque Musique n'a de fichier sur ce Mac : tout est dans le nuage ou sur un disque externe.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    GroupedBlock {
                        // Paresseux : une grosse bibliothèque peut compter des milliers d'albums.
                        LazyVStack(spacing: 0) {
                            ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                                if index > 0 { BlockDivider(leading: 44) }
                                row(album)
                            }
                        }
                    }
                    Text("Seuls les morceaux dont le fichier est sur le disque interne sont comptés. Avec la synchronisation de la bibliothèque iCloud, un album retiré disparaît aussi de vos autres appareils.")
                        .font(.caption).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Space.xl)
            }
        }
    }

    private func row(_ album: LocalAlbum) -> some View {
        let chosen = selection.contains(album.id)
        return HStack(spacing: Theme.Space.m) {
            Toggle(isOn: Binding(get: { chosen }, set: { on in
                if on { selection.insert(album.id) } else { selection.remove(album.id) }
            })) { EmptyView() }
                .toggleStyle(.checkbox)
                .disabled(!album.item.isSelectable)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).lineLimit(1).truncationMode(.middle)
                Text(album.item.protectedReason ?? album.artist + " · " + plural(album.tracks.count, "morceau", "morceaux"))
                    .font(.caption)
                    .foregroundStyle(album.item.protectedReason == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: Theme.Space.s)
            Text(album.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            Button { model.reveal(album.item) } label: { Image(systemName: "arrow.up.forward.app") }
                .buttonStyle(.borderless).help("Afficher dans le Finder")
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
    }

    /// Retrait en cours : Musique d'abord, puis la Corbeille.
    private var progressBar: some View {
        HStack(spacing: Theme.Space.m) {
            ProgressView().controlSize(.small)
            Text(model.progressText.isEmpty ? "Retrait de Musique…" : model.progressText)
                .lineLimit(1).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func selectionBar(_ chosen: [LocalAlbum]) -> some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text(plural(chosen.count, "album choisi", "albums choisis")).font(.headline)
                Text(chosen.reduce(Int64(0)) { $0 + $1.size }.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Tout décocher") { selection = [] }.buttonStyle(.link)
            Button("Retirer de Musique…") { pending = chosen }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(model.isCleaning || model.keptStoreProblem != nil)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func confirmTitle(_ albums: [LocalAlbum]) -> String {
        albums.count == 1 ? "Retirer « \(albums[0].title) » de Musique ?" : "Retirer \(albums.count) albums de Musique ?"
    }

    private func confirmMessage(_ albums: [LocalAlbum]) -> String {
        let size = albums.reduce(Int64(0)) { $0 + $1.size }.formattedBytes
        return "Les morceaux sont retirés de la bibliothèque Musique, puis leurs fichiers (\(size)) vont à la Corbeille. "
            + "Avec la synchronisation de la bibliothèque iCloud, l'album disparaît aussi de vos autres appareils. "
            + "Les morceaux de l'album qui ne sont pas sur ce Mac restent dans Musique. "
            + "Leur place dans les listes de lecture, leurs notes et leurs compteurs de lecture sont perdus. "
            + "Restaurer depuis l'Historique remet les fichiers, mais pas l'album dans Musique."
    }
}
