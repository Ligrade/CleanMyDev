import XCTest
@testable import CleanMyDev

/// Faux dossier personnel jetable, pour ne jamais toucher aux vraies données.
final class Fixture {
    let root: String
    let home: String
    let outside: String
    let testTrash: String

    init() throws {
        let base = (NSTemporaryDirectory() as NSString).appendingPathComponent("CleanMyDevTests-" + UUID().uuidString)
        root = (base as NSString).resolvingSymlinksInPath
        home = root + "/home"
        outside = root + "/outside"
        testTrash = root + "/trash"
        for dir in [home, outside, testTrash] {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    func mkdir(_ relative: String) {
        try? FileManager.default.createDirectory(atPath: home + "/" + relative, withIntermediateDirectories: true)
    }

    func write(_ relative: String, bytes: Int = 16, in base: String? = nil) {
        let path = (base ?? home) + "/" + relative
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(repeating: 0x41, count: bytes))
    }

    func exists(_ relative: String) -> Bool { Paths.lexists(home + "/" + relative) }

    @discardableResult
    func git(_ args: [String], in relative: String) -> Shell.Output {
        Shell.run(GitInspector.gitPath, ["-c", "user.name=Test", "-c", "user.email=test@example.com",
                                         "-c", "init.defaultBranch=main", "-c", "commit.gpgsign=false"] + args,
                  currentDirectory: home + "/" + relative)
    }

    /// Corbeille de test : déplace dans un dossier de la fixture.
    var trasher: Cleaner.Trasher {
        let trash = testTrash
        return { url in
            let dest = URL(fileURLWithPath: trash).appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }
    }
}

final class PathGuardTests: XCTestCase {
    func testExternalVolumeRules() throws {
        let f = try Fixture()
        let ssd = f.outside + "/SSD"
        try FileManager.default.createDirectory(atPath: ssd + "/Projet/node_modules", withIntermediateDirectories: true)
        let guardrail = PathGuard(home: f.home, extraAllowedRoots: [], volumeRoots: [ssd])
        XCTAssertTrue(guardrail.check(ssd + "/Projet/node_modules").isAllowed)
        XCTAssertTrue(guardrail.check(ssd + "/film.mkv").isAllowed)
        XCTAssertFalse(guardrail.check(ssd).isAllowed, "racine du disque")
        XCTAssertFalse(guardrail.check(ssd + "/.Trashes/501/x").isAllowed)
        XCTAssertFalse(guardrail.check(ssd + "/.Spotlight-V100").isAllowed)
        XCTAssertFalse(guardrail.check(ssd + "/Users/bob").isAllowed)
        XCTAssertFalse(guardrail.check(ssd + "/Projet/CLAUDE.md").isAllowed)
        XCTAssertFalse(guardrail.check(ssd + "/Projet/.git").isAllowed)
        // Un disque non activé reste interdit.
        let off = PathGuard(home: f.home, extraAllowedRoots: [], volumeRoots: [])
        XCTAssertFalse(off.check(ssd + "/Projet/node_modules").isAllowed)
        XCTAssertFalse(off.check("/Volumes/Autre/x").isAllowed)
    }

    func testFindsAppsOnVolume() throws {
        let f = try Fixture()
        let ssd = f.outside + "/SSD"
        let app = ssd + "/Jeux/Mon Jeu.app/Contents"
        try FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
        let plist: NSDictionary = ["CFBundleIdentifier": "org.exemple.MonJeu", "CFBundlePackageType": "APPL"]
        plist.write(toFile: app + "/Info.plist", atomically: true)
        XCTAssertTrue(Volumes.appBundleIDs(onVolume: ssd).contains("org.exemple.monjeu"))
    }

    func testRefusesRootsAndOutsideHome() throws {
        let f = try Fixture()
        let guardrail = PathGuard(home: f.home, extraAllowedRoots: [])
        XCTAssertFalse(guardrail.check("/").isAllowed)
        XCTAssertFalse(guardrail.check("/etc/hosts").isAllowed)
        XCTAssertFalse(guardrail.check(f.home).isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/Library").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/Library/Caches").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/Documents").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/.ssh/id_ed25519").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/Library/Mobile Documents/x").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/Documents/../Library").isAllowed)
        XCTAssertFalse(guardrail.check("relative/path").isAllowed)
        XCTAssertTrue(guardrail.check(f.home + "/Library/Caches/com.example.app").isAllowed)
        XCTAssertTrue(guardrail.check(f.home + "/Documents/site/node_modules").isAllowed)
    }

    func testProtectsClaudeData() throws {
        let f = try Fixture()
        let guardrail = PathGuard(home: f.home, extraAllowedRoots: [])
        XCTAssertFalse(guardrail.check(f.home + "/.claude").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/.claude/projects").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/.claude/projects/-Users-x/memory").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/.claude/projects/-Users-x/memory/MEMORY.md").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/.claude/settings.json").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/.claude/settings.local.json").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/.claude/skills/x").isAllowed)
        XCTAssertFalse(guardrail.check(f.home + "/Documents/site/CLAUDE.md").isAllowed)
        XCTAssertTrue(guardrail.check(f.home + "/.claude/projects/-Users-x/abc.jsonl").isAllowed)
        XCTAssertTrue(guardrail.check(f.home + "/.claude/shell-snapshots").isAllowed)

        // Un dossier de projet Claude qui contient une mémoire ne peut pas partir en entier.
        f.write(".claude/projects/-Users-y/memory/MEMORY.md")
        XCTAssertFalse(guardrail.check(f.home + "/.claude/projects/-Users-y").isAllowed)
        f.write(".claude/projects/-Users-z/a.jsonl")
        XCTAssertTrue(guardrail.check(f.home + "/.claude/projects/-Users-z").isAllowed)
    }

    func testRefusesPathThroughSymlinkedParent() throws {
        let f = try Fixture()
        f.write("precious.txt", in: f.outside)
        try FileManager.default.createSymbolicLink(atPath: f.home + "/link", withDestinationPath: f.outside)
        let guardrail = PathGuard(home: f.home, extraAllowedRoots: [])
        XCTAssertFalse(guardrail.check(f.home + "/link/precious.txt").isAllowed)
        // Le lien lui-même peut être retiré (seul le lien part, pas sa cible).
        XCTAssertTrue(guardrail.check(f.home + "/link").isAllowed)
    }

    func testExtraRootValidation() {
        XCTAssertNotNil(AppSettings.validateExtraRoot("/"))
        XCTAssertNotNil(AppSettings.validateExtraRoot("/Volumes"))
        XCTAssertNotNil(AppSettings.validateExtraRoot(NSHomeDirectory()))
        XCTAssertNotNil(AppSettings.validateExtraRoot("/System/Library"))
        XCTAssertNil(AppSettings.validateExtraRoot("/Volumes/SSD/Claude Code"))
    }
}

final class SizeAndPathTests: XCTestCase {
    func testSizeDoesNotFollowSymlinks() throws {
        let f = try Fixture()
        f.write("big.bin", bytes: 5_000_000, in: f.outside)
        f.write("dir/small.txt", bytes: 10)
        try FileManager.default.createSymbolicLink(atPath: f.home + "/dir/link", withDestinationPath: f.outside)
        let size = SizeCalculator.size(of: f.home + "/dir").bytes
        XCTAssertLessThan(size, 1_000_000, "La cible du lien symbolique ne doit pas être comptée")
    }

    func testHardLinksCountedOnce() throws {
        let f = try Fixture()
        f.write("dir/a.bin", bytes: 2_000_000)
        try FileManager.default.linkItem(atPath: f.home + "/dir/a.bin", toPath: f.home + "/dir/b.bin")
        let size = SizeCalculator.size(of: f.home + "/dir").bytes
        XCTAssertLessThan(size, 3_000_000)
        XCTAssertGreaterThanOrEqual(size, 2_000_000)
    }

    func testGlob() throws {
        let f = try Fixture()
        f.mkdir("Library/Developer/Xcode/iOS DeviceSupport/17.0")
        f.mkdir("Library/Developer/Xcode/watchOS DeviceSupport/10.0")
        f.mkdir("Library/Developer/Xcode/DerivedData")
        let found = Paths.glob("~/Library/Developer/Xcode/*DeviceSupport", home: f.home)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(Paths.expand("~/x", home: "/h"), "/h/x")
        XCTAssertEqual(Paths.abbreviate("/h/x/y", home: "/h"), "~/x/y")
    }

    func testFamilyKeys() {
        XCTAssertEqual(ProjectScanner.familyKey(for: "monsite-v2"), "monsite")
        XCTAssertEqual(ProjectScanner.familyKey(for: "monsite_old"), "monsite")
        XCTAssertEqual(ProjectScanner.familyKey(for: "Mon Site copie"), "mon site")
        XCTAssertEqual(ProjectScanner.familyKey(for: "app (2)"), "app")
        XCTAssertEqual(ProjectScanner.familyKey(for: "app 2"), "app")
        XCTAssertEqual(ProjectScanner.familyKey(for: "Cellier-backup"), "cellier")
        XCTAssertEqual(ProjectScanner.familyKey(for: "v2"), "v2", "Un nom réduit à un suffixe reste tel quel")
        XCTAssertEqual(ProjectScanner.familyKey(for: "BoostMyMac"), "boostmymac")
    }

    func testWorktreeParsing() {
        let text = """
        worktree /repo
        HEAD abc
        branch refs/heads/main

        worktree /repo/.claude/worktrees/feat
        HEAD def
        branch refs/heads/claude/feat

        worktree /gone
        HEAD 123
        detached
        prunable gitdir file points to non-existent location

        """
        let wts = GitInspector.parseWorktrees(text)
        XCTAssertEqual(wts.count, 3)
        XCTAssertTrue(wts[0].isMain)
        XCTAssertEqual(wts[1].branch, "claude/feat")
        XCTAssertTrue(ProjectScanner.isClaudeWorktree(path: wts[1].path, branch: wts[1].branch))
        XCTAssertTrue(wts[2].isPrunable)
    }

    func testOrphanHeuristics() {
        XCTAssertTrue(OrphanScanner.looksLikeBundleID("com.example.app"))
        XCTAssertFalse(OrphanScanner.looksLikeBundleID("Steam"))
        XCTAssertFalse(OrphanScanner.looksLikeBundleID("com.example"))
        let installed: Set<String> = ["com.example.app", "com.other.tool"]
        XCTAssertTrue(OrphanScanner.isInstalled("com.example.app.helper", installed: installed))
        XCTAssertTrue(OrphanScanner.isInstalled("COM.OTHER.TOOL", installed: installed))
        XCTAssertFalse(OrphanScanner.isInstalled("com.gone.app", installed: installed))
    }
}

