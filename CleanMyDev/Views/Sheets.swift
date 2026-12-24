import SwiftUI

// MARK: Barre du bac

/// Le seul endroit d'où l'on nettoie. Toujours en bas de la fenêtre, identique sur chaque écran.
/// Elle porte aussi l'état de l'analyse et du nettoyage.
struct CartBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cart = model.cart
        let review = cart.items.filter { $0.safety != .safe }.count + cart.jobs.flatMap(\.leftovers).filter { $0.safety != .safe }.count
        HStack(spacing: Theme.Space.m) {
            if model.isCleaning {
                ProgressView().controlSize(.small)
                Text(model.progressText.isEmpty ? "Nettoyage…" : model.progressText)
                    .lineLimit(1).foregroundStyle(.secondary)
                Spacer()
            } else {
                Button { model.openCart() } label: {
                    HStack(spacing: Theme.Space.m) {
                        Image(systemName: cart.isEmpty ? "tray" : "tray.full.fill")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(cart.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent))
                            .frame(width: 20)
                        if cart.isEmpty {
                            Text("Bac vide · cochez ce que vous voulez libérer")
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(cart.size.formattedBytes)
                                    .font(.headline.monospacedDigit())
                                    .contentTransition(.numericText())
                                Text(summary(cart, review: review))
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(cart.isEmpty)
                .help("Voir le contenu du bac")

                if model.isScanning {
                    Divider().frame(height: 20)
                    ProgressView().controlSize(.mini)
                    Text(model.progressText.isEmpty ? "Analyse…" : model.progressText)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Theme.Space.m)
                Button {
                    model.openCart()
                } label: {
                    Text("Nettoyer…").frame(minWidth: 96)
                }
                .fixedSize()
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.large)
                .disabled(cart.isEmpty || model.isScanning)
                .keyboardShortcut(.delete, modifiers: .command)
                .help("Revoir le bac avant de le nettoyer (⌘⌫)")
            }
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .animation(.easeOut(duration: 0.2), value: cart.count)
    }

    private func summary(_ cart: CartPlanner.Plan, review: Int) -> String {
        var parts = [plural(cart.count, "élément") + " dans le bac"]
        if !cart.jobs.isEmpty { parts.append(plural(cart.jobs.count, "app") + " à désinstaller") }
        if review > 0 { parts.append("dont \(review) à vérifier") }
        return parts.joined(separator: " · ")
    }
}

// MARK: Récapitulatif

