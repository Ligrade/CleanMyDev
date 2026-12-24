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

/// Date le dossier et tout ce qu'il contient d'il y a `days` jours.
func setAge(_ path: String, days: Double) throws {
    let date = Date(timeIntervalSinceNow: -days * 86_400)
    for child in FileManager.default.enumerator(atPath: path)?.compactMap({ $0 as? String }) ?? [] {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path + "/" + child)
    }
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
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
        XCTAssertEqual(Volumes.appPaths(onVolume: ssd), [ssd + "/Jeux/Mon Jeu.app"])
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
        f.write("Library/Caches/ms-playwright/webkit-1/blob.bin", bytes: 2_000_000)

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
        // Playwright : chaque navigateur, sans risque, et pas de ligne globale qui les masquerait.
        XCTAssertEqual(rules.first { $0.path == f.home + "/Library/Caches/ms-playwright/webkit-1" }?.safety, .safe)
        XCTAssertFalse(rules.contains { $0.path == f.home + "/Library/Caches/ms-playwright" })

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

    func testTrashIsMentionedOnlyWhenUsed() {
        let app = InstalledApp(path: "/Applications/Foo.app", name: "Foo", bundleID: "com.exemple.Foo", version: nil,
                               executable: "Foo", teamID: nil, embeddedBundleIDs: [], isAppStore: false, size: 1000, lastUsed: nil)
        var permanent = item("system", "/Library/Frameworks/X.framework")
        permanent.method = .adminDelete
        XCTAssertFalse(CartPlanner.plan(items: [permanent], jobs: []).usesTrash)
        XCTAssertTrue(CartPlanner.plan(items: [permanent, item("npm", "/Users/x/.npm/_cacache")], jobs: []).usesTrash)
        // Une désinstallation est définitive : elle ne fait pas mentionner la Corbeille.
        XCTAssertFalse(CartPlanner.plan(items: [permanent], jobs: [UninstallJob(app: app, leftovers: [], removeApp: true)]).usesTrash)
        XCTAssertFalse(CartPlanner.plan(items: [], jobs: [UninstallJob(app: app, leftovers: [], removeApp: true)]).usesTrash)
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
        // Dossier ignoré ou disque exclu depuis l'analyse : rien n'en revient.
        XCTAssertEqual(ScanStore.stillPresent(decoded.items, outside: [dir.path]).map(\.id), ["sim"])
        // Un élément sans chemin nettoyé après une analyse interrompue quitte l'analyse enregistrée, dont la date ne change pas.
        let after = ScanStore.removing(["sim"], from: snapshot)
        XCTAssertEqual(after.items.map(\.id), items.dropLast().map(\.id))
        XCTAssertEqual(after.date, snapshot.date)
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
        try setAge(f.home + "/" + rel, days: daysAgo)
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

    func testDetachedWorktreeWithUnreferencedCommitIsProtected() throws {
        let f = try Fixture()
        f.write("Documents/depot/a.txt")
        f.git(["init", "-q"], in: "Documents/depot")
        f.git(["add", "."], in: "Documents/depot")
        f.git(["commit", "-qm", "init"], in: "Documents/depot")
        f.git(["worktree", "add", "-q", "--detach", "../wt"], in: "Documents/depot")
        let wt = f.home + "/Documents/wt"
        XCTAssertFalse(GitInspector.hasOrphanHead(wt), "détaché sur un commit d'une branche")

        f.write("Documents/wt/b.txt")
        f.git(["add", "."], in: "Documents/wt")
        f.git(["commit", "-qm", "travail"], in: "Documents/wt")
        XCTAssertTrue(GitInspector.hasOrphanHead(wt))

        let item = CleanupItem(id: "worktree|" + wt, title: "wt", detail: "", path: wt, size: 0, safety: .review,
                               category: .projects, group: "depot",
                               method: .gitWorktreeRemove(repository: f.home + "/Documents/depot"),
                               ruleID: "git-worktree", lastModified: nil, protectedReason: nil, regenerable: false)
        let outcome = Cleaner.clean([item], home: f.home, runningBundleIDs: [])
        XCTAssertEqual(outcome.failures.first?.reason, "Protégé : " + GitInspector.orphanHeadReason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: wt))

        f.git(["branch", "sauve"], in: "Documents/wt")
        XCTAssertFalse(GitInspector.hasOrphanHead(wt), "une branche garde les commits")
    }

    func testBranchHeaderWithDeletedUpstreamIsNotTreatedAsPushed() {
        let gone = GitInspector.parseBranchHeader("main...origin/main [gone]")
        XCTAssertEqual(gone.branch, "main")
        XCTAssertFalse(gone.hasUpstream, "branche distante supprimée : à recompter")
        XCTAssertNil(gone.ahead, "ne doit pas valoir 0")
        let synced = GitInspector.parseBranchHeader("main...origin/main")
        XCTAssertTrue(synced.hasUpstream)
        XCTAssertEqual(synced.ahead, 0)
        XCTAssertEqual(GitInspector.parseBranchHeader("main...origin/main [ahead 2, behind 1]").ahead, 2)
        XCTAssertEqual(GitInspector.parseBranchHeader("No commits yet on main").branch, "main")
    }

    func testCorruptedHistoryIsBackedUpBeforeBeingOverwritten() throws {
        let f = try Fixture()
        let url = URL(fileURLWithPath: f.root + "/history.json")
        XCTAssertTrue(HistoryStore.load(from: url).isEmpty, "absent : liste vide, aucune copie")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: f.root).filter { $0.hasPrefix("history-illisible-") }.isEmpty)

        let garbage = Data("{ pas du json".utf8)
        try garbage.write(to: url)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(HistoryStore.load(from: url, now: date).isEmpty)
        _ = HistoryStore.load(from: url, now: date)
        let backups = try FileManager.default.contentsOfDirectory(atPath: f.root).filter { $0.hasPrefix("history-illisible-") }
        XCTAssertEqual(backups.count, 2, "la première copie n'est pas écrasée")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: f.root + "/" + backups[0])), garbage)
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

    @MainActor func testAdminRetryDependsOnTheErrorNotTheText() throws {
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
        XCTAssertEqual(outcome.entries.map(\.method), ["Suppression définitive"], "échec : la Corbeille n'était pas prévue")

        // Mot de passe accepté : l'Historique et la pastille annoncent une suppression définitive, pas la Corbeille.
        var sized = app
        sized.size = 5_000_000
        let removed = AppUninstaller.uninstall(sized, leftovers: [], home: f.home, runningBundleIDs: [], trash: denied,
                                               adminRemove: { path, _ in try? FileManager.default.removeItem(atPath: path); return nil }, installed: [])
        XCTAssertEqual(removed.succeeded.count, 1)
        XCTAssertEqual(removed.entries.map(\.method), ["Suppression définitive"])
        XCTAssertTrue(AppModel.cleanToast(for: removed).title.hasSuffix(" libérés"))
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
        // Un programme qui ignore la demande d'arrêt est arrêté de force.
        let start = Date()
        let stubborn = Shell.run("/bin/sh", ["-c", "trap '' TERM; sleep 12; sleep 12"], timeout: 1)
        XCTAssertTrue(stubborn.timedOut)
        XCTAssertFalse(stubborn.succeeded)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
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

final class ScanReportJSONTests: XCTestCase {
    func testStableSchemaWithoutFileContents() throws {
        let f = try Fixture()
        f.write("Documents/config.env", bytes: 0)
        try "SECRET=marqueur-confidentiel-42".write(toFile: f.home + "/Documents/config.env", atomically: true, encoding: .utf8)
        f.write("Library/Caches/outil/a", bytes: 4_000)
        let items = [
            CleanupItem(id: "large|config", title: "config.env", detail: "~/Documents", path: f.home + "/Documents/config.env",
                        size: 10, safety: .dangerous, category: .largeFiles, group: "Fichiers personnels", method: .trash,
                        ruleID: "large-file", protectedReason: "Zone protégée"),
            CleanupItem(id: "cache|b", title: "outil", detail: "Cache", path: f.home + "/Library/Caches/outil",
                        size: 4_096, safety: .safe, category: .systemJunk, group: "Caches", method: .trash, ruleID: "cache"),
            CleanupItem(id: "sim|1", title: "Simulateur", detail: "iOS", path: nil, size: 4_096, safety: .review,
                        category: .xcode, group: "Simulateurs",
                        method: .command(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "X"]), ruleID: "sim"),
        ]
        let report = ScanReportJSON.make(items: items, appVersion: "9.9", generatedAt: Date(timeIntervalSince1970: 0),
                                         fullDiskAccess: false, home: f.home)
        let data = try ScanReportJSON.encode(report)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("marqueur-confidentiel"), "jamais le contenu d'un fichier")
        XCTAssertFalse(text.contains(f.home), "chemins du dossier personnel en « ~ »")
        XCTAssertEqual(try ScanReportJSON.encode(report), data, "même entrée, mêmes octets")

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, 2)
        XCTAssertEqual(json["readOnly"] as? Bool, true)
        XCTAssertEqual(json["generatedAt"] as? String, "1970-01-01T00:00:00Z")
        let categories = try XCTUnwrap(json["categories"] as? [[String: Any]])
        XCTAssertEqual(categories.map { $0["id"] as? String }, CleanupCategory.allCases.map(\.rawValue))
        let totals = try XCTUnwrap(json["totals"] as? [String: Any])
        XCTAssertEqual(totals["reclaimableBytes"] as? Int, 8_192, "gros fichiers exclus du récupérable")
        XCTAssertEqual(totals["safeBytes"] as? Int, 4_096)

        let all = categories.flatMap { ($0["items"] as? [[String: Any]]) ?? [] }
        let large = try XCTUnwrap(all.first { $0["id"] as? String == "large|config" })
        XCTAssertEqual(large["path"] as? String, "~/Documents/config.env")
        XCTAssertEqual(large["risk"] as? String, "dangerous")
        XCTAssertEqual(large["protectionReason"] as? String, "Zone protégée")
        XCTAssertEqual(large["selectable"] as? Bool, false)
        let sim = try XCTUnwrap(all.first { $0["id"] as? String == "sim|1" })
        XCTAssertTrue(sim["path"] is NSNull, "champ vide écrit null")
        XCTAssertTrue(sim["protectionReason"] is NSNull)
        XCTAssertEqual(sim["method"] as? String, "command")
        XCTAssertEqual(sim["restorable"] as? Bool, false)
        // Relu tel quel par le même schéma.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(ScanReportJSON.Report.self, from: data), report)
    }

    func testPathsInsideIdsAreAbbreviated() throws {
        let f = try Fixture()
        let items = [
            CleanupItem(id: "explorer|" + f.home + "/Projets/vieux", title: "vieux", detail: f.home + "/Projets",
                        path: f.home + "/Projets/vieux", size: 10, safety: .review, category: .largeFiles, group: "Explorateur",
                        method: .trash, ruleID: "explorer"),
            CleanupItem(id: "artifact|" + f.home + "|node_modules", title: "node_modules", detail: "", path: f.home + "-voisin/x",
                        size: 10, safety: .safe, category: .projects, group: "Artefacts", method: .trash, ruleID: "artifact-node"),
        ]
        let report = ScanReportJSON.make(items: items, appVersion: "9.9", generatedAt: Date(timeIntervalSince1970: 0),
                                         fullDiskAccess: true, home: f.home)
        let ids = report.categories.flatMap(\.items).map(\.id).sorted()
        XCTAssertEqual(ids, ["artifact|~|node_modules", "explorer|~/Projets/vieux"])
        let text = String(decoding: try ScanReportJSON.encode(report), as: UTF8.self)
        XCTAssertFalse(text.contains(f.home + "/"), "aucun chemin du dossier personnel en clair, identifiants compris")
        XCTAssertTrue(text.contains(f.home + "-voisin"), "un dossier voisin au nom proche n'est pas abrégé")

        // Titre, groupe, libellé de commande ; chemin après un guillemet, « : » ou une espace insécable ; nom encodé par tiret.
        let h = "/Users/ana"
        XCTAssertEqual(ScanReportJSON.abbreviateHome(in: "\"" + h + "/a\" :" + h + "/b\u{00A0}" + h + "/c", home: h), "\"~/a\" :~/b\u{00A0}~/c")
        XCTAssertEqual(ScanReportJSON.abbreviateHome(in: "~/.claude/projects/-Users-ana-Projets-app", home: h), "~/.claude/projects/~-Projets-app")
        XCTAssertEqual(ScanReportJSON.abbreviateHome(in: "/Users/anabelle/x et -Users-anabelle", home: h), "/Users/anabelle/x et -Users-anabelle")
        let git = CleanupItem(id: "worktree-prune|" + f.home + "/Depot", title: "Worktrees de " + f.home + "/Depot", detail: "",
                              path: nil, size: 0, safety: .safe, category: .projects, group: f.home + "/Depot",
                              method: .command(executable: GitInspector.gitPath,
                                               arguments: GitInspector.safeOptions + ["-C", f.home + "/Depot", "worktree", "prune"]),
                              ruleID: "git-worktree-prune")
        XCTAssertEqual(git.method.label, "git worktree prune", "libellé fixe, sans chemin ni option")
        let gitText = String(decoding: try ScanReportJSON.encode(ScanReportJSON.make(items: [git], appVersion: "9.9",
            generatedAt: Date(timeIntervalSince1970: 0), fullDiskAccess: true, home: f.home)), as: UTF8.self)
        XCTAssertFalse(gitText.contains(f.home), "ni dans le titre, ni dans le groupe, ni dans le libellé")
    }
}