final class CleanupFlowTests: XCTestCase {
    /// Scénario complet : un dépôt propre avec worktrees, un dépôt modifié, un lien symbolique
    /// vers l'extérieur, des transcripts Claude orphelins avec mémoire. On « nettoie tout »
    /// et on vérifie que seul le régénérable/propre est parti.
    func testCleanEverythingKeepsUserWork() async throws {
        let f = try Fixture()

        // Dépôt propre avec node_modules (et un lien piégé vers des données précieuses).
        f.write("Documents/site/package.json")
        f.write("Documents/site/package-lock.json")
        f.write("Documents/site/index.js")
        f.write("Documents/site/.gitignore", bytes: 0)
        try "node_modules\n".write(toFile: f.home + "/Documents/site/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init", "-q"], in: "Documents/site")
        f.git(["add", "."], in: "Documents/site")
        f.git(["commit", "-qm", "init"], in: "Documents/site")
        f.write("Documents/site/node_modules/lib/big.bin", bytes: 3_000_000)
        f.write("precious.txt", bytes: 100, in: f.outside)
        try FileManager.default.createSymbolicLink(atPath: f.home + "/Documents/site/node_modules/evil", withDestinationPath: f.outside)

        // Worktree Claude propre et fusionné, et worktree Claude avec une modification.
        f.git(["worktree", "add", "-q", "-b", "claude/clean", ".claude/worktrees/clean"], in: "Documents/site")
        f.git(["worktree", "add", "-q", "-b", "claude/dirty", ".claude/worktrees/dirty"], in: "Documents/site")
        f.write("Documents/site/.claude/worktrees/clean/node_modules/x.bin", bytes: 2_000_000)
        f.write("Documents/site/.claude/worktrees/dirty/work-in-progress.js")
        f.write("Documents/site/.claude/worktrees/dirty/node_modules/y.bin", bytes: 2_000_000)

        // Dépôt avec modifications non commitées.
        f.write("Documents/dirty-app/package.json")
        f.git(["init", "-q"], in: "Documents/dirty-app")
        f.git(["add", "."], in: "Documents/dirty-app")
        f.git(["commit", "-qm", "init"], in: "Documents/dirty-app")
        f.write("Documents/dirty-app/unsaved.js")

        // Transcripts Claude d'un projet disparu, avec une mémoire à protéger.
        let line = #"{"type":"user","cwd":"/nonexistent/old-project","message":"hi"}"#
        f.mkdir(".claude/projects/-nonexistent-old-project/memory")
        try (line + "\n").write(toFile: f.home + "/.claude/projects/-nonexistent-old-project/s1.jsonl", atomically: true, encoding: .utf8)
        f.write(".claude/projects/-nonexistent-old-project/s1/tool-results/out.txt", bytes: 2000)
        f.write(".claude/projects/-nonexistent-old-project/memory/MEMORY.md", bytes: 50)
        // Transcripts d'un projet existant : jamais proposés.
        let liveLine = #"{"cwd":"\#(f.home)/Documents/site"}"#
        try (liveLine + "\n").write(toFile: f.home + "/.claude/projects/live.jsonl.tmp", atomically: true, encoding: .utf8)
        f.mkdir(".claude/projects/-live")
        try FileManager.default.moveItem(atPath: f.home + "/.claude/projects/live.jsonl.tmp", toPath: f.home + "/.claude/projects/-live/s.jsonl")

        // Cache d'app générique.
        f.write("Library/Caches/com.example.tool/blob.bin", bytes: 2_000_000)

        // --- Analyse ---
        let projects = await ProjectScanner.scan(roots: ["~/Documents"], home: f.home)
        let claude = ClaudeScanner.scan(home: f.home)
        let rules = await RuleScanner.scan(rules: RuleCatalog.all(), home: f.home)
        let all = projects.items + claude + rules

        // Les familles regroupent le dépôt et ses worktrees.
        let site = try XCTUnwrap(projects.families.first { $0.name == "site" })
        XCTAssertEqual(site.environments.count, 3, "dépôt + 2 worktrees")
        XCTAssertEqual(site.environments.filter { $0.kind == .claudeWorktree }.count, 2)

        let dirtyWorktree = try XCTUnwrap(all.first { $0.id == "worktree|" + f.home + "/Documents/site/.claude/worktrees/dirty" })
        XCTAssertNotNil(dirtyWorktree.protectedReason, "Le worktree modifié doit être protégé")
        XCTAssertFalse(dirtyWorktree.isSelectable)
        let cleanWorktree = try XCTUnwrap(all.first { $0.id == "worktree|" + f.home + "/Documents/site/.claude/worktrees/clean" })
        XCTAssertNil(cleanWorktree.protectedReason)

        let dirtyRepo = try XCTUnwrap(projects.families.flatMap(\.environments).first { $0.name == "dirty-app" })
        XCTAssertTrue(dirtyRepo.git?.hasUnsavedWork ?? false)

        let orphan = try XCTUnwrap(claude.first { $0.ruleID == "claude-orphan-transcripts" })
        XCTAssertFalse(orphan.allPaths.contains { $0.contains("/memory") })
        XCTAssertFalse(claude.contains { $0.path?.contains("-live") ?? false }, "Projet existant : jamais proposé")

        XCTAssertTrue(rules.contains { $0.path == f.home + "/Library/Caches/com.example.tool" })

        // --- Nettoyage de tout ce qui est sélectionnable, y compris un élément protégé forcé ---
        var toClean = all.filter(\.isSelectable)
        toClean.append(dirtyWorktree)
        var forged = orphan
        forged.id = "forged"
        forged.path = f.home + "/.claude/projects/-nonexistent-old-project/memory"
        forged.additionalPaths = []
        toClean.append(forged)
        let outcome = Cleaner.clean(toClean, home: f.home, runningBundleIDs: [], trash: f.trasher)

        // Ce qui devait partir est parti.
        XCTAssertFalse(f.exists("Documents/site/node_modules"))
        XCTAssertFalse(f.exists("Documents/site/.claude/worktrees/clean"))
        XCTAssertFalse(f.exists(".claude/projects/-nonexistent-old-project/s1.jsonl"))
        XCTAssertFalse(f.exists("Library/Caches/com.example.tool"))
        let list = f.git(["worktree", "list", "--porcelain"], in: "Documents/site").stdout
        XCTAssertFalse(list.contains("worktrees/clean"), "git ne doit plus référencer le worktree supprimé")

        // Ce qui devait rester est resté.
        XCTAssertTrue(Paths.lexists(f.outside + "/precious.txt"), "La cible d'un lien symbolique ne doit jamais partir")
        XCTAssertTrue(f.exists("Documents/site/index.js"))
        XCTAssertTrue(f.exists("Documents/dirty-app/unsaved.js"))
        XCTAssertTrue(f.exists("Documents/site/.claude/worktrees/dirty/work-in-progress.js"))
        XCTAssertTrue(f.exists(".claude/projects/-nonexistent-old-project/memory/MEMORY.md"))
        XCTAssertTrue(f.exists(".claude/projects/-live/s.jsonl"))
        XCTAssertTrue(outcome.failures.contains { $0.item.id == dirtyWorktree.id })
        XCTAssertTrue(outcome.failures.contains { $0.item.id == "forged" })

        // Restauration depuis l'historique.
        let entry = try XCTUnwrap(outcome.entries.first { $0.originalPath == f.home + "/Library/Caches/com.example.tool" })
        XCTAssertNil(Cleaner.restore(entry))
        XCTAssertTrue(f.exists("Library/Caches/com.example.tool/blob.bin"))
    }

    func testRunningAppBlocksCleanup() throws {
        let f = try Fixture()
        f.write("Library/Caches/com.example.editor/blob.bin", bytes: 2_000_000)
        let item = CleanupItem(id: "x", title: "Cache", detail: "", path: f.home + "/Library/Caches/com.example.editor",
                               size: 1, safety: .safe, category: .systemJunk, group: "", method: .trash, ruleID: "t",
                               lastModified: nil, protectedReason: nil, owningBundleIDs: ["com.example.editor"])
        let outcome = Cleaner.clean([item], home: f.home, runningBundleIDs: ["com.example.editor"], trash: f.trasher)
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertTrue(f.exists("Library/Caches/com.example.editor/blob.bin"))
    }
}

final class UninstallerTests: XCTestCase {
    private func makeApp(_ f: Fixture, _ relative: String, id: String, exec: String, helperID: String? = nil) {
        let contents = f.home + "/" + relative + "/Contents"
        f.mkdir(relative + "/Contents/MacOS")
        f.write(relative + "/Contents/MacOS/" + exec, bytes: 4096)
        let plist: NSDictionary = ["CFBundleIdentifier": id, "CFBundleExecutable": exec, "CFBundleName": exec,
                                   "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0"]
        plist.write(toFile: contents + "/Info.plist", atomically: true)
        if let helperID {
            let helper = contents + "/Library/LoginItems/Helper.app/Contents"
            try? FileManager.default.createDirectory(atPath: helper, withIntermediateDirectories: true)
            let hp: NSDictionary = ["CFBundleIdentifier": helperID, "CFBundlePackageType": "APPL"]
            hp.write(toFile: helper + "/Info.plist", atomically: true)
        }
    }

    func testFindsLeftoversAndUninstalls() throws {
        let f = try Fixture()
        makeApp(f, "Applications/Foo.app", id: "com.exemple.Foo", exec: "Foo", helperID: "com.exemple.Foo.LoginHelper")
        let keep = ["Library/Application Support/FooBar/data", "Library/Preferences/com.exemple.foobar.plist",
                    "Library/Caches/Google/x", "Library/Preferences/com.exemple.Fo.plist"]
        let gone = ["Library/Application Support/Foo/db.sqlite", "Library/Caches/com.exemple.Foo/c",
                    "Library/Preferences/com.exemple.Foo.plist", "Library/Preferences/ByHost/com.exemple.Foo.1234-ABCD.plist",
                    "Library/Saved Application State/com.exemple.Foo.savedState/w", "Library/Containers/com.exemple.Foo.LoginHelper/x",
                    "Library/HTTPStorages/com.exemple.Foo/h", "Library/Logs/DiagnosticReports/Foo-2026-11-29-101010.ips",
                    "Library/LaunchAgents/com.exemple.Foo.agent.plist"]
        for p in keep + gone { f.write(p, bytes: 2048) }

        let apps = AppUninstaller.listApps(home: f.home).filter { $0.path.hasPrefix(f.home) }
        XCTAssertEqual(apps.map(\.bundleID), ["com.exemple.Foo"])
        let app = try XCTUnwrap(apps.first)
        XCTAssertEqual(app.embeddedBundleIDs, ["com.exemple.Foo.LoginHelper"])

        let leftovers = AppUninstaller.leftovers(for: app, home: f.home)
        let found = Set(leftovers.compactMap(\.path))
        for p in gone { XCTAssertTrue(found.contains(where: { (f.home + "/" + p).hasPrefix($0) }), "manquant : \(p)") }
        for p in keep { XCTAssertFalse(found.contains(where: { (f.home + "/" + p).hasPrefix($0 + "/") || $0 == f.home + "/" + p }), "faux positif : \(p)") }

        // App ouverte : rien n'est touché.
        let blocked = AppUninstaller.uninstall(app, leftovers: leftovers, home: f.home,
                                               runningBundleIDs: ["com.exemple.foo"], trash: f.trasher)
        XCTAssertFalse(blocked.failures.isEmpty)
        XCTAssertTrue(f.exists("Applications/Foo.app"))
        XCTAssertTrue(f.exists(gone[0]))

        let outcome = AppUninstaller.uninstall(app, leftovers: leftovers, home: f.home, runningBundleIDs: [], trash: f.trasher)
        XCTAssertTrue(outcome.failures.isEmpty, "\(outcome.failures.map(\.reason))")
        XCTAssertFalse(f.exists("Applications/Foo.app"))
        for p in gone { XCTAssertFalse(f.exists(p), p) }
        for p in keep { XCTAssertTrue(f.exists(p), p) }
        // Restaurable depuis l'historique.
        let appEntry = try XCTUnwrap(outcome.entries.first { $0.originalPath == app.path })
        XCTAssertNil(Cleaner.restore(appEntry))
        XCTAssertTrue(f.exists("Applications/Foo.app"))
    }

