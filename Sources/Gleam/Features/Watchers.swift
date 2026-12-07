import SwiftUI
import AppKit

/// An app the user dragged to the Trash, with the support files it left in ~/Library.
struct OrphanedApp: Identifiable {
    var id: String { bundleID }
    let name: String
    let bundleID: String
    var items: [FileItem]

    var size: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedSize: Int64 { items.reduce(0) { $0 + ($1.selected ? $1.size : 0) } }
}

/// Watches the Trash for apps dragged there by hand and offers to remove what
/// they left behind, the way AppCleaner does. Uses one kqueue source on
/// ~/.Trash, so it costs nothing while nothing changes.
@MainActor
final class AppTrashWatcher: ObservableObject {
    static let enabledKey = "watchTrashedApps"

    @Published var orphans: [OrphanedApp] = []
    @Published var lastResult: String?

    private var watcher: FolderWatcher?
    private var known: Set<String> = []
    private var pending: Task<Void, Never>?

    func start() {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey), watcher == nil else { return }
        Task {
            known = Set(await offMain { Self.trashedApps() }.map(\.path))
            let w = FolderWatcher { [weak self] _ in self?.changed() }
            w.watch(["~/.Trash"])
            watcher = w
        }
    }

    func stop() {
        watcher = nil
        pending?.cancel()
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() } else { stop() }
    }

    private func changed() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await check()
        }
    }

    private func check() async {
        let now = await offMain { Self.trashedApps() }
        let new = now.filter { !known.contains($0.path) }
        known = Set(now.map(\.path))
        guard !new.isEmpty else { return }
        let found = await offMain { () -> [OrphanedApp] in
            let installed = AppScanner.installedApps().map(\.bundleID)
            return new.compactMap { Self.orphan(at: $0, installed: installed) }
        }
        for o in found {
            orphans.removeAll { $0.bundleID == o.bundleID }
            orphans.insert(o, at: 0)
            Notifier.shared.post(id: "leftovers-\(o.bundleID)", title: "\(o.name) left \(o.size.bytes) behind",
                                 body: "You moved \(o.name) to the Trash, but its caches and settings are still in your Library.",
                                 category: "leftovers", info: ["bundleID": o.bundleID])
        }
    }

    nonisolated static func trashedApps() -> [URL] {
        FileScan.children(of: Remover.trashURL).filter { $0.pathExtension == "app" }
    }

    nonisolated static func orphan(at url: URL, installed: [String]) -> OrphanedApp? {
        guard let id = Bundle(url: url)?.bundleIdentifier, !id.hasPrefix("com.apple."), id != Bundle.main.bundleIdentifier else { return nil }
        let name = (Bundle(url: url)?.infoDictionary?["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let app = InstalledApp(url: url, name: name, bundleID: id, version: "", size: nil, lastUsed: nil, isProtected: false)
        // leftovers() returns nothing while another copy with this ID is still installed.
        let items = AppScanner.leftovers(for: app, otherIDs: installed)
        return items.isEmpty ? nil : OrphanedApp(name: name, bundleID: id, items: items)
    }

    /// Removes the selected leftovers of one app. `onlyExact` is the
    /// notification button: it never touches the looser, unselected matches.
    func remove(_ bundleID: String) {
        guard let o = orphans.first(where: { $0.bundleID == bundleID }) else { return }
        let items = o.items.filter(\.selected)
        orphans.removeAll { $0.bundleID == bundleID }
        guard !items.isEmpty else { return }
        Task {
            let r = await offMain { Remover.remove(items) }
            lastResult = r.failures.isEmpty
                ? "Removed \(r.freed.bytes) left by \(o.name)."
                : "Removed \(r.count) of \(items.count) files left by \(o.name). \(r.failures.first ?? "")"
        }
    }

    func dismiss(_ bundleID: String) { orphans.removeAll { $0.bundleID == bundleID } }

    func toggle(_ bundleID: String, _ url: URL) {
        guard let i = orphans.firstIndex(where: { $0.bundleID == bundleID }),
              let j = orphans[i].items.firstIndex(where: { $0.url == url }) else { return }
        orphans[i].items[j].selected.toggle()
    }
}

/// Shown on top of the Uninstaller: leftovers of apps dragged to the Trash.
struct OrphanBanner: View {
    @ObservedObject var watcher: AppTrashWatcher
    @State private var open: String?

    var body: some View {
        if !watcher.orphans.isEmpty || watcher.lastResult != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let msg = watcher.lastResult {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(msg).font(.system(size: 12.5))
                        Spacer()
                        Button("OK") { watcher.lastResult = nil }.buttonStyle(PillButtonStyle(compact: true))
                    }
                }
                ForEach(watcher.orphans) { o in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: "trash.circle.fill").font(.system(size: 22))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(o.name) is in the Trash, but left \(o.size.bytes) behind").font(.system(size: 13, weight: .semibold))
                                Text("\(o.items.count) support files in ~/Library").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
                            }
                            Spacer()
                            Button(open == o.id ? "Hide" : "Review") { open = open == o.id ? nil : o.id }
                                .buttonStyle(PillButtonStyle(compact: true))
                            Button("Remove \(o.selectedSize.bytes)") { watcher.remove(o.bundleID) }
                                .buttonStyle(PillButtonStyle(prominent: true, compact: true))
                                .disabled(o.selectedSize == 0)
                            Button { watcher.dismiss(o.bundleID) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).help("Keep these files")
                        }
                        if open == o.id {
                            VStack(spacing: 1) {
                                ForEach(o.items) { item in
                                    HStack(spacing: 10) {
                                        CheckCircle(state: item.selected ? .on : .off) { watcher.toggle(o.bundleID, item.url) }
                                        FileIcon(url: item.url, size: 20)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                                            Text(item.detail ?? "").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                                        }
                                        Spacer()
                                        Text(item.size.bytes).font(.system(size: 11.5)).monospacedDigit()
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                }
                            }
                            .padding(.leading, 32)
                        }
                    }
                }
            }
            .padding(14)
            .glass(14, fill: 0.14)
            .padding(.horizontal, 32)
            .padding(.top, 14)
        }
    }
}

