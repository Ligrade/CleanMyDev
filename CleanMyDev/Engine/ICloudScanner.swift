import Darwin
import Foundation

/// Un fichier d'iCloud Drive présent sur ce Mac.
struct ICloudFile: Identifiable, Sendable, Hashable {
    var path: String
    var size: Int64
    var modified: Date?

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

/// Liste les plus gros fichiers d'iCloud Drive et les sort d'iCloud vers un dossier du Mac ou un SSD.
///
/// Rien n'est jamais téléchargé : les fichiers restés dans le cloud (« dataless ») sont ignorés,
/// et la lecture des dossiers se fait avec la matérialisation désactivée pour ce fil.
/// Rien n'est jamais supprimé non plus : un fichier est seulement déplacé.
enum ICloudScanner {
    static func root(home: String = Paths.home) -> String {
        home + "/Library/Mobile Documents/com~apple~CloudDocs"
    }

    static let skipped: Set<String> = [".Trash", ".git", "node_modules"]
    /// `SF_DATALESS` (sys/stat.h) : le contenu du fichier est resté dans le cloud.
    static let datalessFlag: UInt32 = 0x4000_0000

    /// Les plus gros fichiers téléchargés, du plus lourd au plus léger.
    static func scan(home: String = Paths.home, threshold: Int64 = 100_000_000, limit: Int = 200) -> [ICloudFile] {
        let root = root(home: home)
        guard Paths.isDirectory(root) else { return [] }
        return withoutMaterializing { () -> [ICloudFile] in
            var found: [ICloudFile] = []
            guard let cPath = strdup(root) else { return [] }
            defer { free(cPath) }
            var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
            guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return [] }
            defer { fts_close(fts) }
            var count = 0
            while let entry = fts_read(fts) {
                count += 1
                if count & 0x3FF == 0, Task.isCancelled { break }
                let info = Int32(entry.pointee.fts_info)
                let path = String(cString: entry.pointee.fts_path)
                let name = (path as NSString).lastPathComponent
                guard let st = entry.pointee.fts_statp?.pointee else { continue }
                if info == FTS_D {
                    guard entry.pointee.fts_level > 0 else { continue }
                    if skipped.contains(name) || st.st_flags & datalessFlag != 0 {
                        fts_set(fts, entry, FTS_SKIP)
                        continue
                    }
                    // Un document « paquet » (Keynote, bibliothèque…) se déplace d'un bloc.
                    if isPackage(path) {
                        fts_set(fts, entry, FTS_SKIP)
                        let size = SizeCalculator.size(of: path).bytes
                        if size >= threshold { found.append(file(path, size: size, st: st)) }
                    }
                    continue
                }
                guard info == FTS_F, st.st_flags & datalessFlag == 0 else { continue }
                let size = Int64(st.st_blocks) * 512
                if size >= threshold { found.append(file(path, size: size, st: st)) }
            }
            return Array(found.sorted { $0.size > $1.size }.prefix(limit))
        }
    }

    private static func file(_ path: String, size: Int64, st: stat) -> ICloudFile {
        ICloudFile(path: path, size: size, modified: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)))
    }

    private static func isPackage(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    /// Exécute `body` sans que la lecture des dossiers ne déclenche de téléchargement.
    /// La règle s'applique au fil courant : `body` doit être synchrone.
    static func withoutMaterializing<T>(_ body: () -> T) -> T {
        let previous = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer {
            if previous >= 0 { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previous) }
        }
        return body()
    }

    // MARK: Déplacement

    enum MoveError: LocalizedError {
        case refused(String)

        var errorDescription: String? {
            switch self { case let .refused(reason): reason }
        }
    }

    /// Raison de refuser ce dossier comme destination, ou nil s'il convient.
    static func destinationProblem(_ directory: String, home: String = Paths.home) -> String? {
        let dir = (directory as NSString).standardizingPath
        guard Paths.isDirectory(dir) else { return "Ce dossier n'existe plus." }
        if dir == home + "/Library/Mobile Documents" || dir.hasPrefix(home + "/Library/Mobile Documents/") {
            return "Ce dossier est dans iCloud Drive : le fichier n'en sortirait pas."
        }
        let url = URL(fileURLWithPath: dir)
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .volumeIsReadOnlyKey])
        if values?.isUbiquitousItem == true {
            return "Ce dossier est synchronisé avec iCloud (Bureau et Documents dans iCloud) : choisissez-en un autre."
        }
        if values?.volumeIsReadOnly == true || !FileManager.default.isWritableFile(atPath: dir) {
            return "Impossible d'écrire dans ce dossier."
        }
        return nil
    }

    /// Déplace un fichier d'iCloud Drive dans `directory`, sans jamais écraser un fichier existant.
    /// Renvoie le nouveau chemin.
    @discardableResult
    static func move(_ file: ICloudFile, to directory: String, home: String = Paths.home) throws -> String {
        let source = file.path
        guard source.hasPrefix(root(home: home) + "/") else { throw MoveError.refused("Ce fichier n'est pas dans iCloud Drive.") }
        if let problem = destinationProblem(directory, home: home) { throw MoveError.refused(problem) }
        var st = stat()
        guard lstat(source, &st) == 0 else { throw MoveError.refused("Le fichier n'est plus là.") }
        if st.st_flags & datalessFlag != 0 {
            throw MoveError.refused("Le fichier n'est plus téléchargé sur ce Mac.")
        }
        let target = uniqueTarget(for: file.name, in: (directory as NSString).standardizingPath)
        // Sur un autre disque, le déplacement est une copie : il faut la place.
        if !sameVolume(source, directory) {
            let free = (try? URL(fileURLWithPath: directory).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?
                .volumeAvailableCapacity.map(Int64.init) ?? .max
            if free < file.size + 50_000_000 { throw MoveError.refused("Pas assez de place sur ce disque.") }
        }

        let from = URL(fileURLWithPath: source)
        let to = URL(fileURLWithPath: target)
        var coordinationError: NSError?
        var moveError: Error?
        NSFileCoordinator().coordinate(writingItemAt: from, options: .forMoving,
                                       writingItemAt: to, options: .forReplacing, error: &coordinationError) { src, dst in
            do {
                try FileManager.default.moveItem(at: src, to: dst)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
        return target
    }

    static func uniqueTarget(for name: String, in directory: String) -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory + "/" + name
        var n = 2
        while Paths.lexists(candidate) {
            candidate = directory + "/" + base + " \(n)" + (ext.isEmpty ? "" : "." + ext)
            n += 1
        }
        return candidate
    }

    private static func sameVolume(_ a: String, _ b: String) -> Bool {
        var sa = stat(), sb = stat()
        return lstat(a, &sa) == 0 && stat(b, &sb) == 0 && sa.st_dev == sb.st_dev
    }
}