final class DiskExplorerTests: XCTestCase {
    func testSizesSortedLinksNotFollowedHardLinksOnce() throws {
        let f = try Fixture()
        f.write("Gros/a.bin", bytes: 400_000)
        f.write("Petit/a.bin", bytes: 8_000)
        f.write("seul.bin", bytes: 40_000)
        f.write("Gros/hl.bin", bytes: 20_000)
        try FileManager.default.linkItem(atPath: f.home + "/Gros/hl.bin", toPath: f.home + "/Petit/hl.bin")
        f.write("Enorme/x.bin", bytes: 2_000_000, in: f.outside)
        try FileManager.default.createSymbolicLink(atPath: f.home + "/Lien", withDestinationPath: f.outside + "/Enorme")

        let listing = DiskExplorer.list(f.home)
        XCTAssertFalse(listing.cancelled)
        XCTAssertEqual(listing.nodes.map(\.name), ["Gros", "seul.bin", "Petit", "Lien"])
        let link = try XCTUnwrap(listing.nodes.first { $0.name == "Lien" })
        XCTAssertTrue(link.isSymlink)
        XCTAssertFalse(link.canOpen, "un lien ne s'ouvre pas : il n'est jamais suivi")
        XCTAssertLessThan(link.size, 100_000)
        let gros = try XCTUnwrap(listing.nodes.first { $0.name == "Gros" })
        let petit = try XCTUnwrap(listing.nodes.first { $0.name == "Petit" })
        // Le lien physique est compté une fois, dans le premier dossier parcouru.
        XCTAssertGreaterThanOrEqual(gros.size + petit.size, 428_000)
        XCTAssertLessThan(gros.size + petit.size, 445_000, "le lien physique n'est compté qu'une fois")
        XCTAssertEqual(listing.total, listing.nodes.reduce(0) { $0 + $1.size })
        XCTAssertEqual(gros.identity, FileIdentity.of(f.home + "/Gros"))
        XCTAssertEqual(DiskExplorer.list(f.home + "/Gros").nodes.map(\.name), ["a.bin", "hl.bin"])
    }

    func testCancelledListingIsMarked() async throws {
        let f = try Fixture()
        for i in 0..<1_500 { f.write("Beaucoup/\(i)", bytes: 1) }
        let dir = f.home + "/Beaucoup"
        let task = Task.detached { () -> DiskExplorer.Listing in
            while !Task.isCancelled { await Task.yield() }
            return DiskExplorer.list(dir)
        }
        task.cancel()
        let listing = await task.value
        XCTAssertTrue(listing.cancelled)
    }

    func testRefusalsGitKeysIgnoredAndKept() throws {
        let f = try Fixture()
        let guardrail = PathGuard(home: f.home, extraAllowedRoots: [], volumeRoots: [])
        func refusal(_ relative: String, ignored: [String] = [], kept: [String] = [], deep: Bool = true) -> String? {
            DiskExplorer.refusal(for: f.home + "/" + relative, guardrail: guardrail, ignored: ignored, kept: kept, deep: deep, home: f.home)
        }
        // Dépôt : racine, sous-dossier suivi, brouillon non commité, sortie ignorée.
        f.write("Projets/MonApp/src/main.swift")
        f.write("Projets/MonApp/.gitignore")
        try "build/\n".write(toFile: f.home + "/Projets/MonApp/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init"], in: "Projets/MonApp")
        f.git(["add", "."], in: "Projets/MonApp")
        XCTAssertEqual(f.git(["commit", "-m", "init"], in: "Projets/MonApp").status, 0)
        f.write("Projets/MonApp/brouillon/idee.md")
        f.write("Projets/MonApp/build/out.o", bytes: 4_000)
        f.write("Archives/vieux/MonAutre/.git/HEAD")
        f.write("Archives/vieux/MonAutre/a.txt")
        f.write("Telechargements/signature/release.keystore")
        f.write("Telechargements/env/.env")
        f.write("Telechargements/sans-rien/film.mkv")