    func testRefusesProtectedApps() throws {
        let f = try Fixture()
        makeApp(f, "Applications/Notes.app", id: "com.apple.Notes", exec: "Notes")
        makeApp(f, "Documents/Ailleurs.app", id: "com.exemple.ailleurs", exec: "Ailleurs")
        XCTAssertFalse(AppUninstaller.checkBundle(f.home + "/Applications/Notes.app", home: f.home).isAllowed)
        XCTAssertFalse(AppUninstaller.checkBundle(f.home + "/Documents/Ailleurs.app", home: f.home).isAllowed)
        XCTAssertFalse(AppUninstaller.checkBundle("/Volumes/SSD/Jeu.app", home: f.home).isAllowed)
        XCTAssertFalse(AppUninstaller.checkBundle("/System/Applications/Safari.app", home: f.home).isAllowed)
        // Une app non choisie reste hors d'atteinte du nettoyage classique.
        XCTAssertFalse(PathGuard(home: f.home).check("/Applications/Discord.app").isAllowed)
    }
}

final class CartPlannerTests: XCTestCase {
    private func item(_ id: String, _ path: String, size: Int64 = 100) -> CleanupItem {
        CleanupItem(id: id, title: id, detail: "", path: path, size: size, safety: .safe, category: .systemJunk,
                    group: "g", method: .trash, ruleID: "r")
    }

    func testUninstallFirstAndNoPathTwice() {
        let app = InstalledApp(path: "/Applications/Foo.app", name: "Foo", bundleID: "com.exemple.Foo", version: nil,
                               executable: "Foo", teamID: nil, embeddedBundleIDs: [], isAppStore: false, size: 1000, lastUsed: nil)
        let cache = "/Users/x/Library/Caches/com.exemple.Foo"
        let job = UninstallJob(app: app, leftovers: [item("left", cache), item("prefs", "/Users/x/Library/Preferences/com.exemple.Foo.plist")],
                               removeApp: true)
        // Le même cache listé par l'analyse, un fichier à l'intérieur, et un élément sans rapport.
        let scanned = [item("scan-cache", cache), item("scan-inside", cache + "/sub"), item("npm", "/Users/x/.npm/_cacache")]
        let plan = CartPlanner.plan(items: scanned, jobs: [job])

        XCTAssertEqual(plan.jobs.count, 1)
        XCTAssertEqual(plan.items.map(\.id), ["npm"])
        XCTAssertEqual(plan.count, 4) // app + 2 restes + npm
        XCTAssertEqual(plan.size, 1000 + 100 + 100 + 100)

        // Deux apps qui partagent un reste : il n'est gardé qu'une fois.
        var other = job
        other.app.path = "/Applications/Bar.app"
        other.app.name = "Bar"
        other.leftovers = [item("shared", cache)]
        let both = CartPlanner.plan(items: [], jobs: [job, other])
        XCTAssertEqual(both.jobs.flatMap(\.leftovers).filter { $0.path == cache }.count, 1)

        // Une app sans rien de coché ne reste pas dans le plan.
        let empty = UninstallJob(app: app, leftovers: [], removeApp: false)
        XCTAssertTrue(CartPlanner.plan(items: [], jobs: [empty]).isEmpty)
    }
}

final class ScanStoreTests: XCTestCase {
    func testSnapshotRoundTripKeepsOnlyWhatStillExists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let kept = dir.appendingPathComponent("cache").path
        try FileManager.default.createDirectory(atPath: kept, withIntermediateDirectories: true)
        func item(_ path: String?, method: CleanupMethod = .trash) -> CleanupItem {
            CleanupItem(id: path ?? "sim", title: "x", detail: "", path: path, size: 10, safety: .safe,
                        category: .devCaches, group: "g", method: method, ruleID: "r", lastModified: Date())
        }
        let items = [item(kept), item(dir.appendingPathComponent("parti").path),
                     item(nil, method: .command(executable: "/usr/bin/true", arguments: []))]
        let snapshot = ScanSnapshot(date: Date(), items: items, families: [], volumeKeys: ["ssd"])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ScanSnapshot.self, from: encoder.encode(snapshot))
        XCTAssertEqual(decoded.items.map(\.id), items.map(\.id))
        XCTAssertEqual(decoded.items.last?.method, items.last?.method)
        // Le chemin disparu n'est pas restauré ; un élément sans chemin (simulateur…) l'est.
        XCTAssertEqual(Set(ScanStore.stillPresent(decoded.items).map(\.id)), [kept, "sim"])
    }
}

