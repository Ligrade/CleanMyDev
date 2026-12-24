import AppKit
import Foundation
import Security

/// Une app universelle dont le code Intel peut partir.
struct IntelCandidate: Identifiable, Sendable, Hashable {
    var app: InstalledApp
    /// Estimation : tranches Intel de tous les binaires universels de l'app. Le gain réel est mesuré après coup.
    var intelBytes: Int64
    /// Version lue à la liste (voir `IntelSlices.version`), revérifiée avant le remplacement.
    var version: String? = nil
    var id: String { app.path }
}

/// Une app universelle laissée telle quelle, avec le motif.
struct IntelExclusion: Identifiable, Sendable, Hashable {
    var path: String
    var name: String
    var reason: String
    var id: String { path }
}

/// Retrait du code Intel (tranches x86_64) des apps universelles, sur un Mac à puce Apple.
/// Toujours sur une copie : rien n'est re-signé, la copie ne remplace l'app qu'une fois sa signature (codesign)
/// et Gatekeeper (spctl) vérifiés. L'original part à la Corbeille. Au moindre échec, l'app reste intacte.
/// Commandes lancées sans shell, chemins passés en arguments.
enum IntelSlices {
    // MARK: Binaires universels

    static let cpuX86_64: Int32 = 0x0100_0007
    static let cpuARM64: Int32 = 0x0100_000C
    /// Noms de tranche Intel pour lipo, selon le sous-type (x86_64h : Haswell).
    static func lipoName(_ slice: Slice) -> String { slice.cpuSubtype & 0xFF == 8 ? "x86_64h" : "x86_64" }

    struct Slice: Equatable, Sendable {
        var cpuType: Int32
        var cpuSubtype: Int32
        var size: UInt64
    }

