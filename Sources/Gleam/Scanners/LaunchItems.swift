import Foundation

enum LaunchScope: String, CaseIterable {
    case user = "Your Login Agents"
    case agent = "System-wide Agents"
    case daemon = "Background Daemons"
}

struct LaunchItem: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let label: String
    let program: String
    let scope: LaunchScope
    var disabled: Bool
    var running: Bool

    /// The .app the program lives in, if any (for its icon).
    var appURL: URL? {
        guard let r = program.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(program[..<r.lowerBound]) + ".app")
    }
}

enum LaunchItems {
    static func load() -> [LaunchItem] {
        let uid = getuid()
        let disabled = disabledLabels("gui/\(uid)").union(disabledLabels("system"))
        let running = runningLabels()
        let folders: [(URL, LaunchScope)] = [
            (FileScan.home.appendingPathComponent("Library/LaunchAgents"), .user),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .agent),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .daemon),
        ]
        var out: [LaunchItem] = []
        for (folder, scope) in folders {
            for url in FileScan.children(of: folder) where url.pathExtension == "plist" {
                guard let data = try? Data(contentsOf: url),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
                let label = plist["Label"] as? String ?? url.deletingPathExtension().lastPathComponent
                let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first ?? ""
                let isDisabled = disabled.contains(label) || (plist["Disabled"] as? Bool ?? false)
                out.append(LaunchItem(url: url, label: label, program: program, scope: scope,
                                      disabled: isDisabled, running: running.contains(label)))
            }
        }
        return out.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    private static func disabledLabels(_ domain: String) -> Set<String> {
        let output = Shell.exec("/bin/launchctl", ["print-disabled", domain]).output
        guard let regex = try? NSRegularExpression(pattern: "\"([^\"]+)\" => (true|disabled)") else { return [] }
        let ns = output as NSString
        return Set(regex.matches(in: output, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) })
    }

    private static func runningLabels() -> Set<String> {
        var labels = Set<String>()
        for line in Shell.exec("/bin/launchctl", ["list"]).output.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t")
            if cols.count == 3, cols[0] != "-" { labels.insert(String(cols[2])) }
        }
        return labels
    }

    /// Turns an item on or off with launchctl. Daemons need an administrator.
    /// Returns an error message, or nil on success.
    static func setEnabled(_ item: LaunchItem, _ enabled: Bool) -> String? {
        let domain = item.scope == .daemon ? "system" : "gui/\(getuid())"
        let target = shellQuote("\(domain)/\(item.label)")
        let path = shellQuote(item.url.path)
        let command = enabled
            // bootstrap fails harmlessly when the item is already loaded, so check
            // the result by asking launchctl whether the item is now loaded.
            ? "/bin/launchctl enable \(target); /bin/launchctl bootstrap \(domain) \(path) 2>/dev/null; /bin/launchctl print \(target) >/dev/null 2>&1 || { echo 'It could not be started.'; false; }"
            : "/bin/launchctl bootout \(domain) \(path) 2>/dev/null; /bin/launchctl disable \(target)"
        let r = item.scope == .daemon ? Shell.runAsAdmin(command) : Shell.run(command)
        return r.status == 0 ? nil : (r.output.isEmpty ? "launchctl exited with \(r.status)" : r.output)
    }

    /// Unloads one of your own agents and removes its plist.
    static func remove(_ item: LaunchItem) -> RemovalResult {
        guard item.scope == .user else {
            var r = RemovalResult()
            r.failures.append("System items can only be turned off, not removed.")
            return r
        }
        Shell.run("/bin/launchctl bootout gui/\(getuid()) \(shellQuote(item.url.path)) 2>/dev/null")
        return Remover.remove([FileItem(url: item.url, name: item.label, size: FileScan.allocatedSize(item.url))])
    }
}

struct MaintenanceTask: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let command: String
    let admin: Bool
    var selected: Bool
    /// Deletes something that can't be downloaded or rebuilt again.
    var destructive = false

    static let all: [MaintenanceTask] = [
        MaintenanceTask(id: "ram", title: "Free Up RAM", detail: "Purges inactive memory so apps have more room to work.",
                        icon: "memorychip", command: "/usr/sbin/purge", admin: true, selected: true),
        MaintenanceTask(id: "dns", title: "Flush DNS Cache", detail: "Clears cached lookups — fixes sites that won't load after a network change.",
                        icon: "network", command: "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder", admin: true, selected: true),
        MaintenanceTask(id: "quicklook", title: "Reset Quick Look", detail: "Rebuilds Quick Look thumbnails and preview plug-ins.",
                        icon: "eye", command: "/usr/bin/qlmanage -r cache >/dev/null; /usr/bin/qlmanage -r >/dev/null", admin: false, selected: true),
        MaintenanceTask(id: "launchservices", title: "Rebuild Launch Services", detail: "Removes duplicates and stale apps from “Open With” menus.",
                        icon: "arrow.triangle.2.circlepath",
                        command: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -r -domain local -domain system -domain user",
                        admin: false, selected: false),
        MaintenanceTask(id: "spotlight", title: "Reindex Spotlight", detail: "Rebuilds the search index when Spotlight results look wrong. Takes a while.",
                        icon: "magnifyingglass", command: "/usr/bin/mdutil -E /", admin: true, selected: false),
        MaintenanceTask(id: "snapshots", title: "Thin Time Machine Snapshots", detail: "Deletes local snapshots to reclaim purgeable space.",
                        icon: "clock.arrow.circlepath", command: "/usr/bin/tmutil thinlocalsnapshots / 999999999999 4", admin: true, selected: false),
    ]
}