final class VirtualizationMonitorTests: XCTestCase {
    func testRuntimeNamesAndAndroidFlag() {
        XCTAssertEqual(VirtualizationMonitor.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-18-2"), "iOS 18.2")
        XCTAssertEqual(VirtualizationMonitor.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-11-0"), "watchOS 11.0")
        XCTAssertEqual(VirtualizationMonitor.value(after: "-avd", in: "/sdk/emulator/qemu/qemu-system-aarch64 -netdelay none -avd Pixel_8"), "Pixel_8")
    }

    @MainActor
    func testFindsLooseProcesses() {
        let lines: [VirtualizationMonitor.ProcessInfoLine] = [
            .init(pid: 10, rss: 2_000_000_000, cpu: 40, args: "/Users/x/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64 -avd Pixel_8"),
            .init(pid: 11, rss: 100, cpu: 1, args: "/opt/homebrew/bin/limactl hostagent --pidfile /Users/x/.colima/_lima/colima/ha.pid colima"),
            .init(pid: 12, rss: 1_000, cpu: 2, args: "/opt/homebrew/bin/qemu-system-aarch64 -drive file=/Users/x/.colima/_lima/colima/diffdisk"),
            .init(pid: 13, rss: 5, cpu: 0, args: "/usr/bin/some-other-tool"),
        ]
        let tasks = VirtualizationMonitor.snapshot(processes: lines, simulators: [
            .init(name: "iPhone 16", udid: "ABC", runtime: "iOS 18.2"),
        ])
        XCTAssertEqual(Set(tasks.map(\.kind)), [.emulator, .containers, .simulator])
        XCTAssertEqual(tasks.first { $0.kind == .emulator }?.name, "Pixel 8")
        // Le QEMU de Colima est compté avec Colima, pas comme une machine à part.
        XCTAssertEqual(tasks.first { $0.kind == .containers }?.memory, 1_100)
        XCTAssertFalse(tasks.contains { $0.name == "Machine QEMU" })
    }
}

final class KeepStoreTests: XCTestCase {
    private func item(_ id: String, path: String?, extra: [String] = []) -> CleanupItem {
        CleanupItem(id: id, title: "Titre " + id, detail: "", path: path, size: 1_000, safety: .review,
                    category: .largeFiles, group: "", method: .trash, ruleID: "test", lastModified: nil,
                    protectedReason: nil, additionalPaths: extra)
    }

    func testKeyUsesPathsNotIdentifier() {
        let a = item("large|uuid-1", path: "/Users/x/Movies/film.mov")
        let b = item("large|uuid-2", path: "/Users/x/Movies/film.mov")
        XCTAssertEqual(KeepStore.key(for: a), KeepStore.key(for: b))
        // Chemins multiples : l'ordre ne change pas la clé.
        let c = item("c", path: "/b", extra: ["/a"])
        let d = item("d", path: "/a", extra: ["/b"])
        XCTAssertEqual(KeepStore.key(for: c), KeepStore.key(for: d))
        // Sans chemin (runtime de simulateur) : l'identifiant.
        XCTAssertEqual(KeepStore.key(for: item("sim-runtime|X", path: nil)), "sim-runtime|X")
    }

    func testAddRemoveAndPersist() throws {
        let fixture = try Fixture()
        let url = URL(fileURLWithPath: fixture.root + "/kept.json")
        XCTAssertTrue(KeepStore.loadChecked(from: url).entries.isEmpty)
        let film = item("film", path: "/Users/x/Movies/film.mov")
        var entries = KeepStore.adding(film, to: [])
        entries = KeepStore.adding(film, to: entries)
        XCTAssertEqual(entries.count, 1, "pas de doublon")
        entries = KeepStore.adding(item("rt", path: nil), to: entries)
        KeepStore.save(entries, to: url)

        let loaded = KeepStore.loadChecked(from: url).entries
        XCTAssertEqual(loaded.map(\.key), ["rt", "/Users/x/Movies/film.mov"])
        XCTAssertEqual(loaded.last?.title, "Titre film")

        let removed = KeepStore.removing(key: "/Users/x/Movies/film.mov", from: loaded)
        KeepStore.save(removed, to: url)
        XCTAssertEqual(KeepStore.loadChecked(from: url).entries.map(\.key), ["rt"])
    }

    func testPartitionHidesKeptItemsAtNextScan() {
        let kept: Set<String> = ["/Users/x/Movies/film.mov"]
        // Nouvelle analyse : nouvel identifiant, même chemin.
        let items = [item("new-id", path: "/Users/x/Movies/film.mov"), item("other", path: "/Users/x/Movies/autre.mov")]
        let split = KeepStore.partition(items, kept: kept)
        XCTAssertEqual(split.shown.map(\.id), ["other"])
        XCTAssertEqual(split.kept.map(\.id), ["new-id"])
    }
}

final class EssentialsTests: XCTestCase {
    func testNewestRuntimePerPlatformIsNeverProposed() {
        let runtimes = [
            SimRuntime(id: "ios-26", runtimeID: "com.apple.CoreSimulator.SimRuntime.iOS-26-4", platform: "com.apple.platform.iphonesimulator",
                       version: "26.4", size: 1, deletable: true),
            SimRuntime(id: "ios-27-1", runtimeID: "com.apple.CoreSimulator.SimRuntime.iOS-27-1", platform: "com.apple.platform.iphonesimulator",
                       version: "27.1", size: 1, deletable: true),
            SimRuntime(id: "ios-27-0", runtimeID: "com.apple.CoreSimulator.SimRuntime.iOS-27-0", platform: "com.apple.platform.iphonesimulator",
                       version: "27.0", size: 1, deletable: true),
            // Plateforme absente : déduite de l'identifiant du runtime.
            SimRuntime(id: "watch-11", runtimeID: "com.apple.CoreSimulator.SimRuntime.watchOS-11-0", platform: "",
                       version: "11.0", size: 1, deletable: true),
            SimRuntime(id: "watch-12", runtimeID: "com.apple.CoreSimulator.SimRuntime.watchOS-12-0", platform: "",
                       version: "12.0", size: 1, deletable: true),
            // Fourni par Xcode : simctl refuse de le retirer.
            SimRuntime(id: "tv-old", runtimeID: "com.apple.CoreSimulator.SimRuntime.tvOS-17-0", platform: "com.apple.platform.appletvsimulator",
                       version: "17.0", size: 1, deletable: false),
            SimRuntime(id: "tv-new", runtimeID: "com.apple.CoreSimulator.SimRuntime.tvOS-27-0", platform: "com.apple.platform.appletvsimulator",
                       version: "27.0", size: 1, deletable: true),
        ]
        let proposed = Set(XcodeScanner.proposedRuntimes(runtimes).map(\.id))
        XCTAssertEqual(proposed, ["ios-26", "ios-27-0", "watch-11"])
    }

    func testAppleServiceCachesAreNotProposed() throws {
        let fixture = try Fixture()
        fixture.write("Library/Caches/SiriEntityCache/data", bytes: 2_000_000)
        fixture.write("Library/Caches/com.apple.Safari/data", bytes: 2_000_000)
        fixture.write("Library/Caches/com.example.app/data", bytes: 2_000_000)
        let rule = RuleCatalog.systemRules().first { $0.id == "user-caches" }!
        let found = RuleScanner.scan(rule: rule, home: fixture.home).map(\.title)
        XCTAssertEqual(found, ["com.example.app"])
    }
}

final class InstalledScannerTests: XCTestCase {
    func testHomebrewLeavesAndOrphans() {
        let formulae = [
            InstalledScanner.Formula(name: "gh", onRequest: true, dependencies: [], installed: nil),
            InstalledScanner.Formula(name: "python@3.13", onRequest: true, dependencies: ["openssl@3"], installed: nil),
            InstalledScanner.Formula(name: "openssl@3", onRequest: false, dependencies: [], installed: nil),
            // Demandée, mais une autre formule en dépend : ce n'est pas une « feuille ».
            InstalledScanner.Formula(name: "sqlite", onRequest: true, dependencies: [], installed: nil),
            InstalledScanner.Formula(name: "gdal", onRequest: true, dependencies: ["sqlite"], installed: nil),
            // Reste d'un paquet désinstallé.
            InstalledScanner.Formula(name: "libold", onRequest: false, dependencies: [], installed: nil),
        ]
        let (leaves, orphans) = InstalledScanner.classify(formulae)
        XCTAssertEqual(Set(leaves.map(\.name)), ["gh", "python@3.13", "gdal"])
        XCTAssertEqual(orphans.map(\.name), ["libold"])
    }

    func testFontsAreListedPerFamilyAndCleanable() throws {
        let f = try Fixture()
        f.write("Library/Fonts/Salium.ttf")
        f.write("Library/Fonts/notes.txt")
        let items = InstalledScanner.fontItems(home: f.home)
        XCTAssertEqual(items.map(\.title), ["Salium"])
        XCTAssertEqual(items.first?.category, .installed)
        let guardrail = PathGuard(home: f.home, extraAllowedRoots: [])
        if case let .refused(reason) = guardrail.check(f.home + "/Library/Fonts/Salium.ttf") {
            XCTFail("Une police de la session doit pouvoir partir à la Corbeille : \(reason)")
        }
    }

    func testIgnoredFolders() {
        let ignored = ["/Users/x/Movies", "/Volumes/SSD/Archives/"]
        XCTAssertTrue(AppSettings.isIgnored(["/Users/x/Movies"], in: ignored))
        XCTAssertTrue(AppSettings.isIgnored(["/Users/x/Movies/film.mkv"], in: ignored))
        XCTAssertTrue(AppSettings.isIgnored(["/a", "/Volumes/SSD/Archives/x.zip"], in: ignored))
        XCTAssertFalse(AppSettings.isIgnored(["/Users/x/Movies2/film.mkv"], in: ignored))
        XCTAssertFalse(AppSettings.isIgnored(["/Users/x/Movies"], in: []))
    }
}

final class ICloudScannerTests: XCTestCase {
    private let drive = "Library/Mobile Documents/com~apple~CloudDocs"

    func testListsBiggestDownloadedFilesFirst() throws {
        let f = try Fixture()
        f.write(drive + "/Films/gros.mov", bytes: 300_000)
        f.write(drive + "/moyen.zip", bytes: 120_000)
        f.write(drive + "/petit.txt", bytes: 1_000)
        f.write(drive + "/.Trash/jete.mov", bytes: 500_000)
        let files = ICloudScanner.scan(home: f.home, threshold: 100_000)
        XCTAssertEqual(files.map(\.name), ["gros.mov", "moyen.zip"])
        XCTAssertEqual(ICloudScanner.scan(home: f.home, threshold: 100_000, limit: 1).map(\.name), ["gros.mov"])
    }

    func testRefusesDestinationsInsideICloud() throws {
        let f = try Fixture()
        f.mkdir(drive + "/Dossier")
        XCTAssertNotNil(ICloudScanner.destinationProblem(f.home + "/" + drive + "/Dossier", home: f.home))
        XCTAssertNotNil(ICloudScanner.destinationProblem(f.home + "/nulle-part", home: f.home))
        XCTAssertNil(ICloudScanner.destinationProblem(f.outside, home: f.home))
    }

    func testMoveNeverOverwrites() throws {
        let f = try Fixture()
        f.write(drive + "/clip.mov", bytes: 2_000)
        f.write("clip.mov", bytes: 10, in: f.outside)
        let source = f.home + "/" + drive + "/clip.mov"
        let target = try ICloudScanner.move(ICloudFile(path: source, size: 2_000, modified: nil), to: f.outside, home: f.home)
        XCTAssertEqual(target, f.outside + "/clip 2.mov")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.outside + "/clip.mov"))
        // Un fichier hors d'iCloud Drive n'est jamais déplacé.
        XCTAssertThrowsError(try ICloudScanner.move(ICloudFile(path: target, size: 2_000, modified: nil), to: f.home, home: f.home))
    }
}

final class BuildNoindexTests: XCTestCase {
    /// Projet XcodeGen avec build.noindex ignoré par git, daté de `daysAgo`.
    private func makeProject(_ f: Fixture, name: String, daysAgo: Double, ignored: Bool = true) throws -> String {
        let rel = "Documents/" + name
        f.write(rel + "/project.yml")
        try (ignored ? "build.noindex/\n" : "notes/\n").write(toFile: f.home + "/" + rel + "/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init", "-q"], in: rel)
        f.git(["add", "."], in: rel)
        let date = "@\(Int(Date().timeIntervalSince1970 - daysAgo * 86_400)) +0000"
        Shell.run("/usr/bin/env", ["GIT_AUTHOR_DATE=" + date, "GIT_COMMITTER_DATE=" + date, GitInspector.gitPath,
                                   "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false",
                                   "commit", "-qm", "init"], currentDirectory: f.home + "/" + rel)
        f.write(rel + "/build.noindex/Build/Products/Release/App.app/Contents/MacOS/App", bytes: 2_000_000)
        let old = Date(timeIntervalSinceNow: -daysAgo * 86_400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: f.home + "/" + rel)
        return f.home + "/" + rel
    }

    func testActiveProjectBuildIsFoundButToReview() throws {
        let f = try Fixture()
        let path = try makeProject(f, name: "App", daysAgo: 2)
        let items = ProjectScanner.analyse(projectAt: path, home: f.home)?.items ?? []
        let build = try XCTUnwrap(items.first { $0.title == "build.noindex" })
        XCTAssertEqual(build.safety, .review)
        XCTAssertEqual(build.method, .trash)
    }

    func testDormantProjectBuildIsSafe() throws {
        let f = try Fixture()
        let path = try makeProject(f, name: "Vieux", daysAgo: 180)
        let build = try XCTUnwrap(ProjectScanner.analyse(projectAt: path, home: f.home)?.items.first { $0.title == "build.noindex" })
        XCTAssertEqual(build.safety, .safe)
        XCTAssertTrue(build.detail.contains("inactif depuis 6 mois"), build.detail)
    }

    func testNotIgnoredByGitIsNeverProposed() throws {
        let f = try Fixture()
        let path = try makeProject(f, name: "Suivi", daysAgo: 180, ignored: false)
        let items = ProjectScanner.analyse(projectAt: path, home: f.home)?.items ?? []
        XCTAssertFalse(items.contains { $0.title == "build.noindex" })
    }

    func testMusicStraysOnlyFlagsUnreferencedFiles() throws {
        let f = try Fixture()
        let root = f.home + "/Music/Music/Media.localized/Music"
        f.write("Music/Music/Media.localized/Music/Artiste/Gardé/01 A.m4a")
        f.write("Music/Music/Media.localized/Music/Artiste/Retiré/01 B.m4a")
        f.write("Music/Music/Media.localized/Music/Artiste/Retiré/cover.jpg")
        f.write("Music/Music/Media.localized/Music/Artiste/Partiel/01 C.m4a")
        f.write("Music/Music/Media.localized/Music/Artiste/Partiel/02 D.m4a")
        // Musique stocke les accents décomposés : la comparaison doit les rapprocher.
        let referenced: Set<String> = [
            root + "/Artiste/Gardé/01 A.m4a".decomposedStringWithCanonicalMapping,
            root + "/Artiste/Partiel/01 C.m4a",
        ].reduce(into: []) { $0.insert(MusicScanner.key($1)) }
        let items = MusicScanner.strays(roots: [root], referenced: referenced, home: f.home)
        XCTAssertEqual(items.count, 2)
        let album = items.first { $0.title.hasPrefix("Retiré") }
        XCTAssertEqual(album?.path, root + "/Artiste/Retiré")
        let partial = items.first { $0.title.hasPrefix("Partiel") }
        XCTAssertEqual(partial?.allPaths, [root + "/Artiste/Partiel/02 D.m4a"])
        XCTAssertTrue(items.allSatisfy { $0.safety == .review && !$0.isPreselected })
    }
}

