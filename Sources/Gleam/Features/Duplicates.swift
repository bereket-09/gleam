import SwiftUI
import AppKit

@MainActor
final class DuplicatesModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var status = ""
    @Published var roots: [URL] = ["Downloads", "Documents", "Desktop"]
        .map { FileScan.home.appendingPathComponent($0) }
        .filter { FileScan.exists($0) }
    @Published var groups: [DupGroup] = []
    @Published var focus: UUID?
    @Published var result = RemovalResult()
    private var token: CancelToken?

    var wasted: Int64 { groups.reduce(0) { $0 + $1.wasted } }
    var selection: [FileItem] { groups.flatMap { $0.files.filter(\.selected) } }
    var selectionSize: Int64 { selection.reduce(0) { $0 + $1.size } }
    var hasGroupWithNoCopyLeft: Bool { groups.contains(where: \.allSelected) }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        if panel.runModal() == .OK {
            for url in panel.urls where !roots.contains(url) { roots.append(url) }
        }
    }

    func removeRoot(_ url: URL) { roots.removeAll { $0 == url } }

    func scan() { Task { await runScan() } }

    func runScan() async {
        token?.cancel()
        let t = CancelToken()
        token = t
        phase = .scanning
        let reporter = Reporter { [weak self] s in Task { @MainActor in self?.status = s } }
        let roots = self.roots
        let found = await offMain { DuplicateFinder.scan(roots: roots, minSize: 1_048_576, token: t, report: reporter) }
        guard !t.isCancelled else { return }
        groups = found
        focus = found.first?.id
        phase = .results
    }

    func stop() { token?.cancel(); phase = .idle }

    func autoSelect() {
        for g in groups.indices {
            for f in groups[g].files.indices { groups[g].files[f].selected = f > 0 }
        }
    }

    func clearSelection() {
        for g in groups.indices {
            for f in groups[g].files.indices { groups[g].files[f].selected = false }
        }
    }

    func removeSelected() {
        guard !hasGroupWithNoCopyLeft else { return }
        let snapshot = groups
        Task {
            phase = .working
            status = "Removing \(selection.count) copies…"
            let r = await offMain { Self.removeChecked(snapshot) }
            let removed = Set(r.removed)
            for g in groups.indices { groups[g].files.removeAll { removed.contains($0.url) } }
            groups.removeAll { $0.files.count < 2 }
            if !groups.contains(where: { $0.id == focus }) { focus = groups.first?.id }
            result = r
            phase = .done
        }
    }

    /// Files may have changed since the scan. A group is only touched if a copy
    /// it keeps is still there, and every copy is still the size it was.
    nonisolated private static func removeChecked(_ groups: [DupGroup]) -> RemovalResult {
        var result = RemovalResult()
        for group in groups {
            let chosen = group.files.filter(\.selected)
            guard !chosen.isEmpty else { continue }
            let keptStillThere = group.files.contains { !$0.selected && currentSize($0.url) == group.size }
            let unchanged = chosen.allSatisfy { currentSize($0.url) == group.size }
            guard keptStillThere, unchanged else {
                result.failures.append("\(chosen[0].name): changed since the scan, skipped. Scan again.")
                continue
            }
            result.merge(Remover.remove(chosen))
        }
        return result
    }

    nonisolated private static func currentSize(_ url: URL) -> Int64? {
        guard let s = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return nil }
        return Int64(s)
    }
}

