import Foundation
import iTunesLibrary

/// Un morceau de la bibliothèque Musique, tel que lu par iTunesLibrary.
struct LibraryTrack: Sendable, Hashable {
    /// Identifiant persistant au format de Musique (16 chiffres hexadécimaux), passé tel quel à AppleScript.
    var persistentID: String
    var artist: String
    var album: String
    var path: String?
    /// Morceau Apple Music, iCloud ou protégé : son téléchargement se gère dans Musique, pas ici.
    var isCloudOrProtected = false
}

/// Un album de la bibliothèque Musique dont des fichiers sont sur le disque interne.
struct LocalAlbum: Identifiable, Sendable, Hashable {
    var artist: String
    var title: String
    var tracks: [LibraryTrack]
    var size: Int64
    /// Élément de nettoyage : les fichiers, leur identité relevée à la lecture, et un éventuel refus de PathGuard.
    var item: CleanupItem

    var id: String { item.id }
}

/// « Albums sur ce Mac » : retirer un album de Musique puis mettre ses fichiers à la Corbeille.
/// La commande delete de Musique par script retire le morceau de la bibliothèque sans déplacer le fichier :
/// les deux étapes sont donc séparées, et les fichiers ne sont touchés que si le retrait a réussi.
enum LocalAlbums {
    enum LibraryError: Error, Equatable {
        /// Accès refusé ou bibliothèque illisible.
        case unreadable(String)
    }

    static let accessHelp = "Autorisez CleanMyDev dans Réglages Système › Confidentialité et sécurité › Médias et Apple Music, puis relancez la lecture."

    /// Lit la bibliothèque Musique. Une erreur n'est jamais prise pour une bibliothèque vide.
    static func readLibrary() -> Result<[LibraryTrack], LibraryError> {
        let library: ITLibrary
        do {
            library = try ITLibrary(apiVersion: "1.0")
        } catch {
            return .failure(.unreadable("La bibliothèque Musique n'a pas pu être lue (\(error.localizedDescription)). " + accessHelp))
        }
        // Musique seulement (ni vidéos, ni podcasts, ni livres audio).
        let tracks = library.allMediaItems.filter { $0.mediaKind == .kindSong }.map { item in
            LibraryTrack(persistentID: String(format: "%016llX", item.persistentID.uint64Value),
                         artist: item.album.albumArtist ?? item.artist?.name ?? "",
                         album: item.album.title ?? "",
                         path: item.locationType == .file && item.location?.isFileURL == true ? item.location?.path : nil,
                         isCloudOrProtected: item.isCloud || item.isDRMProtected)
        }
        // Aucun morceau : bibliothèque vide ou accès refusé sans erreur. On ne conclut pas à « rien sur ce Mac ».
        guard !tracks.isEmpty else {
            return .failure(.unreadable("La bibliothèque Musique semble vide : elle est peut-être inaccessible. " + accessHelp))
        }
        return .success(tracks)
    }

