import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmClear = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ScreenHeader(title: "Historique", subtitle: trashLine, symbol: "clock.arrow.circlepath") {
                HStack(spacing: Theme.Space.l) {
                    TrailingFigure(value: freedTotal.formattedBytes, caption: "nettoyés au total")
                    Menu {
                        Button("Ouvrir la Corbeille") { model.openTrash() }
                        Divider()
                        Button("Effacer l'historique…", role: .destructive) { confirmClear = true }
                            .disabled(model.history.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Plus d'actions")
                }
            }
            Divider()

            if model.history.isEmpty {
                ContentUnavailableView("Aucun nettoyage pour l'instant", systemImage: "sparkles",
                                       description: Text("Les actions apparaîtront ici, avec un bouton pour restaurer."))
            } else {
                Table(model.history) {
                    TableColumn("Date") { entry in
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    }
                    .width(min: 120, ideal: 140)
                    TableColumn("Élément") { entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title).lineLimit(1)
                            if let path = entry.originalPath {
                                Text(Paths.abbreviate(path)).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                            }
                            if let message = entry.message {
                                Text(message).font(.caption).foregroundStyle(entry.succeeded ? Color.secondary : Color.orange).lineLimit(2)
                            }
                        }
                    }
                    TableColumn("Taille") { entry in
                        Text(entry.size > 0 ? entry.size.formattedBytes : "–").monospacedDigit()
                    }
                    .width(80)
                    TableColumn("Méthode") { entry in
                        Text(entry.method).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .width(min: 110, ideal: 150)
                    TableColumn("") { entry in
                        if !entry.succeeded {
                            Label("Ignoré", systemImage: "xmark.circle").foregroundStyle(.orange).labelStyle(.titleAndIcon).font(.caption)
                        } else if entry.restored {
                            Label("Restauré", systemImage: "checkmark").foregroundStyle(.green).font(.caption)
                        } else if entry.trashedPath != nil {
                            Button("Restaurer") { model.restore(entry) }
                        } else {
                            Text("Définitif").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .width(100)
                }
            }

        }
        .background(.background)
        .navigationTitle("Historique")
        .alert("Effacer l'historique ?", isPresented: $confirmClear) {
            Button("Effacer", role: .destructive) { model.clearHistory() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les éléments restent dans la Corbeille, mais vous ne pourrez plus les restaurer en un clic.")
        }
        .alert(model.restoreMessage ?? "", isPresented: Binding(
            get: { model.restoreMessage != nil },
            set: { if !$0 { model.restoreMessage = nil } }
        )) {
            Button("OK") { model.restoreMessage = nil }
        }
        .onAppear { model.refreshSystemInfo() }
    }

    private var trashLine: String {
        if let trash = model.trashSize {
            return "Chaque élément mis à la Corbeille se remet à sa place · Corbeille : \(trash.formattedBytes)"
        }
        return "Chaque élément mis à la Corbeille se remet à sa place"
    }

    private var freedTotal: Int64 {
        model.history.filter { $0.succeeded && !$0.restored }.reduce(0) { $0 + $1.size }
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Général", systemImage: "gearshape") { GeneralSettings() }
            Tab("Disques et dossiers", systemImage: "externaldrive") { StorageSettings() }
            Tab("À propos", systemImage: "info.circle") { AboutSettings() }
        }
        .frame(width: 600, height: 640)
    }
}