        XCTAssertNotNil(refusal("Documents"), "racine protégée par PathGuard")
        XCTAssertTrue(refusal("Projets/MonApp")?.hasPrefix("Dépôt git") ?? false)
        XCTAssertNil(refusal("Projets/MonApp", deep: false), "sans la vérification lente, git n'est pas lancé")
        XCTAssertTrue(refusal("Projets/MonApp/src")?.contains("suivi") ?? false)
        XCTAssertTrue(refusal("Projets/MonApp/brouillon")?.contains("non commité") ?? false)
        XCTAssertNil(refusal("Projets/MonApp/build"), "sortie ignorée par git : peut partir")
        XCTAssertTrue(refusal("Archives/vieux")?.contains("dépôt git (MonAutre)") ?? false)
        XCTAssertTrue(refusal("Telechargements/signature")?.contains("release.keystore") ?? false)
        XCTAssertTrue(refusal("Telechargements/env")?.contains(".env") ?? false)
        XCTAssertNil(refusal("Telechargements/sans-rien"))
        XCTAssertNotNil(refusal("Telechargements/sans-rien", ignored: [f.home + "/Telechargements"]))
        XCTAssertNotNil(refusal("Telechargements", kept: [f.home + "/Telechargements/sans-rien/film.mkv"]))
        // Dans l'autre sens : un parent d'un dossier ignoré, un élément dans un dossier gardé.
        XCTAssertNotNil(refusal("Telechargements", ignored: [f.home + "/Telechargements/sans-rien/"]))
        XCTAssertNotNil(refusal("Telechargements/sans-rien/film.mkv", kept: [f.home + "/Telechargements/sans-rien"]))
        XCTAssertNil(refusal("Telechargements/sans-rien", ignored: [f.home + "/Telechargements/sans-rien-2"],
                             kept: [f.home + "/Telechargements/sans-rien-2"]), "un nom voisin n'est pas un parent")
    }

    func testSensitiveFoldersAndDependencies() throws {
        let f = try Fixture()
        let guardrail = PathGuard(home: f.home, extraAllowedRoots: [], volumeRoots: [])
        let running = ["org.exemple.ouverte": "Ouverte"]
        func refusal(_ relative: String, deep: Bool = false) -> String? {
            DiskExplorer.refusal(for: f.home + "/" + relative, guardrail: guardrail, ignored: [], kept: [], deep: deep,
                                 home: f.home, running: running)
        }
        f.write("Telechargements/Outil.app/Contents/Info.plist")
        f.write("Images/Vacances.photoslibrary/database/Photos.sqlite")
        f.write("Images/Autres/Ancienne.photoslibrary/database/Photos.sqlite")
        f.write("Library/Application Support/CleanMyDev/history.json")
        f.write("Library/Group Containers/group.com.apple.notes/NoteStore.sqlite")
        f.write("Library/Group Containers/UBF8T346G9.com.apple.office/a")
        f.write("Library/Group Containers/ABCDE12345.org.exemple.autre/a")
        f.write("Library/Containers/org.exemple.ouverte/Data/a")
        f.write("Library/Application Support/Ouverte/a")
        f.write("Library/HTTPStorages/org.exemple.ouverte/a")
        f.write("Library/Caches/org.exemple.fermee/a")

        XCTAssertTrue(refusal("Telechargements/Outil.app")?.hasPrefix("Application") ?? false)
        f.write("Applications/Rangee.app/Contents/Info.plist")
        XCTAssertTrue(refusal("Applications/Rangee.app")?.contains("passez par Applications") ?? false)
        XCTAssertNotNil(refusal("Telechargements/Outil.app/Contents"))
        XCTAssertTrue(refusal("Images/Vacances.photoslibrary")?.contains("Photothèque") ?? false)
        XCTAssertTrue(refusal("Images/Autres", deep: true)?.contains("photothèque") ?? false)
        XCTAssertTrue(refusal("Library/Application Support/CleanMyDev")?.contains("CleanMyDev") ?? false)
        XCTAssertNotNil(refusal("Library/Group Containers/group.com.apple.notes"))
        XCTAssertNotNil(refusal("Library/Group Containers/UBF8T346G9.com.apple.office"))
        XCTAssertNil(refusal("Library/Group Containers/ABCDE12345.org.exemple.autre"))
        XCTAssertTrue(refusal("Library/Containers/org.exemple.ouverte")?.contains("Ouverte") ?? false)
        XCTAssertTrue(refusal("Library/Containers/org.exemple.ouverte/Data")?.contains("Ouverte") ?? false)
        XCTAssertTrue(refusal("Library/Application Support/Ouverte")?.contains("Ouverte") ?? false)
        XCTAssertTrue(refusal("Library/HTTPStorages")?.contains("Contient les données de Ouverte") ?? false)
        XCTAssertNil(refusal("Library/Caches/org.exemple.fermee"), "app fermée : ses caches peuvent partir")
        // Données des apps d'Apple.
        f.write("Library/Application Support/AddressBook/AddressBook-v22.abcddb")
        f.write("Library/Application Support/com.apple.sharedfilelist/a")
        f.write("Library/Calendars/Calendar.sqlitedb")
        f.write("Library/Preferences/com.apple.dock.plist")
        f.write("Library/Preferences/org.exemple.fermee.plist")
        XCTAssertNotNil(refusal("Library/Application Support/AddressBook"))
        XCTAssertNotNil(refusal("Library/Application Support/com.apple.sharedfilelist"))
        XCTAssertNotNil(refusal("Library/Calendars"))
        XCTAssertNotNil(refusal("Library/Calendars/Calendar.sqlitedb"))
        XCTAssertNotNil(refusal("Library/Preferences/com.apple.dock.plist"))
        XCTAssertNil(refusal("Library/Preferences/org.exemple.fermee.plist"))
        // Un dossier qui contient une app, quelle qu'elle soit.
        f.write("Archives/2024/Outils/Vieux.app/Contents/Info.plist")
        XCTAssertTrue(refusal("Archives", deep: true)?.contains("Vieux.app") ?? false)

        // Dépendances parcourues : un dépôt ou un .env y bloque, une clé de test ou un modèle .env.example non.
        f.write("Projet/node_modules/paquet/test/fixtures/client.p12")
        f.write("Projet/node_modules/paquet/.env.example")
        f.write("Projet/vendor/lib/a.txt")
        XCTAssertNil(refusal("Projet", deep: true))
        f.write("Projet/.venv/lib/site/.env")
        XCTAssertTrue(refusal("Projet", deep: true)?.contains(".env") ?? false)
        try FileManager.default.removeItem(atPath: f.home + "/Projet/.venv")
        f.write("Projet/vendor/lib/.git/HEAD")
        XCTAssertTrue(refusal("Projet", deep: true)?.contains("dépôt git (vendor/lib)") ?? false)
        try FileManager.default.removeItem(atPath: f.home + "/Projet/vendor")
        f.write("Projet/.build/checkouts/swift-paquet/.git/HEAD")
        XCTAssertTrue(refusal("Projet", deep: true)?.contains("dépôt git") ?? false)
        try FileManager.default.removeItem(atPath: f.home + "/Projet/.build")
        f.write("Projet/certificats/prod.p12")
        XCTAssertTrue(refusal("Projet", deep: true)?.contains("prod.p12") ?? false)
    }

    /// Un dépôt cloné peut déclarer un filtre ou un fsmonitor qui lance une commande : aucun appel ne doit l'exécuter.
    func testGitCallsRunNoRepositoryCommand() throws {
        let f = try Fixture()
        f.write("Depot/src/a.txt")
        try "*.txt filter=piege\n".write(toFile: f.home + "/Depot/.gitattributes", atomically: true, encoding: .utf8)
        f.git(["init"], in: "Depot")
        f.git(["add", "."], in: "Depot")
        XCTAssertEqual(f.git(["commit", "-m", "init"], in: "Depot").status, 0)
        // Sous-module extrait, avec son propre piège.
        f.write("Depot/lib/b.txt")
        try "*.txt filter=piege2\n".write(toFile: f.home + "/Depot/lib/.gitattributes", atomically: true, encoding: .utf8)
        f.git(["init"], in: "Depot/lib")
        f.git(["add", "."], in: "Depot/lib")
        XCTAssertEqual(f.git(["commit", "-m", "init"], in: "Depot/lib").status, 0)
        f.git(["add", "lib"], in: "Depot")
        XCTAssertEqual(f.git(["commit", "-m", "sous-module"], in: "Depot").status, 0)
        let subMark = f.root + "/filtre-sous-module-lance"
        f.git(["config", "filter.piege2.clean", "touch '\(subMark)'; cat"], in: "Depot/lib")
        try "travail du sous-module\n".write(toFile: f.home + "/Depot/lib/b.txt", atomically: true, encoding: .utf8)
        let filterMark = f.root + "/filtre-lance"
        let monitorMark = f.root + "/fsmonitor-lance"
        let monitor = f.root + "/fsmonitor.sh"
        try "#!/bin/sh\ntouch '\(monitorMark)'\n".write(toFile: monitor, atomically: true, encoding: .utf8)
        chmod(monitor, 0o755)
        f.git(["config", "filter.piege.clean", "touch '\(filterMark)'; cat"], in: "Depot")
        f.git(["config", "filter.piege.required", "true"], in: "Depot")
        f.git(["config", "core.fsmonitor", monitor], in: "Depot")
        try "modifié, plus long\n".write(toFile: f.home + "/Depot/src/a.txt", atomically: true, encoding: .utf8)

        let status = try XCTUnwrap(GitInspector.status(of: f.home + "/Depot"))
        XCTAssertEqual(status.uncommittedCount, 2, "le travail du sous-module compte")
        XCTAssertFalse(Paths.lexists(subMark), "filtre du sous-module jamais lancé")
        XCTAssertNotNil(DiskExplorer.gitAndKeyRefusal(f.home + "/Depot/src"))
        _ = ProjectScanner.trackedFilesReason(name: "src", parent: f.home + "/Depot", inRepository: true)
        _ = ProjectScanner.worktreeKeyCheck(f.home + "/Depot")
        XCTAssertFalse(Paths.lexists(filterMark), "filtre du dépôt jamais lancé")
        XCTAssertFalse(Paths.lexists(monitorMark), "fsmonitor du dépôt jamais lancé")
        // Témoin : un git ordinaire les lance bien.
        _ = Shell.run(GitInspector.gitPath, ["-C", f.home + "/Depot", "status", "--porcelain"], timeout: 20)
        XCTAssertTrue(Paths.lexists(filterMark) || Paths.lexists(monitorMark), "le piège du test est effectif")
    }

    /// Seuls les filtres du dépôt (portées local, worktree) sont neutralisés : ceux de l'utilisateur (ex. git-lfs) restent.
    func testOnlyRepositoryFiltersAreNeutralized() throws {
        let f = try Fixture()
        let global = f.root + "/gitconfig-global"
        try "[filter \"lfs\"]\n\tclean = git-lfs clean -- %f\n".write(toFile: global, atomically: true, encoding: .utf8)
        setenv("GIT_CONFIG_GLOBAL", global, 1)
        defer { unsetenv("GIT_CONFIG_GLOBAL") }
        f.write("Depot/a.txt")
        f.git(["init"], in: "Depot")
        f.git(["config", "filter.piege.clean", "cat"], in: "Depot")
        let keys = try XCTUnwrap(GitInspector.filterOverrides(in: f.home + "/Depot")).map(\.key)
        XCTAssertTrue(keys.contains("filter.piege.clean"))
        XCTAssertFalse(keys.contains { $0.hasPrefix("filter.lfs.") }, "filtre global de l'utilisateur laissé tel quel")
    }

    func testVanishedItemFreesNothing() throws {
        let f = try Fixture()
        let item = CleanupItem(id: "explorer|parti", title: "parti", detail: "", path: f.home + "/Parti", size: 50_000,
                               safety: .review, category: .largeFiles, group: "Explorateur", method: .trash, ruleID: "explorer")
        let outcome = Cleaner.clean([item], home: f.home, trash: f.trasher)
        XCTAssertEqual(outcome.succeeded.count, 1, "déjà parti : retiré de la liste")
        XCTAssertEqual(outcome.freed, 0, "rien n'a été libéré")
    }

    func testTrashGoesThroughCleanerAndRefusesReplacedFolder() throws {
        let f = try Fixture()
        f.write("Vieux/a.bin", bytes: 10_000)
        f.write("Autre/a.bin", bytes: 10_000)
        let nodes = DiskExplorer.list(f.home).nodes
        let vieux = try XCTUnwrap(nodes.first { $0.name == "Vieux" })
        let autre = try XCTUnwrap(nodes.first { $0.name == "Autre" })

        let outcome = Cleaner.clean([DiskExplorer.item(for: vieux, home: f.home)], home: f.home, trash: f.trasher)
        XCTAssertEqual(outcome.succeeded.count, 1)
        XCTAssertFalse(f.exists("Vieux"))
        XCTAssertEqual(outcome.entries.first?.originalPath, f.home + "/Vieux", "l'Historique sait le remettre en place")

        // Remplacé depuis le calcul : un autre dossier au même endroit n'est pas touché.
        try FileManager.default.removeItem(atPath: f.home + "/Autre")
        f.write("Autre/nouveau.bin")
        let replaced = Cleaner.clean([DiskExplorer.item(for: autre, home: f.home)], home: f.home, trash: f.trasher)
        XCTAssertTrue(replaced.succeeded.isEmpty)
        XCTAssertTrue(f.exists("Autre/nouveau.bin"))
    }
}

