import AppKit
import Foundation

/// Un simulateur, un émulateur ou une machine virtuelle qui tourne en arrière-plan.
struct RunningTask: Identifiable, Sendable, Hashable {
    enum Kind: String, Sendable, CaseIterable {
        case simulator, emulator, virtualMachine, containers

        var title: String {
            switch self {
            case .simulator: "Simulateurs Apple"
            case .emulator: "Émulateurs Android"
            case .virtualMachine: "Machines virtuelles"
            case .containers: "Conteneurs"
            }
        }

        var symbol: String {
            switch self {
            case .simulator: "iphone"
            case .emulator: "smartphone"
            case .virtualMachine: "desktopcomputer"
            case .containers: "shippingbox"
            }
        }
    }

    /// Comment l'arrêter, du plus doux au plus brutal.
    enum Stop: Sendable, Hashable {
        /// `xcrun simctl shutdown` : le simulateur garde ses données.
        case simctl(udid: String)
        /// Demande à l'app de quitter, comme ⌘Q.
        case quitApp(bundleID: String)
        /// `limactl stop` (Lima, Colima).
        case lima(instance: String)
        /// Signal d'arrêt au processus : équivaut à couper la machine.
        case terminate(pids: [Int32])
    }

    var id: String
    var name: String
    var detail: String
    var kind: Kind
    var memory: Int64
    var cpu: Double
    var stop: Stop
    var appPath: String?

    /// Arrêt sans passer par l'outil : le système invité ne s'éteint pas proprement.
    var isAbrupt: Bool {
        if case .terminate = stop { return true }
        return false
    }
}

enum VirtualizationMonitor {
    struct ProcessInfoLine: Sendable {
        var pid: Int32
        var rss: Int64
        var cpu: Double
        var args: String
    }

    /// Apps de virtualisation connues : on les arrête en les quittant.
    static let knownApps: [(bundleID: String, kind: RunningTask.Kind, detail: String)] = [
        ("com.docker.docker", .containers, "Docker Desktop et sa machine virtuelle"),
        ("dev.kdrag0n.MacVirt", .containers, "OrbStack : conteneurs et machines Linux"),
        ("com.utmapp.UTM", .virtualMachine, "UTM et ses machines virtuelles"),
        ("com.parallels.desktop.console", .virtualMachine, "Parallels Desktop et ses machines"),
        ("org.virtualbox.app.VirtualBox", .virtualMachine, "VirtualBox et ses machines"),
        ("com.vmware.fusion", .virtualMachine, "VMware Fusion et ses machines"),
        ("com.apple.iphonesimulator", .simulator, "L'app Simulator d'Xcode"),
    ]

    // MARK: Lecture

