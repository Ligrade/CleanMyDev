import Foundation

/// Repère les gros fichiers dans les dossiers personnels (jamais dans Library ni iCloud).
enum LargeFileScanner {
    static let roots = ["~/Downloads", "~/Desktop", "~/Documents", "~/Movies", "~/Music", "~/Pictures", "~/Developer", "~/Projects"]
    static let skipped: Set<String> = ["node_modules", ".git", "Library", ".Trash", "DerivedData", ".build", "build.noindex",
                                       "Photos Library.photoslibrary", "Music Library.musiclibrary"]

    static func scan(home: String = Paths.home, threshold: Int64 = 300_000_000,
                     progress: (@Sendable (String) -> Void)? = nil) -> [CleanupItem] {
        var items: [CleanupItem] = []
        let guardrail = PathGuard(home: home)
        let ignored = AppSettings.ignoredFolders
        let volumes = Paths.isOverridden ? Volumes.mounted().map(\.path) : Volumes.enabledRoots
        let allRoots = roots.map { Paths.expand($0, home: home) } + volumes
        for root in allRoots where Paths.isDirectory(root) && !Paths.isSymlink(root) {
            let volumeName = volumes.contains(root) ? (root as NSString).lastPathComponent : nil
            progress?("Gros fichiers : " + (volumeName ?? (root as NSString).lastPathComponent))
            guard let cPath = strdup(root) else { continue }
            defer { free(cPath) }
            var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
            guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { continue }
            defer { fts_close(fts) }
            var count = 0
            while let entry = fts_read(fts) {
                count += 1
                if count & 0x3FF == 0, Task.isCancelled { break }
                let info = Int32(entry.pointee.fts_info)
                let path = String(cString: entry.pointee.fts_path)
                let name = (path as NSString).lastPathComponent
                if info == FTS_D {
                    if volumeName != nil && entry.pointee.fts_level == 1 && Volumes.systemEntries.contains(name) {
                        fts_set(fts, entry, FTS_SKIP)
                        continue
                    }
                    if skipped.contains(name) || name == "steamapps" || name.hasSuffix(".app") || name.hasSuffix(".photoslibrary")
                        || AppSettings.isIgnored([path], in: ignored) {
                        fts_set(fts, entry, FTS_SKIP)
                    }
                    continue
                }
                guard info == FTS_F, let st = entry.pointee.fts_statp?.pointee else { continue }
                let allocated = Int64(st.st_blocks) * 512
                // Sur un disque externe (souvent rempli de médias), seuls les fichiers d'au moins 1 Go remontent.
                guard allocated >= (volumeName == nil ? threshold : max(threshold, 1_000_000_000)) else { continue }
                let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                let ext = (name as NSString).pathExtension.lowercased()
                let isInstaller = ["dmg", "pkg", "iso", "xip", "zip"].contains(ext)
                let inDownloads = path.hasPrefix(home + "/Downloads/")
                var protectedReason: String?
                if case let .refused(reason) = guardrail.check(path) { protectedReason = reason }
                items.append(CleanupItem(
                    id: "large|" + path, title: name,
                    detail: Paths.abbreviate((path as NSString).deletingLastPathComponent, home: home)
                        + (isInstaller ? " · installeur ou archive" : ""),
                    path: path, size: allocated, safety: (isInstaller && inDownloads) ? .review : .dangerous,
                    category: .largeFiles,
                    group: volumeName.map { "Sur le disque « \($0) »" }
                        ?? (inDownloads ? "Téléchargements" : (isInstaller ? "Archives & installeurs" : "Fichiers personnels")),
                    method: .trash, ruleID: "large-file", lastModified: modified,
                    protectedReason: protectedReason, regenerable: false))
            }
        }
        return items
    }
}
