import SwiftUI
import AppKit

/// Live memory per app, like Force Quit, plus the RAM and swap picture.
/// Refreshes every 3 seconds, and only while the Memory tab is on screen.
@MainActor
final class MemoryModel: ObservableObject {
    @Published var summary = MemorySummary()
    @Published var apps: [AppMemory] = []
    @Published var background: [AppMemory] = []
    @Published var loaded = false
    @Published var error: String?

    private var timer: Timer?
    private var busy = false

    func start() {
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        let running = NSWorkspace.shared.runningApplications
        Task {
            let (s, r) = await offMain { (MemoryUsage.summary(), MemoryUsage.apps(running: running)) }
            summary = s
            apps = r.apps.filter { $0.footprint > 0 }
            background = Array(r.background.filter { $0.footprint >= 50 << 20 }.prefix(12))
            loaded = true
            busy = false
        }
    }

    func quit(_ row: AppMemory, force: Bool) {
        guard let app = row.app, !app.isTerminated else { return }
        let ok = force ? app.forceTerminate() : app.terminate()
        if !ok { error = "\(row.name) didn't quit. It may be showing a dialog, or it may need Force Quit." }
        refreshSoon()
    }

    /// Stops one background process with SIGTERM, if it is still the same
    /// process (same command) and it belongs to you.
    func stop(_ p: ProcessMemory) {
        guard MemoryUsage.commandLine(p.id) == p.command else {
            error = "That process has already ended."
            refreshSoon()
            return
        }
        if kill(p.id, SIGTERM) != 0 {
            error = errno == EPERM ? "That process belongs to macOS or another user, so Gleam can't stop it."
                                   : "That process couldn't be stopped."
        }
        refreshSoon()
    }

    private func refreshSoon() {
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            refresh()
        }
    }
}

struct MemoryPanel: View {
    @ObservedObject var model: MemoryModel
    @State private var confirmForce: AppMemory?
    @State private var expanded: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summaryCard
                if model.loaded {
                    section("APPS · \(model.apps.count)") {
                        let top = model.apps.first?.footprint ?? 1
                        ForEach(model.apps) { row in
                            AppMemoryRow(row: row, top: top, total: model.summary.total,
                                         onQuit: { model.quit(row, force: false) },
                                         onForceQuit: { confirmForce = row })
                        }
                    }
                    if !model.background.isEmpty {
                        section("BACKGROUND PROCESSES · NOT PART OF AN APP") {
                            let top = model.apps.first?.footprint ?? 1
                            ForEach(model.background) { group in
                                BackgroundRow(group: group, top: top, total: model.summary.total,
                                              expanded: Binding(get: { expanded.contains(group.name) },
                                                                set: { if $0 { expanded.insert(group.name) } else { expanded.remove(group.name) } }),
                                              onStop: { model.stop($0) })
                            }
                        }
                    }
                    Text("Memory is what each app and all its helper processes use right now, the same number Force Quit shows. Processes that belong to macOS or other users aren't listed.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                        .padding(.horizontal, 6)
                } else {
                    ProgressView().controlSize(.small).tint(.white).frame(maxWidth: .infinity).padding(30)
                }
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 18)
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .alert(confirmForce.map { "Force quit \($0.name)?" } ?? "",
               isPresented: Binding(get: { confirmForce != nil }, set: { if !$0 { confirmForce = nil } }),
               presenting: confirmForce) { row in
            Button("Force Quit", role: .destructive) { model.quit(row, force: true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Unsaved changes in it will be lost.")
        }
        .alert("Couldn't do that", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 10.5, weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.55))
                .padding(.leading, 6)
            VStack(spacing: 1) { content() }.padding(6).glass(16)
        }
    }

    // MARK: Summary

    private var summaryCard: some View {
        let s = model.summary
        let parts: [(String, UInt64, Color)] = [
            ("App", s.app, Color(red: 1, green: 0.72, blue: 0.3)),
            ("Wired", s.wired, Color(red: 1, green: 0.42, blue: 0.42)),
            ("Compressed", s.compressed, Color(red: 0.75, green: 0.55, blue: 1)),
            ("Cached files", s.cached, Color.white.opacity(0.45)),
            ("Free", s.free, Color.white.opacity(0.12)),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(s.used.memory) used").font(.system(size: 22, weight: .bold))
                    Text("of \(s.total.memory) physical memory").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                pressureBadge(s.pressure)
            }
            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    ForEach(parts.indices, id: \.self) { i in
                        let w = s.total > 0 ? geo.size.width * CGFloat(Double(parts[i].1) / Double(s.total)) : 0
                        Rectangle().fill(parts[i].2).frame(width: max(0, w - 1.5))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .frame(height: 14)
            HStack(spacing: 14) {
                ForEach(parts.indices, id: \.self) { i in
                    HStack(spacing: 5) {
                        Circle().fill(parts[i].2).frame(width: 8, height: 8)
                        Text(parts[i].0).foregroundStyle(.white.opacity(0.65))
                        Text(parts[i].1.memory).fontWeight(.semibold)
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5))
            Divider().overlay(Color.white.opacity(0.15))
            HStack(spacing: 10) {
                Image(systemName: "arrow.left.arrow.right.square").font(.system(size: 15))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Swap: \(s.swapUsed.memory) of \(s.swapTotal.memory) used").font(.system(size: 13, weight: .semibold))
                    Text(swapNote(s)).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                if s.swapTotal > 0 {
                    ProgressView(value: Double(s.swapUsed), total: Double(s.swapTotal))
                        .tint(s.swapUsed > s.swapTotal / 2 ? .orange : .white).frame(width: 140)
                }
            }
        }
        .padding(18)
        .glass(18)
    }

    private func swapNote(_ s: MemorySummary) -> String {
        if s.swapUsed == 0 { return "Nothing is swapped out to disk." }
        return "Memory that didn't fit in RAM and was written to disk. It makes switching apps slow; quitting the biggest apps below shrinks it."
    }

    private func pressureBadge(_ level: Int) -> some View {
        let (text, color): (String, Color) = level >= 4 ? ("Pressure: Critical", .red) : level >= 2 ? ("Pressure: High", .orange) : ("Pressure: Normal", .green)
        return Text(text).font(.system(size: 11, weight: .bold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.4)))
            .overlay(Capsule().strokeBorder(color.opacity(0.7)))
    }
}