    /// Tranches d'un binaire universel d'après son en-tête, nil sinon. Fonction pure.
    /// Un fichier Java (.class) commence aussi par CAFEBABE : son « nombre de tranches » est sa version, bien trop grand.
    static func fatSlices(_ header: [UInt8]) -> [Slice]? {
        func u32(_ o: Int) -> UInt32 { header[o..<o + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        func u64(_ o: Int) -> UInt64 { header[o..<o + 8].reduce(0) { $0 << 8 | UInt64($1) } }
        guard header.count >= 8 else { return nil }
        let magic = u32(0)
        let is64 = magic == 0xCAFE_BABF
        guard magic == 0xCAFE_BABE || is64 else { return nil }
        let count = Int(u32(4))
        let stride = is64 ? 32 : 20
        guard (1...16).contains(count), header.count >= 8 + count * stride else { return nil }
        return (0..<count).map { i in
            let o = 8 + i * stride
            return Slice(cpuType: Int32(bitPattern: u32(o)), cpuSubtype: Int32(bitPattern: u32(o + 4)),
                         size: is64 ? u64(o + 16) : UInt64(u32(o + 12)))
        }
    }

    /// Octets Intel d'un binaire qui a aussi une tranche Apple (arm64 ou arm64e), nil sinon.
    static func intelBytes(_ slices: [Slice]) -> Int64? {
        guard slices.contains(where: { $0.cpuType == cpuARM64 }) else { return nil }
        let intel = slices.filter { $0.cpuType == cpuX86_64 }
        return intel.isEmpty ? nil : intel.reduce(Int64(0)) { $0 + Int64($1.size) }
    }

    /// Premiers octets d'un fichier ordinaire (jamais à travers un lien).
    static func header(ofFile path: String) -> [UInt8]? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var buffer = [UInt8](repeating: 0, count: 8 + 16 * 32)
        let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        return n >= 8 ? Array(buffer.prefix(n)) : nil
    }

    static func slices(ofFile path: String) -> [Slice]? { header(ofFile: path).flatMap(fatSlices) }

    /// Code Intel sans tranche Apple : Mach-O x86_64 seul, ou universel sans arm64. Fonction pure.
    /// Une telle app ne tourne qu'en partie sous Rosetta : on n'y touche pas.
    static func isIntelOnly(_ header: [UInt8]) -> Bool {
        if let fat = fatSlices(header) {
            return fat.contains { $0.cpuType == cpuX86_64 } && !fat.contains { $0.cpuType == cpuARM64 }
        }
        guard header.count >= 8 else { return false }
        // Mach-O simple, petit-boutiste : FEEDFACF (64 bits) ou FEEDFACE (32 bits), puis le type de processeur.
        let magic = header[0..<4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let cpu = Int32(bitPattern: header[4..<8].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        return (magic == 0xFEED_FACF || magic == 0xFEED_FACE) && (cpu == cpuX86_64 || cpu == 7)
    }

    struct BundleScan: Sendable {
        /// Binaires universels Intel + Apple.
        var universal: [(path: String, slices: [Slice], intel: Int64)] = []
        /// Premier binaire Intel seul trouvé (chemin relatif).
        var intelOnly: String?
    }

    /// Parcourt un bundle : fichiers ordinaires, liens jamais suivis, liens physiques une fois.
    static func scanBundle(_ bundle: String) -> BundleScan {
        var result = BundleScan()
        guard let cPath = strdup(bundle) else { return result }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return result }
        defer { fts_close(fts) }
        var seen = Set<UInt64>()
        while let entry = fts_read(fts) {
            guard Int32(entry.pointee.fts_info) == FTS_F, let st = entry.pointee.fts_statp?.pointee, st.st_size >= 4096 else { continue }
            if st.st_nlink > 1, !seen.insert(UInt64(st.st_ino)).inserted { continue }
            let path = String(cString: entry.pointee.fts_path)
            guard let header = header(ofFile: path) else { continue }
            if let s = fatSlices(header), let intel = intelBytes(s) {
                result.universal.append((path, s, intel))
            } else if result.intelOnly == nil, isIntelOnly(header) {
                result.intelOnly = String(path.dropFirst(bundle.count + 1))
            }
        }
        return result
    }

    static func universalFiles(in bundle: String) -> [(path: String, slices: [Slice], intel: Int64)] { scanBundle(bundle).universal }

    /// Extension système ou service de lancement (LaunchDaemon, LaunchAgent, outil privilégié) embarqué :
    /// macOS les enregistre d'après la signature de l'app, on n'y touche pas.
    static func hasSystemComponent(_ app: String) -> Bool {
        ["SystemExtensions", "LaunchDaemons", "LaunchAgents", "LaunchServices"].contains { dir in
            !((try? FileManager.default.contentsOfDirectory(atPath: app + "/Contents/Library/" + dir)) ?? []).filter { !$0.hasPrefix(".") }.isEmpty
        }
    }

    /// Version lue dans l'Info.plist sur le disque (sans le cache de `Bundle`).
    static func version(of app: String) -> String {
        let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")
        return [info?["CFBundleShortVersionString"], info?["CFBundleVersion"]].map { ($0 as? String) ?? "" }.joined(separator: " / ")
    }

    // MARK: Quelles apps

    /// Mac à puce Apple, même si CleanMyDev tourne sous Rosetta.
    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    /// lipo des outils de développement d'Apple, ou nil. Sans eux, /usr/bin/lipo proposerait de les installer :
    /// on demande d'abord à xcode-select, qui ne propose rien.
    static func lipoPath() -> String? {
        guard Shell.run("/usr/bin/xcode-select", ["-p"], timeout: 10).succeeded else { return nil }
        let r = Shell.run("/usr/bin/xcrun", ["--find", "lipo"], timeout: 30)
        let path = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.succeeded && FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    struct Facts: Sendable, Equatable {
        var isAppStore = false
        var isDeveloperID = true
        var isIgnored = false
        var prefersRosetta = false
        var hasSystemComponent = false
        /// Chemin relatif d'un binaire Intel seul, s'il y en a un.
        var intelOnly: String?
        var ownedByUser = true
        var isRunning = false
    }

    /// Motif qui écarte une app universelle, ou nil. Fonction pure. Les apps Apple et CleanMyDev sont déjà
    /// écartées par `AppUninstaller.checkBundle`.
    static func exclusion(_ facts: Facts) -> String? {
        if facts.isAppStore { return "Vient de l'App Store." }
        if !facts.isDeveloperID { return "Pas signée Developer ID." }
        if facts.isIgnored { return "Dans un dossier ignoré dans les Réglages." }
        if facts.prefersRosetta { return "Réglée pour s'ouvrir avec Rosetta." }
        if facts.hasSystemComponent { return "Embarque une extension système ou un service de lancement." }
        if let file = facts.intelOnly { return "Contient du code Intel seul (" + (file as NSString).lastPathComponent + ")." }
        if !facts.ownedByUser { return "Appartient à un autre utilisateur." }
        if facts.isRunning { return "Ouverte : quittez-la, puis relisez la liste." }
        return nil
    }

    /// Signature Developer ID (certificat de développeur hors App Store), vérifiée sans relire tout le bundle.
    static func isDeveloperID(_ path: String) -> Bool {
        let requirementText = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement) == errSecSuccess
    }

    /// Réglée sur Rosetta : « Ouvrir avec Rosetta » (préférences de LaunchServices) ou Intel en tête dans l'Info.plist.
    /// Le format de LaunchServices n'est pas documenté : l'identifiant ou le chemin cité n'importe où suffit à écarter l'app.
    static func prefersRosetta(_ app: InstalledApp, home: String) -> Bool {
        let info = NSDictionary(contentsOfFile: app.path + "/Contents/Info.plist")
        if let priority = info?["LSArchitecturePriority"] as? [String], priority.first == "x86_64" { return true }
        let plist = home + "/Library/Preferences/com.apple.LaunchServices/com.apple.LaunchServices.plist"
        guard let rosetta = NSDictionary(contentsOfFile: plist)?["LSArchitecturesForX86_64"] else { return false }
        let text = String(describing: rosetta).lowercased()
        return text.contains(app.bundleID.lowercased()) || text.contains(app.path.lowercased())
    }

    static func facts(for app: InstalledApp, home: String, running: [String], runningPaths: [String],
                      ignored: [String] = AppSettings.ignoredFolders, bundle: BundleScan? = nil) -> Facts {
        var st = stat()
        let owned = lstat(app.path, &st) == 0 && st.st_uid == getuid()
        return Facts(isAppStore: app.isAppStore, isDeveloperID: isDeveloperID(app.path),
                     isIgnored: AppSettings.isIgnored([app.path], in: ignored),
                     prefersRosetta: prefersRosetta(app, home: home), hasSystemComponent: hasSystemComponent(app.path),
                     intelOnly: (bundle ?? scanBundle(app.path)).intelOnly, ownedByUser: owned,
                     isRunning: isRunning(app, running: running, runningPaths: runningPaths))
    }

    /// L'app est ouverte, ou un processus tourne depuis son bundle (app d'aide, outil en arrière-plan).
    static func isRunning(_ app: InstalledApp, running: [String], runningPaths: [String]) -> Bool {
        let ids = Set(app.allBundleIDs.map { $0.lowercased() })
        let real = Paths.canonical(app.path)
        return running.contains { ids.contains($0.lowercased()) }
            || runningPaths.contains { $0 == app.path || $0.hasPrefix(app.path + "/") || $0 == real || $0.hasPrefix(real + "/") }
    }

    /// Bundles des apps ouvertes et exécutables de tous les processus visibles.
    static func runningAppPaths() -> [String] {
        NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL.path } + processPaths()
    }

    /// Chemin de l'exécutable de chaque processus visible (libproc, sans lancer de commande).
    static func processPaths() -> [String] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard n > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(Int(n)).compactMap { pid in
            guard pid > 0, proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
            return String(cString: buffer)
        }
    }

