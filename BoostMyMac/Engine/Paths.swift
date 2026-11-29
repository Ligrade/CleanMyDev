import Foundation

/// Résolution des chemins. `BOOSTMYMAC_HOME` permet de pointer l'app vers un dossier
/// de test (fixtures) au lieu du vrai dossier personnel.
enum Paths {
    static var home: String {
        if let override = ProcessInfo.processInfo.environment["BOOSTMYMAC_HOME"], !override.isEmpty {
            return (override as NSString).standardizingPath
        }
        return NSHomeDirectory()
    }

    static var isOverridden: Bool {
        ProcessInfo.processInfo.environment["BOOSTMYMAC_HOME"].map { !$0.isEmpty } ?? false
    }

    static func expand(_ path: String, home: String = Paths.home) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + String(path.dropFirst(1)) }
        return path
    }

    static func abbreviate(_ path: String, home: String = Paths.home) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// Développe un motif simple : `*` et `?` autorisés dans chaque composant.
    static func glob(_ pattern: String, home: String = Paths.home) -> [String] {
        let expanded = expand(pattern, home: home)
        guard expanded.hasPrefix("/") else { return [] }
        let components = expanded.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var current = ["/"]
        let fm = FileManager.default
        for component in components {
            var next: [String] = []
            let isPattern = component.contains("*") || component.contains("?") || component.contains("[")
            for base in current {
                if isPattern {
                    guard let children = try? fm.contentsOfDirectory(atPath: base) else { continue }
                    for child in children.sorted() where fnmatch(component, child, 0) == 0 {
                        // Les motifs ne capturent pas les fichiers cachés sauf si demandé.
                        if child.hasPrefix(".") && !component.hasPrefix(".") { continue }
                        next.append((base as NSString).appendingPathComponent(child))
                    }
                } else {
                    let candidate = (base as NSString).appendingPathComponent(component)
                    if lexists(candidate) { next.append(candidate) }
                }
            }
            current = next
            if current.isEmpty { break }
        }
        return current
    }

    /// Chemin réel (liens résolus, « /private » conservé), pour comparer des chemins entre eux.
    static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return (path as NSString).standardizingPath }
        defer { free(resolved) }
        return String(cString: resolved).precomposedStringWithCanonicalMapping
    }

    /// Existence sans suivre le dernier lien symbolique.
    static func lexists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    static func isDirectory(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    static func modificationDate(_ path: String) -> Date? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
    }
}
