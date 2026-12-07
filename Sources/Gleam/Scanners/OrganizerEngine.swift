import Foundation

/// One organizer rule: which items in a folder it picks, and where they go.
struct OrganizerRule: Codable, Identifiable, Hashable {
    enum Target: String, Codable, CaseIterable { case files, folders }
    enum Action: String, Codable, CaseIterable { case move, trash }

    var id = UUID()
    var enabled = true
    var name: String
    /// The folder whose top level is organized, as a ~ path.
    var folder: String
    var target: Target = .files
    /// File extensions, lower case without the dot. Empty means any.
    var extensions: [String] = []
    /// Names starting with any of these. Empty means any.
    var namePrefixes: [String] = []
    /// Names to leave alone, mostly for folder rules.
    var except: [String] = []
    /// Only items last modified more than this many days ago.
    var olderThanDays: Int?
    var action: Action = .move
    /// Where moved items go, as a ~ path.
    var destination: String = ""

    var folderURL: URL { URL(fileURLWithPath: (folder as NSString).expandingTildeInPath).standardizedFileURL }
    /// A destination without ~ or / is a subfolder of `folder`.
    var destinationURL: URL {
        let d = destination.trimmingCharacters(in: .whitespaces)
        if d.hasPrefix("~") || d.hasPrefix("/") {
            return URL(fileURLWithPath: (d as NSString).expandingTildeInPath).standardizedFileURL
        }
        return folderURL.appendingPathComponent(d).standardizedFileURL
    }
}

struct OrganizerSettings: Codable {
    var rules: [OrganizerRule]
    /// Folders (~ paths) organized automatically while Gleam runs.
    var autoFolders: Set<String> = []
    /// Folders added without rules yet.
    var extraFolders: [String] = []

    init(rules: [OrganizerRule]) { self.rules = rules }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = try c.decode([OrganizerRule].self, forKey: .rules)
        autoFolders = try c.decodeIfPresent(Set<String>.self, forKey: .autoFolders) ?? []
        extraFolders = try c.decodeIfPresent([String].self, forKey: .extraFolders) ?? []
    }
}

/// What one item will do: move to `destination`, or go to the Trash when nil.
struct PlannedMove: Identifiable, Hashable {
    var id: URL { source }
    let source: URL
    let destination: URL?
    let rule: String
    let isFolder: Bool
    /// Suggested by the AI model rather than a rule.
    var fromAI = false
}

/// A finished move, kept so it can be undone.
struct OrganizedItem: Hashable {
    let from: URL
    let to: URL
    let trashed: Bool
}

struct OrganizeResult {
    var moved: [OrganizedItem] = []
    var failures: [String] = []
    /// Items skipped because they changed in the last few seconds (still downloading).
    var deferred = 0
    var movedCount: Int { moved.filter { !$0.trashed }.count }
    var trashedCount: Int { moved.filter(\.trashed).count }
}

enum Organizer {
    /// Partial downloads and temp files are never touched.
    private static let inProgress: Set<String> = ["crdownload", "part", "partial", "download", "opdownload", "tmp", "temp"]
    private static let ignoredNames: Set<String> = [".DS_Store", ".localized", "Icon\r"]

    // MARK: Storage

    private static var storeURL: URL {
        FileScan.home.appendingPathComponent("Library/Application Support/Gleam/organizer.json")
    }

    static func load() -> OrganizerSettings {
        if let data = try? Data(contentsOf: storeURL),
           let settings = try? JSONDecoder().decode(OrganizerSettings.self, from: data) {
            return settings
        }
        return OrganizerSettings(rules: defaultRules())
    }

