import SwiftUI

/// Simulateurs, émulateurs et machines virtuelles qui tournent en arrière-plan, avec de quoi les arrêter.
struct RunningView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming: RunningTask?

    var body: some View {
        let tasks = model.runningTasks
        VStack(spacing: 0) {
            ScreenHeader(title: "Simulateurs / émulateurs en cours",
                         subtitle: "Simulateurs, émulateurs et machines virtuelles qui tournent en arrière-plan",
                         symbol: "play.rectangle.on.rectangle") {
                if !tasks.isEmpty {
                    TrailingFigure(value: tasks.reduce(0) { $0 + $1.memory }.formattedBytes,
                                   caption: "de mémoire · " + plural(tasks.count, "programme"))
                }
            }
            Divider()
            if tasks.isEmpty {
                VStack(spacing: Theme.Space.s) {
                    Image(systemName: "moon.zzz").font(.system(size: 36, weight: .light)).foregroundStyle(.secondary)
                    Text("Rien ne tourne").font(.title3.weight(.semibold))
                    Text("Aucun simulateur, émulateur ni machine virtuelle en arrière-plan.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        if let message = model.runningTaskMessage {
                            Label(message, systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(RunningTask.Kind.allCases, id: \.self) { kind in
                            let group = tasks.filter { $0.kind == kind }
                            if !group.isEmpty { section(kind, group) }
                        }
                        Text("Arrêter un simulateur garde ses données et ses apps. Une app de virtualisation est quittée comme avec ⌘Q ; une machine lancée seule est coupée net, comme si on la débranchait.")
                            .font(.caption).foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Theme.Space.xl)
                }
            }
        }
        .background(.background)
        .navigationTitle("Simulateurs / émulateurs en cours")
        .task { await model.refreshRunningTasks() }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            presenting: confirming) { task in
            Button(task.isAbrupt ? "Couper" : "Quitter", role: .destructive) { model.stop(task) }
        } message: { task in
            Text(task.isAbrupt
                 ? "Le système invité ne s'éteint pas proprement : ce qui n'est pas enregistré dedans sera perdu."
                 : "Les machines ou conteneurs ouverts dans \(task.name) seront fermés.")
        }
    }

    private var confirmTitle: String {
        guard let task = confirming else { return "" }
        return task.isAbrupt ? "Couper « \(task.name) » ?" : "Quitter \(task.name) ?"
    }

    private func section(_ kind: RunningTask.Kind, _ group: [RunningTask]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(kind.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if kind == .simulator, group.filter({ if case .simctl = $0.stop { true } else { false } }).count > 1 {
                    Button("Tout arrêter") { model.stopAllSimulators() }.buttonStyle(.link)
                }
            }
            GroupedBlock {
                ForEach(Array(group.enumerated()), id: \.element.id) { index, task in
                    if index > 0 { BlockDivider(leading: 52) }
                    row(task)
                }
            }
        }
    }

    private func row(_ task: RunningTask) -> some View {
        HStack(spacing: Theme.Space.m) {
            Group {
                if let path = task.appPath {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
                } else {
                    Image(systemName: task.kind.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.name).lineLimit(1)
                Text(task.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Theme.Space.s)
            VStack(alignment: .trailing, spacing: 1) {
                Text(task.memory > 0 ? task.memory.formattedBytes : "–").font(.callout.monospacedDigit())
                Text(String(format: "%.0f %% processeur", task.cpu)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .fixedSize()
            Group {
                if model.stoppingTaskIDs.contains(task.id) {
                    ProgressView().controlSize(.small).frame(width: 70)
                } else {
                    Button(stopLabel(task)) {
                        if case .simctl = task.stop { model.stop(task) } else { confirming = task }
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
    }

    private func stopLabel(_ task: RunningTask) -> String {
        switch task.stop {
        case .quitApp: "Quitter"
        default: "Arrêter"
        }
    }
}