/// Apparence, couleur, classement et comportement au lancement.
private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmForget = false

    var body: some View {
        @Bindable var prefs = Preferences.shared
        Form {
            Section("Apparence") {
                Picker("Thème", selection: $prefs.appearance) {
                    ForEach(Preferences.Appearance.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Couleur d'accent") {
                    HStack(spacing: Theme.Space.s) {
                        ForEach(Preferences.Accent.allCases) { accent in
                            AccentSwatch(accent: accent, isSelected: prefs.accent == accent) { prefs.accent = accent }
                        }
                    }
                }
                Toggle("Afficher les tailles dans la barre latérale", isOn: $prefs.showsSidebarSizes)
            }

            Section {
                Picker("Ordre des listes", selection: $prefs.defaultSort) {
                    ForEach(ItemSort.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Mettre d'office le sans-risque dans le bac", isOn: $prefs.preselectsSafe)
            } header: {
                Text("Classement")
            } footer: {
                Text("Sans la case, rien n'est coché après une analyse : vous choisissez tout vous-même.")
            }

            Section {
                Toggle(isOn: .constant(true)) {
                    Label(model.disk?.volumeName ?? "Ce Mac", systemImage: "internaldrive")
                }
                .disabled(true)
                ForEach(model.volumes) { volume in
                    Toggle(isOn: Binding(get: { volume.isEnabled }, set: { model.setVolume(volume, enabled: $0) })) {
                        Label(volume.name, systemImage: "externaldrive")
                    }
                }
                if model.volumes.isEmpty {
                    Text("Aucun disque externe branché.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Disques analysés")
            } footer: {
                Text("Le disque du Mac est toujours analysé. Un SSD désactivé sort des listes tout de suite ; l'activer demande une nouvelle analyse.")
            }

            Section {
                Picker("Au lancement", selection: $prefs.launchScan) {
                    ForEach(Preferences.LaunchScan.allCases) { Text($0.name).tag($0) }
                }
                HStack {
                    if let date = model.lastScanDate {
                        Text("Dernière analyse \(date.relativeFrench)").foregroundStyle(.secondary)
                    } else {
                        Text("Aucune analyse gardée").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Oublier…") { confirmForget = true }
                        .disabled(model.lastScanDate == nil || model.isScanning || model.isCleaning)
                }
            } header: {
                Text("Analyse")
            } footer: {
                Text("L'app garde la dernière analyse et la reprend au lancement. Des fichiers apparus depuis n'y figurent qu'après une nouvelle analyse (⌘R).")
            }

            Section {
                if model.keptEntries.isEmpty {
                    Text("Aucun élément gardé.").foregroundStyle(.secondary)
                } else {
                    ForEach(model.keptEntries) { entry in
                        HStack(spacing: Theme.Space.m) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).lineLimit(1).truncationMode(.middle)
                                Text(entry.key.hasPrefix("/") ? Paths.abbreviate(entry.key.components(separatedBy: "\n")[0]) : "Gardé " + entry.date.relativeFrench)
                                    .font(.caption.monospaced()).foregroundStyle(.tertiary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: Theme.Space.m)
                            Button("Ne plus garder") { model.unkeep(key: entry.key) }
                                .buttonStyle(.borderless)
                                .disabled(model.isCleaning)
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Tout rétablir") { model.unkeepAll() }
                            .disabled(model.isCleaning)
                    }
                }
            } header: {
                Text("Éléments gardés")
            } footer: {
                Text("Vous les avez vérifiés : ils ne sont plus proposés. Les rétablir les fait revenir dans les listes.")
            }

            Section {
                Button("Rétablir l'apparence par défaut") { prefs.resetPersonalization() }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Oublier la dernière analyse ?", isPresented: $confirmForget) {
            Button("Oublier", role: .destructive) { model.forgetLastScan() }
        } message: {
            Text("Les listes se vident et le bac aussi. Rien n'est supprimé sur le disque.")
        }
    }
}

/// Pastille de couleur, comme dans Réglages Système › Apparence.
private struct AccentSwatch: View {
    let accent: Preferences.Accent
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(accent.color)
                .frame(width: 20, height: 20)
                .overlay {
                    if isSelected { Circle().fill(.white).frame(width: 7, height: 7) }
                }
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                .padding(2)
                .overlay {
                    if isSelected { Circle().strokeBorder(accent.color.opacity(0.5), lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .help(accent.name)
        .accessibilityLabel(accent.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct AboutSettings: View {
    var body: some View {
        VStack(spacing: Theme.Space.m) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 96, height: 96)
            Text("CleanMyDev").font(.title2.weight(.semibold))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")")
                .foregroundStyle(.secondary)
            Text("Le nettoyeur de disque pour les développeurs sur Mac.")
                .foregroundStyle(.secondary)
            Label("Aucune donnée ne quitte ce Mac", systemImage: "lock.shield")
                .font(.callout).foregroundStyle(.secondary)
                .padding(.top, Theme.Space.s)
            Spacer()
            Text("by Ligrade").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.top, 48)
        .padding(.bottom, Theme.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Dossiers de projets, disques externes et accès complet au disque.
private struct StorageSettings: View {
    @Environment(AppModel.self) private var model
    @State private var roots = AppSettings.extraRoots
    @State private var ignored = AppSettings.ignoredFolders
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                ForEach(ProjectScanner.defaultRoots, id: \.self) { root in
                    let path = Paths.expand(root)
                    HStack {
                        Image(systemName: Paths.isDirectory(path) ? "folder.fill" : "folder")
                            .foregroundStyle(Paths.isDirectory(path) ? Theme.accent : .secondary)
                        Text(root).foregroundStyle(Paths.isDirectory(path) ? .primary : .tertiary)
                        Spacer()
                        Text("par défaut").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                ForEach(roots, id: \.self) { root in
                    HStack {
                        Image(systemName: "externaldrive.fill").foregroundStyle(Theme.accent2)
                        Text(root)
                        Spacer()
                        Button(role: .destructive) {
                            roots.removeAll { $0 == root }
                            AppSettings.extraRoots = roots
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                }
                Button("Ajouter un dossier de projets…") { addRoot() }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            } header: {
                Text("Dossiers où chercher vos projets")
            } footer: {
                Text("Les disques externes activés ci-dessous sont déjà inclus. Les nettoyages restent limités à ces dossiers, aux disques activés et à votre dossier personnel.")
            }

            Section {
                if model.volumes.isEmpty {
                    Text("Aucun disque externe branché.").foregroundStyle(.secondary)
                }
                ForEach(model.volumes) { volume in
                    Toggle(isOn: Binding(get: { volume.isEnabled }, set: { model.setVolume(volume, enabled: $0) })) {
                        HStack {
                            Image(systemName: "externaldrive.fill").foregroundStyle(Theme.accent2)
                            VStack(alignment: .leading) {
                                Text(volume.name)
                                Text("\(volume.available.formattedBytes) libres sur \(volume.total.formattedBytes) · \(volume.path)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Disques externes")
            } footer: {
                Text("Un disque activé est analysé en entier : projets et worktrees, dépendances, gros fichiers, et ses apps comptent comme installées. Sa racine et ses dossiers système ne sont jamais touchés. Les éléments supprimés vont dans la Corbeille de ce disque.")
            }

            Section {
                Toggle(isOn: Binding(get: { Preferences.shared.scansICloud }, set: { model.setScansICloud($0) })) {
                    Label("Lister les gros fichiers d'iCloud Drive", systemImage: "icloud")
                }
            } header: {
                Text("iCloud Drive")
            } footer: {
                Text("Montre les fichiers iCloud Drive de plus de 100 Mo téléchargés sur ce Mac, pour les ranger sur le Mac ou sur un SSD. Rien n'est téléchargé ni supprimé ; un fichier déplacé quitte iCloud et vos autres appareils.")
            }

            Section {
                Toggle(isOn: Binding(get: { Preferences.shared.showsLocalAlbums }, set: { model.setShowsLocalAlbums($0) })) {
                    Label("Lister les albums de Musique stockés sur ce Mac", systemImage: "music.note.list")
                }
            } header: {
                Text("Musique")
            } footer: {
                Text("Ajoute « Albums sur ce Mac » dans la barre latérale : les albums de la bibliothèque Musique dont les fichiers occupent le disque interne. Un album choisi est retiré de Musique, puis ses fichiers vont à la Corbeille.")
            }

            Section {
                if ignored.isEmpty {
                    Text("Aucun dossier ignoré.").foregroundStyle(.secondary)
                }
                ForEach(ignored, id: \.self) { folder in
                    HStack {
                        Image(systemName: "eye.slash").foregroundStyle(.secondary).frame(width: 18)
                        Text(Paths.abbreviate(folder)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button {
                            ignored.removeAll { $0 == folder }
                            AppSettings.ignoredFolders = ignored
                            model.dropIgnoredItems()
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Analyser de nouveau ce dossier")
                    }
                }
                Button("Ignorer un dossier…") { addIgnored() }
            } header: {
                Text("Dossiers ignorés")
            } footer: {
                Text("L'analyse ne parcourt pas ces dossiers : rien de ce qu'ils contiennent n'est listé ni proposé. Un dossier retiré de la liste revient à la prochaine analyse.")
            }

            Section("Accès complet au disque") {
                HStack {
                    Image(systemName: model.hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield")
                        .foregroundStyle(model.hasFullDiskAccess ? .green : .orange)
                    Text(model.hasFullDiskAccess ? "Accordé" : "Non accordé")
                    Spacer()
                    Button("Ouvrir les Réglages") { FullDiskAccess.openSettings() }
                    Button("Vérifier") { model.refreshSystemInfo() }
                }
            }

        }
        .formStyle(.grouped)
    }

    private func addIgnored() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Ignorer"
        panel.message = "Choisissez les dossiers que l'analyse doit laisser de côté."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !ignored.contains(url.path) { ignored.append(url.path) }
        ignored.sort()
        AppSettings.ignoredFolders = ignored
        model.dropIgnoredItems()
    }

    private func addRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Ajouter"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let problem = AppSettings.validateExtraRoot(url.path) {
            error = problem
            return
        }
        error = nil
        if !roots.contains(url.path) {
            roots.append(url.path)
            AppSettings.extraRoots = roots
        }
    }
}