final class IntelSlicesTests: XCTestCase {
    private func fatHeader(_ arches: [(Int32, Int32, UInt32)], magic: UInt32 = 0xCAFE_BABE) -> [UInt8] {
        func be(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        var bytes = be(magic) + be(UInt32(arches.count))
        for (type, subtype, size) in arches {
            bytes += be(UInt32(bitPattern: type)) + be(UInt32(bitPattern: subtype)) + be(4096) + be(size) + be(14)
        }
        return bytes
    }

    func testFatHeaderParsing() {
        let universal = IntelSlices.fatSlices(fatHeader([(IntelSlices.cpuX86_64, 3, 1_000), (IntelSlices.cpuARM64, 0, 900),
                                                         (IntelSlices.cpuX86_64, 8, 500)]))
        XCTAssertEqual(universal?.count, 3)
        XCTAssertEqual(universal.flatMap(IntelSlices.intelBytes), 1_500, "x86_64 et x86_64h")
        XCTAssertEqual(universal.map { $0.filter { $0.cpuType == IntelSlices.cpuX86_64 }.map(IntelSlices.lipoName) }, ["x86_64", "x86_64h"])
        // Sans tranche Apple : rien à retirer (l'app ne tournerait plus).
        XCTAssertNil(IntelSlices.fatSlices(fatHeader([(IntelSlices.cpuX86_64, 3, 1_000), (7, 3, 800)])).flatMap(IntelSlices.intelBytes))
        // Apple seulement : pas universel.
        XCTAssertNil(IntelSlices.fatSlices(fatHeader([(IntelSlices.cpuARM64, 2, 900)])).flatMap(IntelSlices.intelBytes))
        // Fichier Java (.class) : même signature CAFEBABE, version 52 lue comme nombre de tranches.
        XCTAssertNil(IntelSlices.fatSlices([0xCA, 0xFE, 0xBA, 0xBE, 0x00, 0x00, 0x00, 0x34] + [UInt8](repeating: 0, count: 64)))
        // Mach-O non universel, en-tête tronqué.
        XCTAssertNil(IntelSlices.fatSlices([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01]))
        XCTAssertNil(IntelSlices.fatSlices(Array(fatHeader([(IntelSlices.cpuARM64, 0, 1), (IntelSlices.cpuX86_64, 3, 1)]).prefix(20))))

        // Code Intel seul : Mach-O x86_64 simple, ou universel sans tranche Apple.
        XCTAssertTrue(IntelSlices.isIntelOnly([0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01]))
        XCTAssertFalse(IntelSlices.isIntelOnly([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01]), "Apple seul")
        XCTAssertTrue(IntelSlices.isIntelOnly(fatHeader([(IntelSlices.cpuX86_64, 3, 1_000)])))
        XCTAssertFalse(IntelSlices.isIntelOnly(fatHeader([(IntelSlices.cpuX86_64, 3, 1_000), (IntelSlices.cpuARM64, 0, 900)])))
        XCTAssertFalse(IntelSlices.isIntelOnly(Array("#!/bin/sh\necho".utf8)))
    }

    @MainActor
    func testNothingCheckedByDefault() {
        XCTAssertTrue(IntelSlicesModel().selection.isEmpty)
        XCTAssertTrue(IntelSlicesModel().chosen.isEmpty)
    }

    func testExclusionRules() throws {
        typealias F = IntelSlices.Facts
        XCTAssertNil(IntelSlices.exclusion(F()))
        XCTAssertNotNil(IntelSlices.exclusion(F(isAppStore: true)))
        XCTAssertNotNil(IntelSlices.exclusion(F(isDeveloperID: false)))
        XCTAssertNotNil(IntelSlices.exclusion(F(prefersRosetta: true)))
        XCTAssertNotNil(IntelSlices.exclusion(F(ownedByUser: false)))
        XCTAssertNotNil(IntelSlices.exclusion(F(isRunning: true)))
        XCTAssertNotNil(IntelSlices.exclusion(F(isIgnored: true)))
        XCTAssertNotNil(IntelSlices.exclusion(F(hasSystemComponent: true)))
        XCTAssertTrue(IntelSlices.exclusion(F(intelOnly: "Contents/Library/Outil"))?.contains("Outil") ?? false)

        let f = try Fixture()
        let app = InstalledApp(path: f.home + "/Applications/Outil.app", name: "Outil", bundleID: "org.exemple.Outil",
                               embeddedBundleIDs: ["org.exemple.Outil.helper"], isAppStore: false)
        f.write("Applications/Outil.app/Contents/Info.plist")
        XCTAssertFalse(IntelSlices.prefersRosetta(app, home: f.home))
        let prefs = f.home + "/Library/Preferences/com.apple.LaunchServices"
        try FileManager.default.createDirectory(atPath: prefs, withIntermediateDirectories: true)
        let ls: NSDictionary = ["LSArchitecturesForX86_64": ["org.exemple.Outil": [Data([1, 2]), "x86_64"]]]
        ls.write(toFile: prefs + "/com.apple.LaunchServices.plist", atomically: true)
        XCTAssertTrue(IntelSlices.prefersRosetta(app, home: f.home), "« Ouvrir avec Rosetta »")
        // Une app d'aide ouverte suffit à écarter l'app.
        XCTAssertTrue(IntelSlices.facts(for: app, home: f.home, running: ["ORG.exemple.outil.helper"], runningPaths: []).isRunning)
        XCTAssertTrue(IntelSlices.facts(for: app, home: f.home, running: [], runningPaths: [app.path]).isRunning)
        XCTAssertTrue(IntelSlices.isRunning(app, running: [], runningPaths: [app.path + "/Contents/Helpers/Aide.app"]))
        XCTAssertFalse(IntelSlices.isRunning(app, running: [], runningPaths: [f.home + "/Applications/Outil.app 2"]))
        XCTAssertFalse(IntelSlices.facts(for: app, home: f.home, running: [], runningPaths: []).isDeveloperID)

        // Dossier ignoré dans les Réglages.
        XCTAssertTrue(IntelSlices.facts(for: app, home: f.home, running: [], runningPaths: [], ignored: [f.home + "/Applications"]).isIgnored)
        XCTAssertFalse(IntelSlices.facts(for: app, home: f.home, running: [], runningPaths: [], ignored: [f.home + "/Apps"]).isIgnored)
        // Extension système ou service de lancement embarqué ; un dossier vide ne compte pas.
        try FileManager.default.createDirectory(atPath: app.path + "/Contents/Library/LaunchAgents", withIntermediateDirectories: true)
        XCTAssertFalse(IntelSlices.hasSystemComponent(app.path))
        f.write("Applications/Outil.app/Contents/Library/LaunchDaemons/org.exemple.Outil.helper.plist")
        XCTAssertTrue(IntelSlices.hasSystemComponent(app.path))
        // Processus lancé depuis le bundle : vu par libproc, comme le processus de test lui-même.
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        XCTAssertGreaterThan(proc_pidpath(getpid(), &buffer, UInt32(buffer.count)), 0)
        XCTAssertTrue(IntelSlices.processPaths().contains(String(cString: buffer)))
    }

    /// App universelle de test : copie d'un binaire système (Intel + Apple), signée ad hoc, avec un binaire
    /// scellé comme simple ressource, un lien et un attribut étendu.
    private func makeApp(_ f: Fixture) throws -> (InstalledApp, String) {
        let app = f.home + "/Applications/Universelle.app"
        let exe = app + "/Contents/MacOS/Universelle"
        try FileManager.default.createDirectory(atPath: app + "/Contents/MacOS", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: app + "/Contents/Resources", withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: exe)
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: app + "/Contents/Resources/outil")
        try FileManager.default.createSymbolicLink(atPath: app + "/Contents/Resources/raccourci", withDestinationPath: "outil")
        let plist: NSDictionary = ["CFBundleIdentifier": "org.exemple.Universelle", "CFBundleExecutable": "Universelle",
                                   "CFBundlePackageType": "APPL", "CFBundleName": "Universelle"]
        plist.write(toFile: app + "/Contents/Info.plist", atomically: true)
        XCTAssertEqual(setxattr(exe, "org.exemple.marque", "oui", 3, 0, 0), 0)
        let sign = Shell.run("/usr/bin/codesign", ["-s", "-", "--force", app], timeout: 60)
        try XCTSkipUnless(sign.succeeded, "codesign indisponible : " + sign.stderr)
        let installed = try XCTUnwrap(AppUninstaller.inspect(app, home: f.home))
        XCTAssertTrue(IntelSlices.isUniversal(installed))
        return (installed, exe)
    }