    /// Regroupe par artiste et album les morceaux dont le fichier est sur ce Mac (hors disques externes),
    /// et trie par taille. Les identités de fichier sont relevées maintenant, revérifiées à la Corbeille.
    static func albums(from tracks: [LibraryTrack], home: String = Paths.home,
                       ignored: [String] = AppSettings.ignoredFolders) -> [LocalAlbum] {
        let guardrail = PathGuard(home: home)
        // Un même fichier cité par plusieurs entrées de la bibliothèque : le retirer toucherait aussi les autres.
        var uses: [String: Int] = [:]
        for track in tracks { if let path = track.path { uses[Paths.canonical(path), default: 0] += 1 } }
        var groups: [String: [(LibraryTrack, String, Int64)]] = [:]
        for track in tracks {
            guard let path = track.path, !path.hasPrefix("/Volumes/"), !Paths.isSymlink(path), !Paths.isDirectory(path),
                  let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64 else { continue }
            // Sans nom d'album, on ne fond pas des morceaux sans rapport en un seul « Album inconnu » : clé par dossier.
            let album = track.album.isEmpty ? "\u{1F}" + (path as NSString).deletingLastPathComponent : track.album
            groups[track.artist + "\u{1F}" + album, default: []].append((track, path, size))
        }
        let roots = MusicScanner.mediaRoots(home: home)
        return groups.values.compactMap { entries -> LocalAlbum? in
            guard let first = entries.first?.0 else { return nil }
            let paths = entries.map(\.1).sorted()
            // Dossier ignoré dans les Réglages : l'album entier reste à l'écart.
            if AppSettings.isIgnored(paths, in: ignored) { return nil }
            let size = entries.reduce(Int64(0)) { $0 + $1.2 }
            var protectedReason: String?
            for p in paths { if case let .refused(reason) = guardrail.check(p) { protectedReason = reason; break } }
            if protectedReason == nil, entries.contains(where: \.0.isCloudOrProtected) {
                protectedReason = "Morceaux Apple Music, iCloud ou protégés : utilisez « Supprimer le téléchargement » dans Musique"
            }
            if protectedReason == nil, paths.contains(where: { (uses[Paths.canonical($0)] ?? 0) > 1 }) {
                protectedReason = "Un fichier sert aussi à un autre morceau de la bibliothèque"
            }
            // Fichier rangé ailleurs que dans le dossier Media de Musique (ex. Documents) : il n'est pas à Musique seule.
            if protectedReason == nil, let outside = paths.first(where: { p in !roots.contains { Paths.canonical(p).hasPrefix(Paths.canonical($0) + "/") } }) {
                protectedReason = "Fichier hors du dossier Musique (" + Paths.abbreviate((outside as NSString).deletingLastPathComponent, home: home) + ")"
            }
            let artist = first.artist.isEmpty ? "Artiste inconnu" : first.artist
            let folder = ((paths[0] as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let title = first.album.isEmpty ? "Sans album (dossier « \(folder) »)" : first.album
            let groupKey = first.album.isEmpty ? "\u{1F}" + (paths[0] as NSString).deletingLastPathComponent : first.album
            let item = CleanupItem(
                id: "music-local|" + first.artist + "\u{1F}" + groupKey, title: title + " — " + artist,
                detail: "Album retiré de Musique, fichiers à la Corbeille", path: paths.first, size: size,
                safety: .review, category: .orphans, group: "Apple Music", method: .trash, ruleID: "music-local-album",
                lastModified: nil, protectedReason: protectedReason, regenerable: false,
                additionalPaths: Array(paths.dropFirst())).stampingIdentities()
            return LocalAlbum(artist: artist, title: title, tracks: entries.map(\.0), size: size, item: item)
        }
        .sorted { $0.size > $1.size }
    }

    /// Script qui retire de la bibliothèque les morceaux dont les identifiants persistants sont passés en arguments.
    /// Rien n'est collé dans le script : les identifiants arrivent par argv. Tous les morceaux sont d'abord trouvés :
    /// s'il en manque un, rien n'est retiré (erreur 9001). Une erreur en cours de retrait (9002) donne le nombre déjà retiré.
    /// En cas de succès, le script renvoie le nombre de morceaux retirés.
    static let removeScript = [
        "on run argv",
        "tell application \"Music\"",
        "set pistesTrouvees to {}",
        "repeat with pid in argv",
        "set correspondances to (every track of library playlist 1 whose persistent ID is (pid as text))",
        "if (count of correspondances) is 0 then error \"introuvable\" number 9001",
        "set end of pistesTrouvees to item 1 of correspondances",
        "end repeat",
        "set nombreRetires to 0",
        "try",
        "repeat with piste in pistesTrouvees",
        "delete piste",
        "set nombreRetires to nombreRetires + 1",
        "end repeat",
        "on error",
        "error (nombreRetires as text) number 9002",
        "end try",
        "return nombreRetires as text",
        "end tell",
        "end run",
    ]

    /// Retire les morceaux de Musique. Renvoie un motif d'échec, ou nil si tous ont été retirés.
    static func removeFromMusic(_ persistentIDs: [String]) -> String? {
        let r = Shell.run("/usr/bin/osascript", removeScript.flatMap { ["-e", $0] } + persistentIDs, timeout: 120)
        return removalProblem(r, expected: persistentIDs.count)
    }

    /// Lecture du résultat du script : succès seulement si le nombre retiré est celui attendu.
    static func removalProblem(_ r: Shell.Output, expected: Int) -> String? {
        if r.succeeded {
            let removed = Int(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
            if removed == expected { return nil }
            if removed == 0 { return "Musique n'a rien retiré." }
            return "Retrait partiel : \(max(removed, 0)) morceau(x) sur \(expected) retiré(s) de Musique."
        }
        if r.timedOut { return "Musique n'a pas répondu à temps : une partie des morceaux a peut-être déjà été retirée." }
        if r.stderr.contains("9001") { return "Des morceaux sont introuvables dans Musique : rien n'a été retiré, relancez la lecture." }
        if r.stderr.contains("9002") {
            // osascript écrit « 48:57: execution error: 2 (9002) » : le nombre utile est juste avant « (9002) ».
            let removed = r.stderr.range(of: #"(\d+) \(9002\)"#, options: .regularExpression)
                .flatMap { Int(r.stderr[$0].split(separator: " ").first ?? "") }
            if removed == 0 { return "Musique a refusé : rien n'a été retiré." }
            return "Retrait partiel : " + (removed.map { "\($0) morceau(x) sur \(expected)" } ?? "une partie des morceaux")
                + " retiré(s) de Musique avant une erreur."
        }
        if r.stderr.contains("-1743") {
            return "Autorisez CleanMyDev à piloter Musique dans Réglages Système › Confidentialité et sécurité › Automatisation."
        }
        if r.stderr.contains("-128") { return "Retrait annulé." }
        let message = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "Musique a refusé le retrait (code \(r.status))." : message
    }

    /// Le motif dit-il que Musique a peut-être déjà retiré des morceaux (retrait partiel ou délai dépassé) ?
    static func musicWasChanged(_ reason: String) -> Bool {
        reason.hasPrefix("Retrait partiel") || reason.hasPrefix("Musique n'a pas répondu")
    }

    /// Pour chaque album : vérifications (PathGuard, identité, présence), retrait de Musique, puis Corbeille.
    /// Si le retrait de Musique échoue, les fichiers ne sont pas touchés.
    static func remove(_ albums: [LocalAlbum], home: String = Paths.home,
                       ignored: [String] = AppSettings.ignoredFolders,
                       removeFromLibrary: ([String]) -> String? = removeFromMusic,
                       trash: Cleaner.Trasher = Cleaner.systemTrash) -> CleanupOutcome {
        var outcome = CleanupOutcome()
        let guardrail = PathGuard(home: home)
        for album in albums {
            let item = album.item
            func fail(_ reason: String) {
                outcome.failures.append((item, reason))
                outcome.entries.append(Cleaner.entry(for: item, succeeded: false, message: reason))
            }
            if let reason = item.protectedReason { fail("Protégé : " + reason); continue }
            // Dossier ignoré depuis la lecture : on n'y touche pas.
            if AppSettings.isIgnored(item.allPaths, in: ignored) { fail("Dossier ignoré dans les Réglages."); continue }
            if let refused = item.allPaths.lazy.compactMap({ p -> String? in
                if case let .refused(reason) = guardrail.check(p) { return reason } else { return nil }
            }).first {
                fail("Refusé : " + refused)
                continue
            }
            // Ici l'inode compte aussi pour les fichiers ordinaires : un morceau remplacé depuis la lecture est refusé.
            if let changed = Cleaner.changedSinceScan(item, strict: true) { fail(Cleaner.changedMessage(changed)); continue }
            guard item.allPaths.allSatisfy(Paths.lexists) else {
                fail("Des fichiers de l'album ont disparu depuis la lecture : relancez-la.")
                continue
            }
            if let reason = removeFromLibrary(album.tracks.map(\.persistentID)) {
                if musicWasChanged(reason) {
                    outcome.removedFromMusic += 1
                    fail("Retiré de Musique en partie, fichiers laissés en place : " + reason)
                } else {
                    fail("Retrait de Musique impossible, fichiers laissés en place : " + reason)
                }
                continue
            }
            outcome.removedFromMusic += 1
            let moved = Cleaner.clean([item], home: home, runningBundleIDs: [], trash: trash)
            outcome.freed += moved.freed
            outcome.succeeded += moved.succeeded
            outcome.failures += moved.failures.map { ($0.item, "Retiré de Musique, mais " + $0.reason) }
            outcome.entries += moved.entries.map { entry in
                var e = entry
                e.message = e.succeeded ? "Retiré de Musique. Restaurer remet les fichiers, pas l'album dans Musique."
                    : "Retiré de Musique, mais " + (e.message ?? "les fichiers n'ont pas pu aller à la Corbeille.")
                return e
            }
        }
        return outcome
    }
}
