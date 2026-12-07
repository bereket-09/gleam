import SwiftUI
import AppKit

struct MenuBarView: View {
    @EnvironmentObject private var monitor: SystemMonitor
    @EnvironmentObject private var store: AppStore
    @Environment(\.openWindow) private var openWindow
    @State private var freeingRAM = false
    @State private var ramMessage: String?

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Image(systemName: "sparkles")
                Text("Gleam").font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                Button("Open Gleam") { open(.smartCare) }.buttonStyle(PillButtonStyle(compact: true))
            }
            HStack(spacing: 6) {
                StatRing(title: "CPU", value: monitor.cpu, caption: "\(Int(monitor.cpu * 100))% busy", color: Color(hex: 0x6CC1FF))
                StatRing(title: "Memory", value: monitor.memFraction, caption: "\(monitor.memUsed.bytes) used", color: Color(hex: 0xFF7AC1))
                StatRing(title: "Disk", value: monitor.diskUsedFraction, caption: "\(monitor.diskFree.bytes) free", color: Color(hex: 0x5EF0B4))
                if let battery = monitor.battery {
                    StatRing(title: "Battery", value: Double(battery) / 100,
                             caption: monitor.charging ? "Charging" : "\(battery)%", color: Color(hex: 0xFFD166))
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "trash.fill").frame(width: 28, height: 28).background(Circle().fill(Color.white.opacity(0.12)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Trash").font(.system(size: 12.5, weight: .semibold))
                    Text(monitor.trashSize.bytes).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                EmptyTrashButton()
            }
            .padding(10).glass(12)
            MenuOrphans(watcher: store.trashWatcher) { open(.uninstaller) }
            HStack(spacing: 8) {
                Button {
                    freeUpRAM()
                } label: {
                    HStack(spacing: 6) {
                        if freeingRAM { ProgressView().controlSize(.mini).tint(.white) } else { Image(systemName: "memorychip") }
                        Text(ramMessage ?? "Free Up RAM")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle())
                .disabled(freeingRAM)
                Button { open(.junk) } label: {
                    Label("Clean Junk", systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle())
            }
            Divider().overlay(Color.white.opacity(0.15))
            HStack {
                SettingsLink { Text("Settings…") }.buttonStyle(.plain).font(.system(size: 12))
                Spacer()
                Button("Quit Gleam") { NSApp.terminate(nil) }.buttonStyle(.plain).font(.system(size: 12))
            }
            .foregroundStyle(.white.opacity(0.75))
        }
        .padding(16)
        .frame(width: 360)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: Module.smartCare.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func open(_ module: Module) {
        store.module = module
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func freeUpRAM() {
        Task {
            freeingRAM = true
            let before = SystemMonitor.memoryUsed()
            let r = await offMain { Shell.runAsAdmin("/usr/sbin/purge") }
            let after = SystemMonitor.memoryUsed()
            freeingRAM = false
            ramMessage = r.status == 0 ? "Freed \((before > after ? before - after : 0).bytes)" : "Cancelled"
            monitor.refresh()
        }
    }
}

/// "Slack left 300 MB behind" in the menu bar, for apps dragged to the Trash.
private struct MenuOrphans: View {
    @ObservedObject var watcher: AppTrashWatcher
    let review: () -> Void

    var body: some View {
        ForEach(watcher.orphans.prefix(2)) { o in
            HStack(spacing: 10) {
                Image(systemName: "trash.circle.fill").font(.system(size: 22))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(o.name) left \(o.size.bytes) behind").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text("Its support files are still in ~/Library").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Button("Review", action: review).buttonStyle(PillButtonStyle(compact: true))
                Button("Remove") { watcher.remove(o.bundleID) }.buttonStyle(PillButtonStyle(prominent: true, compact: true))
            }
            .padding(10).glass(12)
        }
    }
}

private struct StatRing: View {
    let title: String
    let value: Double
    let caption: String
    let color: Color

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: max(0.01, min(value, 1)))
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((value * 100).rounded()))%").font(.system(size: 12, weight: .bold, design: .rounded))
            }
            .frame(width: 56, height: 56)
            .animation(.easeInOut(duration: 0.6), value: value)
            Text(title).font(.system(size: 11, weight: .semibold))
            Text(caption).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}