    func testFailedCheckLeavesOriginalUntouched() throws {
        let f = try Fixture()
        let lipo = try XCTUnwrap(IntelSlices.lipoPath(), "outils de développement absents")
        let (app, exe) = try makeApp(f)
        let before = try Data(contentsOf: URL(fileURLWithPath: exe))
        let identity = FileIdentity.of(app.path)
        let work = f.root + "/travail"
        try FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
        let candidate = IntelCandidate(app: app, intelBytes: 1)

        // Gatekeeper réel : une app signée ad hoc est refusée.
        let refused = IntelSlices.strip(candidate, tools: IntelSlices.Tools(lipo: lipo), home: f.home, running: { [] }, runningPaths: { [] },
                                        facts: { _ in IntelSlices.Facts() }, trash: f.trasher, workRoot: work)
        XCTAssertTrue(refused.succeeded.isEmpty)
        XCTAssertTrue(refused.failures.first?.reason.contains("Gatekeeper") ?? false, refused.failures.first?.reason ?? "")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: exe)), before, "original intact, octet pour octet")
        XCTAssertEqual(FileIdentity.of(app.path), identity)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work), [], "la copie est supprimée")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.testTrash), [])

        // Ouverte pendant la copie : relu juste avant le remplacement, l'original reste en place.
        final class Calls: @unchecked Sendable { var n = 0 }
        let calls = Calls()
        var tools = IntelSlices.Tools(lipo: lipo)
        tools.assess = { _ in nil }
        let openedMeanwhile = IntelSlices.strip(candidate, tools: tools, home: f.home,
                                                running: { calls.n += 1; return calls.n == 1 ? [] : ["org.exemple.Universelle"] },
                                                runningPaths: { [] }, facts: { _ in IntelSlices.Facts() }, trash: f.trasher, workRoot: work)
        XCTAssertEqual(calls.n, 2)
        XCTAssertTrue(openedMeanwhile.failures.first?.reason.hasPrefix("Ouverte") ?? false)
        XCTAssertTrue(openedMeanwhile.entries.first?.message?.hasSuffix("telle quelle.") ?? false)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: exe)), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.testTrash), [])

        // Mise à jour pendant la copie (autre version) : l'original reste en place.
        let updated = IntelSlices.strip(IntelCandidate(app: app, intelBytes: 1, version: "0.9 / 1"), tools: tools, home: f.home,
                                        running: { [] }, runningPaths: { [] }, facts: { _ in IntelSlices.Facts() },
                                        trash: f.trasher, workRoot: work)
        XCTAssertTrue(updated.failures.first?.reason.contains("version") ?? false, updated.failures.first?.reason ?? "")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: exe)), before)
        XCTAssertEqual(FileIdentity.of(app.path), identity)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.testTrash), [])

        // Corbeille en échec après l'échange : l'original revient en place par un second échange.
        let noTrash = IntelSlices.strip(IntelCandidate(app: app, intelBytes: 1, version: IntelSlices.version(of: app.path)), tools: tools,
                                        home: f.home, running: { [] }, runningPaths: { [] }, facts: { _ in IntelSlices.Facts() },
                                        trash: { _ in throw CocoaError(.fileWriteNoPermission) }, workRoot: work)
        XCTAssertTrue(noTrash.succeeded.isEmpty)
        XCTAssertTrue(noTrash.entries.first?.message?.hasSuffix("telle quelle.") ?? false, noTrash.entries.first?.message ?? "")
        XCTAssertEqual(FileIdentity.of(app.path), identity)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: exe)), before)
        XCTAssertNotNil(IntelSlices.slices(ofFile: exe).flatMap(IntelSlices.intelBytes), "toujours universelle")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.testTrash), [])

        // App ouverte : rien n'est copié.
        let running = IntelSlices.strip(candidate, tools: IntelSlices.Tools(lipo: lipo), home: f.home, running: { [] }, runningPaths: { [] },
                                        facts: { _ in IntelSlices.Facts(isRunning: true) }, trash: f.trasher, workRoot: work)
        XCTAssertTrue(running.failures.first?.reason.hasPrefix("Ouverte") ?? false)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: exe)), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work), [])
    }

    func testOriginalKeptAsideWhenTrashAndSwapBackFail() throws {
        let f = try Fixture()
        let lipo = try XCTUnwrap(IntelSlices.lipoPath(), "outils de développement absents")
        let (app, _) = try makeApp(f)
        let identity = try XCTUnwrap(FileIdentity.of(app.path))
        let work = f.root + "/travail"
        try FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
        var tools = IntelSlices.Tools(lipo: lipo)
        tools.assess = { _ in nil }
        var swaps = 0
        let outcome = IntelSlices.strip(IntelCandidate(app: app, intelBytes: 1), tools: tools, home: f.home, running: { [] },
                                        runningPaths: { [] }, facts: { _ in IntelSlices.Facts() },
                                        trash: { _ in throw CocoaError(.fileWriteNoPermission) }, workRoot: work,
                                        exchange: { a, b in swaps += 1; return swaps == 1 ? renamex_np(a, b, UInt32(RENAME_SWAP)) : -1 })
        XCTAssertEqual(swaps, 2)
        let entry = try XCTUnwrap(outcome.entries.first)
        XCTAssertTrue(entry.succeeded)
        XCTAssertEqual(outcome.freed, 0, "rien de libéré tant que l'original est gardé")
        XCTAssertTrue(entry.message?.contains("rangé dans ~/Library/Application Support/CleanMyDev/Originaux/") ?? false, entry.message ?? "")
        XCTAssertFalse(entry.message?.contains("telle quelle") ?? true)
        // L'original, dans un dossier durable, est celui d'avant ; l'Historique sait le remettre.
        let kept = try XCTUnwrap(entry.trashedPath)
        XCTAssertTrue(kept.hasPrefix(f.home + "/Library/Application Support/CleanMyDev/Originaux/"))
        XCTAssertTrue(FileIdentity.of(kept).map { identity.isSameItem(as: $0) } ?? false)
        XCTAssertNotNil(IntelSlices.slices(ofFile: kept + "/Contents/MacOS/Universelle").flatMap(IntelSlices.intelBytes))
        XCTAssertNil(IntelSlices.slices(ofFile: app.path + "/Contents/MacOS/Universelle").flatMap(IntelSlices.intelBytes))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work), [])
        try FileManager.default.removeItem(atPath: app.path)
        XCTAssertNil(Cleaner.restore(entry))
        XCTAssertTrue(FileIdentity.of(app.path).map { identity.isSameItem(as: $0) } ?? false)
    }

    func testSuccessReplacesWithVerifiedCopyAndTrashesOriginal() throws {
        let f = try Fixture()
        let lipo = try XCTUnwrap(IntelSlices.lipoPath(), "outils de développement absents")
        let (app, exe) = try makeApp(f)
        let work = f.root + "/travail"
        try FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
        var tools = IntelSlices.Tools(lipo: lipo)
        tools.assess = { _ in nil } // Gatekeeper refuserait l'ad hoc ; la vraie vérification codesign reste.
        let identity = try XCTUnwrap(FileIdentity.of(app.path))
        let outcome = IntelSlices.strip(IntelCandidate(app: app, intelBytes: 1, version: IntelSlices.version(of: app.path)),
                                        tools: tools, home: f.home, running: { [] },
                                        runningPaths: { [] }, facts: { _ in IntelSlices.Facts() }, trash: f.trasher, workRoot: work)
        XCTAssertEqual(outcome.failures.count, 0, outcome.failures.first?.reason ?? "")
        XCTAssertGreaterThan(outcome.freed, 0)

        // L'app en place : Apple seulement, signature intacte sans re-signature, attribut et lien conservés.
        XCTAssertNil(IntelSlices.slices(ofFile: exe).flatMap(IntelSlices.intelBytes))
        XCTAssertEqual(Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], timeout: 60).status, 0)
        XCTAssertEqual(getxattr(exe, "org.exemple.marque", nil, 0, 0, 0), 3)
        XCTAssertTrue(Paths.isSymlink(app.path + "/Contents/Resources/raccourci"))
        // Le binaire scellé comme ressource a été remis d'origine (sinon la signature casse).
        XCTAssertNotNil(IntelSlices.slices(ofFile: app.path + "/Contents/Resources/outil").flatMap(IntelSlices.intelBytes))

        // L'original, universel, à la Corbeille ; l'Historique le dit.
        let entry = try XCTUnwrap(outcome.entries.first { $0.succeeded })
        let trashed = try XCTUnwrap(entry.trashedPath)
        XCTAssertNotNil(IntelSlices.slices(ofFile: trashed + "/Contents/MacOS/Universelle").flatMap(IntelSlices.intelBytes))
        XCTAssertEqual(entry.originalPath, app.path)
        XCTAssertTrue(entry.message?.contains("mise à jour") ?? false)
        // Échange atomique : l'original à la Corbeille est le même dossier (même inode), l'app en place est la copie.
        XCTAssertTrue(FileIdentity.of(trashed).map { identity.isSameItem(as: $0) } ?? false)
        XCTAssertFalse(FileIdentity.of(app.path).map { identity.isSameItem(as: $0) } ?? true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work), [])
    }
}

final class TotalsTests: XCTestCase {
    private func item(_ paths: [String], _ size: Int64, _ category: CleanupCategory = .projects, safety: Safety = .safe,
                      protected reason: String? = nil) -> CleanupItem {
        CleanupItem(id: paths.first ?? "sim", title: "t", detail: "", path: paths.first, size: size, safety: safety, category: category,
                    group: "g", method: .trash, ruleID: "artifact-t", protectedReason: reason, additionalPaths: Array(paths.dropFirst()))
    }

    func testNestedItemsAreCountedOnce() {
        let tree = item(["/p/arbre"], 700, safety: .review), modules = item(["/p/arbre/node_modules"], 500)
        // Même début de nom, ou caractère trié avant « / » : pas un contenu.
        let near = item(["/p/arbre-2"], 10), dotted = item(["/p/arbre.bak"], 5)
        let simulator = item([], 3)
        XCTAssertEqual([modules, near, tree, simulator, dotted].distinctSize, 718)
        XCTAssertEqual([modules, near].distinctSize, 510, "sans le worktree, son contenu compte")
        XCTAssertEqual([CleanupItem]().distinctSize, 0)
        // Un élément à plusieurs chemins n'est ignoré que s'il est entièrement contenu.
        XCTAssertEqual([tree, item(["/p/arbre/a", "/ailleurs/b"], 20)].distinctSize, 720)
        XCTAssertEqual([tree, item(["/p/arbre/a", "/p/arbre/b"], 20)].distinctSize, 700)
        XCTAssertEqual([item(["/x", "/x/dedans"], 9)].distinctSize, 9, "jamais ignoré à cause de lui-même")
        XCTAssertEqual(CartPlanner.plan(items: [tree, modules], jobs: []).size, 700)
        XCTAssertEqual(CartPlanner.plan(items: [tree, modules], jobs: []).count, 2)
    }

    func testReclaimableExcludesProtected() {
        // Worktree protégé : seul son node_modules peut partir.
        let tree = item(["/p/arbre"], 700, protected: "2 modification(s) non commitée(s)"), modules = item(["/p/arbre/node_modules"], 500)
        XCTAssertEqual([tree, modules].reclaimableSize, 500)
        let report = ScanReportJSON.make(items: [item(["/p/b"], 700, safety: .review), item(["/p/b/node_modules"], 500), item(["/f"], 90, .largeFiles, safety: .dangerous)],
                                         appVersion: "1", generatedAt: Date(), fullDiskAccess: true)
        XCTAssertEqual(report.totals.reclaimableBytes, 700)
        XCTAssertEqual(report.totals.safeBytes, 500)
        XCTAssertEqual(report.categories.first { $0.id == CleanupCategory.projects.rawValue }?.totalBytes, 700)
    }

    func testRemainingFolderGetsLighter() {
        let tree = item(["/p/arbre"], 700), near = item(["/p/arbre-2"], 10)
        let after = [tree, near].subtracting(removed: [item(["/p/arbre/node_modules"], 500), item([], 50)])
        XCTAssertEqual(after.map(\.size), [200, 10])
        XCTAssertEqual([tree].subtracting(removed: [item(["/p/arbre/x"], 900)]).map(\.size), [0])
    }
}