final class SafetyChecksTests: XCTestCase {
    /// Dépôt git avec package.json et un node_modules de 2 Mo, ignoré par git.
    private func makeNodeRepo(_ f: Fixture, _ rel: String) throws -> String {
        f.write(rel + "/package.json")
        f.write(rel + "/package-lock.json")
        try "node_modules/\n".write(toFile: f.home + "/" + rel + "/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init", "-q"], in: rel)
        f.git(["add", "."], in: rel)
        f.git(["commit", "-qm", "init"], in: rel)
        f.write(rel + "/node_modules/lib/big.bin", bytes: 2_000_000)
        f.write(rel + "/node_modules/lib/index.js")
        return f.home + "/" + rel
    }

    func testShellReadsLargeOutputWithoutBlocking() throws {
        let f = try Fixture()
        f.write("gros.txt", bytes: 5_000_000)
        let r = Shell.run("/bin/cat", [f.home + "/gros.txt"], timeout: 20)
        XCTAssertEqual(r.status, 0)
        XCTAssertEqual(r.stdout.utf8.count, 5_000_000)
    }

    func testArtifactWithTrackedFilesIsProtected() throws {
        let f = try Fixture()
        let clean = try makeNodeRepo(f, "Documents/propre")
        let item = try XCTUnwrap(ProjectScanner.analyse(projectAt: clean, home: f.home)?.items.first { $0.title == "node_modules" })
        XCTAssertNil(item.protectedReason)

        // Un fichier ajouté de force dans le dossier ignoré : git le suit.
        let forced = try makeNodeRepo(f, "Documents/force")
        f.git(["add", "-f", "node_modules/lib/index.js"], in: "Documents/force")
        f.git(["commit", "-qm", "vendored"], in: "Documents/force")
        let tracked = try XCTUnwrap(ProjectScanner.analyse(projectAt: forced, home: f.home)?.items.first { $0.title == "node_modules" })
        XCTAssertTrue(tracked.protectedReason?.contains("suivi par git") ?? false, tracked.protectedReason ?? "nil")
        XCTAssertFalse(tracked.isSelectable)
    }

    func testGitFailureInRepositoryProtects() throws {
        XCTAssertNotNil(ProjectScanner.trackedFilesReason(name: "node_modules", parent: "/nonexistent/x", inRepository: true))
        XCTAssertNil(ProjectScanner.trackedFilesReason(name: "node_modules", parent: "/nonexistent/x", inRepository: false))
        // Dépôt abîmé : git ne sait plus répondre, l'artefact reste protégé.
        let f = try Fixture()
        let path = try makeNodeRepo(f, "Documents/abime")
        try "n'importe quoi\n".write(toFile: path + "/.git/HEAD", atomically: true, encoding: .utf8)
        let item = try XCTUnwrap(ProjectScanner.analyse(projectAt: path, home: f.home)?.items.first { $0.title == "node_modules" })
        XCTAssertEqual(item.protectedReason, "Impossible de vérifier les fichiers suivis par git")
    }

    func testDeploymentKeysProtectBuildOutputsOnly() throws {
        let f = try Fixture()
        // Programme Solana : la clé du programme déployé vit dans target/deploy.
        f.write("Documents/prog/Cargo.toml")
        f.write("Documents/prog/target/CACHEDIR.TAG")
        f.write("Documents/prog/target/debug/deps/big.rlib", bytes: 2_000_000)
        f.write("Documents/prog/target/deploy/prog-keypair.json", bytes: 64)
        let target = try XCTUnwrap(ProjectScanner.analyse(projectAt: f.home + "/Documents/prog", home: f.home)?.items.first { $0.title == "target" })
        XCTAssertTrue(target.protectedReason?.contains("deploy/prog-keypair.json") ?? false, target.protectedReason ?? "nil")

        // Sans clé : supprimable.
        f.write("Documents/sans-cle/Cargo.toml")
        f.write("Documents/sans-cle/target/CACHEDIR.TAG")
        f.write("Documents/sans-cle/target/debug/deps/big.rlib", bytes: 2_000_000)
        let plain = try XCTUnwrap(ProjectScanner.analyse(projectAt: f.home + "/Documents/sans-cle", home: f.home)?.items.first { $0.title == "target" })
        XCTAssertNil(plain.protectedReason)

        // Les certificats des dépendances (certifi, jeux de tests) ne bloquent rien.
        f.write("Documents/web/package.json")
        f.write("Documents/web/node_modules/certifi/cacert.pem", bytes: 2_000_000)
        f.write("Documents/web/node_modules/x/test/fixtures/client.p12")
        let modules = try XCTUnwrap(ProjectScanner.analyse(projectAt: f.home + "/Documents/web", home: f.home)?.items.first { $0.title == "node_modules" })
        XCTAssertNil(modules.protectedReason)

        XCTAssertTrue(ProjectScanner.isKeyFile("release.keystore"))
        XCTAssertTrue(ProjectScanner.isKeyFile("upload.JKS"))
        XCTAssertTrue(ProjectScanner.isKeyFile("AuthKey_ABC.p8"))
        XCTAssertFalse(ProjectScanner.isKeyFile("cacert.pem"))
        XCTAssertFalse(ProjectScanner.isKeyFile("package.json"))
        // Recherche bornée : au-delà de la limite, rien n'est signalé.
        XCTAssertTrue(ProjectScanner.isKeyFile("keypair.json"))
        XCTAssertFalse(ProjectScanner.isKeyFile("keypair-notes.json"))
        // Recherche tronquée : elle ne vaut pas « sans clé ».
        let truncated = ProjectScanner.keyFiles(in: f.home + "/Documents/sans-cle/target", maxEntries: 2)
        XCTAssertTrue(truncated.files.isEmpty)
        XCTAssertFalse(truncated.complete)
        XCTAssertFalse(ProjectScanner.keyFiles(in: f.home + "/Documents/sans-cle/target", maxDepth: 1).complete)
        XCTAssertTrue(ProjectScanner.keyFiles(in: f.home + "/Documents/sans-cle/target").complete)
        f.mkdir("Documents/sans-cle/target/verrou")
        chmod(f.home + "/Documents/sans-cle/target/verrou", 0)
        defer { chmod(f.home + "/Documents/sans-cle/target/verrou", 0o755) }
        XCTAssertFalse(ProjectScanner.keyFiles(in: f.home + "/Documents/sans-cle/target").complete, "dossier illisible")
        XCTAssertEqual(ProjectScanner.artifactCheck(f.home + "/Documents/sans-cle/target").keySearchIncomplete, true)

        // Empreintes de Cargo : « lib-solana-keypair.json » n'est pas une clé.
        f.write("Documents/rust/Cargo.toml")
        f.write("Documents/rust/target/CACHEDIR.TAG")
        f.write("Documents/rust/target/debug/deps/big.rlib", bytes: 2_000_000)
        f.write("Documents/rust/target/debug/.fingerprint/solana-keypair-1a2b/lib-solana-keypair.json")
        let rust = try XCTUnwrap(ProjectScanner.analyse(projectAt: f.home + "/Documents/rust", home: f.home)?.items.first { $0.title == "target" })
        XCTAssertNil(rust.protectedReason)
    }

    func testCorruptedKeptListIsBackedUpAndReported() throws {
        let f = try Fixture()
        let url = URL(fileURLWithPath: f.root + "/kept.json")
        XCTAssertNil(KeepStore.loadChecked(from: url).problem, "absent : pas de problème")

        let garbage = Data("{ pas du json".utf8)
        try garbage.write(to: url)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = KeepStore.loadChecked(from: url, now: date)
        XCTAssertFalse(first.backupFailed)
        XCTAssertTrue(first.entries.isEmpty)
        XCTAssertNotNil(first.problem)
        let backups = try FileManager.default.contentsOfDirectory(atPath: f.root).filter { $0.hasPrefix("kept-illisible-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: f.root + "/" + backups[0])), garbage)
        XCTAssertEqual(try Data(contentsOf: url), garbage, "l'original reste en place")

        // Deuxième lancement au même instant : la première copie n'est pas écrasée.
        _ = KeepStore.loadChecked(from: url, now: date)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.root).filter { $0.hasPrefix("kept-illisible-") }.count, 2)

        // Fichier vide : illisible aussi.
        try Data().write(to: url)
        XCTAssertNotNil(KeepStore.loadChecked(from: url).problem)

        // Fichier valide : lu normalement.
        KeepStore.save([KeptEntry(key: "/a", title: "A", date: date)], to: url)
        let ok = KeepStore.loadChecked(from: url)
        XCTAssertNil(ok.problem)
        XCTAssertEqual(ok.entries.map(\.key), ["/a"])
    }

    func testPathReplacedSinceScanIsRefused() throws {
        let f = try Fixture()
        f.write("Library/Caches/com.example.a/blob.bin", bytes: 1_000)
        f.write("Library/Caches/com.example.b/blob.bin", bytes: 1_000)
        func item(_ name: String) -> CleanupItem {
            CleanupItem(id: name, title: name, detail: "", path: f.home + "/Library/Caches/" + name, size: 1, safety: .safe,
                        category: .systemJunk, group: "", method: .trash, ruleID: "t").stampingIdentities()
        }
        let replaced = item("com.example.a")
        let changedContent = item("com.example.b")
        XCTAssertNotNil(replaced.identities?[replaced.path!])

        // a : remplacé par un autre dossier au même endroit (renommé de côté, pas supprimé, pour ne pas réutiliser l'inode).
        try FileManager.default.moveItem(atPath: replaced.path!, toPath: f.outside + "/ancien-a")
        f.write("Library/Caches/com.example.a/autre.bin", bytes: 1_000)
        // b : son contenu bouge (un cache vit), mais c'est le même dossier.
        f.write("Library/Caches/com.example.b/nouveau.bin", bytes: 5_000)

        let outcome = Cleaner.clean([replaced, changedContent], home: f.home, runningBundleIDs: [], trash: f.trasher)
        let failure = try XCTUnwrap(outcome.failures.first { $0.item.id == replaced.id })
        XCTAssertTrue(failure.reason.contains("a changé depuis l'analyse, relancez"), failure.reason)
        XCTAssertTrue(f.exists("Library/Caches/com.example.a/autre.bin"))
        XCTAssertEqual(outcome.succeeded.map(\.id), [changedContent.id])
        XCTAssertFalse(f.exists("Library/Caches/com.example.b"))

        // Analyse enregistrée avant ce champ : elle se relit, sans vérification d'identité.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(replaced)) as! [String: Any]
        old["identities"] = nil
        let decoded = try JSONDecoder().decode(CleanupItem.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(decoded.identities)
        XCTAssertNil(Cleaner.changedSinceScan(decoded))
    }
}

