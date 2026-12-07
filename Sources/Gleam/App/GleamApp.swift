import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Gleam keeps running in the menu bar after its window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct GleamApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore()
    @StateObject private var monitor = SystemMonitor()

    var body: some Scene {
        Window("Gleam", id: "main") {
            RootView()
                .environmentObject(store)
                .environmentObject(monitor)
                .frame(minWidth: 1080, minHeight: 700)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 780)
        .commands { CommandGroup(replacing: .newItem) {} }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(store)
                .environmentObject(monitor)
                .preferredColorScheme(.dark)
        } label: {
            Image(systemName: "sparkles")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }
}

/// Holds one model per tool, so results survive switching between tools.
@MainActor
final class AppStore: ObservableObject {
    @Published var module: Module = .smartCare
    @Published var hasFullDiskAccess = Permissions.hasFullDiskAccess

    let junk: JunkModel
    let large: LargeFilesModel
    let lens: SpaceLensModel
    let apps: UninstallerModel
    let dups: DuplicatesModel
    let perf: PerformanceModel
    let smart: SmartCareModel
    let organizer: OrganizerModel
    let privacy = JunkModel(
        module: .privacy,
        texts: .init(found: { "\($0.bytes) of browsing data found" },
                     none: "No browsing data found",
                     subtitle: "Only caches start selected. Pick history, cookies or recent items to clear them too.",
                     emptyTitle: "Nothing to clear",
                     cleaned: { "Cleared \($0.count) items" }),
        scanner: { PrivacyScanner.scan(token: $0, report: $1) },
        companions: PrivacyScanner.companions,
        // The recent-items menus are cached by this daemon; it restarts on its own.
        afterClean: { _ = Shell.run("/usr/bin/killall sharedfilelistd") })
    let extensions = ExtensionsModel()
    let trashWatcher = AppTrashWatcher()
    private let alerts = SystemAlerts()
    /// Opens the main window, captured from a view's environment at launch so
    /// notification clicks can bring the window back after it was closed.
    var openMain: (() -> Void)?

    init() {
        UserDefaults.standard.register(defaults: [
            AppTrashWatcher.enabledKey: true, SystemAlerts.diskKey: true, SystemAlerts.memoryKey: true,
        ])
        junk = JunkModel()
        large = LargeFilesModel()
        lens = SpaceLensModel()
        apps = UninstallerModel()
        dups = DuplicatesModel()
        perf = PerformanceModel()
        smart = SmartCareModel(junk: junk, large: large, apps: apps, perf: perf)
        organizer = OrganizerModel()
        Notifier.shared.setUp()
        Notifier.shared.onAction = { [weak self] category, action, info in self?.handle(category, action, info) }
        trashWatcher.start()
        alerts.start()
    }

    private func handle(_ category: String, _ action: String, _ info: [String: String]) {
        switch (category, action) {
        case ("leftovers", "remove"):
            if let id = info["bundleID"] { trashWatcher.remove(id) }
        case ("leftovers", _):
            show(.uninstaller)
        case ("memory", _):
            perf.tab = .memory
            if perf.phase == .idle { perf.scan() }
            show(.performance)
        case ("disk", _):
            show(.smartCare)
        default:
            show(module)
        }
    }

    func show(_ m: Module) {
        module = m
        openMain?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshPermissions() { hasFullDiskAccess = Permissions.hasFullDiskAccess }
}