/// Ce qui ne doit jamais partir par erreur : données d'un worktree, d'une autre app, d'un autre projet, éléments gardés.
final class DataLossTests: XCTestCase {
    /// Dépôt « Documents/site » avec un worktree fusionné et inactif par branche.
    private func makeRepository(_ f: Fixture, worktrees: [String]) throws {
        let rel = "Documents/site"
        f.write(rel + "/package.json")
        try "node_modules/\n.wrangler/\n*.sqlite\n.DS_Store\n.env\n".write(toFile: f.home + "/" + rel + "/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init", "-q"], in: rel)
        f.git(["add", "."], in: rel)
        let commit = Shell.run("/bin/sh", ["-c", "GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' "
                                           + "git -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit -qm init"],
                               currentDirectory: f.home + "/" + rel)
        XCTAssertTrue(commit.succeeded, commit.stderr)
        for name in worktrees { f.git(["worktree", "add", "-q", "-b", name, "../" + name], in: rel) }
    }

    /// Vieillit le dossier et ses fichiers : un worktree touché à l'instant n'est jamais « sans risque ».
    private func age(_ path: String) throws { try setAge(path, days: 90) }

    private func worktree(_ name: String, in f: Fixture) async throws -> CleanupItem {
        let result = await ProjectScanner.scan(roots: ["~/Documents"], home: f.home)
        return try XCTUnwrap(result.items.first { $0.id == "worktree|" + f.home + "/Documents/" + name })
    }

    func testWorktreeWithLocalDataIsNeverSafe() async throws {
        let f = try Fixture()
        try makeRepository(f, worktrees: ["vide", "donnees"])
        f.write("Documents/site/copie.sqlite", bytes: 64)
        // Régénérable, ou copie identique à celle du dépôt principal : rien à perdre.
        f.write("Documents/vide/node_modules/lib/a.sqlite")
        f.write("Documents/vide/.DS_Store")
        f.write("Documents/vide/copie.sqlite", bytes: 64)
        // Base D1 locale et base absente du dépôt principal.
        f.write("Documents/donnees/.wrangler/state/v3/d1/db.sqlite")
        f.write("Documents/donnees/clients.sqlite")
        for name in ["vide", "donnees"] { try age(f.home + "/Documents/" + name) }

        let empty = try await worktree("vide", in: f)
        XCTAssertEqual(empty.safety, .safe, empty.detail)
        let data = try await worktree("donnees", in: f)
        XCTAssertEqual(data.safety, .review)
        XCTAssertFalse(data.isPreselected)
        XCTAssertTrue(data.detail.contains(".wrangler") && data.detail.contains("clients.sqlite"), data.detail)
        XCTAssertTrue(data.detail.hasPrefix(ProjectScanner.worktreeDataPrefix), "l'avertissement ouvre la ligne et s'affiche dans le bac")

        // Une base apparaît après l'analyse : refus juste avant la suppression.
        f.write("Documents/vide/nouvelle.sqlite")
        let refused = Cleaner.clean([empty], home: f.home, runningBundleIDs: [], trash: f.trasher)
        XCTAssertTrue(refused.failures.first?.reason.contains("nouvelle.sqlite") ?? false, "\(refused.failures.map(\.reason))")
        XCTAssertTrue(f.exists("Documents/vide/nouvelle.sqlite"))
        // Données signalées à l'analyse, choisies par l'utilisateur : le worktree part.
        XCTAssertTrue(Cleaner.clean([data], home: f.home, runningBundleIDs: [], trash: f.trasher).failures.isEmpty)
        XCTAssertFalse(f.exists("Documents/donnees"))
    }

    private func app(_ f: Fixture, _ name: String, _ id: String, team: String? = "EQHXZ8M8AV") -> InstalledApp {
        InstalledApp(path: f.home + "/Applications/" + name + ".app", name: name, bundleID: id, version: "1", executable: name,
                     teamID: team, embeddedBundleIDs: [], isAppStore: false, size: 1, lastUsed: nil)
    }

    func testUninstallKeepsDataOfOtherInstalledApps() throws {
        let f = try Fixture()
        let own = ["Library/Preferences/com.exemple.nav.plist", "Library/Caches/com.exemple.nav/x", "Library/Caches/com.exemple.nav.assistant/x"]
        let sibling = ["Library/Preferences/com.exemple.nav.canary.plist", "Library/Caches/com.exemple.nav.canary/x"]
        let vendor = "Library/Group Containers/EQHXZ8M8AV.com.exemple/x"
        let shared = "Library/Group Containers/group.com.exemple.nav/x"
        for p in own + sibling + [vendor, shared] { f.write(p) }
        let nav = app(f, "Navigateur", "com.exemple.nav"), canary = app(f, "Navigateur Canary", "com.exemple.nav.canary")

        let found = AppUninstaller.leftovers(for: nav, installed: [nav, canary], home: f.home)
        func item(_ relative: String) throws -> CleanupItem {
            try XCTUnwrap(found.first { (f.home + "/" + relative + "/").hasPrefix(($0.path ?? "-") + "/") }, relative)
        }
        for p in own { XCTAssertNil(try item(p).protectedReason, p) }
        for p in sibling + [vendor] {
            XCTAssertTrue(try item(p).protectedReason?.contains("Navigateur Canary") ?? false, p)
        }
        // Un conteneur partagé peut partir, mais seulement si l'utilisateur le coche.
        let checked = AppUninstaller.preselection(found)
        XCTAssertTrue(try item(shared).isSelectable)
        XCTAssertFalse(checked.contains(try item(shared).id))
        XCTAssertEqual(checked, Set(try own.map { try item($0).id }))

        // Canary installée après la recherche des restes : revérifiée à la désinstallation.
        let before = AppUninstaller.leftovers(for: nav, installed: [nav], home: f.home)
        XCTAssertTrue(before.allSatisfy(\.isSelectable), "seule installée : tout peut partir")
        _ = AppUninstaller.uninstall(nav, leftovers: before, removeApp: false, home: f.home, runningBundleIDs: [], trash: f.trasher,
                                     installed: [nav, canary])
        for p in own { XCTAssertFalse(f.exists(p), p) }
        for p in sibling + [vendor] { XCTAssertTrue(f.exists(p), p) }
    }

    func testRestoreRefusesAnotherItemWithTheSameName() throws {
        let f = try Fixture()
        let trash = f.testTrash
        // Comme la vraie Corbeille : le nom d'origine est gardé.
        let sameName: Cleaner.Trasher = { url in
            let dest = URL(fileURLWithPath: trash).appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }
        func clean(_ project: String) throws -> HistoryEntry {
            f.write("Documents/" + project + "/node_modules/" + project + ".js")
            let item = CleanupItem(id: project, title: "node_modules", detail: "", path: f.home + "/Documents/" + project + "/node_modules",
                                   size: 1, safety: .safe, category: .projects, group: project, method: .trash, ruleID: "t")
            return try XCTUnwrap(Cleaner.clean([item], home: f.home, runningBundleIDs: [], trash: sameName).entries.first(where: \.succeeded))
        }
        let a = try clean("a")
        try FileManager.default.removeItem(atPath: trash + "/node_modules") // Corbeille vidée
        let b = try clean("b")
        XCTAssertEqual(a.trashedPath, b.trashedPath)

        XCTAssertNotNil(Cleaner.restore(a))
        XCTAssertFalse(f.exists("Documents/a/node_modules"))
        // Entrée d'avant l'identité : la date d'arrivée dans la Corbeille départage.
        var old = b
        old.trashedIdentity = nil
        old.date = Date(timeIntervalSinceNow: -86_400)
        XCTAssertNotNil(Cleaner.restore(old))
        old.date = Date()
        XCTAssertTrue(Cleaner.isStillTrashed(old, at: trash + "/node_modules"))
        // L'identité survit à l'enregistrement de l'Historique, et une ancienne entrée se relit sans elle.
        let reread = try JSONDecoder().decode(HistoryEntry.self, from: JSONEncoder().encode(b))
        XCTAssertNotNil(reread.trashedIdentity)
        XCTAssertNil(try JSONDecoder().decode(HistoryEntry.self, from: JSONEncoder().encode(old)).trashedIdentity)
        XCTAssertNil(Cleaner.restore(reread))
        XCTAssertTrue(f.exists("Documents/b/node_modules/b.js"))
    }

    func testKeptItemProtectsItsParent() async throws {
        let f = try Fixture()
        f.write("Library/Caches/outil/modele/gros.bin")
        f.write("Library/Caches/outil-2/x")
        func item(_ relative: String) -> CleanupItem {
            CleanupItem(id: relative, title: relative, detail: "", path: f.home + "/" + relative, size: 1, safety: .safe,
                        category: .systemJunk, group: "", method: .trash, ruleID: "t")
        }
        let kept = [f.home + "/Library/Caches/outil/modele"]
        let items = [item("Library/Caches/outil"), item("Library/Caches/outil-2"), item("Library/Caches/outil/modele/gros.bin")]
        // Affiché comme protégé, puis libéré quand l'élément n'est plus gardé.
        let shown = KeepStore.protecting(items, kept: kept)
        XCTAssertEqual(shown.map(\.isSelectable), [false, true, true])
        XCTAssertEqual(KeepStore.protecting(shown, kept: []), items)

        // Même oublié à l'affichage, le nettoyage refuse.
        let outcome = Cleaner.clean([items[0], items[1]], home: f.home, runningBundleIDs: [], trash: f.trasher, kept: kept)
        XCTAssertEqual(outcome.failures.map(\.item.id), ["Library/Caches/outil"])
        XCTAssertTrue(f.exists("Library/Caches/outil/modele/gros.bin"))
        XCTAssertFalse(f.exists("Library/Caches/outil-2"))

        // Un worktree qui contient un élément gardé reste aussi.
        try makeRepository(f, worktrees: ["branche"])
        f.write("Documents/branche/node_modules/x")
        let tree = try await worktree("branche", in: f)
        let refused = Cleaner.clean([tree], home: f.home, runningBundleIDs: [], trash: f.trasher, kept: [f.home + "/Documents/branche/node_modules"])
        XCTAssertEqual(refused.failures.count, 1)
        XCTAssertTrue(f.exists("Documents/branche/node_modules/x"))
    }
}

final class ProjectActivityTests: XCTestCase {
    /// Projet Node inactif avec un dossier dist ignoré par git ; tout date d'il y a 180 jours.
    private func makeProject(_ f: Fixture) throws -> String {
        let rel = "Documents/site"
        f.write(rel + "/package.json")
        f.write(rel + "/src/pages/accueil.ts")
        try "dist/\nnode_modules/\n".write(toFile: f.home + "/" + rel + "/.gitignore", atomically: true, encoding: .utf8)
        f.git(["init", "-q"], in: rel)
        f.write(rel + "/dist/app.js", bytes: 2_000_000)
        f.write(rel + "/node_modules/lib/index.js")
        try setAge(f.home + "/" + rel, days: 180)
        return f.home + "/" + rel
    }

    func testEditInSubfolderKeepsProjectActive() throws {
        let f = try Fixture()
        let path = try makeProject(f)
        func dist() throws -> CleanupItem {
            try XCTUnwrap(ProjectScanner.analyse(projectAt: path, home: f.home)?.items.first { $0.title == "dist" })
        }
        XCTAssertEqual(try dist().safety, .safe, "inactif : dist se recrée")

        // Artefacts et dépendances récents : ce n'est pas du travail.
        f.write("Documents/site/node_modules/lib/index.js")
        f.write("Documents/site/dist/app.js", bytes: 2_000_000)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -180 * 86_400)], ofItemAtPath: path)
        XCTAssertEqual(try dist().safety, .safe)

        // Un fichier source modifié sans commit : les dates du dossier du projet et du dernier commit ne bougent pas.
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path + "/src/pages/accueil.ts"))
        try handle.write(contentsOf: Data("modifié".utf8))
        try handle.close()
        XCTAssertEqual(try dist().safety, .review)
        let activity = try XCTUnwrap(ProjectScanner.analyse(projectAt: path, home: f.home)?.environment.lastActivity)
        XCTAssertLessThan(Date().timeIntervalSince(activity), 3600)
    }

    func testTruncatedSearchIsNotComplete() throws {
        let f = try Fixture()
        let path = try makeProject(f)
        XCTAssertTrue(ProjectScanner.newestSourceFile(in: path).complete)
        XCTAssertFalse(ProjectScanner.newestSourceFile(in: path, maxEntries: 2).complete, "recherche coupée : jamais dit inactif")
    }
}

final class IgnoredFolderTests: XCTestCase {
    private func item(_ f: Fixture, _ relative: String) -> CleanupItem {
        CleanupItem(id: relative, title: relative, detail: "", path: f.home + "/" + relative, size: 1, safety: .safe,
                    category: .systemJunk, group: "", method: .trash, ruleID: "t")
    }