final class UninstallerSafetyTests: XCTestCase {
    private func makeApp(_ f: Fixture, _ relative: String, id: String, exec: String) {
        f.mkdir(relative + "/Contents/MacOS")
        f.write(relative + "/Contents/MacOS/" + exec, bytes: 4096)
        let plist: NSDictionary = ["CFBundleIdentifier": id, "CFBundleExecutable": exec, "CFBundleName": exec,
                                   "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0"]
        plist.write(toFile: f.home + "/" + relative + "/Contents/Info.plist", atomically: true)
    }

    func testDuplicateInstallKeepsSharedData() throws {
        let f = try Fixture()
        let id = "com.exemple.Double" + UUID().uuidString.prefix(8)
        makeApp(f, "Applications/Double.app", id: id, exec: "Double")
        makeApp(f, "Applications/Anciennes/Double.app", id: id, exec: "Double")
        f.write("Library/Application Support/Double/db.sqlite", bytes: 2048)
        f.write("Library/Caches/" + id + "/c", bytes: 2048)

        let apps = AppUninstaller.listApps(home: f.home).filter { $0.path.hasPrefix(f.home) }
        XCTAssertEqual(apps.count, 2)
        let app = try XCTUnwrap(apps.first { $0.path == f.home + "/Applications/Double.app" })
        XCTAssertEqual(AppUninstaller.otherCopies(of: app, home: f.home), [f.home + "/Applications/Anciennes/Double.app"])
        let leftovers = AppUninstaller.leftovers(for: app, installed: apps, home: f.home)
        XCTAssertEqual(leftovers.count, 2)
        XCTAssertTrue(leftovers.allSatisfy { !$0.isSelectable && ($0.protectedReason?.contains("autre copie") ?? false) })

        // Même avec des restes forgés sans protection, la désinstallation ne supprime que cette copie de l'app.
        let forged = leftovers.map { var l = $0; l.protectedReason = nil; return l }
        let outcome = AppUninstaller.uninstall(app, leftovers: forged, home: f.home, runningBundleIDs: [], trash: f.trasher)
        XCTAssertFalse(f.exists("Applications/Double.app"))
        XCTAssertTrue(f.exists("Applications/Anciennes/Double.app"))
        XCTAssertTrue(f.exists("Library/Application Support/Double/db.sqlite"))
        XCTAssertTrue(f.exists("Library/Caches/" + id + "/c"))
        XCTAssertEqual(outcome.failures.count, 2)

        // Dernière copie : ses restes redeviennent supprimables.
        let last = try XCTUnwrap(AppUninstaller.listApps(home: f.home).first { $0.path.hasPrefix(f.home) })
        XCTAssertTrue(AppUninstaller.leftovers(for: last, home: f.home).allSatisfy(\.isSelectable))
    }

    func testAppReplacedSinceListingIsRefused() throws {
        let f = try Fixture()
        makeApp(f, "Applications/Remplacee.app", id: "com.exemple.Remplacee", exec: "Remplacee")
        let app = try XCTUnwrap(AppUninstaller.listApps(home: f.home).first { $0.path.hasPrefix(f.home) })
        XCTAssertNotNil(app.identity)
        // Une autre app arrive au même chemin après la lecture de la liste.
        try FileManager.default.moveItem(atPath: app.path, toPath: f.outside + "/Remplacee.app")
        makeApp(f, "Applications/Remplacee.app", id: "com.exemple.Remplacee", exec: "Remplacee")
        let outcome = AppUninstaller.uninstall(app, leftovers: [], home: f.home, runningBundleIDs: [], trash: f.trasher,
                                               adminRemove: { _, _ in "ne doit pas être appelé" })
        XCTAssertTrue(f.exists("Applications/Remplacee.app"))
        XCTAssertTrue(outcome.failures.first?.reason.contains("a changé depuis l'analyse") ?? false, "\(outcome.failures.map(\.reason))")
    }
}

final class SafetyFollowUpTests: XCTestCase {
    func testWorktreeWithIgnoredKeyIsProtected() async throws {
        let f = try Fixture()
        let rel = "Documents/prog"
        f.write(rel + "/package.json")
        f.write(rel + "/tests/fixture.p12") // suivi par git : il reste dans le dépôt
        try "secrets/\n".write(toFile: f.home + "/" + rel + "/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init", "-q"], in: rel)
        f.git(["add", "."], in: rel)
        f.git(["commit", "-qm", "init"], in: rel)
        f.git(["worktree", "add", "-q", "-b", "claude/a", ".claude/worktrees/a"], in: rel)
        f.git(["worktree", "add", "-q", "-b", "claude/b", ".claude/worktrees/b"], in: rel)
        f.write(rel + "/.claude/worktrees/a/secrets/deploy-keypair.json")

        let result = await ProjectScanner.scan(roots: ["~/Documents"], home: f.home)
        let withKey = try XCTUnwrap(result.items.first { $0.id == "worktree|" + f.home + "/" + rel + "/.claude/worktrees/a" })
        XCTAssertTrue(withKey.protectedReason?.contains("secrets/deploy-keypair.json") ?? false, withKey.protectedReason ?? "nil")
        let trackedOnly = try XCTUnwrap(result.items.first { $0.id == "worktree|" + f.home + "/" + rel + "/.claude/worktrees/b" })
        XCTAssertNil(trackedOnly.protectedReason, "une clé suivie par git n'est pas perdue")

        // La clé apparaît après l'analyse : refus au moment de supprimer.
        f.write(rel + "/.claude/worktrees/b/secrets/release.keystore")
        var forged = withKey
        forged.protectedReason = nil
        let outcome = Cleaner.clean([forged, trackedOnly], home: f.home, runningBundleIDs: [], trash: f.trasher)
        XCTAssertEqual(outcome.failures.count, 2, "\(outcome.failures.map(\.reason))")
        XCTAssertTrue(f.exists(rel + "/.claude/worktrees/a/secrets/deploy-keypair.json"))
        XCTAssertTrue(f.exists(rel + "/.claude/worktrees/b/secrets/release.keystore"))
    }

    func testArtifactIsRecheckedAtCleanTime() throws {
        let f = try Fixture()
        f.write("Documents/prog/Cargo.toml")
        f.write("Documents/prog/target/CACHEDIR.TAG")
        f.write("Documents/prog/target/debug/deps/big.rlib", bytes: 2_000_000)
        let item = try XCTUnwrap(ProjectScanner.analyse(projectAt: f.home + "/Documents/prog", home: f.home)?.items.first { $0.title == "target" })
        XCTAssertNil(item.protectedReason)
        f.write("Documents/prog/target/deploy/prog-keypair.json")
        let outcome = Cleaner.clean([item.stampingIdentities()], home: f.home, runningBundleIDs: [], trash: f.trasher)
        XCTAssertTrue(outcome.failures.first?.reason.contains("prog-keypair.json") ?? false)
        XCTAssertTrue(f.exists("Documents/prog/target/deploy/prog-keypair.json"))
    }

    func testRewrittenFileIsNotAChange() throws {
        let f = try Fixture()
        f.write("Library/Preferences/com.exemple.app.plist")
        f.write("Library/Preferences/com.exemple.devenu-dossier.plist")
        func item(_ name: String) -> CleanupItem {
            CleanupItem(id: name, title: name, detail: "", path: f.home + "/Library/Preferences/" + name, size: 1, safety: .safe,
                        category: .orphans, group: "", method: .trash, ruleID: "t").stampingIdentities()
        }
        let plist = item("com.exemple.app.plist")
        let retyped = item("com.exemple.devenu-dossier.plist")
        // Réécriture d'un bloc (nouvel inode), comme cfprefsd à la fermeture de l'app.
        try Data("nouveau".utf8).write(to: URL(fileURLWithPath: plist.path!), options: .atomic)
        // Fichier remplacé par un dossier : changement de type.
        try FileManager.default.moveItem(atPath: retyped.path!, toPath: f.outside + "/ancien.plist")
        f.mkdir("Library/Preferences/com.exemple.devenu-dossier.plist")
        XCTAssertNil(Cleaner.changedSinceScan(plist))
        XCTAssertNotNil(Cleaner.changedSinceScan(retyped))
    }

    func testOtherInstallFilter() {
        let home = "/Users/x"
        let app = "/Applications/Discord.app"
        func other(_ p: String, readOnly: [String] = []) -> Bool {
            AppUninstaller.isOtherInstall(p, of: app, home: home, readOnlyVolumes: readOnly)
        }
        XCTAssertTrue(other("/Applications/Anciennes/Discord.app"))
        XCTAssertTrue(other("/Users/x/Applications/Discord.app"))
        XCTAssertTrue(other("/Users/x/Downloads/Discord.app"))
        XCTAssertTrue(other("/Volumes/SSD/Applications/Discord.app"))
        XCTAssertFalse(other(app))
        XCTAssertFalse(other("/Users/x/Library/Application Support/discord/app-1.0.9/Discord.app"))
        XCTAssertFalse(other("/Applications/Discord.app/Contents/Library/LoginItems/Discord.app"), "dans son propre bundle")
        XCTAssertFalse(other("/Applications/Amphetamine.app/Contents/Library/LoginItems/Helper.app"))
        XCTAssertFalse(other("/Users/x/Documents/Discord/build.noindex/Build/Products/Debug/Discord.app"))
        XCTAssertFalse(other("/Users/x/Library/Developer/Xcode/DerivedData/D-abc/Build/Products/Debug/Discord.app"))
        XCTAssertFalse(other("/Users/x/Documents/Discord/build/Discord.app"))
        XCTAssertFalse(other("/Volumes/Discord/Discord.app", readOnly: ["/Volumes/Discord"]), "image disque")
        XCTAssertFalse(other("/private/var/folders/ab/T/AppTranslocation/1234/d/Discord.app"))
        XCTAssertFalse(other("/Users/x/.Trash/Discord.app"))
    }

    func testAdminRetryDependsOnTheErrorNotTheText() throws {
        let f = try Fixture()
        let contents = f.home + "/Applications/Permission Manager.app/Contents"
        f.mkdir("Applications/Permission Manager.app/Contents/MacOS")
        let plist: NSDictionary = ["CFBundleIdentifier": "com.exemple.permission", "CFBundleExecutable": "PM", "CFBundlePackageType": "APPL"]
        plist.write(toFile: contents + "/Info.plist", atomically: true)
        let app = try XCTUnwrap(AppUninstaller.listApps(home: f.home).first { $0.path.hasPrefix(f.home) })

        final class Calls: @unchecked Sendable { var identities: [FileIdentity?] = [] }
        let calls = Calls()
        let admin: @Sendable (String, FileIdentity?) -> String? = { _, identity in calls.identities.append(identity); return "refusé" }

        // Erreur sans rapport avec les droits, mais « Permission » dans le nom de l'app : pas de mot de passe.
        let other: Cleaner.Trasher = { _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteVolumeReadOnlyError) }
        _ = AppUninstaller.uninstall(app, leftovers: [], home: f.home, runningBundleIDs: [], trash: other, adminRemove: admin, installed: [])
        XCTAssertTrue(calls.identities.isEmpty)

        // Vrai refus de droits : reprise administrateur, avec l'identité relevée à la lecture de la liste.
        let denied: Cleaner.Trasher = { _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) }
        let outcome = AppUninstaller.uninstall(app, leftovers: [], home: f.home, runningBundleIDs: [], trash: denied, adminRemove: admin, installed: [])
        XCTAssertEqual(calls.identities, [app.identity])
        XCTAssertEqual(outcome.failures.first?.reason, "refusé")
        XCTAssertTrue(f.exists("Applications/Permission Manager.app"))
    }
}

