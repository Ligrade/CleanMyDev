import AppKit
import SwiftUI

/// Les plus gros fichiers d'iCloud Drive téléchargés sur ce Mac, à ranger sur le Mac ou sur un SSD.
/// Rien n'est supprimé : un fichier est seulement sorti d'iCloud.
struct ICloudView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<String> = []
    @State private var pending: PendingMove?
    @State private var refusal: String?

    struct PendingMove: Identifiable {
        let id = UUID()
        var files: [ICloudFile]
        var directory: String
        var onVolume: String?
    }

    var body: some View {
        let files = model.icloudFiles
        VStack(spacing: 0) {
            ScreenHeader(title: "iCloud Drive",
                         subtitle: "Les plus gros fichiers téléchargés sur ce Mac",
                         symbol: "icloud", info: .icloud) {
                if !files.isEmpty {
                    TrailingFigure(value: files.reduce(Int64(0)) { $0 + $1.size }.formattedBytes,
                                   caption: "sur ce Mac · " + plural(files.count, "fichier"))
                }
            }
            Divider()
            content(files)
        }
        .background(.background)
        .navigationTitle("iCloud Drive")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let chosen = files.filter { selection.contains($0.id) }
            if !chosen.isEmpty { selectionBar(chosen) }
        }
        .task {
            if model.icloudScannedAt == nil { model.scanICloud() }
        }
        .onChange(of: model.icloudFiles) { _, files in
            selection.formIntersection(files.map(\.id))
        }
        .confirmationDialog(pending.map(confirmTitle) ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { move in
            Button("Déplacer") {
                model.moveICloud(move.files, to: move.directory)
                selection.subtract(move.files.map(\.id))
            }
        } message: { move in
            Text(confirmMessage(move))
        }
        .alert("Dossier refusé", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(refusal ?? "")
        }
    }

    @ViewBuilder
    private func content(_ files: [ICloudFile]) -> some View {
        if files.isEmpty && model.isScanningICloud {
            VStack(spacing: Theme.Space.s) {
                ProgressView().controlSize(.small)
                Text("Lecture d'iCloud Drive…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if files.isEmpty {
            NothingHereView(symbol: "icloud",
                            detail: "Aucun fichier de plus de 100 Mo téléchargé depuis iCloud Drive.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    GroupedBlock {
                        ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                            if index > 0 { BlockDivider(leading: 76) }
                            row(file)
                        }
                    }
                    Text("Seuls les fichiers téléchargés sur ce Mac sont listés. Les déplacer les sort d'iCloud : vos autres appareils ne les auront plus.")
                        .font(.caption).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Space.xl)
            }
        }
    }

    private func row(_ file: ICloudFile) -> some View {
        let moving = model.movingICloudIDs.contains(file.id)
        return HStack(spacing: Theme.Space.m) {
            // Pas de case à cocher comme pour le nettoyage : ici on choisit ce qui sort d'iCloud.
            let chosen = selection.contains(file.id)
            Button {
                if chosen { selection.remove(file.id) } else { selection.insert(file.id) }
            } label: {
                Image(systemName: chosen ? "arrow.up.forward.circle.fill" : "arrow.up.forward.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(chosen ? AnyShapeStyle(Theme.accent2) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .help(chosen ? "Retirer du transfert" : "Ajouter au transfert")
            .accessibilityLabel(chosen ? "Retirer du transfert" : "Ajouter au transfert")
            .disabled(moving)
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Text(location(of: file) + (file.modified.map { " · modifié " + $0.relativeFrench } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: Theme.Space.s)
            Text(file.size.formattedBytes).font(.callout.monospacedDigit()).fixedSize()
            Group {
                if moving {
                    ProgressView().controlSize(.small).frame(width: 92)
                } else {
                    destinationMenu(label: "Déplacer", files: [file])
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
        .contextMenu {
            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) }
        }
    }

    private func selectionBar(_ chosen: [ICloudFile]) -> some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text(plural(chosen.count, "fichier sélectionné", "fichiers sélectionnés")).font(.headline)
                Text(chosen.reduce(Int64(0)) { $0 + $1.size }.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Tout désélectionner") { selection = [] }.buttonStyle(.link)
            destinationMenu(label: "Déplacer vers…", files: chosen, prominent: true)
                .fixedSize()
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func destinationMenu(label: String, files: [ICloudFile], prominent: Bool = false) -> some View {
        Menu {
            Section("Ce Mac") {
                Button("Choisir un dossier…", systemImage: "internaldrive") { choose(files: files, volume: nil) }
            }
            Section("Disques externes") {
                if model.volumes.isEmpty {
                    Text("Aucun SSD branché")
                }
                ForEach(model.volumes) { volume in
                    Button("\(volume.name) · \(volume.available.formattedBytes) libres", systemImage: "externaldrive") {
                        choose(files: files, volume: volume)
                    }
                }
            }
        } label: {
            Text(label)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .tint(prominent ? Theme.accent : nil)
    }

    private func location(of file: ICloudFile) -> String {
        let root = ICloudScanner.root()
        let folder = (file.path as NSString).deletingLastPathComponent
        guard folder.hasPrefix(root) else { return Paths.abbreviate(folder) }
        let rest = folder.dropFirst(root.count).split(separator: "/").joined(separator: " › ")
        return rest.isEmpty ? "iCloud Drive" : "iCloud Drive › " + rest
    }

    /// Demande le dossier d'arrivée, en partant du SSD choisi ou des Documents du Mac.
    private func choose(files: [ICloudFile], volume: VolumeInfo?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Déplacer ici"
        panel.message = volume.map { "Où ranger ces fichiers sur « \($0.name) » ?" } ?? "Où ranger ces fichiers sur ce Mac ?"
        panel.directoryURL = URL(fileURLWithPath: volume?.path ?? Paths.home + "/Documents")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let directory = url.path
        if let problem = ICloudScanner.destinationProblem(directory) {
            refusal = problem
            return
        }
        pending = PendingMove(files: files, directory: directory, onVolume: Volumes.volumeName(for: directory))
    }

    private func confirmTitle(_ move: PendingMove) -> String {
        move.files.count == 1 ? "Sortir « \(move.files[0].name) » d'iCloud ?" : "Sortir \(move.files.count) fichiers d'iCloud ?"
    }

    private func confirmMessage(_ move: PendingMove) -> String {
        let size = move.files.reduce(Int64(0)) { $0 + $1.size }.formattedBytes
        let place = Paths.abbreviate(move.directory)
        let effect = move.onVolume.map { "\(size) libérés sur le Mac et dans iCloud. Les fichiers ne seront lisibles que quand « \($0) » est branché." }
            ?? "\(size) libérés dans iCloud ; l'espace du Mac ne change pas."
        return "Ils iront dans \(place). Vos autres appareils ne les auront plus. " + effect
    }
}
