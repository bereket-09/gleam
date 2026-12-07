import Foundation

/// Docker space that can be reclaimed: unused images, build cache and unused
/// volumes. Works with Docker Desktop, OrbStack and Colima through the docker
/// CLI. Nothing is offered if the CLI is missing or the engine isn't running.
enum DockerCleanup {
    static func cli() -> String? {
        let home = FileScan.home.path
        return ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", home + "/.orbstack/bin/docker",
                "/Applications/Docker.app/Contents/Resources/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Reclaimable space per type ("Images", "Build Cache", "Local Volumes"),
    /// as `docker system df` reports it.
    static func reclaimable(cli: String) -> [String: (text: String, bytes: Int64)] {
        let r = Shell.run("'\(cli)' system df --format '{{json .}}'", timeout: 10)
        guard r.status == 0 else { return [:] }
        var out: [String: (String, Int64)] = [:]
        for line in r.output.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = row["Type"] as? String, let text = row["Reclaimable"] as? String else { continue }
            let amount = String(text.split(separator: " ").first ?? "")
            out[type] = (amount, parseSize(amount))
        }
        return out
    }

    static func tasks() -> [MaintenanceTask] {
        guard let cli = cli() else { return [] }
        let r = reclaimable(cli: cli)
        let q = "'\(cli)'"
        var tasks: [MaintenanceTask] = []
        if let images = r["Images"], images.bytes > 0 {
            tasks.append(MaintenanceTask(id: "docker-images", title: "Remove Unused Docker Images",
                                         detail: "Frees \(images.bytes.bytes). Removes images no container uses; Docker downloads them again when needed.",
                                         icon: "shippingbox", command: "\(q) image prune -a -f", admin: false, selected: false))
        }
        if let cache = r["Build Cache"], cache.bytes > 0 {
            tasks.append(MaintenanceTask(id: "docker-cache", title: "Clear Docker Build Cache",
                                         detail: "Frees \(cache.bytes.bytes). The next image build takes longer.",
                                         icon: "hammer", command: "\(q) builder prune -a -f", admin: false, selected: false))
        }
        if let volumes = r["Local Volumes"], volumes.bytes > 0 {
            tasks.append(MaintenanceTask(id: "docker-volumes", title: "Remove Unused Docker Volumes",
                                         detail: "Frees \(volumes.bytes.bytes). Deletes data in volumes no container uses, such as databases of old projects. This can't be undone.",
                                         icon: "externaldrive.badge.xmark", command: "\(q) volume prune -a -f", admin: false, selected: false,
                                         destructive: true))
        }
        return tasks
    }

    /// "8.661GB", "393.2kB", "0B" → bytes (Docker uses decimal units).
    static func parseSize(_ s: String) -> Int64 {
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("B", 1)]
        for (unit, factor) in units where s.hasSuffix(unit) {
            return Int64((Double(s.dropLast(unit.count)) ?? 0) * factor)
        }
        return 0
    }
}