/// Le récapitulatif unique : tout ce qui va partir, regroupé, avec la possibilité de retirer avant de confirmer.
struct CartSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Résultat du dernier « Vérifier » : nil tant qu'on n'a rien vérifié ou que l'info est périmée.
    @State private var checkResult: CheckResult?
    @State private var isChecking = false
    /// Fichiers de configuration qui citent encore un paquet Homebrew coché (fichier et ligne seulement).
    @State private var references: [ConfigReference] = []

    private enum CheckResult { case stillOpen, allClosed }

    /// Paquets Homebrew du bac : (nom, cask ?).
    private func brewPackages(_ cart: CartPlanner.Plan) -> [String] {
        cart.items.compactMap { item in
            switch item.ruleID {
            case "brew-formula": ["formula|" + item.title]
            case "brew-cask": ["cask|" + item.title]
            // Formules retirées par autoremove : leurs dossiers du Cellar portent leur nom.
            case "brew-autoremove": item.allPaths.map { "formula|" + ($0 as NSString).lastPathComponent }
            default: nil
            }
        }.flatMap { $0 }.sorted()
    }

    var body: some View {
        let cart = model.cart
        let permanent = cart.items.filter { !$0.method.isRestorable }
        // Une désinstallation ne passe jamais par la Corbeille : elle compte comme définitive.
        let definitive = !permanent.isEmpty || !cart.jobs.isEmpty
        let blockers = Set(cart.items.flatMap { model.blockingApps(for: $0) } + cart.jobs.compactMap(blockingName)).sorted()
        let sections = Dictionary(grouping: cart.items, by: \.category)
            .map { (category: $0.key, items: $0.value.sorted { $0.size > $1.size }) }
            .sorted { $0.items.distinctSize > $1.items.distinctSize }

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Bac de nettoyage").font(.title2.weight(.semibold))
                Text("\(cart.size.formattedBytes) · \(plural(cart.count, "élément"))")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(Theme.Space.xl)

            Divider()

            List {
                if !cart.jobs.isEmpty {
                    Section {
                        ForEach(cart.jobs) { job in
                            JobRow(job: job) { model.setJob(nil, for: job.app.path) }
                        }
                    } header: {
                        sectionHeader("Applications à désinstaller", count: cart.jobs.count,
                                      size: cart.jobs.reduce(0) { $0 + $1.size }) {
                            for job in cart.jobs { model.setJob(nil, for: job.app.path) }
                        }
                    }
                }
                ForEach(sections, id: \.category) { section in
                    Section {
                        ForEach(section.items) { item in
                            CartLine(item: item) { model.removeFromCart([item.id]) }
                        }
                    } header: {
                        sectionHeader(section.category.title, count: section.items.count,
                                      size: section.items.distinctSize) {
                            model.removeFromCart(section.items.map(\.id))
                        }
                    }
                }
                // Signalé seulement : rien n'est modifié dans ces fichiers.
                if !references.isEmpty {
                    Section {
                        ForEach(references.prefix(ReferenceFinder.displayLimit)) { ConfigReferenceRow(reference: $0) }
                        MoreReferencesRow(total: references.count)
                    } header: {
                        Text("Paquets encore cités dans").font(.headline)
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 220)

            Divider()

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Label(definitive
                      ? [permanent.isEmpty ? nil : "\(plural(permanent.count, "élément")) nettoyé\(permanent.count > 1 ? "s" : "") sans passer par la Corbeille : définitif.",
                         cart.jobs.isEmpty ? nil : "Les désinstallations sont définitives, sans Corbeille."]
                            .compactMap { $0 }.joined(separator: " ")
                        + (permanent.contains { $0.method == .adminDelete } ? " macOS vous demandera votre mot de passe." : "")
                      : "Tout part à la Corbeille et se restaure depuis l'Historique.",
                      systemImage: definitive ? "terminal" : "arrow.uturn.backward.circle")
                    .foregroundStyle(definitive ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                if !blockers.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                        Label("Quittez d'abord \(blockers.joined(separator: ", ")) : sinon ces éléments seront ignorés.",
                              systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                        Spacer(minLength: Theme.Space.s)
                        if checkResult == .stillOpen {
                            Text("Toujours ouvert").font(.caption).foregroundStyle(.secondary)
                                .transition(.opacity)
                        }
                        Button { check() } label: {
                            Label("Vérifier", systemImage: "arrow.clockwise")
                                .symbolEffect(.rotate, value: isChecking)
                        }
                        .buttonStyle(.borderless)
                        .help("Vérifier si l'app est maintenant fermée")
                    }
                } else if checkResult == .allClosed {
                    Label("C'est fermé : tout sera nettoyé.", systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                        .transition(.opacity)
                }
                if model.isRestoredScan, let date = model.lastScanDate {
                    Label("Ces éléments viennent de l'analyse \(date.relativeFrench) : leur taille a pu changer depuis.",
                          systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(.secondary)
                }
                if cart.usesTrash {
                    Text(permanent.isEmpty
                         ? "L'espace n'est vraiment libéré qu'une fois la Corbeille vidée."
                         : "Le reste part à la Corbeille : son espace n'est libéré qu'une fois celle-ci vidée.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            .font(.callout)
            .padding(.horizontal, Theme.Space.xl)
            .padding(.vertical, Theme.Space.l)

            HStack {
                Spacer()
                Button("Pas sûr", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Supprimer", role: .destructive) { model.cleanCart() }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    // Entrée ne valide que ce qui se restaure : une suppression définitive demande un vrai clic.
                    .keyboardShortcut(definitive ? nil : .defaultAction)
                    .disabled(cart.isEmpty || model.isScanning)
            }
            .padding(.horizontal, Theme.Space.xl)
            .padding(.bottom, Theme.Space.xl)
        }
        .frame(width: 600, height: 640)
        .background(.background)
        .onChange(of: cart.isEmpty) { _, empty in if empty { dismiss() } }
        .task(id: brewPackages(cart)) {
            let packages = brewPackages(cart)
            let found = await Task.detached(priority: .userInitiated) {
                let terms = packages.flatMap { key in
                    let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
                    return ReferenceFinder.terms(forPackage: parts[1], isCask: parts[0] == "cask")
                }
                return terms.isEmpty ? [] : ReferenceFinder.find(terms, in: ReferenceFinder.configFiles())
            }.value
            // Le bac a changé pendant la recherche : ce résultat est périmé, la tâche suivante le remplacera.
            guard !Task.isCancelled, packages == brewPackages(model.cart) else { return }
            references = found
        }
        // L'app se ferme pendant que le bac est ouvert : on le dit, sans attendre un clic.
        .onChange(of: blockers.isEmpty) { wasEmpty, isEmpty in
            if !wasEmpty, isEmpty { withAnimation { checkResult = .allClosed } }
        }
    }

    private func check() {
        isChecking.toggle()
        model.refreshRunningApps()
        let cart = model.cart
        let stillOpen = !(cart.items.flatMap { model.blockingApps(for: $0) } + cart.jobs.compactMap(blockingName)).isEmpty
        withAnimation { checkResult = stillOpen ? .stillOpen : .allClosed }
        if stillOpen {
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation { if checkResult == .stillOpen { checkResult = nil } }
            }
        }
    }

    private func blockingName(_ job: UninstallJob) -> String? {
        let ids = Set(job.app.allBundleIDs.map { $0.lowercased() })
        return model.runningApps.first { ids.contains($0.id) }?.name
    }

    private func sectionHeader(_ title: String, count: Int, size: Int64, remove: @escaping () -> Void) -> some View {
        HStack(spacing: Theme.Space.s) {
            Text(title).font(.headline)
            Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Text(size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button("Retirer", action: remove).buttonStyle(.borderless).font(.callout)
        }
    }
}

private struct CartLine: View {
    let item: CleanupItem
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            RiskTag(safety: item.safety)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Text(item.group).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                // Un groupe entier se coche d'un clic : les bases locales perdues sont redites ici, avant de confirmer.
                if item.detail.hasPrefix(ProjectScanner.worktreeDataPrefix) {
                    Text(item.detail).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Text(item.size.formattedBytes).monospacedDigit().foregroundStyle(.secondary)
            Button(action: remove) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .help("Retirer du bac")
                .accessibilityLabel("Retirer \(item.title) du bac")
        }
        .padding(.vertical, 2)
    }
}

private struct JobRow: View {
    let job: UninstallJob
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: job.app.path))
                .resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(job.app.name).lineLimit(1)
                Text(job.removeApp
                     ? "L'app et \(plural(job.leftovers.count, "fichier restant", "fichiers restants"))"
                     : "\(plural(job.leftovers.count, "fichier restant", "fichiers restants")) seulement")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(job.size.formattedBytes).monospacedDigit().foregroundStyle(.secondary)
            Button(action: remove) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .help("Retirer du bac")
                .accessibilityLabel("Retirer \(job.app.name) du bac")
        }
        .padding(.vertical, 2)
    }
}

// MARK: Résultat

/// Pastille flottante façon HUD macOS : une coche, la place libérée, puis elle s'efface seule.
struct ToastView: View {
    let toast: AppModel.Toast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: toast.symbol)
                .font(.system(size: 26, weight: .regular))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, toast.isWarning ? Color.orange : Color.green)
                .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : appeared)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.headline.monospacedDigit())
                if let detail = toast.detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
            }
            .fixedSize()
        }
        .padding(.leading, Theme.Space.l)
        .padding(.trailing, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
        .accessibilityElement(children: .combine)
        .onAppear { appeared = true }
    }
}