    static func processes() -> [ProcessInfoLine] {
        let out = Shell.run("/bin/ps", ["-axo", "pid=,rss=,pcpu=,args="], timeout: 10)
        guard out.succeeded else { return [] }
        return out.stdout.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let rss = Int64(parts[1]),
                  let cpu = Double(parts[2].replacingOccurrences(of: ",", with: ".")) else { return nil }
            return ProcessInfoLine(pid: pid, rss: rss * 1024, cpu: cpu, args: String(parts[3]))
        }
    }

    /// Tout ce qui tourne maintenant, le plus gourmand en mémoire d'abord.
    @MainActor
    static func snapshot(processes procs: [ProcessInfoLine], simulators: [BootedSimulator]) -> [RunningTask] {
        var tasks: [RunningTask] = []
        var claimed = Set<Int32>()

        func sum(_ lines: [ProcessInfoLine]) -> (Int64, Double) {
            (lines.reduce(0) { $0 + $1.rss }, lines.reduce(0) { $0 + $1.cpu })
        }

        // Simulateurs Apple démarrés.
        do {
            for device in simulators {
                let lines = procs.filter { $0.args.contains(device.udid) }
                claimed.formUnion(lines.map(\.pid))
                let (mem, cpu) = sum(lines)
                tasks.append(RunningTask(id: "sim|" + device.udid, name: device.name, detail: device.runtime + " · simulateur",
                                         kind: .simulator, memory: mem, cpu: cpu, stop: .simctl(udid: device.udid)))
            }
        }

        // Apps de virtualisation ouvertes.
        for known in knownApps {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: known.bundleID).first else { continue }
            let bundlePath = app.bundleURL?.path
            let lines = procs.filter { line in
                line.pid == app.processIdentifier || (bundlePath.map { line.args.hasPrefix($0 + "/") } ?? false)
            }
            claimed.formUnion(lines.map(\.pid))
            let (mem, cpu) = sum(lines)
            tasks.append(RunningTask(id: "app|" + known.bundleID, name: app.localizedName ?? known.bundleID, detail: known.detail,
                                     kind: known.kind, memory: mem, cpu: cpu, stop: .quitApp(bundleID: known.bundleID),
                                     appPath: bundlePath))
        }

        // Les machines Virtualization d'Apple n'indiquent pas leur app : s'il n'y a qu'une app de VM ouverte, c'est la sienne.
        let vmApps = tasks.indices.filter { tasks[$0].kind != .simulator && tasks[$0].appPath != nil }
        if vmApps.count == 1 {
            let i = vmApps[0]
            for line in procs where !claimed.contains(line.pid) && line.args.contains("com.apple.Virtualization.VirtualMachine") {
                claimed.insert(line.pid)
                tasks[i].memory += line.rss
                tasks[i].cpu += line.cpu
            }
        }
        // Le QEMU d'une instance Lima/Colima est compté avec elle.
        let limaLines = procs.filter { !claimed.contains($0.pid) && ($0.args.contains("/.lima/") || $0.args.contains("/.colima/")) && !$0.args.contains(" hostagent ") }

        // Processus isolés : émulateurs Android, Lima/Colima, QEMU, machines Virtualization.framework, Podman.
        for line in procs where !claimed.contains(line.pid) && !limaLines.contains(where: { $0.pid == line.pid }) {
            let args = line.args
            let exe = (args.split(separator: " ").first.map(String.init) ?? args)
            let exeName = (exe as NSString).lastPathComponent

            if exeName.hasPrefix("qemu-system") {
                if let avd = value(after: "-avd", in: args) ?? (args.contains("/emulator/") ? "Android" : nil) {
                    tasks.append(RunningTask(id: "pid|\(line.pid)", name: avd.replacingOccurrences(of: "_", with: " "),
                                             detail: "Émulateur Android", kind: .emulator, memory: line.rss, cpu: line.cpu,
                                             stop: .terminate(pids: [line.pid])))
                } else {
                    tasks.append(RunningTask(id: "pid|\(line.pid)", name: "Machine QEMU", detail: exeName,
                                             kind: .virtualMachine, memory: line.rss, cpu: line.cpu, stop: .terminate(pids: [line.pid])))
                }
            } else if exeName == "limactl", args.contains(" hostagent "), let instance = args.split(separator: " ").last.map(String.init) {
                let isColima = instance.hasPrefix("colima")
                let own = limaLines.filter { $0.args.contains("/" + instance + "/") }
                tasks.append(RunningTask(id: "lima|" + instance, name: isColima ? "Colima" : "Lima « \(instance) »",
                                         detail: isColima ? "Conteneurs Docker via Colima" : "Machine Linux Lima",
                                         kind: isColima ? .containers : .virtualMachine,
                                         memory: line.rss + own.reduce(0) { $0 + $1.rss }, cpu: line.cpu + own.reduce(0) { $0 + $1.cpu },
                                         stop: limactlPath == nil ? .terminate(pids: [line.pid]) : .lima(instance: instance)))
            } else if args.contains("com.apple.Virtualization.VirtualMachine") {
                tasks.append(RunningTask(id: "pid|\(line.pid)", name: "Machine virtuelle", detail: "Virtualization d'Apple, lancée par une autre app",
                                         kind: .virtualMachine, memory: line.rss, cpu: line.cpu, stop: .terminate(pids: [line.pid])))
            } else if exeName == "vfkit" || exeName == "krunkit" {
                tasks.append(RunningTask(id: "pid|\(line.pid)", name: "Machine Podman", detail: exeName,
                                         kind: .containers, memory: line.rss, cpu: line.cpu, stop: .terminate(pids: [line.pid])))
            }
        }

        return tasks.sorted { $0.memory > $1.memory }
    }

    struct BootedSimulator: Sendable {
        var name: String
        var udid: String
        var runtime: String
    }

    /// Simulateurs démarrés, lus seulement si CoreSimulator fait tourner quelque chose (sinon simctl réveillerait son service).
    static func bootedSimulators(processes procs: [ProcessInfoLine]) -> [BootedSimulator] {
        guard procs.contains(where: { $0.args.contains("launchd_sim") }) else { return [] }
        let out = Shell.run("/usr/bin/xcrun", ["simctl", "list", "devices", "booted", "-j"], timeout: 20)
        guard out.succeeded, let data = out.stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = json["devices"] as? [String: [[String: Any]]] else { return [] }
        return devices.flatMap { runtimeID, list in
            list.compactMap { d -> BootedSimulator? in
                guard (d["state"] as? String) == "Booted", let udid = d["udid"] as? String else { return nil }
                return BootedSimulator(name: d["name"] as? String ?? "Simulateur", udid: udid, runtime: runtimeName(runtimeID))
            }
        }
        .sorted { $0.name < $1.name }
    }

    /// « com.apple.CoreSimulator.SimRuntime.iOS-18-2 » → « iOS 18.2 ».
    static func runtimeName(_ id: String) -> String {
        let last = id.split(separator: ".").last.map(String.init) ?? id
        guard let dash = last.firstIndex(of: "-") else { return last }
        return last[..<dash] + " " + last[last.index(after: dash)...].replacingOccurrences(of: "-", with: ".")
    }

    static func value(after flag: String, in args: String) -> String? {
        let parts = args.split(separator: " ").map(String.init)
        guard let i = parts.firstIndex(of: flag), i + 1 < parts.count else { return nil }
        return parts[i + 1]
    }

    static var limactlPath: String? {
        ["/opt/homebrew/bin/limactl", "/usr/local/bin/limactl"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: Arrêt

    /// Arrête une tâche. Renvoie un message d'erreur, ou nil si c'est fait.
    static func stop(_ stop: RunningTask.Stop) -> String? {
        switch stop {
        case let .simctl(udid):
            let r = Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid], timeout: 90)
            return r.succeeded ? nil : r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        case let .lima(instance):
            guard let limactl = limactlPath else { return "limactl est introuvable." }
            let r = Shell.run(limactl, ["stop", instance], timeout: 180)
            return r.succeeded ? nil : r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        case let .terminate(pids):
            let failed = pids.filter { kill($0, SIGTERM) != 0 && errno != ESRCH }
            return failed.isEmpty ? nil : "Ce processus appartient à un autre utilisateur ou au système."
        case .quitApp:
            return nil // fait sur le fil principal par AppModel
        }
    }
}
