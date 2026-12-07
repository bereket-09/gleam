import SwiftUI
import AppKit

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            ModuleBackground(module: store.module).ignoresSafeArea()
            HStack(spacing: 0) {
                Sidebar()
                Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
                ZStack(alignment: .topTrailing) {
                    content
                        .id(store.module)
                        .transition(.opacity)
                    if !store.hasFullDiskAccess {
                        FDABanner().padding(.top, 12).padding(.trailing, 18)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .tint(.white)
        .animation(.easeInOut(duration: 0.3), value: store.module)
        .onAppear { store.openMain = { [openWindow] in openWindow(id: "main") } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshPermissions()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.module {
        case .smartCare:
            SmartCareView(model: store.smart, junk: store.junk, large: store.large, apps: store.apps, perf: store.perf)
        case .junk: JunkView(model: store.junk)
        case .privacy: JunkView(model: store.privacy)
        case .extensions: ExtensionsView(model: store.extensions)
        case .performance: PerformanceView(model: store.perf)
        case .uninstaller:
            VStack(spacing: 0) {
                OrphanBanner(watcher: store.trashWatcher)
                UninstallerView(model: store.apps)
            }
        case .spaceLens: SpaceLensView(model: store.lens)
        case .largeFiles: LargeFilesView(model: store.large)
        case .duplicates: DuplicatesView(model: store.dups)
        case .organizer: OrganizerView(model: store.organizer)
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var monitor: SystemMonitor

    private struct Group: Identifiable {
        let id: String
        let modules: [Module]
    }

    private var groups: [Group] {
        var out: [Group] = []
        for m in Module.allCases {
            let key = m.section ?? ""
            if let i = out.firstIndex(where: { $0.id == key }) {
                out[i] = Group(id: key, modules: out[i].modules + [m])
            } else {
                out.append(Group(id: key, modules: [m]))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 46)
            ForEach(groups) { group in
                if !group.id.isEmpty {
                    Text(group.id.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.9)
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.horizontal, 10)
                        .padding(.top, 16)
                        .padding(.bottom, 5)
                }
                ForEach(group.modules) { m in
                    SidebarRow(module: m, selected: store.module == m) { store.module = m }
                }
            }
            Spacer()
            diskFooter
        }
        .padding(.horizontal, 12)
        .frame(width: 232)
        .background(Color.black.opacity(0.22))
    }

    private var diskFooter: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive.fill").font(.system(size: 11))
                Text("Macintosh HD").font(.system(size: 12, weight: .semibold))
            }
            GeometryReader { geo in
                Capsule().fill(Color.white.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(LinearGradient(colors: [store.module.accent, .white], startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * monitor.diskUsedFraction)
                    }
            }
            .frame(height: 5)
            Text("\(monitor.diskFree.bytes) free of \(monitor.diskTotal.bytes)")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
        }
        .padding(12)
        .glass(12, fill: 0.06)
        .padding(.bottom, 16)
    }
}

private struct SidebarRow: View {
    let module: Module
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: module.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LinearGradient(colors: [module.accent, module.colors[1]], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
                    .shadow(color: module.accent.opacity(0.4), radius: 4, y: 2)
                Text(module.title).font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(selected ? 0.16 : (hover ? 0.07 : 0))))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct FDABanner: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield.fill").foregroundStyle(.yellow)
            Text("Grant Full Disk Access for a complete scan").font(.system(size: 12, weight: .medium))
            Button("Open Settings") { Permissions.openFullDiskAccessSettings() }
                .buttonStyle(PillButtonStyle(compact: true))
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5)
        .background(Capsule().fill(Color.black.opacity(0.3)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
    }
}