final class InstallersAndReferencesTests: XCTestCase {
    func testInstallerZipListing() {
        XCTAssertTrue(InstallerArchive.listsOnlyInstallers("Foo.app/\nFoo.app/Contents/Info.plist\n__MACOSX/._Foo.app\n"))
        XCTAssertTrue(InstallerArchive.listsOnlyInstallers("Setup.pkg\n"))
        XCTAssertTrue(InstallerArchive.listsOnlyInstallers("Outil.dmg\n.DS_Store\n"))
        XCTAssertFalse(InstallerArchive.listsOnlyInstallers("Foo.app/Contents/Info.plist\nLisez-moi.pdf\n"), "douteux")
        XCTAssertFalse(InstallerArchive.listsOnlyInstallers("Projet/Foo.app/Contents/Info.plist\n"), "pas au premier niveau")
        XCTAssertFalse(InstallerArchive.listsOnlyInstallers("photo.jpg\n"))
        XCTAssertFalse(InstallerArchive.listsOnlyInstallers(""))
    }

    func testOldInstallersOnDesktopAndZips() throws {
        let f = try Fixture()
        let old = Date(timeIntervalSinceNow: -30 * 86_400)
        func random(_ relative: String, bytes: Int = 1_200_000) {
            let path = f.home + "/" + relative
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            var data = Data(count: bytes)
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, bytes) }
            FileManager.default.createFile(atPath: path, contents: data)
        }
        func zip(_ name: String, _ entries: [String]) {
            _ = Shell.run("/usr/bin/zip", ["-q", "-r", "-0", f.home + "/Downloads/" + name] + entries, currentDirectory: f.home + "/src")
        }
        random("Desktop/vieux.dmg")
        random("Desktop/Paquet.mpkg")
        random("Downloads/recent.pkg")
        random("src/Foo.app/Contents/MacOS/Foo")
        random("src/photos/vacances.jpg")
        zip("Foo.zip", ["Foo.app"])
        zip("photos.zip", ["photos"])
        random("Downloads/abime.zip")
        for p in ["Desktop/vieux.dmg", "Desktop/Paquet.mpkg", "Downloads/Foo.zip", "Downloads/photos.zip", "Downloads/abime.zip"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: f.home + "/" + p)
        }
        let rule = try XCTUnwrap(RuleCatalog.systemRules().first { $0.id == "old-installers" })
        let items = RuleScanner.scan(rule: rule, home: f.home)
        XCTAssertEqual(Set(items.compactMap(\.path)), [f.home + "/Desktop/vieux.dmg", f.home + "/Desktop/Paquet.mpkg", f.home + "/Downloads/Foo.zip"])
        XCTAssertTrue(items.allSatisfy { $0.safety == .review && !$0.isPreselected && $0.protectedReason == nil })
    }

    func testReferencesShowFileAndLineOnly() throws {
        let f = try Fixture()
        try """
        # alias cursor=/Applications/Cursor.app
        export OPENAI_API_KEY=sk-secret
        alias c="cursor ."
        source ~/.cursorrules
        export PATH="/opt/homebrew/opt/postgresql@16/bin:$PATH"
        alias gh=hub
        """.write(toFile: f.home + "/.zshrc", atomically: true, encoding: .utf8)
        f.mkdir(".claude")
        try #"{"mcpServers": {"x": {"command": "/Applications/Cursor.app/Contents/MacOS/Cursor", "env": {"KEY": "sk-1"}}}}"#
            .write(toFile: f.home + "/.claude.json", atomically: true, encoding: .utf8)

        let app = InstalledApp(path: "/Applications/Cursor.app", name: "Cursor", bundleID: "com.todesktop.cursor", version: nil,
                               executable: "Cursor", teamID: nil, embeddedBundleIDs: [], isAppStore: false, size: nil, lastUsed: nil)
        let refs = ReferenceFinder.find(ReferenceFinder.terms(for: app), in: ReferenceFinder.configFiles(home: f.home))
        XCTAssertEqual(refs.map { "\(($0.path as NSString).lastPathComponent):\($0.line)" }, [".zshrc:3", ".claude.json:1"])
        XCTAssertEqual(refs.last?.term, "/Applications/Cursor.app")
        XCTAssertFalse(refs.contains { $0.term.contains("sk-") }, "jamais le contenu de la ligne")

        let brew = ReferenceFinder.find(ReferenceFinder.terms(forPackage: "postgresql@16", isCask: false), in: ReferenceFinder.configFiles(home: f.home))
        XCTAssertEqual(brew.map(\.line), [5])
        // Nom trop court : seul le chemin Homebrew compte, « gh » en mot entier n'est pas cherché.
        XCTAssertTrue(ReferenceFinder.find(ReferenceFinder.terms(forPackage: "gh", isCask: false), in: ReferenceFinder.configFiles(home: f.home)).isEmpty)
        XCTAssertTrue(ReferenceFinder.find(ReferenceFinder.terms(forPackage: "absent", isCask: true), in: ReferenceFinder.configFiles(home: f.home)).isEmpty)
    }
}

final class LastFixesTests: XCTestCase {
    func testWorktreeWithUnsavedEnvIsProtected() async throws {
        let f = try Fixture()
        let rel = "Documents/site"
        f.write(rel + "/package.json")
        try ".env\n.env.*\n".write(toFile: f.home + "/" + rel + "/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init", "-q"], in: rel)
        f.git(["add", "."], in: rel)
        f.git(["commit", "-qm", "init"], in: rel)
        try "API=principal\n".write(toFile: f.home + "/" + rel + "/.env", atomically: true, encoding: .utf8)
        f.git(["worktree", "add", "-q", "-b", "claude/diff", ".claude/worktrees/diff"], in: rel)
        f.git(["worktree", "add", "-q", "-b", "claude/copie", ".claude/worktrees/copie"], in: rel)
        // Différent du dépôt principal : perdu si le worktree part.
        try "API=autre\n".write(toFile: f.home + "/" + rel + "/.claude/worktrees/diff/.env", atomically: true, encoding: .utf8)
        // Simple copie identique : rien à perdre.
        try "API=principal\n".write(toFile: f.home + "/" + rel + "/.claude/worktrees/copie/.env", atomically: true, encoding: .utf8)

        let result = await ProjectScanner.scan(roots: ["~/Documents"], home: f.home)
        let diff = try XCTUnwrap(result.items.first { $0.id == "worktree|" + f.home + "/" + rel + "/.claude/worktrees/diff" })
        XCTAssertTrue(diff.protectedReason?.contains(".env") ?? false, diff.protectedReason ?? "nil")
        XCTAssertFalse(diff.protectedReason?.contains("API") ?? true, "jamais le contenu")
        let copie = try XCTUnwrap(result.items.first { $0.id == "worktree|" + f.home + "/" + rel + "/.claude/worktrees/copie" })
        XCTAssertNil(copie.protectedReason)

        // Un .env.local apparaît après l'analyse : refus juste avant la suppression.
        try "X=1\n".write(toFile: f.home + "/" + rel + "/.claude/worktrees/copie/.env.local", atomically: true, encoding: .utf8)
        var forged = diff
        forged.protectedReason = nil
        let outcome = Cleaner.clean([forged, copie], home: f.home, runningBundleIDs: [], trash: f.trasher)
        XCTAssertEqual(outcome.failures.count, 2, "\(outcome.failures.map(\.reason))")
        XCTAssertTrue(f.exists(rel + "/.claude/worktrees/diff/.env"))
        XCTAssertTrue(f.exists(rel + "/.claude/worktrees/copie/.env.local"))
    }

    func testCommandNamesAreCaseSensitive() throws {
        let f = try Fixture()
        try "alias x=CURSOR\nalias y=Cursor\n".write(toFile: f.home + "/.zshrc", atomically: true, encoding: .utf8)
        let app = InstalledApp(path: "/Applications/Cursor.app", name: "Cursor", bundleID: "com.todesktop.cursor", version: nil,
                               executable: "Cursor", teamID: nil, embeddedBundleIDs: [], isAppStore: false, size: nil, lastUsed: nil)
        let refs = ReferenceFinder.find(ReferenceFinder.terms(for: app), in: [f.home + "/.zshrc"])
        XCTAssertEqual(refs.map(\.line), [2])
    }

    func testAdminScriptCompilesAndTimeoutIsReported() throws {
        let f = try Fixture()
        let r = Shell.run("/usr/bin/osacompile", ["-o", f.root + "/admin.scpt"] + Cleaner.adminScript.flatMap { ["-e", $0] })
        XCTAssertEqual(r.status, 0, r.stderr)
        let slow = Shell.run("/bin/sleep", ["5"], timeout: 0.3)
        XCTAssertTrue(slow.timedOut)
        XCTAssertFalse(Shell.run("/usr/bin/true", []).timedOut)
    }
}

final class LocalAlbumsTests: XCTestCase {
    private func tracks(_ f: Fixture) -> [LibraryTrack] {
        f.write("Music/Music/Media.localized/Music/Artiste A/Gros/01.m4a", bytes: 3_000)
        f.write("Music/Music/Media.localized/Music/Artiste A/Gros/02.m4a", bytes: 3_000)
        f.write("Music/Music/Media.localized/Music/Artiste B/Petit/01.m4a", bytes: 1_000)
        let base = f.home + "/Music/Music/Media.localized/Music/"
        return [
            LibraryTrack(persistentID: "00000000000000A1", artist: "Artiste A", album: "Gros", path: base + "Artiste A/Gros/01.m4a"),
            LibraryTrack(persistentID: "00000000000000A2", artist: "Artiste A", album: "Gros", path: base + "Artiste A/Gros/02.m4a"),
            LibraryTrack(persistentID: "00000000000000B1", artist: "Artiste B", album: "Petit", path: base + "Artiste B/Petit/01.m4a"),
            // Dans le nuage, sur un disque externe ou disparu : pas sur ce Mac.
            LibraryTrack(persistentID: "00000000000000C1", artist: "Artiste C", album: "Nuage", path: nil),
            LibraryTrack(persistentID: "00000000000000D1", artist: "Artiste D", album: "SSD", path: "/Volumes/SSD/Music/x.m4a"),
            LibraryTrack(persistentID: "00000000000000E1", artist: "Artiste E", album: "Parti", path: base + "absent.m4a"),
        ]
    }

