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
    /// exact app name in a few folders). `otherIDs` are the bundle IDs of every
    /// other installed app.
    ///
    /// - When another installed copy has the same bundle ID, nothing is returned:
    ///   those files are still in use.
    /// - Files of another installed app with a longer ID (Chrome vs Chrome Canary)
    ///   are left alone.
    /// - Only exact ID matches (`id`, `id.plist`, `id.savedState`…) start selected.
    ///   Looser matches (`id.helper`, a folder named like the app) are listed
    ///   unselected, because they may belong to a sibling product.
    static func leftovers(for app: InstalledApp, otherIDs: [String]) -> [FileItem] {
        let id = app.bundleID.lowercased()
        let name = app.name.lowercased()
        let others = otherIDs.map { $0.lowercased() }
        if !id.isEmpty, others.contains(id) { return [] }
        let useID = id.contains(".") && id.count >= 5
        let longer = others.filter { $0.hasPrefix(id + ".") }
        let exactNames: Set<String> = [id, id + ".plist", id + ".savedstate", id + ".binarycookies"]
        func matches(_ n: String, _ candidate: String) -> Bool {
            n == candidate || n.hasPrefix(candidate + ".") || n.hasSuffix("." + candidate) || n.contains("." + candidate + ".")
        }
        let library = FileScan.home.appendingPathComponent("Library")
        var found: [(url: URL, exact: Bool)] = []
        for folder in libraryFolders {
            for url in FileScan.children(of: library.appendingPathComponent(folder)) {
                let n = url.lastPathComponent.lowercased()
                if useID && matches(n, id) && !longer.contains(where: { matches(n, $0) }) {
                    found.append((url, exactNames.contains(n)))
                } else if nameMatchFolders.contains(folder), name.count >= 3, n == name {
                    found.append((url, false))
                }
            }
        }
        let sizes = FileScan.sizes(of: found.map(\.url))
        return zip(found, sizes).map { hit, size in
            FileItem(url: hit.url, name: hit.url.lastPathComponent, detail: hit.url.deletingLastPathComponent().tildePath,
                     size: size, selected: hit.exact)
        }.sorted { $0.size > $1.size }
    }
}