    static func save(_ settings: OrganizerSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storeURL, options: .atomic)
    }

    // MARK: Planning

    /// Everything the enabled rules would do right now. Each item is claimed by
    /// the first rule that matches it. Items changed in the last `settle`
    /// seconds are left for later, since they may still be downloading.
    static func plan(_ rules: [OrganizerRule], folders: Set<String>? = nil, settle: TimeInterval = 3) -> (moves: [PlannedMove], deferred: Int, unmatched: [URL]) {
        let active = rules.filter { $0.enabled && (folders?.contains($0.folder) ?? true) }
        var byFolder: [URL: [OrganizerRule]] = [:]
        var order: [URL] = []
        for rule in active {
            let f = rule.folderURL
            if byFolder[f] == nil { order.append(f) }
            byFolder[f, default: []].append(rule)
        }
        // Folders another rule moves things into are never swept up themselves.
        let destinations = Set(rules.filter { $0.action == .move }.map { $0.destinationURL.path })

        var moves: [PlannedMove] = []
        var deferred = 0
        var unmatched: [URL] = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey, .isHiddenKey]
        let now = Date()
        for folder in order {
            let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
            for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = url.lastPathComponent
                if ignoredNames.contains(name) || inProgress.contains(url.pathExtension.lowercased()) { continue }
                guard let v = try? url.resourceValues(forKeys: keys), v.isSymbolicLink != true else { continue }
                if destinations.contains(url.standardizedFileURL.path) { continue }
                let isFolder = v.isDirectory == true && v.isPackage != true
                let modified = v.contentModificationDate ?? .distantPast
                let quiet = now.timeIntervalSince(modified) >= settle
                guard let rule = byFolder[folder]?.first(where: { matches($0, url: url, isFolder: isFolder, modified: modified, now: now) }) else {
                    if !isFolder, quiet { unmatched.append(url) }
                    continue
                }
                if !quiet { deferred += 1; continue }
                if rule.action == .move, rule.destinationURL.path == url.deletingLastPathComponent().standardizedFileURL.path { continue }
                let dest = rule.action == .move ? rule.destinationURL.appendingPathComponent(name) : nil
                moves.append(PlannedMove(source: url, destination: dest, rule: rule.name, isFolder: isFolder))
            }
        }
        return (moves, deferred, unmatched)
    }

    /// Names of the subfolders already in `folder`, for the AI to reuse.
    static func subfolders(of folder: URL) -> [String] {
        FileScan.children(of: folder, includeHidden: false)
            .filter { FileScan.isDirectory($0) && !$0.pathExtension.lowercased().hasSuffix("app") }
            .map(\.lastPathComponent)
            .sorted()
    }

    static func matches(_ rule: OrganizerRule, url: URL, isFolder: Bool, modified: Date, now: Date = Date()) -> Bool {
        if (rule.target == .folders) != isFolder { return false }
        let name = url.lastPathComponent
        if rule.except.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return false }
        if !rule.extensions.isEmpty, !rule.extensions.contains(url.pathExtension.lowercased()) { return false }
        if !rule.namePrefixes.isEmpty, !rule.namePrefixes.contains(where: { name.hasPrefix($0) }) { return false }
        if let days = rule.olderThanDays, now.timeIntervalSince(modified) < Double(days) * 86_400 { return false }
        return true
    }

    // MARK: Doing it

    static func run(_ moves: [PlannedMove]) -> OrganizeResult {
        let fm = FileManager.default
        let home = FileScan.home.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var result = OrganizeResult()
        for move in moves {
            let name = move.source.lastPathComponent
            guard fm.fileExists(atPath: move.source.path) else { continue }
            guard Remover.isSafe(move.source) else {
                result.failures.append("\(name): protected location, skipped")
                continue
            }
            do {
                if let dest = move.destination {
                    // The same rules as deleting: inside your home folder, never
                    // into Keychains, iCloud Drive, Mail and the like.
                    let folder = dest.deletingLastPathComponent()
                    guard Remover.isSafe(dest), folder.resolvingSymlinksInPath().path.hasPrefix(home) else {
                        result.failures.append("\(name): can't move into \(folder.tildePath), skipped")
                        continue
                    }
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = uniqueURL(dest)
                    try fm.moveItem(at: move.source, to: target)
                    result.moved.append(OrganizedItem(from: move.source, to: target, trashed: false))
                } else {
                    var trashed: NSURL?
                    try fm.trashItem(at: move.source, resultingItemURL: &trashed)
                    result.moved.append(OrganizedItem(from: move.source, to: (trashed as URL?) ?? move.source, trashed: true))
                }
            } catch {
                result.failures.append("\(name): \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Puts organized items back where they were. Items moved or renamed since
    /// are skipped, and nothing is ever overwritten.
    static func undo(_ items: [OrganizedItem]) -> (restored: Int, failures: [String]) {
        let fm = FileManager.default
        var restored = 0
        var failures: [String] = []
        for item in items.reversed() {
            let name = item.from.lastPathComponent
            guard fm.fileExists(atPath: item.to.path) else { failures.append("\(name): no longer at \(item.to.tildePath)"); continue }
            guard !fm.fileExists(atPath: item.from.path) else { failures.append("\(name): something else is there now"); continue }
            do {
                try fm.createDirectory(at: item.from.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: item.to, to: item.from)
                restored += 1
            } catch {
                failures.append("\(name): \(error.localizedDescription)")
            }
        }
        return (restored, failures)
    }

    /// "report.pdf", then "report (1).pdf", "report (2).pdf"…
    static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent()
        for i in 1... {
            let name = ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)"
            let candidate = folder.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    // MARK: Starting rules

    /// Sensible rules for Downloads and Desktop: sort by kind, tidy loose
    /// folders, and trash old installers and archives.
    static func defaultRules() -> [OrganizerRule] {
        let images = ["jpg", "jpeg", "png", "gif", "heic", "webp", "svg", "bmp", "tiff", "ico"]
        let documents = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "csv", "md", "pages", "numbers", "key", "rtf"]
        let archives = ["zip", "tar", "gz", "tgz", "rar", "7z", "bz2", "xz", "zst"]
        let installers = ["dmg", "pkg", "app", "deb", "exe", "msi", "appimage"]

        func move(_ name: String, _ folder: String, _ ext: [String], to dest: String) -> OrganizerRule {
            OrganizerRule(name: name, folder: folder, extensions: ext, destination: dest)
        }
        var rules: [OrganizerRule] = [
            OrganizerRule(name: "Screenshots & recordings", folder: "~/Desktop",
                          namePrefixes: ["Screenshot", "Screen Shot", "Screen Recording", "CleanShot"],
                          destination: "~/Pictures/Screenshots"),
            move("Images", "~/Desktop", images, to: "~/Desktop/Images"),
            move("Documents", "~/Desktop", documents, to: "~/Desktop/Documents"),

            move("Images", "~/Downloads", images, to: "~/Downloads/Images"),
            move("Documents", "~/Downloads", documents, to: "~/Downloads/Documents"),
            move("Books", "~/Downloads", ["epub", "mobi", "azw", "azw3", "fb2", "djvu"], to: "~/Downloads/Books"),
            move("Data & config", "~/Downloads", ["json", "geojson", "xml", "yaml", "yml", "toml", "sql", "db", "sqlite", "sqlite3", "parquet", "ndjson"], to: "~/Downloads/Data"),
            move("Code", "~/Downloads", ["js", "ts", "jsx", "tsx", "py", "sh", "rb", "go", "rs", "java", "c", "cpp", "h", "html", "css", "scss", "php", "swift", "kt"], to: "~/Downloads/Code"),
            move("Design", "~/Downloads", ["psd", "ai", "xd", "fig", "sketch", "eps", "indd"], to: "~/Downloads/Design"),
            move("Packet captures", "~/Downloads", ["pcap", "pcapng", "cap", "har"], to: "~/Downloads/Captures"),
            move("3D models", "~/Downloads", ["glb", "gltf", "obj", "fbx", "stl", "usdz", "blend"], to: "~/Downloads/3D Models"),
            move("Diagrams", "~/Downloads", ["drawio", "mmd", "excalidraw", "puml", "vsdx"], to: "~/Downloads/Diagrams"),
            // Disk images are kept: unlike installers, they're not trashed after 30 days.
            move("Disk images", "~/Downloads", ["iso", "img"], to: "~/Downloads/Disk Images"),
            move("Archives", "~/Downloads", archives, to: "~/Downloads/Archives"),
            move("Installers", "~/Downloads", installers, to: "~/Downloads/Installers"),
            move("Audio", "~/Downloads", ["mp3", "wav", "flac", "m4a", "aac", "ogg", "opus", "caf", "aiff"], to: "~/Downloads/Audio"),
            move("Video", "~/Downloads", ["mp4", "mov", "mkv", "avi", "webm", "m4v", "flv"], to: "~/Downloads/Video"),
        ]
        // Keep folders that already sit in Downloads on purpose.
        let keep = ["Telegram Desktop", "Video-downloads"].filter {
            FileScan.isDirectory(FileScan.home.appendingPathComponent("Downloads/\($0)"))
        }
        rules.append(OrganizerRule(name: "Loose folders", folder: "~/Downloads", target: .folders,
                                   except: keep, destination: "~/Downloads/Folders"))
        rules.append(OrganizerRule(name: "Installers older than 30 days", folder: "~/Downloads/Installers",
                                   extensions: installers.filter { $0 != "app" }, olderThanDays: 30, action: .trash))
        rules.append(OrganizerRule(name: "Archives older than 60 days", folder: "~/Downloads/Archives",
                                   extensions: archives, olderThanDays: 60, action: .trash))
        return rules
    }
}

/// Calls back (on the main queue) when anything changes in the top level of
/// the watched folders. Uses one kqueue source per folder: no polling.
final class FolderWatcher {
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private let onChange: (String) -> Void

    init(onChange: @escaping (String) -> Void) { self.onChange = onChange }

    func watch(_ folders: Set<String>) {
        for (folder, source) in sources where !folders.contains(folder) {
            source.cancel()
            sources[folder] = nil
        }
        for folder in folders where sources[folder] == nil {
            let path = (folder as NSString).expandingTildeInPath
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in self?.onChange(folder) }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources[folder] = source
        }
    }

    deinit { sources.values.forEach { $0.cancel() } }
}
