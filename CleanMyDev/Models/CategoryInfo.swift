import SwiftUI

/// Fiche explicative d'une catégorie : ce que c'est, sa nature, ce qui se passe si on la nettoie.
struct CategoryInfo {
    enum Nature {
        case temporary, semiTemporary, mixed, residue, personal

        var label: String {
            switch self {
            case .temporary: "Temporaire"
            case .semiTemporary: "Semi-temporaire"
            case .mixed: "Mixte"
            case .residue: "Résidu"
            case .personal: "Personnel"
            }
        }

        var hint: String {
            switch self {
            case .temporary: "Se recrée tout seul quand il le faut."
            case .semiTemporary: "Se recrée, mais demande du temps ou un téléchargement."
            case .mixed: "Une partie se recrée, une partie compte."
            case .residue: "Ne sert plus à rien sans son app."
            case .personal: "Vos données : rien ne les recrée."
            }
        }

        var color: Color {
            switch self {
            case .temporary: .green
            case .semiTemporary: .yellow
            case .mixed: .orange
            case .residue: .teal
            case .personal: .red
            }
        }
    }

    let what: String
    let nature: Nature
    let ifCleaned: String
    var actionTitle = "Si vous nettoyez"

    /// Fiche de l'écran iCloud Drive.
    static let icloud = CategoryInfo(
        what: "Vos fichiers iCloud Drive téléchargés sur ce Mac. Ils comptent dans votre forfait iCloud et, tant qu'ils sont téléchargés, dans l'espace du Mac. Ceux restés dans le cloud ne sont pas listés : rien n'est téléchargé pour l'analyse.",
        nature: .personal,
        ifCleaned: "Le fichier quitte iCloud : il libère votre forfait, mais vos autres appareils (iPhone, iPad, autres Mac) ne l'ont plus. Vers un SSD, il libère aussi le Mac, et n'est lisible que quand le SSD est branché. Rien n'est supprimé.",
        actionTitle: "Si vous le déplacez")
}

extension CleanupCategory {
    var info: CategoryInfo {
        switch self {
        case .xcode:
            CategoryInfo(
                what: "Ce qu'Xcode produit en travaillant : DerivedData (compilations intermédiaires), simulateurs et leurs runtimes, archives d'apps, symboles des appareils branchés.",
                nature: .semiTemporary,
                ifCleaned: "DerivedData se reconstruit à la prochaine compilation, plus longue une fois. Simulateurs et runtimes se retéléchargent. Les archives, elles, sont uniques : gardez celles des versions publiées, elles servent à lire les rapports de plantage.")
        case .devCaches:
            CategoryInfo(
                what: "Copies des paquets déjà téléchargés par npm, pip, Cargo, Homebrew et les autres. Elles évitent de tout retélécharger à chaque installation.",
                nature: .temporary,
                ifCleaned: "Rien ne casse. La prochaine installation de dépendances retélécharge ce qui manque, donc un peu plus lente et réseau requis.")
        case .aiTools:
            CategoryInfo(
                what: "Caches des apps Electron (Claude, Cursor, VS Code), anciennes versions de Claude Code, modèles d'IA stockés en local.",
                nature: .semiTemporary,
                ifCleaned: "Les caches se recréent. Un modèle local supprimé doit être retéléchargé, souvent plusieurs gigaoctets. La mémoire et les réglages de Claude Code ne sont jamais proposés.")
        case .projects:
            CategoryInfo(
                what: "Vos dépôts de code, leurs worktrees, leurs copies, et les dépendances installées dedans (node_modules, .venv, build…).",
                nature: .mixed,
                ifCleaned: "Votre code n'est jamais proposé. Les dépendances se réinstallent en une commande. Un worktree est une copie de travail : sa branche reste dans le dépôt. Le travail non commité ou non poussé est protégé.")
        case .orphans:
            CategoryInfo(
                what: "Préférences, caches, conteneurs et agents laissés par des apps que vous avez déjà supprimées. Aussi les albums et morceaux retirés de l'app Musique dont les fichiers sont restés dans le dossier Musique, et les anciennes bibliothèques qu'elle garde. Enfin, dans le dossier Partagé du Mac, les « Relocated Items » que macOS y laisse à chaque mise à jour, et ce que des apps absentes ont laissé dans la Bibliothèque du Mac (/Library).",
                nature: .residue,
                ifCleaned: "Aucun effet sur le Mac. Si vous réinstallez un jour l'app, elle repartira de zéro, sans vos anciens réglages. Pour la musique, les fichiers partent à la Corbeille : écoutez-les avant si l'album n'existe nulle part ailleurs.")
        case .systemJunk:
            CategoryInfo(
                what: "Caches des apps, journaux et rapports de plantage. macOS et les apps les écrivent en continu.",
                nature: .temporary,
                ifCleaned: "Ils se recréent au besoin. Une app peut se lancer un peu plus lentement la première fois.")
        case .installed:
            CategoryInfo(
                what: "Les outils installés avec Homebrew (formules et apps « cask ») et les polices ajoutées à votre session. Seuls ceux que vous avez installés vous-même sont listés : les dépendances encore utiles et les polices de macOS n'apparaissent pas.",
                nature: .personal,
                ifCleaned: "Un paquet désinstallé se réinstalle avec brew install, mais un script ou un projet qui s'en sert cessera de marcher d'ici là. Une police mise à la Corbeille disparaît des menus des apps. La désinstallation Homebrew est définitive, sans Corbeille.")
        case .largeFiles:
            CategoryInfo(
                what: "Les fichiers les plus lourds de vos dossiers personnels : vidéos, images disque, archives, exports.",
                nature: .personal,
                ifCleaned: "Ce sont vos fichiers : rien ne les recrée. Ils ne sont jamais cochés d'office, vérifiez chacun avant de le mettre au bac.")
        }
    }
}
