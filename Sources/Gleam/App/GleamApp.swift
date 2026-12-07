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

    init() {
        junk = JunkModel()
        large = LargeFilesModel()
        lens = SpaceLensModel()
        apps = UninstallerModel()
        dups = DuplicatesModel()
        perf = PerformanceModel()
        smart = SmartCareModel(junk: junk, large: large, apps: apps, perf: perf)
        organizer = OrganizerModel()
    }

    func refreshPermissions() { hasFullDiskAccess = Permissions.hasFullDiskAccess }
}
