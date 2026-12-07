import AppKit

struct JunkCategory: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    var items: [FileItem] = []
    var permanent = false
    /// The app that must be closed before these items can be removed.
    var appBundleID: String? = nil

    var size: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedSize: Int64 { items.reduce(0) { $0 + ($1.selected ? $1.size : 0) } }
    var checkState: CheckState {
        let n = items.filter(\.selected).count
        return n == 0 ? .off : (n == items.count ? .on : .mixed)
    }
}

enum CheckState { case on, off, mixed }

enum JunkScanner {
    private struct Candidate {
        let url: URL
        let name: String
        let detail: String?
        let selected: Bool
        var date: Date? = nil
    }

    /// Caches developer tools rebuild on demand: (path in home, label, selected by default).
    private static let developerCaches: [(String, String, Bool)] = [
        ("Library/Caches/Homebrew", "Homebrew downloads", true),
        ("Library/Caches/pip", "pip cache", true),
        ("Library/Caches/Yarn", "Yarn cache", true),
        ("Library/Caches/pnpm", "pnpm cache", true),
        ("Library/pnpm/store", "pnpm store", true),
        (".npm/_cacache", "npm cache", true),
        (".bun/install/cache", "Bun cache", true),
        ("Library/Caches/CocoaPods", "CocoaPods cache", true),
        ("Library/Caches/go-build", "Go build cache", true),
        ("Library/Caches/node-gyp", "node-gyp headers", true),
        ("Library/Caches/typescript", "TypeScript cache", true),
        ("Library/Caches/deno", "Deno cache", true),
        ("Library/Caches/JetBrains", "JetBrains IDE caches", true),
        (".gradle/caches", "Gradle caches", true),
        (".cargo/registry/cache", "Cargo registry cache", true),
        (".android/cache", "Android SDK cache", true),
        ("Library/Caches/ms-playwright", "Playwright browsers", false),
        (".cache/puppeteer", "Puppeteer browsers", false),
    ]

    private static let skippedCaches: Set<String> = ["CloudKit", "FamilyCircle", "GeoServices", "Gleam"]
    private static let projectRoots = ["Documents", "Developer", "Projects", "projects", "code", "Code", "src", "dev", "Sites", "Desktop", "workspace", "repos", "git", "GitHub"]
    private static let notProjects: Set<String> = ["Library", "Pods", "DerivedData", "build", "dist", ".next", "vendor", "venv", ".venv", "target"]

