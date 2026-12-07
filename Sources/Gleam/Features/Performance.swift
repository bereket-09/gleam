import SwiftUI
import AppKit

enum PerfTab: String, CaseIterable, Identifiable {
    case memory = "Memory"
    case maintenance = "Maintenance"
    case background = "Background Items"
    var id: String { rawValue }
}

@MainActor
final class PerformanceModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var tab: PerfTab = .memory
    let memory = MemoryModel()
    @Published var tasks = MaintenanceTask.all
    @Published var items: [LaunchItem] = []
    @Published var status = ""
    @Published var outcomes: [(String, Bool)] = []
    @Published var ramFreed: UInt64 = 0
    @Published var error: String?
    @Published var busyItem: URL?

    var selectedTasks: [MaintenanceTask] { tasks.filter(\.selected) }

    func scan() { Task { await runScan() } }

    func runScan() async {
        phase = .scanning
        status = "Reading launch agents and daemons…"
        items = await offMain { LaunchItems.load() }
        status = "Checking Docker…"
        let docker = await offMain { DockerCleanup.tasks() }
        tasks = MaintenanceTask.all + docker
        phase = .results
    }

    func reloadItems() async {
        items = await offMain { LaunchItems.load() }
    }

    func runMaintenance() {
        let chosen = selectedTasks
        Task {
            phase = .working
            outcomes = []
            let before = SystemMonitor.memoryUsed()
            let admin = chosen.filter(\.admin)
            if !admin.isEmpty {
                status = "Waiting for your administrator password…"
                // One password prompt for all of them, but each task reports its own
                // result: a failing task prints a marker instead of hiding behind the
                // exit status of the last one.
                let script = admin.enumerated()
                    .map { "(\($0.element.command)) >/dev/null 2>&1 || echo GLEAM_FAILED_\($0.offset)" }
                    .joined(separator: "; ") + "; echo GLEAM_DONE"
                let r = await offMain { Shell.runAsAdmin(script) }
                let words = Set(r.output.split(whereSeparator: \.isWhitespace).map(String.init))
                let ran = words.contains("GLEAM_DONE")
                for (i, task) in admin.enumerated() {
                    outcomes.append((task.title, ran && !words.contains("GLEAM_FAILED_\(i)")))
                }
                if !ran, r.output.contains("-128") || r.output.lowercased().contains("cancel") {
                    error = "Administrator tasks were skipped because the password dialog was cancelled."
                }
            }
            for task in chosen where !task.admin {
                status = task.title + "…"
                let r = await offMain { Shell.run(task.command) }
                outcomes.append((task.title, r.status == 0))
            }
            let after = SystemMonitor.memoryUsed()
            ramFreed = before > after ? before - after : 0
            phase = .done
        }
    }

    func setEnabled(_ item: LaunchItem, _ on: Bool) {
        Task {
            busyItem = item.url
            if let failure = await offMain({ LaunchItems.setEnabled(item, on) }) { error = failure }
            await reloadItems()
            busyItem = nil
        }
    }

    func remove(_ item: LaunchItem) {
        Task {
            busyItem = item.url
            let r = await offMain { LaunchItems.remove(item) }
            if let failure = r.failures.first { error = failure }
            await reloadItems()
            busyItem = nil
        }
    }
}