private struct MemoryBar: View {
    let value: UInt64
    let top: UInt64

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(Color.white.opacity(0.75))
                    .frame(width: geo.size.width * CGFloat(min(1, Double(value) / Double(max(top, 1)))))
            }
        }
        .frame(width: 110, height: 5)
    }
}

private struct AppMemoryRow: View {
    let row: AppMemory
    let top: UInt64
    let total: UInt64
    let onQuit: () -> Void
    let onForceQuit: () -> Void

    private var isGleam: Bool { row.id == ProcessInfo.processInfo.processIdentifier }

    var body: some View {
        HStack(spacing: 12) {
            if let url = row.bundleURL { FileIcon(url: url, size: 30) } else { Image(systemName: "app").frame(width: 30) }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(row.pids.count == 1 ? "1 process" : "\(row.pids.count) processes")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 8)
            MemoryBar(value: row.footprint, top: top)
            VStack(alignment: .trailing, spacing: 1) {
                Text(row.footprint.memory).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                Text(String(format: "%.0f%% of RAM", Double(row.footprint) / Double(max(total, 1)) * 100))
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
            }
            .frame(width: 90, alignment: .trailing)
            Group {
                if isGleam || !row.isMine {
                    Color.clear
                } else {
                    HStack(spacing: 4) {
                        Button("Quit", action: onQuit).buttonStyle(PillButtonStyle(compact: true))
                        Menu {
                            Button("Force Quit…", role: .destructive, action: onForceQuit)
                            if let url = row.bundleURL {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).fixedSize()
                    }
                }
            }
            .frame(width: 96, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}

private struct BackgroundRow: View {
    let group: AppMemory
    let top: UInt64
    let total: UInt64
    @Binding var expanded: Bool
    let onStop: (ProcessMemory) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold)).frame(width: 12).opacity(0.7)
                Image(systemName: "terminal").font(.system(size: 14)).frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.1)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(group.pids.count == 1 ? "1 process" : "\(group.pids.count) processes")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 8)
                MemoryBar(value: group.footprint, top: top)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(group.footprint.memory).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    Text(String(format: "%.0f%% of RAM", Double(group.footprint) / Double(max(total, 1)) * 100))
                        .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(width: 90, alignment: .trailing)
                Color.clear.frame(width: 96)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
            .onTapGesture { expanded.toggle() }

            if expanded {
                VStack(spacing: 0) {
                    ForEach(group.processes) { p in
                        HStack(spacing: 10) {
                            Text(p.command).font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75)).lineLimit(1).truncationMode(.middle)
                                .help(p.command)
                            Spacer(minLength: 8)
                            Text("pid \(p.id)").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45)).monospacedDigit()
                            Text(p.footprint.memory).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                .frame(width: 80, alignment: .trailing)
                            Group {
                                if group.isMine {
                                    Button("Stop") { onStop(p) }.buttonStyle(PillButtonStyle(compact: true))
                                        .help("Sends it a polite quit signal (SIGTERM)")
                                } else { Color.clear }
                            }
                            .frame(width: 60, alignment: .trailing)
                        }
                        .padding(.leading, 64).padding(.trailing, 46).padding(.vertical, 4)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}
