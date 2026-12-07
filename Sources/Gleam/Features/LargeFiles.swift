import SwiftUI

enum SizeFilter: Int64, CaseIterable, Identifiable {
    case mb50 = 52_428_800
    case mb100 = 104_857_600
    case mb500 = 524_288_000
    case gb1 = 1_073_741_824

    var id: Int64 { rawValue }
    var label: String { rawValue.bytes }
}

enum AgeFilter: String, CaseIterable, Identifiable {
    case any = "Any age"
    case months3 = "Not used in 3 months"
    case year1 = "Not used in a year"

    var id: String { rawValue }
    var days: Int? {
        switch self {
        case .any: nil
        case .months3: 90
        case .year1: 365
        }
    }
}

@MainActor
final class LargeFilesModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var status = ""
    @Published var files: [FileItem] = []
    @Published var sizeFilter: SizeFilter = .mb100
    @Published var ageFilter: AgeFilter = .any
    @Published var kind: FileKind?
    @Published var result = RemovalResult()
    private var token: CancelToken?

    func matches(_ f: FileItem, ignoringKind: Bool = false) -> Bool {
        guard f.size >= sizeFilter.rawValue else { return false }
        if let days = ageFilter.days, (f.date?.daysAgo ?? 0) < days { return false }
        return ignoringKind || kind == nil || f.kind == kind
    }

    var matching: [FileItem] { files.filter { matches($0, ignoringKind: true) } }
    var visible: [FileItem] { files.filter { matches($0) } }
    var total: Int64 { matching.reduce(0) { $0 + $1.size } }
    /// Only what's on screen: ticked files hidden by the kind filter are never removed.
    var selection: [FileItem] { visible.filter(\.selected) }
    var selectionSize: Int64 { selection.reduce(0) { $0 + $1.size } }

    func binding(_ id: URL) -> Binding<FileItem> {
        Binding(
            get: { self.files.first { $0.url == id } ?? FileItem(url: id, name: id.lastPathComponent) },
            set: { value in
                if let i = self.files.firstIndex(where: { $0.url == id }) { self.files[i] = value }
            }
        )
    }

    func scan() { Task { await runScan() } }

    func runScan() async {
        token?.cancel()
        let t = CancelToken()
        token = t
        phase = .scanning
        let reporter = Reporter { [weak self] s in Task { @MainActor in self?.status = s } }
        let found = await offMain { LargeFileScanner.scan(minSize: SizeFilter.mb50.rawValue, token: t, report: reporter) }
        guard !t.isCancelled else { return }
        files = found
        kind = nil
        phase = .results
    }

    func stop() { token?.cancel(); phase = files.isEmpty ? .idle : .results }

    func removeSelected() {
        let chosen = selection
        Task {
            phase = .working
            status = "Removing \(chosen.count) files…"
            let r = await offMain { Remover.remove(chosen) }
            let removed = Set(r.removed)
            files.removeAll { removed.contains($0.url) }
            result = r
            phase = .done
        }
    }
}

struct LargeFilesView: View {
    @ObservedObject var model: LargeFilesModel
    @State private var confirm = false

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .largeFiles) { model.scan() }
        case .scanning:
            ScanningScreen(module: .largeFiles, status: model.status, onStop: { model.stop() })
        case .results:
            results
        case .working:
            ScanningScreen(module: .largeFiles, title: "Removing…", status: model.status)
        case .done:
            DoneScreen(module: .largeFiles,
                       headline: "\(model.result.freed.bytes) removed",
                       detail: model.result.movedToTrash ? "\(model.result.count) files moved to the Trash." : "\(model.result.count) files deleted.",
                       failures: model.result.failures,
                       showEmptyTrash: model.result.movedToTrash,
                       buttonTitle: "Back") { model.phase = .results }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: "\(model.matching.count) large files · \(model.total.bytes)",
                          subtitle: "Files in your home folder over \(model.sizeFilter.label). Nothing is selected until you pick it.") {
                HStack(spacing: 8) {
                    Picker("Size", selection: $model.sizeFilter) {
                        ForEach(SizeFilter.allCases) { Text("Over \($0.label)").tag($0) }
                    }
                    .labelsHidden().frame(width: 130)
                    Picker("Age", selection: $model.ageFilter) {
                        ForEach(AgeFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().frame(width: 190)
                    Button("Rescan") { model.scan() }.buttonStyle(PillButtonStyle())
                }
            }
            HStack(alignment: .top, spacing: 16) {
                kindList.frame(width: 260)
                fileList.glass(18)
            }
            .padding(.horizontal, 32)
            ActionFooter(info: "\(model.selection.count) selected · \(model.selectionSize.bytes)",
                         buttonTitle: "Remove", enabled: !model.selection.isEmpty) { confirm = true }
        }
        .alert(Remover.prefersTrash ? "Move \(model.selection.count) files to the Trash?" : "Delete \(model.selection.count) files permanently?",
               isPresented: $confirm) {
            Button(Remover.prefersTrash ? "Move to Trash" : "Delete", role: .destructive) { model.removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(model.selectionSize.bytes) in total." + (Remover.prefersTrash ? "" : " This can't be undone."))
        }
    }

    private var kindList: some View {
        let all = model.matching
        return ScrollView {
            VStack(spacing: 8) {
                SidebarListRow(icon: "square.stack.3d.up.fill", title: "All Files", subtitle: "\(all.count) files",
                               trailing: all.reduce(0) { $0 + $1.size }.bytes, active: model.kind == nil, tint: Module.largeFiles.accent)
                    .onTapGesture { model.kind = nil }
                ForEach(FileKind.allCases) { kind in
                    let items = all.filter { $0.kind == kind }
                    if !items.isEmpty {
                        SidebarListRow(icon: kind.icon, title: kind.rawValue, subtitle: "\(items.count) files",
                                       trailing: items.reduce(0) { $0 + $1.size }.bytes, active: model.kind == kind, tint: Module.largeFiles.accent)
                            .onTapGesture { model.kind = kind }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var fileList: some View {
        let visible = model.visible
        if visible.isEmpty {
            EmptyState(icon: "checkmark.seal", title: "Nothing here", detail: "No files match these filters.")
        } else {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(visible) { item in
                        FileRow(item: model.binding(item.id), showPath: true, datePrefix: "used")
                    }
                }
                .padding(8)
            }
        }
    }
}