    /// Exécutable principal universel (Intel et Apple).
    static func isUniversal(_ app: InstalledApp) -> Bool {
        guard let executable = app.executable else { return false }
        return slices(ofFile: app.path + "/Contents/MacOS/" + executable).flatMap(intelBytes) != nil
    }

    /// Les apps universelles du disque interne : candidates (rien de coché) et écartées.
    static func scan(home: String = Paths.home, running: [String] = RunningApps.bundleIDs(),
                     runningPaths: [String] = runningAppPaths(),
                     ignored: [String] = AppSettings.ignoredFolders) -> (candidates: [IntelCandidate], excluded: [IntelExclusion]) {
        var candidates: [IntelCandidate] = []
        var excluded: [IntelExclusion] = []
        for app in AppUninstaller.listApps(home: home) where isUniversal(app) {
            if Task.isCancelled { break }
            let bundle = scanBundle(app.path)
            if let reason = exclusion(facts(for: app, home: home, running: running, runningPaths: runningPaths,
                                            ignored: ignored, bundle: bundle)) {
                excluded.append(IntelExclusion(path: app.path, name: app.name, reason: reason))
                continue
            }
            candidates.append(IntelCandidate(app: app, intelBytes: bundle.universal.reduce(0) { $0 + $1.intel }, version: version(of: app.path)))
        }
        return (candidates.sorted { $0.intelBytes > $1.intelBytes }, excluded)
    }

