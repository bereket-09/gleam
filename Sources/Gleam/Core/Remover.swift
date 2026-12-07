import AppKit

struct RemovalResult {
    var freed: Int64 = 0
    var count = 0
    var failures: [String] = []
    var movedToTrash = false
    var removed: [URL] = []

    mutating func merge(_ other: RemovalResult) {
        freed += other.freed
        count += other.count
        failures += other.failures
        movedToTrash = movedToTrash || other.movedToTrash
        removed += other.removed
    }
}

/// The only place Gleam removes anything. It refuses whole folders such as
/// ~/Documents or ~/Library and anything outside your home folder, except app
/// bundles in /Applications.
enum Remover {
    static var prefersTrash: Bool {
        UserDefaults.standard.object(forKey: "moveToTrash") as? Bool ?? true
    }

    static var trashURL: URL { FileScan.home.appendingPathComponent(".Trash") }

    /// Folders whose contents are never removed, at any depth: keychains,
    /// iCloud Drive, mail, messages, contacts, calendars, SSH and GPG keys.
    private static let deniedTrees = [
        "/Library/Keychains", "/Library/Mobile Documents", "/Library/Mail", "/Library/Messages",
        "/Library/Application Support/AddressBook", "/Library/Calendars", "/Library/Accounts",
        "/Library/CloudStorage", "/.ssh", "/.gnupg",
    ]

    static func isSafe(_ url: URL) -> Bool {
        let home = FileScan.home.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        // Resolve symbolic links in the parent folders (not the item itself, which
        // is removed as a link), so a linked folder can't lead outside the checks.
        // APFS is case-insensitive, so compare in lower case.
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let path = (parent as NSString).appendingPathComponent(url.lastPathComponent).lowercased()
        let guarded = [
            "", "/Library", "/Library/Caches", "/Library/Logs", "/Library/Application Support",
            "/Library/Preferences", "/Library/Containers", "/Library/Group Containers",
            "/Library/Developer", "/Documents", "/Desktop",
            "/Downloads", "/Pictures", "/Movies", "/Music", "/Applications", "/Public", "/.Trash",
        ].map { home + $0.lowercased() }
        if guarded.contains(path) { return false }
        for tree in deniedTrees.map({ home + $0.lowercased() }) where path == tree || path.hasPrefix(tree + "/") {
            return false
        }
        if path.hasPrefix(home + "/") { return true }
        let parts = path.split(separator: "/")
        if parts.first == "applications", (2...3).contains(parts.count), path.hasSuffix(".app") { return true }
        return false
    }

    static func isInTrash(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(trashURL.standardizedFileURL.path + "/")
    }

    static func remove(_ items: [FileItem]) -> RemovalResult {
        var result = RemovalResult()
        let fm = FileManager.default
        for item in items {
            guard isSafe(item.url) else {
                result.failures.append("\(item.name): protected location, skipped")
                continue
            }
            do {
                if item.permanent || !prefersTrash || isInTrash(item.url) {
                    try fm.removeItem(at: item.url)
                } else {
                    try fm.trashItem(at: item.url, resultingItemURL: nil)
                    result.movedToTrash = true
                }
                result.freed += item.size
                result.count += 1
                result.removed.append(item.url)
            } catch {
                result.failures.append("\(item.name): \(error.localizedDescription)")
            }
        }
        return result
    }

    static func trashSize() -> Int64 { FileScan.size(of: trashURL) }

    static func emptyTrash() -> RemovalResult {
        let readable = (try? FileManager.default.contentsOfDirectory(atPath: trashURL.path)) != nil
        guard readable else {
            // Without Full Disk Access the Trash can't be read; Finder can still empty it.
            let r = Shell.exec("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"])
            var result = RemovalResult()
            if r.status != 0 {
                let reason = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
                result.failures.append("Finder couldn't empty the Trash" + (reason.isEmpty ? "." : ": \(reason)"))
            }
            return result
        }
        let items = FileScan.children(of: trashURL).map {
            FileItem(url: $0, name: $0.lastPathComponent, size: FileScan.size(of: $0), permanent: true)
        }
        return remove(items)
    }
}
