import Foundation
import iTunesLibrary

/// Repère les albums et morceaux restés dans le dossier Media de l'app Musique alors qu'ils ont
/// été retirés de la bibliothèque, ainsi que les anciennes bibliothèques gardées par Musique.
/// Prudence : rien n'est signalé si la bibliothèque n'a pas pu être lue, et tout reste « à vérifier ».
enum MusicScanner {
    static let audioExtensions: Set<String> = ["m4a", "m4p", "mp3", "aac", "aif", "aiff", "wav", "flac", "alac", "caf", "m4b", "mp4", "m4v", "mov"]

    /// Dossiers « Music » des médiathèques Musique / iTunes, où sont rangés les albums Artiste/Album.
    static func mediaRoots(home: String = Paths.home) -> [String] {
        [
            home + "/Music/Music/Media.localized/Music",
            home + "/Music/Music/Media/Music",
            home + "/Music/iTunes/iTunes Media/Music",
            home + "/Music/iTunes/iTunes Music",
        ].filter { Paths.isDirectory($0) && !Paths.isSymlink($0) }
    }

    /// Chemin comparable : standardisé, Unicode composé (le disque et Musique n'encodent pas les accents pareil), minuscules.
    static func key(_ path: String) -> String {
        (path as NSString).standardizingPath.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Fichiers locaux référencés par la bibliothèque Musique, ou nil si elle n'a pas pu être lue.
    static func referencedFiles() -> Set<String>? {
        guard let library = try? ITLibrary(apiVersion: "1.0") else { return nil }
        let items = library.allMediaItems
        guard !items.isEmpty else { return nil }
        let local = Set(items.compactMap { $0.location?.path }.map(key))
        // Aucun fichier local référencé : lecture douteuse (bibliothèque en cours de chargement), on ne signale rien.
        return local.isEmpty ? nil : local
    }

    static func scan(home: String = Paths.home, progress: (@Sendable (String) -> Void)? = nil) -> [CleanupItem] {
        let roots = mediaRoots(home: home)
        let previous = [home + "/Music/Music/Previous Libraries.localized", home + "/Music/Music/Previous Libraries",
                        home + "/Music/iTunes/Previous iTunes Libraries"].filter { Paths.isDirectory($0) && !Paths.isSymlink($0) }
        guard !roots.isEmpty || !previous.isEmpty else { return [] }
        progress?("Albums retirés de Musique…")
        var items: [CleanupItem] = []
        if !roots.isEmpty, let referenced = referencedFiles() {
            items += strays(roots: roots, referenced: referenced, home: home)
        }
        items += previousLibraries(previous, home: home)
        return items
    }

    /// Albums (dossiers Artiste/Album) dont aucun morceau n'est dans la bibliothèque, et morceaux isolés
    /// non référencés dans un album encore présent.
    static func strays(roots: [String], referenced: Set<String>, home: String) -> [CleanupItem] {
        let fm = FileManager.default
        let guardrail = PathGuard(home: home)
        var items: [CleanupItem] = []

        func make(id: String, title: String, detail: String, paths: [String]) -> CleanupItem? {
            guard let first = paths.first else { return nil }
            let size = paths.reduce(Int64(0)) { $0 + SizeCalculator.size(of: $1).bytes }
            guard size > 0 else { return nil }
            var protectedReason: String?
            for p in paths { if case let .refused(reason) = guardrail.check(p) { protectedReason = reason; break } }
            return CleanupItem(
                id: id, title: title, detail: detail, path: first, size: size, safety: .review,
                category: .orphans, group: "Apple Music", method: .trash, ruleID: "music-stray",
                lastModified: Paths.modificationDate(first), protectedReason: protectedReason,
                regenerable: false, additionalPaths: Array(paths.dropFirst()))
        }

        /// Fichiers audio d'un dossier (récursif), en ignorant les liens.
        func audioFiles(in dir: String) -> [String] {
            guard let walker = fm.enumerator(atPath: dir) else { return [] }
            var files: [String] = []
            while let rel = walker.nextObject() as? String {
                let full = dir + "/" + rel
                if Paths.isSymlink(full) { walker.skipDescendants(); continue }
                if audioExtensions.contains((rel as NSString).pathExtension.lowercased()) { files.append(full) }
            }
            return files
        }

        for root in roots {
            for artist in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted() where !artist.hasPrefix(".") {
                if Task.isCancelled { return items }
                let artistPath = root + "/" + artist
                if Paths.isSymlink(artistPath) { continue }
                guard Paths.isDirectory(artistPath) else {
                    // Morceau posé directement dans le dossier Music.
                    if audioExtensions.contains((artist as NSString).pathExtension.lowercased()), !referenced.contains(key(artistPath)),
                       let item = make(id: "music|" + artistPath, title: (artist as NSString).deletingPathExtension,
                                       detail: "Morceau retiré de Musique, fichier encore sur le Mac", paths: [artistPath]) {
                        items.append(item)
                    }
                    continue
                }
                for album in ((try? fm.contentsOfDirectory(atPath: artistPath)) ?? []).sorted() where !album.hasPrefix(".") {
                    let albumPath = artistPath + "/" + album
                    if Paths.isSymlink(albumPath) { continue }
                    let files = Paths.isDirectory(albumPath) ? audioFiles(in: albumPath)
                        : (audioExtensions.contains((album as NSString).pathExtension.lowercased()) ? [albumPath] : [])
                    guard !files.isEmpty else { continue }
                    let missing = files.filter { !referenced.contains(key($0)) }
                    guard !missing.isEmpty else { continue }
                    let isDir = Paths.isDirectory(albumPath)
                    if isDir && missing.count == files.count {
                        if let item = make(id: "music|" + albumPath, title: album + " — " + artist,
                                           detail: "Album retiré de Musique · \(files.count) morceau\(files.count > 1 ? "x" : "") encore sur le Mac",
                                           paths: [albumPath]) { items.append(item) }
                    } else {
                        let title = isDir ? album + " — " + artist : (album as NSString).deletingPathExtension + " — " + artist
                        let detail = isDir
                            ? "\(missing.count) morceau\(missing.count > 1 ? "x" : "") sur \(files.count) retiré\(missing.count > 1 ? "s" : "") de Musique"
                            : "Morceau retiré de Musique, fichier encore sur le Mac"
                        if let item = make(id: "music|" + albumPath + (isDir ? "|partial" : ""), title: title, detail: detail,
                                           paths: missing.sorted()) { items.append(item) }
                    }
                }
            }
        }
        return items
    }

    /// Copies de bibliothèque que Musique garde après une migration ou une réparation.
    static func previousLibraries(_ dirs: [String], home: String) -> [CleanupItem] {
        let guardrail = PathGuard(home: home)
        var items: [CleanupItem] = []
        for dir in dirs {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") {
                let full = dir + "/" + name
                if Paths.isSymlink(full) { continue }
                let size = SizeCalculator.size(of: full).bytes
                guard size > 0 else { continue }
                var protectedReason: String?
                if case let .refused(reason) = guardrail.check(full) { protectedReason = reason }
                items.append(CleanupItem(
                    id: "music|" + full, title: (name as NSString).deletingPathExtension,
                    detail: "Ancienne bibliothèque gardée par Musique après une migration ou une réparation",
                    path: full, size: size, safety: .review, category: .orphans, group: "Apple Music",
                    method: .trash, ruleID: "music-previous-library", lastModified: Paths.modificationDate(full),
                    protectedReason: protectedReason, regenerable: false))
            }
        }
        return items
    }
}
