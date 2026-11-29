import Foundation

/// Calcule la taille allouée sur disque d'un fichier ou dossier.
/// - Ne suit jamais les liens symboliques (FTS_PHYSICAL).
/// - Ne traverse pas les autres volumes (FTS_XDEV).
/// - Compte une seule fois les fichiers à liens physiques multiples.
/// Les clones APFS sont comptés en entier : les totaux sont donc des maximums.
enum SizeCalculator {
    struct Result: Sendable {
        var bytes: Int64 = 0
        var files: Int = 0
        var unreadable: Int = 0
        var newestModification: Date?
    }

    static func size(of path: String, trackNewest: Bool = false) -> Result {
        var result = Result()
        guard Paths.lexists(path) else { return result }

        guard let cPath = strdup(path) else { return result }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return result }
        defer { fts_close(fts) }

        var seenInodes = Set<UInt64>()
        var newest: Int = 0
        var counter = 0

        while let entry = fts_read(fts) {
            counter += 1
            if counter & 0x3FF == 0, Task.isCancelled { break }
            let info = Int32(entry.pointee.fts_info)
            switch info {
            case FTS_DP:
                continue // sortie de dossier : déjà compté à l'entrée
            case FTS_DNR, FTS_ERR, FTS_NS:
                result.unreadable += 1
                continue
            default:
                break
            }
            guard let st = entry.pointee.fts_statp?.pointee else { continue }
            if (st.st_mode & S_IFMT) == S_IFREG {
                result.files += 1
                if st.st_nlink > 1 {
                    let key = UInt64(UInt32(bitPattern: st.st_dev)) << 48 ^ UInt64(st.st_ino)
                    if !seenInodes.insert(key).inserted { continue }
                }
            }
            result.bytes += Int64(st.st_blocks) * 512
            if trackNewest {
                let mtime = st.st_mtimespec.tv_sec
                if mtime > newest { newest = mtime }
            }
        }
        if trackNewest && newest > 0 {
            result.newestModification = Date(timeIntervalSince1970: TimeInterval(newest))
        }
        return result
    }
}

enum ByteFormatter {
    /// Tailles en unités françaises (Ko, Mo, Go), quelle que soit la langue du système.
    static func string(_ bytes: Int64) -> String {
        bytes <= 0 ? "0 octet"
            : bytes.formatted(.byteCount(style: .file, allowedUnits: .all, spellsOutZero: false)
                .locale(Locale(identifier: "fr_FR")))
    }
}
