import AppKit

/// Browsing traces per browser, plus the recent-items lists macOS keeps.
/// Caches start selected; history, cookies and the rest are left for the user
/// to pick, because clearing them signs you out or loses autocomplete.
/// Passwords, bookmarks, saved cards and open tabs are never listed.
enum PrivacyScanner {
    private struct Chromium {
        let name: String
        let bundleID: String
        let support: String     // under ~/Library/Application Support
        let cache: String       // under ~/Library/Caches
    }

    private static let chromium = [
        Chromium(name: "Google Chrome", bundleID: "com.google.Chrome", support: "Google/Chrome", cache: "Google/Chrome"),
        Chromium(name: "Arc", bundleID: "company.thebrowser.Browser", support: "Arc/User Data", cache: "Arc/User Data"),
        Chromium(name: "Brave", bundleID: "com.brave.Browser", support: "BraveSoftware/Brave-Browser", cache: "BraveSoftware/Brave-Browser"),
        Chromium(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", support: "Microsoft Edge", cache: "Microsoft Edge"),
        Chromium(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", support: "Vivaldi", cache: "Vivaldi"),
        Chromium(name: "Chromium", bundleID: "org.chromium.Chromium", support: "Chromium", cache: "Chromium"),
    ]

    /// SQLite side files that go with a database.
    static func companions(_ url: URL) -> [URL] {
        ["-journal", "-wal", "-shm"].map { URL(fileURLWithPath: url.path + $0) }
    }

    static func scan(token: CancelToken, report: Reporter) -> [JunkCategory] {
        let home = FileScan.home
        func lib(_ p: String) -> URL { home.appendingPathComponent("Library/" + p) }
        var plan: [(JunkCategory, [FileItem])] = []

        func item(_ url: URL, _ name: String, _ detail: String, selected: Bool) -> FileItem? {
            FileScan.exists(url) ? FileItem(url: url, name: name, detail: detail, selected: selected) : nil
        }

        // Safari
        report.post("Looking at Safari…", force: true)
        var safari: [FileItem?] = [
            item(lib("Safari/History.db"), "Browsing history", "Sites you visited", selected: false),
            item(lib("Safari/Downloads.plist"), "Download history", "The Downloads list (not the files)", selected: false),
            item(lib("Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"), "Cookies", "Signs you out of websites", selected: false),
            item(lib("Cookies/Cookies.binarycookies"), "Cookies (older Safari)", "Signs you out of websites", selected: false),
            item(lib("Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"), "Cache", "Saved copies of pages and images", selected: true),
            item(lib("Caches/com.apple.Safari"), "Cache", "Saved copies of pages and images", selected: true),
        ]
        safari.append(item(lib("Safari/LastSession.plist"), "Last session", "Tabs Safari reopens after a restart", selected: false))
        plan.append((JunkCategory(id: "safari", title: "Safari", subtitle: "History, cookies and cache",
                                  icon: "safari", appBundleID: "com.apple.Safari"), safari.compactMap { $0 }))

        // Chromium browsers, one category each, with every profile.
        for b in chromium {
            let root = lib("Application Support/" + b.support)
            guard FileScan.exists(root) else { continue }
            report.post("Looking at \(b.name)…", force: true)
            let names = profileNames(root)
            var items: [FileItem] = []
            for profile in FileScan.children(of: root) where isProfile(profile) {
                let p = profile.lastPathComponent
                let label = names[p].map { "\($0) · " } ?? (p == "Default" ? "" : "\(p) · ")
                let cookies = FileScan.exists(profile.appendingPathComponent("Network/Cookies"))
                    ? profile.appendingPathComponent("Network/Cookies") : profile.appendingPathComponent("Cookies")
                items += [
                    item(profile.appendingPathComponent("History"), label + "Browsing & download history", "Sites you visited and files you downloaded", selected: false),
                    item(cookies, label + "Cookies", "Signs you out of websites", selected: false),
                    item(profile.appendingPathComponent("Visited Links"), label + "Visited links", "Which links show as visited", selected: false),
                    item(profile.appendingPathComponent("Top Sites"), label + "Top sites", "The most-visited tiles", selected: false),
                    item(profile.appendingPathComponent("Shortcuts"), label + "Address bar suggestions", "What you typed into the address bar", selected: false),
                ].compactMap { $0 }
                let cache = lib("Caches/" + b.cache + "/" + p)
                if let c = item(cache, label + "Cache", "Saved copies of pages and images", selected: true) { items.append(c) }
            }
            plan.append((JunkCategory(id: b.bundleID, title: b.name, subtitle: "History, cookies and cache of every profile",
                                      icon: "globe", appBundleID: b.bundleID), items))
        }

        // Firefox: places.sqlite also holds bookmarks, so history isn't offered.
        let firefox = lib("Application Support/Firefox/Profiles")
        if FileScan.exists(firefox) {
            var items: [FileItem] = []
            for profile in FileScan.children(of: firefox) where FileScan.isDirectory(profile) {
                let p = profile.lastPathComponent.split(separator: ".").last.map(String.init) ?? profile.lastPathComponent
                items += [
                    item(profile.appendingPathComponent("cookies.sqlite"), "\(p) · Cookies", "Signs you out of websites", selected: false),
                    item(profile.appendingPathComponent("formhistory.sqlite"), "\(p) · Form history", "What you typed into forms and search boxes", selected: false),
                    item(lib("Caches/Firefox/Profiles/" + profile.lastPathComponent), "\(p) · Cache", "Saved copies of pages and images", selected: true),
                ].compactMap { $0 }
            }
            plan.append((JunkCategory(id: "firefox", title: "Firefox", subtitle: "Cookies, form history and cache (history lives with bookmarks, so it stays)",
                                      icon: "flame", appBundleID: "org.mozilla.firefox"), items))
        }

        // macOS recent items
        let lists = lib("Application Support/com.apple.sharedfilelist")
        var recents: [FileItem] = []
        if let i = item(lists.appendingPathComponent("com.apple.LSSharedFileList.ApplicationRecentDocuments"),
                        "Recent documents of each app", "The File → Open Recent menus", selected: false) { recents.append(i) }
        for (file, name, detail) in [
            ("com.apple.LSSharedFileList.RecentDocuments", "Recent documents", "Apple menu → Recent Items"),
            ("com.apple.LSSharedFileList.RecentApplications", "Recent applications", "Apple menu → Recent Items"),
            ("com.apple.LSSharedFileList.RecentServers", "Recent servers", "Finder → Connect to Server"),
            ("com.apple.LSSharedFileList.RecentHosts", "Recent hosts", "Network computers you connected to"),
        ] {
            for ext in ["sfl4", "sfl3", "sfl2"] {
                if let i = item(lists.appendingPathComponent("\(file).\(ext)"), name, detail, selected: false) { recents.append(i); break }
            }
        }
        plan.append((JunkCategory(id: "recents", title: "Recent Items", subtitle: "Lists of recently opened documents, apps and servers",
                                  icon: "clock.arrow.circlepath"), recents))

        // Measure everything at once.
        let all = plan.flatMap { $0.1 }
        let sizes = FileScan.sizes(of: all.map(\.url), token: token, report: report)
        var index = 0
        var out: [JunkCategory] = []
        for (category, items) in plan {
            var c = category
            for var i in items {
                i.size = sizes[index] + companions(i.url).reduce(0) { $0 + FileScan.size(of: $1) }
                index += 1
                if i.size > 0 || i.url.pathExtension.hasPrefix("sfl") { c.items.append(i) }
            }
            if !c.items.isEmpty { out.append(c) }
        }
        return out
    }

    private static func isProfile(_ url: URL) -> Bool {
        let n = url.lastPathComponent
        return (n == "Default" || n.hasPrefix("Profile ")) && FileScan.isDirectory(url)
    }

    /// Profile display names from Chromium's "Local State" file.
    private static func profileNames(_ root: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("Local State")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (dir, info) in cache {
            if let name = (info as? [String: Any])?["name"] as? String, !name.isEmpty { out[dir] = name }
        }
        return out
    }
}