struct DuplicatesView: View {
    @ObservedObject var model: DuplicatesModel
    @State private var confirm = false

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .duplicates, buttonTitle: "Scan", action: { model.scan() }, extra: { folderPicker })
        case .scanning:
            ScanningScreen(module: .duplicates, title: "Looking for duplicates…", status: model.status, onStop: { model.stop() })
        case .results:
            results
        case .working:
            ScanningScreen(module: .duplicates, title: "Removing…", status: model.status)
        case .done:
            DoneScreen(module: .duplicates,
                       headline: "\(model.result.freed.bytes) freed",
                       detail: "\(model.result.count) extra copies " + (model.result.movedToTrash ? "moved to the Trash." : "deleted."),
                       failures: model.result.failures,
                       showEmptyTrash: model.result.movedToTrash,
                       buttonTitle: "Back") { model.phase = model.groups.isEmpty ? .idle : .results }
        }
    }

    private var folderPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SEARCH IN").font(.system(size: 10.5, weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.55))
            FlowChips(items: model.roots, label: { $0.tildePath }, onRemove: { model.removeRoot($0) })
            Button { model.addFolder() } label: { Label("Add Folder…", systemImage: "plus") }
                .buttonStyle(PillButtonStyle(compact: true))
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: model.groups.isEmpty ? "No duplicates found" : "\(model.groups.count) sets of duplicates",
                          subtitle: model.groups.isEmpty ? "Every file in these folders is one of a kind." : "\(model.wasted.bytes) is taken up by extra copies. The oldest copy of each file is kept.") {
                HStack(spacing: 8) {
                    Button("Auto Select") { model.autoSelect() }.buttonStyle(PillButtonStyle())
                    Button("Deselect All") { model.clearSelection() }.buttonStyle(PillButtonStyle())
                    Button("Start Over") { model.phase = .idle; model.groups = [] }.buttonStyle(PillButtonStyle())
                }
            }
            if !model.groups.isEmpty {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(model.groups) { g in
                                let first = g.files.first
                                SidebarListRow(icon: first?.kind?.icon ?? "doc", title: first?.name ?? "",
                                               subtitle: "\(g.files.count) copies · \(g.size.bytes) each",
                                               trailing: g.wasted.bytes, active: model.focus == g.id,
                                               check: g.selectedCount == 0 ? .off : (g.allSelected ? .on : .mixed),
                                               onCheck: { toggle(g.id) }, tint: g.allSelected ? .red : Module.duplicates.accent)
                                    .onTapGesture { model.focus = g.id }
                            }
                        }
                    }
                    .frame(width: 320)
                    groupDetail.glass(18)
                }
                .padding(.horizontal, 32)
            } else {
                Spacer()
            }
            ActionFooter(info: "\(model.selection.count) copies · \(model.selectionSize.bytes)",
                         buttonTitle: "Remove",
                         enabled: !model.selection.isEmpty && !model.hasGroupWithNoCopyLeft,
                         note: model.hasGroupWithNoCopyLeft ? "Leave at least one copy of each file unselected" : nil) { confirm = true }
        }
        .alert(Remover.prefersTrash ? "Move \(model.selection.count) copies to the Trash?" : "Delete \(model.selection.count) copies permanently?",
               isPresented: $confirm) {
            Button(Remover.prefersTrash ? "Move to Trash" : "Delete", role: .destructive) { model.removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One copy of every file stays where it is.")
        }
    }

    private func toggle(_ id: UUID) {
        guard let g = model.groups.firstIndex(where: { $0.id == id }) else { return }
        if model.groups[g].selectedCount > 0 {
            for f in model.groups[g].files.indices { model.groups[g].files[f].selected = false }
        } else {
            for f in model.groups[g].files.indices { model.groups[g].files[f].selected = f > 0 }
        }
    }

    @ViewBuilder
    private var groupDetail: some View {
        if let idx = model.groups.firstIndex(where: { $0.id == model.focus }) {
            let group = model.groups[idx]
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    FileIcon(url: group.files[0].url, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.files[0].name).font(.system(size: 16, weight: .bold, design: .rounded)).lineLimit(1)
                        Text("\(group.files.count) identical copies · \(group.size.bytes) each").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(group.files.map(\.url))
                    } label: { Label("Show All", systemImage: "folder") }
                        .buttonStyle(PillButtonStyle(compact: true))
                }
                .padding(18)
                Divider().overlay(Color.white.opacity(0.1))
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(model.groups[idx].files.indices), id: \.self) { f in
                            FileRow(item: $model.groups[idx].files[f], datePrefix: "created",
                                    badge: model.groups[idx].files[f].selected ? nil : "KEEP")
                        }
                    }
                    .padding(8)
                }
            }
        } else {
            EmptyState(icon: "hand.point.left", title: "Pick a set", detail: "Its copies show up here.")
        }
    }
}

/// Removable chips for the folders to search.
private struct FlowChips: View {
    let items: [URL]
    let label: (URL) -> String
    let onRemove: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { url in
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill").font(.system(size: 11))
                    Text(label(url)).font(.system(size: 12, weight: .medium))
                    Button { onRemove(url) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)) }
                        .buttonStyle(.plain).opacity(0.7)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            }
        }
    }
}
