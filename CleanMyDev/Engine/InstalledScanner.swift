import AppKit
import CoreText
import Foundation

/// Outils installés à la main : paquets Homebrew et polices de la session.
/// Tout est lu sur le disque (reçus d'installation de Homebrew) : aucune commande `brew` n'est lancée
/// pendant l'analyse, car certaines interrogent le réseau.
enum InstalledScanner {
    static func scan(progress: @Sendable (String) -> Void) -> [CleanupItem] {
        progress("Paquets Homebrew…")
        var items = homebrewItems()
        progress("Polices installées…")
        items += fontItems()
        return items
    }

    // MARK: Homebrew

    static var brewPrefix: String? {
        ["/opt/homebrew", "/usr/local"].first { FileManager.default.isExecutableFile(atPath: $0 + "/bin/brew") && Paths.isDirectory($0 + "/Cellar") }
    }

    struct Formula: Equatable {
        var name: String
        var onRequest: Bool
        var dependencies: [String]
        var installed: Date?
    }

    /// Lit `Cellar/<nom>/<version>/INSTALL_RECEIPT.json` pour chaque formule.
    static func formulae(cellar: String) -> [Formula] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: cellar)) ?? []).sorted().compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            let versions = ((try? fm.contentsOfDirectory(atPath: cellar + "/" + name)) ?? []).filter { !$0.hasPrefix(".") }
            var onRequest = false
            var deps = Set<String>()
            var installed: Date?
            for v in versions {
                guard let data = fm.contents(atPath: "\(cellar)/\(name)/\(v)/INSTALL_RECEIPT.json"),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if json["installed_on_request"] as? Bool == true { onRequest = true }
                for d in json["runtime_dependencies"] as? [[String: Any]] ?? [] {
                    if let n = d["full_name"] as? String { deps.insert(n.split(separator: "/").last.map(String.init) ?? n) }
                }
                if let t = json["time"] as? Double { installed = max(installed ?? .distantPast, Date(timeIntervalSince1970: t)) }
            }
            return Formula(name: name, onRequest: onRequest, dependencies: deps.sorted(), installed: installed)
        }
    }

    /// Formules installées à la main dont aucune autre ne dépend (comme `brew leaves --installed-on-request`),
    /// et dépendances qu'aucune formule demandée n'utilise plus (ce que retire `brew autoremove`).
    static func classify(_ formulae: [Formula]) -> (leaves: [Formula], orphans: [Formula]) {
        let usedByAny = Set(formulae.flatMap(\.dependencies))
        let neededByRequested = Set(formulae.filter(\.onRequest).flatMap(\.dependencies))
        let leaves = formulae.filter { $0.onRequest && !usedByAny.contains($0.name) }
        let orphans = formulae.filter { !$0.onRequest && !neededByRequested.contains($0.name) && !usedByAny.contains($0.name) }
        return (leaves, orphans)
    }

    static func homebrewItems() -> [CleanupItem] {
        guard let prefix = brewPrefix else { return [] }
        let brew = prefix + "/bin/brew"
        let cellar = prefix + "/Cellar"
        let (leaves, orphans) = classify(formulae(cellar: cellar))
        var items: [CleanupItem] = []

        for f in leaves {
            let path = cellar + "/" + f.name
            let size = SizeCalculator.size(of: path).bytes
            items.append(CleanupItem(
                id: "brew-formula|" + f.name, title: f.name,
                detail: "Se réinstalle avec brew install \(f.name).",
                path: path, size: size, safety: .review, category: .installed, group: "Homebrew",
                method: .command(executable: brew, arguments: ["uninstall", "--formula", f.name]),
                ruleID: "brew-formula", lastModified: f.installed))
        }

        if !orphans.isEmpty {
            let paths = orphans.map { cellar + "/" + $0.name }
            let size = paths.reduce(Int64(0)) { $0 + SizeCalculator.size(of: $1).bytes }
            items.append(CleanupItem(
                id: "brew-autoremove", title: "Dépendances orphelines",
                detail: "Installées pour des paquets déjà désinstallés : plus rien ne s'en sert (\(orphans.map(\.name).joined(separator: ", "))).",
                path: paths.first, size: size, safety: .review, category: .installed, group: "Homebrew",
                method: .command(executable: brew, arguments: ["autoremove"]),
                ruleID: "brew-autoremove", additionalPaths: Array(paths.dropFirst())))
        }

        items += caskItems(prefix: prefix, brew: brew)
        return items
    }

    static func caskItems(prefix: String, brew: String) -> [CleanupItem] {
        let fm = FileManager.default
        let caskroom = prefix + "/Caskroom"
        return ((try? fm.contentsOfDirectory(atPath: caskroom)) ?? []).sorted().compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            let root = caskroom + "/" + name
            var size = SizeCalculator.size(of: root).bytes
            var owners: [String] = []
            var extra: [String] = []
            // Une app « cask » s'installe dans /Applications : sa taille compte avec le paquet.
            for app in caskApps(root: root) {
                let appPath = "/Applications/" + app
                guard Paths.isDirectory(appPath) else { continue }
                size += SizeCalculator.size(of: appPath).bytes
                extra.append(appPath)
                if let id = Bundle(path: appPath)?.bundleIdentifier { owners.append(id) }
            }
            return CleanupItem(
                id: "brew-cask|" + name, title: name,
                detail: extra.isEmpty
                    ? "Se réinstalle avec brew install --cask \(name)."
                    : "App installée avec Homebrew (\(extra.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))) : la désinstaller la retire aussi d'Applications.",
                path: root, size: size, safety: .review, category: .installed, group: "Homebrew (apps)",
                method: .command(executable: brew, arguments: ["uninstall", "--cask", name]),
                ruleID: "brew-cask", lastModified: Paths.modificationDate(root),
                owningBundleIDs: owners, additionalPaths: extra)
        }
    }

    /// Noms des .app déclarées par le cask, lus dans sa copie locale `.metadata/…/Casks/<nom>.json`.
    static func caskApps(root: String) -> [String] {
        guard let enumerator = FileManager.default.enumerator(atPath: root + "/.metadata") else { return [] }
        for case let file as String in enumerator where file.hasSuffix(".json") && file.contains("/Casks/") {
            guard let data = FileManager.default.contents(atPath: root + "/.metadata/" + file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let artifacts = json["artifacts"] as? [Any] else { continue }
            return artifacts.compactMap { $0 as? [String: Any] }.flatMap { ($0["app"] as? [Any]) ?? [] }.compactMap { $0 as? String }
        }
        return []
    }

    // MARK: Polices

    static let fontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc", "dfont", "woff", "woff2"]

    /// Polices ajoutées dans ~/Library/Fonts, regroupées par famille. Les polices de macOS
    /// (/System/Library/Fonts) et celles des autres utilisateurs ne sont jamais proposées.
    static func fontItems(home: String = Paths.home) -> [CleanupItem] {
        let dir = home + "/Library/Fonts"
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { fontExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .map { dir + "/" + $0 }
        let byFamily = Dictionary(grouping: files) { familyName(of: $0) }
        return byFamily.keys.sorted().map { family in
            let paths = byFamily[family]!.sorted()
            let size = paths.reduce(Int64(0)) { $0 + SizeCalculator.size(of: $1).bytes }
            return CleanupItem(
                id: "font|" + family, title: family,
                detail: "Police ajoutée à votre session (\(plural(paths.count, "fichier"))). Elle disparaîtra des menus de vos apps ; un document qui l'utilise s'affichera avec une autre police.",
                path: paths.first, size: size, safety: .review, category: .installed, group: "Polices",
                method: .trash, ruleID: "font", lastModified: paths.compactMap(Paths.modificationDate).max(),
                additionalPaths: Array(paths.dropFirst()))
        }
    }

    static func familyName(of path: String) -> String {
        let url = URL(fileURLWithPath: path) as CFURL
        if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor],
           let first = descriptors.first,
           let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String {
            return family
        }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