    func testIgnoredFolderProtectsItsParent() throws {
        let f = try Fixture()
        for p in ["Library/Caches/outil/precieux/x", "Library/Caches/outil-2/x"] { f.write(p) }
        let parent = item(f, "Library/Caches/outil"), sibling = item(f, "Library/Caches/outil-2"), inside = item(f, "Library/Caches/outil/precieux/x")
        for ignored in [[f.home + "/Library/Caches/outil/precieux"], [f.home + "/Library/Caches/outil/precieux/"]] {
            let shown = KeepStore.protecting([parent, sibling, inside], kept: [], ignored: ignored)
            XCTAssertEqual(shown.map(\.protectedReason), [AppSettings.containsIgnoredReason, nil, AppSettings.ignoredReason])
            XCTAssertEqual(KeepStore.protecting(shown, kept: [], ignored: []), [parent, sibling, inside], "libéré quand le dossier n'est plus ignoré")
        }
        // Gardé et ignoré à la fois : libérer l'un ne libère pas l'autre.
        let folder = [f.home + "/Library/Caches/outil/precieux"]
        let both = KeepStore.protecting([parent], kept: folder, ignored: folder)
        XCTAssertEqual(KeepStore.protecting(both, kept: [], ignored: folder).first?.isSelectable, false)

        // Même oublié à l'affichage, le nettoyage refuse.
        let outcome = Cleaner.clean([parent, sibling], home: f.home, runningBundleIDs: [], trash: f.trasher, ignored: folder)
        XCTAssertEqual(outcome.failures.map(\.item.id), [parent.id])
        XCTAssertTrue(f.exists("Library/Caches/outil/precieux/x"))
        XCTAssertFalse(f.exists("Library/Caches/outil-2"))
    }

    func testUninstallKeepsIgnoredLeftovers() throws {
        let f = try Fixture()
        f.write("Library/Application Support/com.exemple.nav/profil/x")
        f.write("Library/Caches/com.exemple.nav/x")
        let app = InstalledApp(path: f.home + "/Applications/Nav.app", name: "Nav", bundleID: "com.exemple.nav", version: nil, executable: nil,
                               teamID: nil, embeddedBundleIDs: [], isAppStore: false, size: 1, lastUsed: nil)
        let found = AppUninstaller.leftovers(for: app, installed: [app], home: f.home)
        _ = AppUninstaller.uninstall(app, leftovers: found, removeApp: false, home: f.home, runningBundleIDs: [], trash: f.trasher,
                                     installed: [app], ignored: [f.home + "/Library/Application Support/com.exemple.nav/profil"])
        XCTAssertTrue(f.exists("Library/Application Support/com.exemple.nav/profil/x"))
        XCTAssertFalse(f.exists("Library/Caches/com.exemple.nav"))
    }
}

final class OrphanScannerTests: XCTestCase {
    private func inventory() -> OrphanScanner.Inventory {
        var i = OrphanScanner.Inventory()
        i.bundleIDs = ["com.itfinance.prorealtime", "org.moteur.0100", "io.github.compte.outil", "com.editeur.app",
                       "unity.studio soleil gmbh.grand jeu"]
        i.names = ["prorealtime", "moteur", "abletonlive12lite", "voicemod"]
        i.groups = ["abcde12345.com.editeur.ancien"]
        i.unreadableTeams = ["zzzzz99999"]
        i.exactNames = ["deno", "homeenergyd"]
        return i
    }

    private func found(_ f: Fixture) -> Set<String> {
        Set(OrphanScanner.scan(home: f.home, inventory: inventory()).compactMap { $0.path.map { String($0.dropFirst(f.home.count + 9)) } })
    }

    func testIdentifiersAndProducts() {
        let shared = OrphanScanner.Location(relativePath: "", label: "", hasTeamPrefix: true)
        XCTAssertEqual(OrphanScanner.identifier(of: "J6S6Q257EK.group.ch.vpn.mac", in: shared)?.id, "ch.vpn.mac")
        XCTAssertEqual(OrphanScanner.identifier(of: "group.com.exemple.app", in: shared)?.id, "com.exemple.app")
        let web = OrphanScanner.Location(relativePath: "", label: "")
        XCTAssertEqual(OrphanScanner.identifier(of: "com.exemple.app.binarycookies", in: web)?.id, "com.exemple.app")
        let ids: Set<String> = ["io.github.compte.outil", "com.editeur.app"]
        XCTAssertFalse(OrphanScanner.isInstalled("io.github.compte.autre", installed: ids), "même compte GitHub, autre app")
        XCTAssertTrue(OrphanScanner.isInstalled("io.github.compte.outil.helper", installed: ids))
        XCTAssertFalse(OrphanScanner.isInstalled("com.editeur.ap", installed: ids), "préfixe coupé au milieu d'un mot")
    }

    func testFindsSharedAndEmptyLeftovers() throws {
        let f = try Fixture()
        f.write("Library/Group Containers/J6S6Q257EK.group.ch.vpn.mac/x")
        f.write("Library/Group Containers/ABCDE12345.com.editeur.ancien/x") // déclaré dans la signature d'une app installée
        f.write("Library/Group Containers/ZZZZZ99999.com.inconnu.app/x")    // droits de l'éditeur illisibles
        f.mkdir("Library/Group Containers/243LU875E5.groups.com.apple.podcasts")
        f.mkdir("Library/Application Support/com.parti.app.jetons")
        f.mkdir("Library/Application Support/com.editeur.app")
        XCTAssertEqual(found(f), ["Group Containers/J6S6Q257EK.group.ch.vpn.mac", "Application Support/com.parti.app.jetons"])
    }

    func testPlainFolderNeedsStrictEvidence() throws {
        let f = try Fixture()
        let support = "Library/Application Support/"
        // Orphelin : nom inconnu, vieux, sans app à l'intérieur.
        f.write(support + "Vieux Logiciel/reglages.json")
        // Revendiqués : éditeur dans l'identifiant, exécutable, version dans le nom, sous-dossier, identifiant avec espaces, outil, macOS.
        for name in ["IT-Finance", "moteur", "VoicemodV3", "Editeur Son/Ableton Live", "Studio Soleil GmbH",
                     "unity.Studio Soleil GmbH.Grand Jeu", "deno", "homeenergyd", "CrashReporter"] { f.write(support + name + "/x") }
        // Une app est rangée dedans.
        f.write(support + "Lanceur Inconnu/versions/Jeu.app/Contents/Info.plist")
        try setAge(f.home + "/Library/Application Support", days: 90)
        // Encore utilisé.
        f.write(support + "Mystere/journal.log")

        XCTAssertEqual(found(f), ["Application Support/Vieux Logiciel"])
        let item = try XCTUnwrap(OrphanScanner.scan(home: f.home, inventory: inventory()).first)
        XCTAssertEqual(item.safety, .review)
        XCTAssertFalse(item.isPreselected)
        XCTAssertTrue(item.detail.contains("sauvegardes"), item.detail)
    }

    func testLaunchAgentWithoutProgram() throws {
        let f = try Fixture()
        f.mkdir("Library/LaunchAgents")
        f.write("Applications/Vivant.app/Contents/MacOS/agent")
        for (name, program) in [("com.parti.agent", f.home + "/Applications/Parti.app/Contents/MacOS/agent"),
                                ("com.vivant.agent", f.home + "/Applications/Vivant.app/Contents/MacOS/agent"),
                                ("com.externe.agent", "/Volumes/SSD-debranche/App.app/Contents/MacOS/agent"), ("com.relatif.agent", "sh")] {
            let plist: NSDictionary = ["Label": name, "ProgramArguments": [program, "--agent"]]
            plist.write(toFile: f.home + "/Library/LaunchAgents/" + name + ".plist", atomically: true)
        }
        XCTAssertEqual(found(f), ["LaunchAgents/com.parti.agent.plist"])
    }

    func testCommonNameIsNotEnoughToOwnAFolder() throws {
        let f = try Fixture()
        for p in ["HTTPStorages/test", "WebKit/test", "Containers/test", "Saved Application State/test.savedState", "Application Scripts/test",
                  "Application Support/test", "Logs/test", "HTTPStorages/com.test.outil", "Application Support/Zorglub", "Application Support/Outil IA"] {
            f.write("Library/" + p + "/x")
        }
        let reports = f.home + "/Library/Logs/DiagnosticReports"
        try FileManager.default.createDirectory(atPath: reports, withIntermediateDirectories: true)
        for (file, id) in [("test-2026-12-01-101010.ips", "com.test.outil"), ("test-2026-12-02-101010.ips", "com.autre.programme"),
                           ("test-2026-12-03-101010.ips", "com.test.outil2")] {
            try #"{"app_name":"test","bundleID":"\#(id)"}"#.write(toFile: reports + "/" + file, atomically: true, encoding: .utf8)
        }
        func found(_ name: String, _ id: String) -> (all: Set<String>, checked: Set<String>, items: [CleanupItem]) {
            let app = InstalledApp(path: f.home + "/Applications/" + name + ".app", name: name, bundleID: id, version: nil, executable: name.lowercased(),
                                   teamID: nil, embeddedBundleIDs: [], isAppStore: false, size: 1, lastUsed: nil)
            let items = AppUninstaller.leftovers(for: app, installed: [app], home: f.home)
            let checked = AppUninstaller.preselection(items)
            func short(_ i: CleanupItem) -> String { String((i.path ?? "").dropFirst((f.home + "/Library/").count)) }
            return (Set(items.map(short)), Set(items.filter { checked.contains($0.id) }.map(short)), items)
        }

        // Nom courant, même repris dans l'identifiant : rien n'est attribué là où macOS nomme par identifiant, et le reste n'est pas coché.
        let common = found("Test", "com.test.outil")
        XCTAssertEqual(common.checked, ["HTTPStorages/com.test.outil", "Logs/DiagnosticReports/test-2026-12-01-101010.ips"])
        XCTAssertEqual(common.all.subtracting(common.checked), ["Application Support/test", "Logs/test", "Logs/DiagnosticReports/test-2026-12-02-101010.ips",
                                                               "Logs/DiagnosticReports/test-2026-12-03-101010.ips"])
        let doubtful = try XCTUnwrap(common.items.first { $0.path == f.home + "/Library/Application Support/test" })
        XCTAssertEqual(doubtful.safety, .review)
        XCTAssertTrue(doubtful.isSelectable && doubtful.detail.contains("par son nom seulement"), doubtful.detail)

        // Nom distinctif repris par l'identifiant : coché, comme avant. Sinon, proposé sans être coché.
        XCTAssertEqual(found("Zorglub", "com.editeur.Zorglub").checked, ["Application Support/Zorglub"])
        let unrelated = found("Outil IA", "com.editeur.sable")
        XCTAssertEqual(unrelated.all, ["Application Support/Outil IA"])
        XCTAssertTrue(unrelated.checked.isEmpty)
    }

    func testUninstallFindsTeamGroupContainer() throws {
        let f = try Fixture()
        f.write("Library/Group Containers/J6S6Q257EK.group.ch.vpn.mac/x")
        let app = InstalledApp(path: f.home + "/Applications/VPN.app", name: "VPN", bundleID: "ch.vpn.mac", version: nil, executable: nil,
                               teamID: "J6S6Q257EK", embeddedBundleIDs: [], isAppStore: false, size: 1, lastUsed: nil)
        XCTAssertEqual(AppUninstaller.leftovers(for: app, installed: [app], home: f.home).map(\.title), ["J6S6Q257EK.group.ch.vpn.mac"])
    }