/// Low-disk and memory warnings. Checks every 30 seconds; each warning is
/// posted at most once per quiet period so it never nags.
@MainActor
final class SystemAlerts {
    static let diskKey = "alerts.disk"
    static let memoryKey = "alerts.memory"

    private var timer: Timer?
    private var lastDisk: Date = .distantPast
    private var lastMemory: Date = .distantPast
    private var highPressureChecks = 0
    private var busy = false

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    private func check() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.diskKey) { checkDisk() }
        if defaults.bool(forKey: Self.memoryKey) { checkMemory() }
    }

    private func checkDisk() {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        guard let free = v?.volumeAvailableCapacityForImportantUsage, let total = v?.volumeTotalCapacity, total > 0 else { return }
        let low = free < 10_000_000_000 || Double(free) / Double(total) < 0.05
        // Warn again only after 6 hours, or after space was freed and ran out again.
        if !low {
            if free > 15_000_000_000 { lastDisk = .distantPast }
            return
        }
        guard Date().timeIntervalSince(lastDisk) > 6 * 3600 else { return }
        lastDisk = Date()
        Notifier.shared.post(id: "disk", title: "Your disk is almost full",
                             body: "Only \(free.bytes) is free. Gleam can show you what to clear.", category: "disk")
    }

    private func checkMemory() {
        let s = MemoryUsage.summary()
        highPressureChecks = s.pressure >= 2 ? highPressureChecks + 1 : 0
        // Pressure has to stay high for a minute, and a warning comes at most every 30 minutes.
        guard highPressureChecks >= 2, !busy, Date().timeIntervalSince(lastMemory) > 30 * 60 else { return }
        busy = true
        let running = NSWorkspace.shared.runningApplications
        Task {
            let top = await offMain { MemoryUsage.apps(running: running).apps.first }
            busy = false
            lastMemory = Date()
            var body = s.swapUsed > 0 ? "\(s.swapUsed.memory) is swapped to disk, which slows your Mac." : "Your Mac is short of memory."
            if let top { body += " \(top.name) is using the most: \(top.footprint.memory)." }
            Notifier.shared.post(id: "memory", title: s.pressure >= 4 ? "Memory is critically low" : "Memory is running low",
                                 body: body, category: "memory")
        }
    }
}
