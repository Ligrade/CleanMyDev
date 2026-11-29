import Foundation

/// Simulateurs et runtimes, via `xcrun simctl` (jamais de suppression manuelle :
/// device_set.plist serait désynchronisé, et les runtimes sont protégés par SIP).
enum XcodeScanner {
    static let xcrun = "/usr/bin/xcrun"

    struct Device: Sendable {
        var udid: String
        var name: String
        var runtime: String
        var isAvailable: Bool
        var state: String
        var lastBooted: Date?
    }

    static func devices() -> [Device] {
        let out = Shell.run(xcrun, ["simctl", "list", "devices", "-j"], timeout: 30)
        guard out.succeeded, let data = out.stdout.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let byRuntime = json["devices"] as? [String: [[String: Any]]] else { return [] }
        let iso = ISO8601DateFormatter()
        var result: [Device] = []
        for (runtime, list) in byRuntime {
            for d in list {
                guard let udid = d["udid"] as? String else { continue }
                result.append(Device(
                    udid: udid, name: d["name"] as? String ?? udid, runtime: runtime,
                    isAvailable: d["isAvailable"] as? Bool ?? true, state: d["state"] as? String ?? "",
                    lastBooted: (d["lastBootedAt"] as? String).flatMap { iso.date(from: $0) }))
            }
        }
        return result
    }

    static func runtimeLabel(_ identifier: String) -> String {
        // com.apple.CoreSimulator.SimRuntime.iOS-27-0 → iOS 27.0
        let last = identifier.components(separatedBy: ".").last ?? identifier
        var parts = last.split(separator: "-").map(String.init)
        guard parts.count >= 2 else { return last }
        let platform = parts.removeFirst()
        return platform + " " + parts.joined(separator: ".")
    }

    static func scan(home: String = Paths.home) -> [CleanupItem] {
        guard FileManager.default.isExecutableFile(atPath: xcrun),
              Paths.isDirectory(home + "/Library/Developer/CoreSimulator") || Paths.lexists("/Library/Developer/CoreSimulator") else { return [] }
        var items: [CleanupItem] = []
        let devices = devices()
        let devicesDir = home + "/Library/Developer/CoreSimulator/Devices"

        for device in devices {
            let path = devicesDir + "/" + device.udid
            let size = SizeCalculator.size(of: path).bytes
            let runtime = runtimeLabel(device.runtime)
            if !device.isAvailable {
                items.append(CleanupItem(
                    id: "sim-unavailable|" + device.udid, title: device.name + " (" + runtime + ")",
                    detail: "Simulateur indisponible : son runtime n'est plus installé.",
                    path: path, size: size, safety: .safe, category: .xcode, group: "Simulateurs",
                    method: .command(executable: xcrun, arguments: ["simctl", "delete", device.udid]),
                    ruleID: "sim-unavailable", lastModified: Paths.modificationDate(path), protectedReason: nil,
                    owningBundleIDs: RuleCatalog.simulator, regenerable: false))
                continue
            }
            let idleDays = device.lastBooted.map { Date().timeIntervalSince($0) / 86_400 }
            guard size > 50_000_000, device.state != "Booted" else { continue }
            let detail: String
            if let idleDays {
                detail = "Données du simulateur · dernier démarrage il y a \(Int(idleDays)) j · suppression définitive"
            } else {
                detail = "Données du simulateur · jamais démarré · suppression définitive"
            }
            items.append(CleanupItem(
                id: "sim-data|" + device.udid, title: device.name + " (" + runtime + ")", detail: detail,
                path: path, size: size, safety: .review, category: .xcode, group: "Simulateurs",
                method: .command(executable: xcrun, arguments: ["simctl", "delete", device.udid]),
                ruleID: "sim-data", lastModified: device.lastBooted, protectedReason: nil,
                owningBundleIDs: RuleCatalog.simulator, regenerable: false))
        }

        // Runtimes (images disque de plusieurs Go).
        let out = Shell.run(xcrun, ["simctl", "runtime", "list", "-j"], timeout: 30)
        if out.succeeded, let data = out.stdout.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] {
            let usage = Dictionary(grouping: devices, by: \.runtime).mapValues(\.count)
            struct RT { var id: String; var runtimeID: String; var platform: String; var version: String; var size: Int64; var deletable: Bool }
            let runtimes: [RT] = json.compactMap { key, value in
                let runtimeID = value["runtimeIdentifier"] as? String ?? ""
                return RT(id: value["identifier"] as? String ?? key, runtimeID: runtimeID,
                          platform: value["platformIdentifier"] as? String ?? "",
                          version: value["version"] as? String ?? "",
                          size: (value["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                          deletable: value["deletable"] as? Bool ?? true)
            }
            let newestByPlatform = Dictionary(grouping: runtimes, by: \.platform).compactMapValues { list in
                list.max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }?.id
            }
            for rt in runtimes {
                let label = rt.runtimeID.isEmpty ? rt.version : runtimeLabel(rt.runtimeID)
                let used = usage[rt.runtimeID] ?? 0
                var parts = [used == 0 ? "Aucun simulateur ne l'utilise" : "\(used) simulateur(s) l'utilisent"]
                if newestByPlatform[rt.platform] == rt.id { parts.append("version la plus récente") }
                parts.append("re-téléchargeable depuis Xcode")
                items.append(CleanupItem(
                    id: "sim-runtime|" + rt.id, title: "Runtime " + label, detail: parts.joined(separator: " · "),
                    path: nil, size: rt.size, safety: used == 0 ? .review : .dangerous, category: .xcode,
                    group: "Runtimes de simulateur",
                    method: .command(executable: xcrun, arguments: ["simctl", "runtime", "delete", rt.id]),
                    ruleID: "sim-runtime", lastModified: nil,
                    protectedReason: rt.deletable ? nil : "Runtime fourni par Xcode (non supprimable)",
                    owningBundleIDs: RuleCatalog.simulator + RuleCatalog.xcode, regenerable: true))
            }
        }
        return items
    }
}
