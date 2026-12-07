import AppKit
import CoreServices

struct InstalledApp: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    var size: Int64?
    var lastUsed: Date?
    /// Apple apps are part of macOS (and SIP-protected); Gleam can't remove itself either.
    let isProtected: Bool

    var isUnused: Bool { !isProtected && (lastUsed.map { $0.daysAgo >= 90 } ?? false) }
}

enum AppScanner {
    static func installedApps() -> [InstalledApp] {
        let roots = [URL(fileURLWithPath: "/Applications"), FileScan.home.appendingPathComponent("Applications")]
        var out: [InstalledApp] = []
        var seen = Set<String>()
        func add(_ url: URL) {
            guard seen.insert(url.standardizedFileURL.path).inserted else { return }
            out.append(make(url))
        }
        for root in roots {
            for url in FileScan.children(of: root, includeHidden: false) {
                if url.pathExtension == "app" {
                    add(url)
                } else if FileScan.isDirectory(url) {
                    for sub in FileScan.children(of: url, includeHidden: false) where sub.pathExtension == "app" { add(sub) }
                }
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func make(_ url: URL) -> InstalledApp {
        let bundle = Bundle(url: url)
        let id = bundle?.bundleIdentifier ?? ""
        let version = bundle?.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let isProtected = id.hasPrefix("com.apple.") || id == Bundle.main.bundleIdentifier
        return InstalledApp(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: id,
                            version: version, size: nil, lastUsed: nil, isProtected: isProtected)
    }

    static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreate(kCFAllocatorDefault, url.path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    private static let libraryFolders = [
        "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers", "Group Containers",
        "Saved Application State", "Logs", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents", "Application Scripts",
    ]
    private static let nameMatchFolders: Set<String> = ["Application Support", "Caches", "Logs"]

    /// Support files the app left in ~/Library, matched by bundle ID (or by
    /// exact app name in a few folders). Files that belong to another
    /// installed app with a longer bundle ID (Chrome vs Chrome Canary) are left alone.
    static func leftovers(for app: InstalledApp, otherIDs: [String]) -> [FileItem] {
        let id = app.bundleID.lowercased()
        let name = app.name.lowercased()
        let useID = id.contains(".") && id.count >= 5
        let longer = otherIDs.map { $0.lowercased() }.filter { $0 != id && $0.hasPrefix(id + ".") }
        func matches(_ n: String, _ candidate: String) -> Bool {
            n == candidate || n.hasPrefix(candidate + ".") || n.hasSuffix("." + candidate) || n.contains("." + candidate + ".")
        }
        let library = FileScan.home.appendingPathComponent("Library")
        var found: [URL] = []
        for folder in libraryFolders {
            for url in FileScan.children(of: library.appendingPathComponent(folder)) {
                let n = url.lastPathComponent.lowercased()
                var hit = useID && matches(n, id) && !longer.contains { matches(n, $0) }
                if !hit, nameMatchFolders.contains(folder), name.count >= 3 { hit = n == name }
                if hit { found.append(url) }
            }
        }
        let sizes = FileScan.sizes(of: found)
        return zip(found, sizes).map { url, size in
            FileItem(url: url, name: url.lastPathComponent, detail: url.deletingLastPathComponent().tildePath, size: size)
        }.sorted { $0.size > $1.size }
    }
}
