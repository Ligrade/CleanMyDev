import SwiftUI

/// Vocabulaire visuel : une seule couleur d'accent, des teintes douces par catégorie,
/// trois couleurs de risque, des surfaces système. Voir DESIGN.md.
enum Theme {
    /// Couleur choisie dans les Réglages (indigo par défaut).
    @MainActor static var accent: Color { Preferences.shared.accent.color }
    /// Disques externes : violet, ou indigo si l'accent choisi est déjà violet.
    @MainActor static var accent2: Color {
        Preferences.shared.accent == .violet ? Preferences.Accent.indigo.color : Preferences.Accent.violet.color
    }

    /// Espacements (grille de 4 pt).
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    static let radius: CGFloat = 12
    /// Fond léger des blocs groupés (fonctionne en clair et en sombre).
    static let surface = Color.primary.opacity(0.045)
    static let hairline = Color.primary.opacity(0.08)

    static func color(for safety: Safety) -> Color {
        switch safety {
        case .safe: .green
        case .review: .orange
        case .dangerous: .red
        }
    }

    static func color(for category: CleanupCategory) -> Color {
        switch category {
        case .xcode: Color(red: 0.25, green: 0.56, blue: 0.98)
        case .devCaches: Color(red: 0.93, green: 0.60, blue: 0.22)
        case .aiTools: Color(red: 0.70, green: 0.45, blue: 0.92)
        case .projects: Color(red: 0.22, green: 0.70, blue: 0.56)
        case .orphans: Color(red: 0.90, green: 0.42, blue: 0.46)
        case .systemJunk: Color(red: 0.52, green: 0.57, blue: 0.66)
        case .installed: Color(red: 0.36, green: 0.62, blue: 0.70)
        case .largeFiles: Color(red: 0.84, green: 0.68, blue: 0.20)
        }
    }
}

extension Int64 {
    var formattedBytes: String { ByteFormatter.string(self) }
}

/// Pastille de risque : un point coloré, et le mot seulement quand il faut faire attention.
struct RiskTag: View {
    let safety: Safety
    var showsSafeLabel = false

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.color(for: safety)).frame(width: 7, height: 7)
            if safety != .safe || showsSafeLabel {
                Text(safety.label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(safety == .safe ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.color(for: safety)))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .help(safety.label + " : " + safety.explanation)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(safety.label)
    }
}

/// Icône de catégorie : symbole teinté sur un fond très léger de la même teinte.
struct CategoryIcon: View {
    let category: CleanupCategory
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(Theme.color(for: category))
            .frame(width: size, height: size)
            .background(Theme.color(for: category).opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Indique qu'un élément se trouve sur un disque externe.
struct VolumeBadge: View {
    let name: String

    var body: some View {
        Label(name, systemImage: "externaldrive")
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .fixedSize()
            .help("Sur le disque externe « \(name) ». Mis à la Corbeille, il reste sur ce disque jusqu'à ce qu'elle soit vidée.")
    }
}

/// Barre de stockage façon Réglages Système : occupé, dont récupérable, et libre.
struct StorageBar: View {
    let used: Int64
    let total: Int64
    var reclaimable: Int64 = 0
    var tint: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let usedW = total > 0 ? w * CGFloat(Double(used) / Double(total)) : 0
            let recW = total > 0 ? min(usedW, w * CGFloat(Double(reclaimable) / Double(total))) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                HStack(spacing: 0) {
                    Rectangle().fill(tint.opacity(0.75)).frame(width: max(0, usedW - recW))
                    Rectangle().fill(Color.green.opacity(0.8)).frame(width: recW)
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 8)
        .animation(.smooth(duration: 0.4), value: reclaimable)
        .accessibilityElement()
        .accessibilityLabel("\(used.formattedBytes) utilisés sur \(total.formattedBytes), dont \(reclaimable.formattedBytes) récupérables")
    }
}

/// Titre d'écran sobre : nom, description, et ce qui compte à droite.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    var category: CleanupCategory?
    var symbol: String?
    /// Fiche « i » d'un écran qui n'est pas une catégorie.
    var info: CategoryInfo?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            if let category {
                CategoryIcon(category: category, size: 36)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.title2.weight(.semibold))
                    if let category {
                        CategoryInfoButton(info: category.info, title: category.title)
                    } else if let info {
                        CategoryInfoButton(info: info, title: title)
                    }
                }
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Theme.Space.l)
            trailing()
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.top, Theme.Space.l)
        .padding(.bottom, Theme.Space.m)
    }
}

/// Petit « i » à côté du titre : ce que ces fichiers font sur le Mac, purement informatif.
struct CategoryInfoButton: View {
    let info: CategoryInfo
    let title: String
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(shown ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("À quoi servent ces fichiers ?")
        .accessibilityLabel("À propos de \(title)")
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            CategoryInfoCard(info: info)
        }
    }
}

struct CategoryInfoCard: View {
    let info: CategoryInfo

    init(info: CategoryInfo) { self.info = info }
    init(category: CleanupCategory) { self.info = category.info }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: 6) {
                Circle().fill(info.nature.color).frame(width: 7, height: 7)
                Text(info.nature.label).font(.caption.weight(.semibold))
                Text("· " + info.nature.hint).font(.caption).foregroundStyle(.secondary)
            }
            section("Sur votre Mac", info.what)
            section(info.actionTitle, info.ifCleaned)
        }
        .padding(Theme.Space.l)
        .frame(width: 320, alignment: .leading)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Valeur alignée à droite : chiffre en gras, légende discrète.
struct TrailingFigure: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).contentTransition(.numericText())
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension Date {
    var relativeFrench: String {
        if abs(timeIntervalSinceNow) < 60 { return "à l'instant" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.unitsStyle = .full
        return f.localizedString(for: self, relativeTo: Date())
    }
}

/// Accord simple au pluriel : « 1 élément », « 3 éléments ».
func plural(_ count: Int, _ singular: String, _ pluralForm: String? = nil) -> String {
    "\(count) " + (count > 1 ? (pluralForm ?? singular + "s") : singular)
}

/// Bloc groupé façon Réglages : un fond léger, des lignes séparées par un filet.
struct GroupedBlock<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

struct BlockDivider: View {
    var leading: CGFloat = Theme.Space.l
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, leading) }
}