struct PerformanceView: View {
    @ObservedObject var model: PerformanceModel
    @State private var pendingRemoval: LaunchItem?
    @State private var confirmDestructive = false

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .performance) { model.scan() }
        case .scanning:
            ScanningScreen(module: .performance, status: model.status)
        case .results:
            results
        case .working:
            ScanningScreen(module: .performance, title: "Running maintenance…", status: model.status)
        case .done:
            DoneScreen(module: .performance,
                       headline: "Maintenance complete",
                       detail: doneDetail,
                       failures: model.outcomes.filter { !$0.1 }.map { "\($0.0) didn't finish" },
                       buttonTitle: "Back") { model.phase = .results }
        }
    }

    private var doneDetail: String {
        let ok = model.outcomes.filter(\.1).map(\.0)
        var text = ok.isEmpty ? "No tasks ran." : "Done: " + ok.joined(separator: ", ") + "."
        if model.ramFreed > 0 { text += " \(model.ramFreed.bytes) of memory freed." }
        return text
    }

    private var subtitle: String {
        switch model.tab {
        case .memory: return "Who is using your memory right now."
        case .maintenance: return "Routine tasks that keep macOS quick and tidy."
        case .background: return "Agents and daemons that start on their own, from \(model.items.count) launch files."
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: "Performance",
                          subtitle: subtitle) {
                HStack(spacing: 8) {
                    Picker("View", selection: $model.tab) {
                        ForEach(PerfTab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 340)
                    Button("Start Over") { model.phase = .idle }.buttonStyle(PillButtonStyle()).fixedSize()
                }
            }
            switch model.tab {
            case .memory: MemoryPanel(model: model.memory)
            case .maintenance: maintenance
            case .background: background
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .alert(pendingRemoval.map { "Remove \($0.label)?" } ?? "",
               isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { item in
            Button("Remove", role: .destructive) { model.remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It's stopped and its launch file goes to the Trash. The app that installed it may add it back.")
        }
    }

    private var maintenance: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach($model.tasks) { $task in
                        TaskCard(task: $task)
                    }
                }
                .padding(.horizontal, 32)
            }
            ActionFooter(info: "\(model.selectedTasks.count) tasks selected", buttonTitle: "Run",
                         enabled: !model.selectedTasks.isEmpty,
                         note: model.selectedTasks.contains(where: \.admin) ? "macOS will ask for your password" : nil) {
                if model.selectedTasks.contains(where: \.destructive) { confirmDestructive = true } else { model.runMaintenance() }
            }
        }
        .alert("Delete data for good?", isPresented: $confirmDestructive) {
            Button("Run", role: .destructive) { model.runMaintenance() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.selectedTasks.filter(\.destructive).map(\.title).joined(separator: ", ") + " deletes data that isn't in the Trash and can't be restored.")
        }
    }

    private var background: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(LaunchScope.allCases, id: \.self) { scope in
                        let list = model.items.filter { $0.scope == scope }
                        if !list.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(scope.rawValue.uppercased() + " · \(list.count)")
                                    .font(.system(size: 10.5, weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.55))
                                    .padding(.leading, 6)
                                VStack(spacing: 1) {
                                    ForEach(list) { item in
                                        LaunchRow(item: item, busy: model.busyItem == item.url,
                                                  onToggle: { model.setEnabled(item, $0) },
                                                  onRemove: { pendingRemoval = item })
                                    }
                                }
                                .padding(6)
                                .glass(16)
                            }
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 12)
            }
            HStack {
                Text("Login items added through System Settings are managed there.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Button("Open Login Items Settings") { Permissions.openLoginItemsSettings() }.buttonStyle(PillButtonStyle(compact: true))
            }
            .padding(.vertical, 18)
        }
    }
}

private struct TaskCard: View {
    @Binding var task: MaintenanceTask

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CheckCircle(state: task.selected ? .on : .off) { task.selected.toggle() }.padding(.top, 2)
            Image(systemName: task.icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Module.performance.accent.opacity(0.25)))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(task.title).font(.system(size: 14, weight: .semibold))
                    if task.admin {
                        Image(systemName: "lock.fill").font(.system(size: 10)).opacity(0.6).help("Needs your administrator password")
                    }
                    if task.destructive {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.yellow)
                            .help("Deletes data for good")
                    }
                }
                Text(task.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .glass(16, fill: task.selected ? 0.14 : 0.06, stroke: task.selected ? 0.26 : 0.1)
        .contentShape(Rectangle())
        .onTapGesture { task.selected.toggle() }
    }
}

private struct LaunchRow: View {
    let item: LaunchItem
    let busy: Bool
    let onToggle: (Bool) -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            FileIcon(url: item.appURL ?? item.url, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.label).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if item.running {
                        Text("RUNNING").font(.system(size: 9, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.green.opacity(0.35)))
                    }
                }
                Text(item.program.isEmpty ? item.url.tildePath : URL(fileURLWithPath: item.program).tildePath)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small).tint(.white) }
            Menu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                if item.scope == .user {
                    Button("Remove…", role: .destructive, action: onRemove)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).fixedSize()
            Toggle("", isOn: Binding(get: { !item.disabled }, set: onToggle))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .disabled(busy)
                .help(item.scope == .daemon ? "Needs your administrator password" : "Start automatically")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }
}