    // MARK: Retrait

    /// Outils externes, remplaçables dans les tests.
    struct Tools: Sendable {
        var lipo: String
        /// `codesign --verify --deep --strict` : la sortie sert à repérer les fichiers scellés comme ressources.
        var verify: @Sendable (String) -> Shell.Output = { path in
            Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--verbose=4", path], timeout: 1800)
        }
        /// Évaluation Gatekeeper : nil si acceptée, sinon le motif.
        var assess: @Sendable (String) -> String? = { path in
            let r = Shell.run("/usr/sbin/spctl", ["--assess", "--type", "execute", path], timeout: 600)
            if r.succeeded { return nil }
            if r.timedOut { return "délai dépassé" }
            return r.stderr.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").last ?? "refusée"
        }
    }

    /// Retire le code Intel d'une app, sur une copie. Renvoie l'Historique à enregistrer.
    /// `workRoot` : dossier de travail (tests) ; sinon un dossier temporaire du même volume que l'app.
    /// `facts` : remplace la lecture de la signature, de Rosetta et du propriétaire (tests).
    /// `running` et `runningPaths` sont relus juste avant le remplacement : la copie peut prendre des minutes.
    static func strip(_ candidate: IntelCandidate, tools: Tools, home: String = Paths.home,
                      running: () -> [String] = { RunningApps.bundleIDs() }, runningPaths: () -> [String] = { runningAppPaths() },
                      facts readFacts: ((InstalledApp) -> Facts)? = nil,
                      trash: Cleaner.Trasher = Cleaner.systemTrash, workRoot: String? = nil,
                      exchange: (String, String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_SWAP)) }) -> CleanupOutcome {
        let app = candidate.app
        let fm = FileManager.default
        var outcome = CleanupOutcome()
        var item = AppUninstaller.bundleItem(for: app)
        item.id = "intel|" + app.path
        item.title = app.name + " · code Intel"
        item.size = candidate.intelBytes
        func fail(_ reason: String) -> CleanupOutcome {
            // « Telle quelle » seulement si l'original est toujours à sa place.
            let intact = FileIdentity.of(app.path).map { now in app.identity.map { $0.isSameItem(as: now) } ?? true } ?? false
            outcome.failures.append((item, reason))
            outcome.entries.append(HistoryEntry(id: UUID(), date: Date(), title: item.title, originalPath: app.path, trashedPath: nil,
                                                size: 0, method: "Retrait du code Intel", succeeded: false,
                                                message: reason + (intact ? " L'app est restée telle quelle." : "")))
            return outcome
        }

        // 1. Tout est revérifié maintenant : l'app a pu changer, s'ouvrir ou se mettre à jour depuis la liste.
        if case let .refused(reason) = PathGuard(home: home, allowedAppBundles: [app.path]).check(app.path) { return fail(reason) }
        if let listed = app.identity, let now = FileIdentity.of(app.path), !listed.isSameItem(as: now) {
            return fail(Cleaner.changedMessage(app.path))
        }
        guard isUniversal(app) else { return fail("L'app n'a plus de code Intel (mise à jour ?).") }
        let openNow = isRunning(app, running: running(), runningPaths: runningPaths())
        var current = readFacts?(app) ?? facts(for: app, home: home, running: [], runningPaths: [])
        current.isRunning = current.isRunning || openNow
        if let reason = exclusion(current) { return fail(reason) }

        // 2. Une copie entière doit tenir sur le disque.
        let appSize = SizeCalculator.size(of: app.path).bytes
        let available = (try? URL(fileURLWithPath: app.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        if available < appSize + 200_000_000 { return fail("Pas assez d'espace libre pour travailler sur une copie (\(appSize.formattedBytes)).") }

        // 3. Copie de travail sur le même volume (ditto : permissions, attributs étendus, liens). Toujours effacée à la fin.
        let work: String
        if let workRoot {
            work = workRoot + "/intel-" + UUID().uuidString
            do { try fm.createDirectory(atPath: work, withIntermediateDirectories: false) } catch { return fail("Dossier de travail impossible.") }
        } else {
            guard let url = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                        appropriateFor: URL(fileURLWithPath: app.path), create: true) else {
                return fail("Dossier de travail impossible.")
            }
            work = url.path
        }
        var keepWork = false
        defer { if !keepWork { try? fm.removeItem(atPath: work) } }
        let copy = work + "/" + (app.path as NSString).lastPathComponent
        let ditto = Shell.run("/usr/bin/ditto", [app.path, copy], timeout: 1800)
        guard ditto.succeeded, !ditto.timedOut else { return fail("La copie de l'app a échoué.") }

        // 4. Tranches Intel retirées de chaque binaire universel de la copie.
        var thinned = Set<String>()
        for file in universalFiles(in: copy) {
            let relative = String(file.path.dropFirst(copy.count + 1))
            let output = file.path + ".cleanmydev-arm"
            let names = Array(Set(file.slices.filter { $0.cpuType == cpuX86_64 }.map(lipoName))).sorted()
            let r = Shell.run(tools.lipo, [file.path] + names.flatMap { ["-remove", $0] } + ["-output", output], timeout: 300)
            // lipo écrit un nouveau fichier : droits et attributs étendus de l'original lui sont recopiés.
            guard r.succeeded, copyfile(file.path, output, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_STAT)) == 0,
                  rename(output, file.path) == 0 else {
                unlink(output)
                return fail("lipo n'a pas pu alléger " + relative + ".")
            }
            thinned.insert(relative)
        }
        guard !thinned.isEmpty else { return fail("Aucun code Intel à retirer.") }

        // 5. Signature d'origine, sans re-signer. Un binaire scellé comme une simple ressource (hors des
        //    emplacements de code imbriqué) casse le sceau s'il change : codesign le dit, il est remis d'origine.
        // codesign écrit un chemin qui peut passer par un lien (Versions/Current/…) ou par /private :
        // il est ramené au chemin réel, relatif à la copie, comme ceux des fichiers allégés.
        let realCopy = Paths.canonical(copy) + "/"
        var verified = false
        for _ in 0..<12 {
            let v = tools.verify(copy)
            if v.succeeded && !v.timedOut { verified = true; break }
            if v.timedOut { return fail("Vérification de la signature trop longue.") }
            // codesign écrit le diagnostic sur la sortie d'erreur et la liste des fichiers modifiés sur la sortie standard.
            let lines = (v.stdout + "\n" + v.stderr).components(separatedBy: "\n")
            let modified = lines.compactMap { line -> String? in
                guard line.hasPrefix("file modified: ") else { return nil }
                let path = Paths.canonical(String(line.dropFirst("file modified: ".count)))
                return path.hasPrefix(realCopy) ? String(path.dropFirst(realCopy.count)) : path
            }
            let otherDamage = lines.contains { $0.hasPrefix("file added: ") || $0.hasPrefix("file missing: ") }
            guard !modified.isEmpty, !otherDamage, modified.allSatisfy(thinned.contains) else {
                let detail = v.stderr.components(separatedBy: "\n").first { !$0.isEmpty && !$0.hasPrefix("--") } ?? ""
                return fail("La signature de l'app ne survit pas au retrait du code Intel" + (detail.isEmpty ? "." : " (" + detail + ")."))
            }
            for relative in modified {
                let output = copy + "/" + relative + ".cleanmydev-orig"
                guard copyfile(app.path + "/" + relative, output, nil, copyfile_flags_t(COPYFILE_ALL)) == 0,
                      rename(output, copy + "/" + relative) == 0 else {
                    unlink(output)
                    return fail("Impossible de remettre " + relative + " d'origine.")
                }
                thinned.remove(relative)
            }
            if thinned.isEmpty { return fail("La signature de l'app ne survit pas au retrait du code Intel.") }
        }
        guard verified else { return fail("La signature de l'app ne survit pas au retrait du code Intel.") }

        // 6. Gatekeeper doit accepter la copie telle quelle.
        if let reason = tools.assess(copy) { return fail("Gatekeeper refuse la copie allégée (" + reason + ").") }
        let gained = appSize - SizeCalculator.size(of: copy).bytes
        guard gained > 0 else { return fail("Aucune place à gagner.") }

        // 7. Juste avant l'échange, tout est relu : app ouverte (et processus lancés depuis le bundle),
        //    garde-fou, identité, version. La copie doit être la même version que l'original.
        let runningNow = running()
        if isRunning(app, running: runningNow, runningPaths: runningPaths()) { return fail(exclusion(Facts(isRunning: true)) ?? "Ouverte.") }
        if case let .refused(reason) = PathGuard(home: home, allowedAppBundles: [app.path]).check(app.path) { return fail(reason) }
        guard let originalIdentity = FileIdentity.of(app.path),
              app.identity.map({ $0.isSameItem(as: originalIdentity) }) ?? true else { return fail(Cleaner.changedMessage(app.path)) }
        let versionNow = version(of: app.path)
        if let listed = candidate.version, listed != versionNow { return fail("L'app a changé de version depuis la liste : relisez la liste.") }
        if version(of: copy) != versionNow { return fail("La copie n'a pas la version de l'app : relisez la liste.") }
        var original = AppUninstaller.bundleItem(for: app)
        original.size = appSize

        var entry: HistoryEntry
        /// Original mis à l'abri hors de la Corbeille (Corbeille et retour impossibles), avec l'app allégée en place.
        var keptAside: String?
        // Échange atomique : l'app n'est jamais absente. L'original se retrouve à la place de la copie.
        if exchange(copy, app.path) == 0 {
            // Ce qui est à la place de la copie doit être exactement l'original avant d'aller à la Corbeille.
            let swapped = FileIdentity.of(copy).map { originalIdentity.isSameItem(as: $0) } ?? false
            var trashedURL: URL?
            do {
                guard swapped else { throw CocoaError(.fileWriteUnknown) }
                trashedURL = try trash(URL(fileURLWithPath: copy))
            } catch {
                if exchange(copy, app.path) == 0 {
                    return fail(swapped ? "L'original n'a pas pu aller à la Corbeille : il est resté en place." : Cleaner.changedMessage(app.path))
                }
                // Ni Corbeille ni retour : l'app allégée (vérifiée) reste en place. L'original quitte le dossier de travail,
                // que macOS peut vider, pour un dossier durable de CleanMyDev.
                let aside = home + "/Library/Application Support/CleanMyDev/Originaux/" + UUID().uuidString
                let target = aside + "/" + (app.path as NSString).lastPathComponent
                do {
                    try fm.createDirectory(atPath: aside, withIntermediateDirectories: true)
                    try fm.moveItem(atPath: copy, toPath: target)
                    keptAside = target
                } catch {
                    keepWork = true
                    let reason = "L'app allégée est en place, mais l'original n'a pu aller ni à la Corbeille ni ailleurs : il est dans "
                        + work + ", un dossier temporaire que macOS peut vider. Déplacez-le maintenant."
                    outcome.failures.append((item, reason))
                    outcome.entries.append(HistoryEntry(id: UUID(), date: Date(), title: item.title, originalPath: app.path, trashedPath: nil,
                                                        size: 0, method: "Retrait du code Intel", succeeded: false, message: reason))
                    return outcome
                }
                // Élément non vérifié : rangé, mais jamais noté comme un retrait réussi.
                guard swapped else {
                    let reason = Cleaner.changedMessage(app.path) + " L'app allégée est pourtant en place. Ce qui était là avant est rangé dans "
                        + Paths.abbreviate(target, home: home) + " : reprenez-le depuis le Finder."
                    outcome.failures.append((item, reason))
                    outcome.entries.append(HistoryEntry(id: UUID(), date: Date(), title: item.title, originalPath: app.path, trashedPath: target,
                                                        size: 0, method: "Retrait du code Intel", succeeded: false, message: reason,
                                                        trashedIdentity: FileIdentity.of(target)))
                    return outcome
                }
                trashedURL = URL(fileURLWithPath: target)
            }
            entry = Cleaner.entry(for: original, succeeded: true, message: nil)
            entry.originalPath = app.path
            entry.setTrashed(trashedURL?.path)
        } else if errno == ENOTSUP || errno == EINVAL || errno == EXDEV {
            // Volume sans échange atomique : l'original à la Corbeille (garde-fou, identité et app ouverte
            // revérifiés par Cleaner), puis la copie à sa place.
            let trashed = Cleaner.clean([original], home: home, runningBundleIDs: runningNow, trash: trash, allowedAppBundles: [app.path], ignored: [])
            guard trashed.failures.isEmpty, let first = trashed.entries.first(where: \.succeeded) else {
                return fail(trashed.failures.first?.reason ?? "L'original n'a pas pu aller à la Corbeille.")
            }
            entry = first
            do {
                try fm.moveItem(atPath: copy, toPath: app.path)
            } catch {
                let problem = entry.trashedPath == nil ? "introuvable dans la Corbeille" : Cleaner.restore(entry)
                if let problem {
                    outcome.entries.append(entry)
                    return fail("La copie allégée n'a pas pu prendre sa place et l'original n'a pas pu revenir (" + problem
                                + ") : remettez-le depuis l'Historique ou la Corbeille.")
                }
                return fail("La copie allégée n'a pas pu prendre sa place : l'original est revenu.")
            }
        } else {
            return fail("La copie allégée n'a pas pu prendre la place de l'original (" + String(cString: strerror(errno)) + ").")
        }
        entry.title = app.name + " · code Intel retiré"
        entry.method = "Retrait du code Intel"
        entry.size = gained
        let back = "Pour revenir à l'original, mettez d'abord l'app allégée à la Corbeille, puis « Restaurer » dans l'Historique de CleanMyDev."
        if let keptAside {
            entry.message = "L'original n'a pas pu aller à la Corbeille : il est rangé dans " + Paths.abbreviate(keptAside, home: home)
                + ". Supprimez-le depuis le Finder pour gagner la place. " + back
        } else {
            entry.message = "L'original est à la Corbeille. Une mise à jour de l'app remet le code Intel. " + back
        }
        item.size = gained
        // Original rangé hors de la Corbeille : rien n'est libéré tant qu'il reste là.
        outcome.freed = keptAside == nil ? gained : 0
        outcome.succeeded = [item]
        outcome.entries.append(entry)
        return outcome
    }
}