    static func scan(token: CancelToken, report: Reporter) -> [JunkCategory] {
        func home(_ path: String) -> URL { FileScan.home.appendingPathComponent(path) }
        func kids(_ path: String) -> [URL] { FileScan.children(of: home(path)) }

        report.post("Looking at caches…", force: true)

        var developerNames = Set<String>()
        var developer: [Candidate] = []
        for (path, label, on) in developerCaches {
            if path.hasPrefix("Library/Caches/") {
                developerNames.insert(String(path.dropFirst("Library/Caches/".count)))
            }
            let url = home(path)
            if FileScan.exists(url) { developer.append(Candidate(url: url, name: label, detail: url.tildePath, selected: on)) }
        }

        var caches: [Candidate] = []
        for url in kids("Library/Caches") {
            let n = url.lastPathComponent
            if developerNames.contains(n) || n.hasPrefix("com.apple.") || skippedCaches.contains(n) || n == Bundle.main.bundleIdentifier { continue }
            caches.append(Candidate(url: url, name: appName(forBundleID: n) ?? n, detail: n, selected: true))
        }

        let logs = kids("Library/Logs")
            .filter { $0.lastPathComponent != "Gleam" }
            .map { Candidate(url: $0, name: $0.lastPathComponent, detail: $0.tildePath, selected: true) }

        var xcode: [Candidate] = []
        for url in kids("Library/Developer/Xcode/DerivedData") where url.lastPathComponent != "ModuleCache.noindex" {
            xcode.append(Candidate(url: url, name: "Derived data · " + prettyDerived(url.lastPathComponent), detail: url.tildePath, selected: true))
        }
        let moduleCache = home("Library/Developer/Xcode/DerivedData/ModuleCache.noindex")
        if FileScan.exists(moduleCache) { xcode.append(Candidate(url: moduleCache, name: "Module cache", detail: moduleCache.tildePath, selected: true)) }
        for platform in ["iOS", "watchOS", "tvOS", "visionOS"] {
            for url in kids("Library/Developer/Xcode/\(platform) DeviceSupport") {
                xcode.append(Candidate(url: url, name: "\(platform) device support · \(url.lastPathComponent)", detail: url.tildePath, selected: true))
            }
        }
        let simCaches = home("Library/Developer/CoreSimulator/Caches")
        if FileScan.exists(simCaches) { xcode.append(Candidate(url: simCaches, name: "Simulator caches", detail: simCaches.tildePath, selected: true)) }
        for url in kids("Library/Developer/Xcode/Archives") {
            xcode.append(Candidate(url: url, name: "Archives · \(url.lastPathComponent)", detail: "Keep these if you may need to symbolicate old builds", selected: false))
        }

        var devices: [Candidate] = []
        for url in kids("Library/Application Support/MobileSync/Backup") {
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
            let device = info?["Device Name"] as? String ?? info?["Display Name"] as? String ?? "Device backup"
            let date = info?["Last Backup Date"] as? Date
            let when = date.map { "backed up \($0.daysAgo) days ago" } ?? "backup"
            devices.append(Candidate(url: url, name: device + " · backup",
                                     detail: "\(when). Remove only if you have a newer backup or use iCloud Backup",
                                     selected: false, date: date))
        }
        var firmware = kids("Library/iTunes").filter { $0.lastPathComponent.hasSuffix("Software Updates") }.flatMap { FileScan.children(of: $0) }
        firmware += kids("Downloads")
        for url in firmware where url.pathExtension.lowercased() == "ipsw" {
            devices.append(Candidate(url: url, name: url.lastPathComponent, detail: "iPhone or iPad software update. macOS downloads it again if needed", selected: true))
        }

        report.post("Looking for unused project folders…", force: true)
        let (nodeModules, builds) = staleProjectJunk(token: token, report: report)

        let mailURL = home("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
        let mail = FileScan.exists(mailURL) ? [Candidate(url: mailURL, name: "Mail Downloads", detail: "Attachments you opened from Mail", selected: true)] : []

        let trash = kids(".Trash").map { Candidate(url: $0, name: $0.lastPathComponent, detail: "Deleted permanently", selected: true) }

        let plan: [(JunkCategory, [Candidate])] = [
            (JunkCategory(id: "caches", title: "App Cache Files", subtitle: "Temporary files apps rebuild when they need them", icon: "tray.full.fill"), caches),
            (JunkCategory(id: "logs", title: "Log Files", subtitle: "Diagnostic logs and crash reports", icon: "doc.plaintext.fill"), logs),
            (JunkCategory(id: "dev", title: "Developer Caches", subtitle: "Package manager and build tool caches", icon: "hammer.fill"), developer),
            (JunkCategory(id: "xcode", title: "Xcode Junk", subtitle: "Derived data, device support and simulator caches", icon: "swift"), xcode),
            (JunkCategory(id: "node", title: "Unused node_modules", subtitle: "Dependencies of projects you haven't touched in a while", icon: "shippingbox.fill"), nodeModules),
            (JunkCategory(id: "builds", title: "Unused Environments & Builds", subtitle: "Python virtual environments and Rust build folders of idle projects", icon: "cube.box.fill"), builds),
            (JunkCategory(id: "devices", title: "iPhone & iPad Files", subtitle: "Device backups and software update files", icon: "iphone"), devices),
            (JunkCategory(id: "mail", title: "Mail Attachments", subtitle: "Local copies of attachments", icon: "envelope.fill"), mail),
            (JunkCategory(id: "trash", title: "Trash Bin", subtitle: "Files already in the Trash — deleted for good", icon: "trash.fill", permanent: true), trash),
        ]

        let all = plan.flatMap { $0.1 }
        report.post("Measuring \(all.count) items…", force: true)
        let sizes = FileScan.sizes(of: all.map(\.url), token: token, report: report)

        var index = 0
        var result: [JunkCategory] = []
        for (category, candidates) in plan {
            var c = category
            for candidate in candidates {
                let size = sizes[index]
                index += 1
                guard size > 0 else { continue }
                c.items.append(FileItem(url: candidate.url, name: candidate.name, detail: candidate.detail, size: size,
                                        date: candidate.date, selected: candidate.selected, permanent: c.permanent))
            }
            c.items.sort { $0.size > $1.size }
            if !c.items.isEmpty { result.append(c) }
        }
        return result
    }

    /// Folders that belong to idle projects and rebuild with one command:
    /// node_modules, Python virtual environments (venv, .venv) and Rust `target`.
    private static func staleProjectJunk(token: CancelToken, report: Reporter) -> (node: [Candidate], builds: [Candidate]) {
        let days = UserDefaults.standard.object(forKey: "staleDays") as? Int ?? 30
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        var seenRoots = Set<String>()
        let roots = projectRoots.map { FileScan.home.appendingPathComponent($0) }.filter {
            FileScan.exists($0) && seenRoots.insert($0.resolvingSymlinksInPath().path.lowercased()).inserted
        }
        var out: [Candidate] = []
        var builds: [Candidate] = []
        func stale(_ folder: URL, project: URL, kind: String) {
            let last = lastActivity(project: project, modules: folder)
            if last < cutoff {
                builds.append(Candidate(url: folder, name: "\(project.lastPathComponent) · \(kind)",
                                        detail: "\(project.tildePath) · untouched for \(last.daysAgo) days",
                                        selected: true, date: last))
            }
        }
        for root in roots {
            guard let e = FileScan.fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                if token.isCancelled { return (out, builds) }
                if e.level > 6 { e.skipDescendants(); continue }
                guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      v.isDirectory == true, v.isSymbolicLink != true else { continue }
                let name = url.lastPathComponent
                if name == "node_modules" {
                    e.skipDescendants()
                    let project = url.deletingLastPathComponent()
                    let last = lastActivity(project: project, modules: url)
                    if last < cutoff {
                        out.append(Candidate(url: url, name: project.lastPathComponent,
                                             detail: "\(project.tildePath) · untouched for \(last.daysAgo) days",
                                             selected: true, date: last))
                    }
                } else if (name == "venv" || name == "env") && FileScan.exists(url.appendingPathComponent("pyvenv.cfg")) {
                    e.skipDescendants()
                    stale(url, project: url.deletingLastPathComponent(), kind: name)
                } else if name == "target" && FileScan.exists(url.deletingLastPathComponent().appendingPathComponent("Cargo.toml")) {
                    e.skipDescendants()
                    stale(url, project: url.deletingLastPathComponent(), kind: "Rust build")
                } else if notProjects.contains(name) {
                    e.skipDescendants()
                } else {
                    // .venv is hidden, so the enumerator never visits it.
                    let hidden = url.appendingPathComponent(".venv")
                    if FileScan.exists(hidden.appendingPathComponent("pyvenv.cfg")) { stale(hidden, project: url, kind: ".venv") }
                    report.post(url.tildePath)
                }
            }
        }
        return (out, builds)
    }

    private static func lastActivity(project: URL, modules: URL) -> Date {
        let probes = ["package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "src", ".git",
                      "pyproject.toml", "requirements.txt", "uv.lock", "poetry.lock", "Cargo.toml", "Cargo.lock"]
            .map { project.appendingPathComponent($0) } + [project, modules]
        return probes.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max() ?? .distantPast
    }

    private static func prettyDerived(_ name: String) -> String {
        if let r = name.range(of: "-", options: .backwards), name.distance(from: r.upperBound, to: name.endIndex) >= 20 {
            return String(name[..<r.lowerBound])
        }
        return name
    }

    static func appName(forBundleID id: String) -> String? {
        guard id.contains("."), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return url.deletingPathExtension().lastPathComponent
    }
}