    func testAlbumsOnThisMacSortedBySize() throws {
        let f = try Fixture()
        let albums = LocalAlbums.albums(from: tracks(f), home: f.home)
        XCTAssertEqual(albums.map(\.title), ["Gros", "Petit"])
        XCTAssertEqual(albums.first?.tracks.count, 2)
        XCTAssertEqual(albums.first?.size, 6_000)
        XCTAssertEqual(albums.first?.artist, "Artiste A")
        XCTAssertTrue(albums.allSatisfy { !$0.item.isPreselected && $0.item.isSelectable && $0.item.identities?.count == $0.tracks.count })
    }

    func testRemovesFromMusicThenTrashes() throws {
        let f = try Fixture()
        let albums = LocalAlbums.albums(from: tracks(f), home: f.home)
        final class Calls: @unchecked Sendable { var ids: [[String]] = [] }
        let calls = Calls()
        let outcome = LocalAlbums.remove([albums[0]], home: f.home,
                                         removeFromLibrary: { calls.ids.append($0); return nil }, trash: f.trasher)
        XCTAssertEqual(calls.ids, [["00000000000000A1", "00000000000000A2"]])
        XCTAssertTrue(outcome.failures.isEmpty, "\(outcome.failures.map(\.reason))")
        XCTAssertFalse(f.exists("Music/Music/Media.localized/Music/Artiste A/Gros/01.m4a"))
        XCTAssertEqual(outcome.entries.filter(\.succeeded).count, 2)
        XCTAssertTrue(outcome.entries.allSatisfy { $0.message?.contains("pas l'album dans Musique") ?? false })
    }

    func testFilesUntouchedWhenMusicRefusesOrFileChanged() throws {
        let f = try Fixture()
        let albums = LocalAlbums.albums(from: tracks(f), home: f.home)
        // Musique refuse : les fichiers restent.
        let refused = LocalAlbums.remove([albums[1]], home: f.home, removeFromLibrary: { _ in "refus" }, trash: f.trasher)
        XCTAssertTrue(refused.failures.first?.reason.contains("fichiers laissés en place") ?? false)
        XCTAssertTrue(f.exists("Music/Music/Media.localized/Music/Artiste B/Petit/01.m4a"))

        // Fichier remplacé depuis la lecture (renommé de côté puis recréé en dossier) : Musique n'est même pas sollicitée.
        try FileManager.default.moveItem(atPath: f.home + "/Music/Music/Media.localized/Music/Artiste A/Gros/02.m4a", toPath: f.outside + "/02.m4a")
        f.mkdir("Music/Music/Media.localized/Music/Artiste A/Gros/02.m4a")
        final class Flag: @unchecked Sendable { var called = false }
        let flag = Flag()
        let changed = LocalAlbums.remove([albums[0]], home: f.home, removeFromLibrary: { _ in flag.called = true; return nil }, trash: f.trasher)
        XCTAssertFalse(flag.called)
        XCTAssertTrue(changed.failures.first?.reason.contains("a changé depuis l'analyse") ?? false)
        XCTAssertTrue(f.exists("Music/Music/Media.localized/Music/Artiste A/Gros/01.m4a"))
    }

    func testSharedCloudAndIgnoredAlbums() throws {
        let f = try Fixture()
        f.write("Music/Music/Media.localized/Music/X/Partage/01.m4a", bytes: 2_000)
        f.write("Music/Music/Media.localized/Music/Y/Nuage/01.m4a", bytes: 2_000)
        f.write("Music/Music/Media.localized/Music/Z/Ignore/01.m4a", bytes: 2_000)
        let base = f.home + "/Music/Music/Media.localized/Music/"
        let tracks = [
            LibraryTrack(persistentID: "01", artist: "X", album: "Partage", path: base + "X/Partage/01.m4a"),
            // Même fichier cité par une compilation.
            LibraryTrack(persistentID: "02", artist: "Divers", album: "Compilation", path: base + "X/Partage/01.m4a"),
            LibraryTrack(persistentID: "03", artist: "Y", album: "Nuage", path: base + "Y/Nuage/01.m4a", isCloudOrProtected: true),
            LibraryTrack(persistentID: "04", artist: "Z", album: "Ignore", path: base + "Z/Ignore/01.m4a"),
        ]
        let albums = LocalAlbums.albums(from: tracks, home: f.home, ignored: [base + "Z"])
        XCTAssertEqual(Set(albums.map(\.title)), ["Partage", "Compilation", "Nuage"])
        XCTAssertTrue(albums.allSatisfy { !$0.item.isSelectable })
        XCTAssertTrue(albums.first { $0.title == "Nuage" }?.item.protectedReason?.contains("Supprimer le téléchargement") ?? false)
        XCTAssertTrue(albums.first { $0.title == "Partage" }?.item.protectedReason?.contains("autre morceau") ?? false)
    }

    func testReplacedTrackFileIsRefused() throws {
        let f = try Fixture()
        f.write("Music/Music/Media.localized/Music/A/B/01.m4a", bytes: 2_000)
        let path = f.home + "/Music/Music/Media.localized/Music/A/B/01.m4a"
        let album = try XCTUnwrap(LocalAlbums.albums(from: [LibraryTrack(persistentID: "01", artist: "A", album: "B", path: path)],
                                                    home: f.home, ignored: []).first)
        // Autre fichier ordinaire au même chemin (l'original est gardé de côté pour ne pas réutiliser l'inode).
        try FileManager.default.moveItem(atPath: path, toPath: f.outside + "/01.m4a")
        f.write("Music/Music/Media.localized/Music/A/B/01.m4a", bytes: 2_000)
        final class Flag: @unchecked Sendable { var called = false }
        let flag = Flag()
        let outcome = LocalAlbums.remove([album], home: f.home, removeFromLibrary: { _ in flag.called = true; return nil }, trash: f.trasher)
        XCTAssertFalse(flag.called)
        XCTAssertTrue(outcome.failures.first?.reason.contains("a changé") ?? false)
    }

    func testRemovalResultParsing() {
        func out(_ status: Int32, _ stdout: String, _ stderr: String = "", timedOut: Bool = false) -> Shell.Output {
            Shell.Output(status: status, stdout: stdout, stderr: stderr, timedOut: timedOut)
        }
        XCTAssertNil(LocalAlbums.removalProblem(out(0, "3\n"), expected: 3))
        XCTAssertTrue(LocalAlbums.removalProblem(out(0, "2\n"), expected: 3)?.contains("partiel") ?? false)
        XCTAssertTrue(LocalAlbums.removalProblem(out(1, "", "execution error: introuvable (9001)"), expected: 3)?.contains("rien n'a été retiré") ?? false)
        // Format réel d'osascript : position dans le script, puis le message et le numéro.
        XCTAssertTrue(LocalAlbums.removalProblem(out(1, "", "48:57: execution error: 2 (9002)\n"), expected: 3)?.contains("2 morceau(x) sur 3") ?? false)
        XCTAssertTrue(LocalAlbums.removalProblem(out(15, "", timedOut: true), expected: 3)?.contains("à temps") ?? false)
    }

    @MainActor
    func testOutsideMediaFolderUnknownAlbumsIgnoredAndToast() throws {
        let f = try Fixture()
        let media = f.home + "/Music/Music/Media.localized/Music/"
        f.write("Documents/Sons/a.m4a", bytes: 1_000)
        f.write("Music/Music/Media.localized/Music/Inconnu/Un/01.m4a", bytes: 1_000)
        f.write("Music/Music/Media.localized/Music/Inconnu/Deux/01.m4a", bytes: 1_000)
        let albums = LocalAlbums.albums(from: [
            LibraryTrack(persistentID: "01", artist: "A", album: "Hors", path: f.home + "/Documents/Sons/a.m4a"),
            LibraryTrack(persistentID: "02", artist: "", album: "", path: media + "Inconnu/Un/01.m4a"),
            LibraryTrack(persistentID: "03", artist: "", album: "", path: media + "Inconnu/Deux/01.m4a"),
        ], home: f.home, ignored: [])
        XCTAssertEqual(albums.count, 3, "deux morceaux sans album dans deux dossiers ne sont pas fondus")
        let outside = try XCTUnwrap(albums.first { $0.title == "Hors" })
        XCTAssertTrue(outside.item.protectedReason?.contains("hors du dossier Musique") ?? false)
        XCTAssertTrue(albums.filter { $0.title != "Hors" }.allSatisfy(\.item.isSelectable))

        // Dossier ignoré après la lecture : refusé, Musique n'est pas sollicitée.
        let unknown = try XCTUnwrap(albums.first { $0.title.contains("Un") })
        final class Flag: @unchecked Sendable { var called = false }
        let flag = Flag()
        let ignoredOutcome = LocalAlbums.remove([unknown], home: f.home, ignored: [media + "Inconnu/Un"],
                                                removeFromLibrary: { _ in flag.called = true; return nil }, trash: f.trasher)
        XCTAssertFalse(flag.called)
        XCTAssertEqual(ignoredOutcome.failures.count, 1)

        // Retrait partiel : Musique a changé, la pastille ne dit pas « Rien n'a bougé ».
        let partial = LocalAlbums.remove([unknown], home: f.home, ignored: [],
                                         removeFromLibrary: { _ in "Retrait partiel : 1 morceau(x) sur 2 retiré(s) de Musique." }, trash: f.trasher)
        XCTAssertEqual(partial.removedFromMusic, 1)
        XCTAssertTrue(partial.entries.first?.message?.hasPrefix("Retiré de Musique en partie") ?? false)
        XCTAssertEqual(AppModel.cleanToast(for: partial).title, "Retiré de Musique")

        // Corbeille en échec après le retrait : l'Historique le dit aussi.
        let failing: Cleaner.Trasher = { _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError) }
        let trashFailed = LocalAlbums.remove([unknown], home: f.home, ignored: [], removeFromLibrary: { _ in nil }, trash: failing)
        XCTAssertTrue(trashFailed.entries.allSatisfy { $0.message?.hasPrefix("Retiré de Musique") ?? false })
        XCTAssertEqual(AppModel.cleanToast(for: trashFailed).title, "Retiré de Musique")
    }

    func testRemoveScriptCompiles() throws {
        let f = try Fixture()
        let r = Shell.run("/usr/bin/osacompile", ["-o", f.root + "/musique.scpt"] + LocalAlbums.removeScript.flatMap { ["-e", $0] }, timeout: 60)
        XCTAssertEqual(r.status, 0, r.stderr)
    }
}