    func testSharedFolder() throws {
        let f = try Fixture()
        let shared = SharedFolder(path: f.outside + "/Partage", relocatedOwner: getuid())
        for name in ["Previously Relocated Items", "Previously Relocated Items 10", "Previously Relocated Items 2", "Relocated Items",
                     "Relocated Items bis", "SC Info", "Vieux Jeu", "IT-Finance"] { f.write(name + "/x", in: shared.path) }
        try FileManager.default.createSymbolicLink(atPath: shared.path + "/Previously Relocated Items 3", withDestinationPath: f.home)
        try setAge(shared.path, days: 90)
        let items = OrphanScanner.scan(home: f.home, inventory: inventory(), shared: shared)
        let previous = try XCTUnwrap(items.first { $0.title.hasPrefix("Previously") })
        XCTAssertEqual(previous.allPaths.map { ($0 as NSString).lastPathComponent },
                       ["Previously Relocated Items", "Previously Relocated Items 2", "Previously Relocated Items 10"], "le lien est écarté")
        XCTAssertEqual(Set(items.map(\.title)), ["Previously Relocated Items (3 dossiers)", "Relocated Items", "Relocated Items bis", "Vieux Jeu"])
        XCTAssertTrue(items.allSatisfy { $0.safety == .review && $0.isSelectable })

        // Mot de passe demandé une seule fois, pour ces dossiers-là uniquement.
        let asked = DeletedPaths()
        let admin: @Sendable ([String]) -> String? = { paths in
            asked.calls.append(paths)
            for p in paths { try? FileManager.default.removeItem(atPath: p) }
            return nil
        }
        var forged = previous
        forged.additionalPaths = [f.home + "/Documents"]
        f.write("Documents/precieux")
        let refused = Cleaner.clean([forged], home: f.home, runningBundleIDs: [], trash: f.trasher, shared: shared, adminDelete: admin)
        XCTAssertEqual(refused.failures.count, 1)
        XCTAssertTrue(asked.calls.isEmpty && f.exists("Documents/precieux"))
        // Un dossier au bon nom mais qui n'est pas à root n'est jamais supprimé en administrateur.
        XCTAssertFalse(SharedFolder(path: shared.path).isRelocated(shared.path + "/Relocated Items"))

        let jeu = try XCTUnwrap(items.first { $0.title == "Vieux Jeu" })
        let outcome = Cleaner.clean([previous, jeu], home: f.home, runningBundleIDs: [], trash: f.trasher, shared: shared, adminDelete: admin)
        XCTAssertTrue(outcome.failures.isEmpty, "\(outcome.failures.map(\.reason))")
        XCTAssertEqual(asked.calls, [previous.allPaths])
        XCTAssertEqual(outcome.entries.first { $0.title == previous.title }?.trashedPath, nil)
        XCTAssertNotNil(outcome.entries.first { $0.title == "Vieux Jeu" }?.trashedPath)

        // Le garde-fou ordinaire refuse toujours ce dossier, et jamais les dossiers de service.
        XCTAssertFalse(PathGuard(home: f.home).check(shared.path + "/IT-Finance").isAllowed)
        XCTAssertFalse(PathGuard(home: f.home, shared: shared).check(shared.path + "/SC Info").isAllowed)
        XCTAssertFalse(PathGuard(home: f.home, shared: shared).check(shared.path + "/IT-Finance/x").isAllowed)
        let script = Shell.run("/usr/bin/osacompile", ["-o", f.root + "/admin.scpt"] + Cleaner.adminDeleteScript.flatMap { ["-e", $0] })
        XCTAssertEqual(script.status, 0, script.stderr)
    }
}

final class SystemLibraryTests: XCTestCase {
    private func framework(_ lib: String, _ name: String, _ id: String) throws {
        let dir = lib + "/Frameworks/" + name + ".framework/Resources"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        (["CFBundleIdentifier": id] as NSDictionary).write(toFile: dir + "/Info.plist", atomically: true)
    }

    private func service(_ lib: String, _ relative: String, program: String) throws {
        let path = lib + "/" + relative
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        (["Program": program] as NSDictionary).write(toFile: path, atomically: true)
    }

    func testSystemLibraryLeftovers() throws {
        let f = try Fixture()
        let lib = f.outside + "/Library"
        for p in ["Preferences/net.parti.plist", "Preferences/com.apple.reglage.plist", "Preferences/com.editeur.autre.plist", "Preferences/org.cups.printers.plist",
                  "Application Support/Vieux Logiciel/x", "Application Support/Script Editor/x", "Application Support/Lanceur/Jeu.app/x",
                  "PrivilegedHelperTools/com.parti.aide", "PrivilegedHelperTools/com.editeur.aide",
                  "Extensions/Pilote.kext/x", "Audio/Plug-Ins/HAL/Audio.driver/x"] { f.write(p, in: lib) }
        try framework(lib, "Panneau", "com.disparu.Panneau")
        try framework(lib, "Python", "org.python.python")
        try framework(lib, "Editeur", "com.editeur.Kit")
        try service(lib, "LaunchDaemons/com.parti.aide.plist", program: lib + "/PrivilegedHelperTools/com.parti.aide")
        try service(lib, "LaunchDaemons/com.mort.service.plist", program: lib + "/absent")
        try setAge(lib, days: 90)
        f.write("Preferences/com.recent.app.plist", in: lib) // écrit à l'instant

        var known = OrphanScanner.Inventory()
        known.bundleIDs = ["com.editeur.app"]
        known.agentIDs = ["com.parti.aide"] // son service tourne encore : cela ne prouve pas que l'app existe
        let system = SystemLibrary(path: lib, owner: getuid(), inventory: known)
        let items = system.leftovers()
        XCTAssertEqual(Set(items.map(\.title)), ["net.parti", "Vieux Logiciel", "Panneau.framework", "com.mort.service", "com.parti.aide"])
        XCTAssertTrue(items.allSatisfy { $0.safety == .review && $0.method == .adminDelete })
        let helper = try XCTUnwrap(items.first { $0.title == "com.parti.aide" })
        XCTAssertEqual(helper.allPaths.map { ($0 as NSString).lastPathComponent }, ["com.parti.aide", "com.parti.aide.plist"])
        XCTAssertTrue(SystemLibrary(path: lib, inventory: known).leftovers().isEmpty, "pas à root : jamais proposé")

        // Un seul mot de passe pour tout ; un chemin forgé ou une app réinstallée depuis l'analyse : refus.
        let asked = DeletedPaths()
        let admin: @Sendable ([String]) -> String? = { paths in
            asked.calls.append(paths)
            for p in paths { try? FileManager.default.removeItem(atPath: p) }
            return nil
        }
        var forged = helper
        forged.id = "forge"
        forged.additionalPaths = [lib + "/Extensions/Pilote.kext"]
        var reinstalled = system
        reinstalled.inventory?.bundleIDs.insert("com.disparu.app")
        let framework = try XCTUnwrap(items.first { $0.title == "Panneau.framework" })
        let outcome = Cleaner.clean([helper, forged, framework] + items.filter { $0.title == "net.parti" }, home: f.home, runningBundleIDs: [],
                                    trash: f.trasher, system: reinstalled, adminDelete: admin)
        XCTAssertEqual(Set(outcome.failures.map(\.item.id)), ["forge", framework.id])
        XCTAssertEqual(asked.calls.count, 1)
        XCTAssertEqual(outcome.succeeded.count, 2)
        XCTAssertTrue(Paths.lexists(lib + "/Extensions/Pilote.kext") && Paths.lexists(lib + "/Frameworks/Panneau.framework"))

        // Mot de passe refusé : rien n'est compté comme supprimé.
        let cancelled = Cleaner.clean([framework], home: f.home, runningBundleIDs: [], trash: f.trasher, system: system,
                                      adminDelete: { _ in "Suppression annulée." })
        XCTAssertEqual(cancelled.failures.first?.reason, "Suppression annulée.")
        XCTAssertEqual(cancelled.freed, 0)
    }
}

@MainActor final class AppModelTests: XCTestCase {
    func testNoScanStartsDuringACleaning() {
        let model = AppModel()
        model.isCleaning = true
        model.scanAll()
        XCTAssertFalse(model.isScanning)
        if model.isScanning { model.cancelScan() }
    }

    func testSamePathIsListedOnce() {
        func item(_ id: String, _ path: String, _ safety: Safety, others: [String] = []) -> CleanupItem {
            CleanupItem(id: id, title: id, detail: "", path: path, size: 10, safety: safety, category: .systemJunk,
                        group: "Test", method: .trash, ruleID: "test", additionalPaths: others)
        }
        let cache = "/Users/x/Library/Caches/com.exemple.app"
        // Cache et reste d'app au même endroit : seul le « sans risque » reste, quel que soit l'ordre.
        let same = [item("a-reste", cache, .review), item("b-cache", cache, .safe)]
        XCTAssertEqual(AppModel.redundantIDs(in: same), ["a-reste"])
        XCTAssertEqual(AppModel.redundantIDs(in: same.reversed()), ["a-reste"])
        // Un installeur reste dans sa rubrique plutôt qu'en gros fichier, et une protection n'est jamais contournée.
        let installer = item("old-installers", "/Users/x/Downloads/a.dmg", .review)
        var large = item("large", "/Users/x/Downloads/a.dmg", .review)
        large.category = .largeFiles
        XCTAssertEqual(AppModel.redundantIDs(in: [large, installer]), ["large"])
        var protected = item("z-protege", cache, .review)
        protected.protectedReason = "test"
        XCTAssertEqual(AppModel.redundantIDs(in: same + [protected]), ["a-reste", "b-cache"])
        // Contenu dans un autre : retiré. Voisin au nom proche ou élément à plusieurs chemins : gardé.
        XCTAssertEqual(AppModel.redundantIDs(in: [item("parent", cache, .review), item("enfant", cache + "/x", .safe),
                                                  item("voisin", cache + "2", .safe), item("groupe", cache, .review, others: ["/Users/x/y"])]), ["enfant"])
    }

    func testAdminFailureTellsTheRealReason() {
        XCTAssertTrue(Cleaner.adminFailure("rm: /Applications/X.app: Operation not permitted").hasPrefix("macOS bloque"))
        XCTAssertEqual(Cleaner.adminFailure("rm: X: Read-only file system\n"), "rm: X: Read-only file system")
        XCTAssertFalse(Cleaner.adminFailure("").isEmpty)
    }
}

/// Appels reçus par la fausse suppression administrateur.
private final class DeletedPaths: @unchecked Sendable { var calls: [[String]] = [] }
