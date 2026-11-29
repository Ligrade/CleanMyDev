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
                .help("Revoir le bac puis le vider dans la Corbeille (⌘⌫)")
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
    @State private var acknowledgedRisk = false

    var body: some View {
        let cart = model.cart
        let allItems = cart.items + cart.jobs.flatMap(\.leftovers)
        let permanent = cart.items.filter { !$0.method.isRestorable }
        let risky = allItems.filter { $0.safety != .safe }
        let blockers = Set(cart.items.flatMap { model.blockingApps(for: $0) } + cart.jobs.compactMap(blockingName)).sorted()
        let sections = Dictionary(grouping: cart.items, by: \.category)
            .map { (category: $0.key, items: $0.value.sorted { $0.size > $1.size }) }
            .sorted { $0.items.reduce(0) { $0 + $1.size } > $1.items.reduce(0) { $0 + $1.size } }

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
                                      size: section.items.reduce(0) { $0 + $1.size }) {
                            model.removeFromCart(section.items.map(\.id))
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 220)

            Divider()

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Label(permanent.isEmpty
                      ? "Tout part à la Corbeille et se restaure depuis l'Historique."
                      : "\(plural(permanent.count, "élément")) nettoyé\(permanent.count > 1 ? "s" : "") par commande officielle, sans Corbeille : définitif.",
                      systemImage: permanent.isEmpty ? "arrow.uturn.backward.circle" : "terminal")
                    .foregroundStyle(permanent.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                if !blockers.isEmpty {
                    Label("Quittez d'abord \(blockers.joined(separator: ", ")) : sinon ces éléments seront ignorés.",
                          systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                }
                if !risky.isEmpty {
                    Toggle("J'ai vérifié les \(plural(risky.count, "élément")) à vérifier ou risqués", isOn: $acknowledgedRisk)
                        .toggleStyle(.checkbox)
                }
                if model.isRestoredScan, let date = model.lastScanDate {
                    Label("Ces éléments viennent de l'analyse \(date.relativeFrench) : leur taille a pu changer depuis.",
                          systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(.secondary)
                }
                Text("L'espace n'est vraiment libéré qu'une fois la Corbeille vidée.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .font(.callout)
            .padding(.horizontal, Theme.Space.xl)
            .padding(.vertical, Theme.Space.l)

            HStack {
                Button("Tout retirer") {
                    model.emptyCart()
                    dismiss()
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(permanent.isEmpty ? "Mettre à la Corbeille" : "Nettoyer") { model.cleanCart() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(cart.isEmpty || model.isScanning || (!risky.isEmpty && !acknowledgedRisk))
            }
            .padding(.horizontal, Theme.Space.xl)
            .padding(.bottom, Theme.Space.xl)
        }
        .frame(width: 600, height: 640)
        .background(.background)
        .onChange(of: cart.isEmpty) { _, empty in if empty { dismiss() } }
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

struct OutcomeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let outcome: AppModel.OutcomeSummary

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: outcome.failures.isEmpty ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(outcome.failures.isEmpty ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(outcome.freed > 0 ? "\(outcome.freed.formattedBytes) libérés" : "Nettoyage terminé")
                        .font(.title2.weight(.semibold))
                    Text(plural(outcome.succeeded, "élément traité", "éléments traités")
                         + (outcome.failures.isEmpty ? "" : " · \(outcome.failures.count) ignoré\(outcome.failures.count > 1 ? "s" : "")"))
                        .foregroundStyle(.secondary)
                }
            }
            if !outcome.failures.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        ForEach(Array(outcome.failures.enumerated()), id: \.offset) { _, failure in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(failure.title).font(.callout.weight(.semibold))
                                Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
            }
            Text("Ces éléments sont dans la Corbeille. Videz-la pour récupérer l'espace, ou restaurez-les depuis l'Historique.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Ouvrir la Corbeille") { model.openTrash() }
                Button("Historique") {
                    model.destination = .history
                    dismiss()
                }
                Spacer()
                Button("OK") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Space.xl)
        .frame(width: 480)
    }
}
