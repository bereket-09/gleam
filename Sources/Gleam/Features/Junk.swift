import SwiftUI

@MainActor
final class JunkModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var status = ""
    @Published var categories: [JunkCategory] = []
    @Published var focus: String?
    @Published var result = RemovalResult()
    private var token: CancelToken?

    var total: Int64 { categories.reduce(0) { $0 + $1.size } }
    var selectedTotal: Int64 { categories.reduce(0) { $0 + $1.selectedSize } }
    var selectedCount: Int { categories.reduce(0) { $0 + $1.items.filter(\.selected).count } }
    var needsPermanentConfirm: Bool {
        !Remover.prefersTrash || categories.contains { $0.items.contains { $0.selected && $0.permanent } }
    }

    func scan() { Task { await runScan() } }

    func runScan() async {
        token?.cancel()
        let t = CancelToken()
        token = t
        phase = .scanning
        status = ""
        let reporter = Reporter { [weak self] s in Task { @MainActor in self?.status = s } }
        let found = await offMain { JunkScanner.scan(token: t, report: reporter) }
        guard !t.isCancelled else { return }
        categories = found
        focus = found.first?.id
        phase = .results
    }

    func stop() { token?.cancel(); phase = .idle }

    func reset() {
        categories = []
        result = RemovalResult()
        phase = .idle
    }

    func toggleCategory(_ id: String) {
        guard let i = categories.firstIndex(where: { $0.id == id }) else { return }
        let on = categories[i].checkState != .on
        for j in categories[i].items.indices { categories[i].items[j].selected = on }
    }

    func clean() { Task { await runClean() } }

    func runClean() async {
        let items = categories.flatMap { $0.items.filter(\.selected) }
        phase = .working
        status = "Removing \(items.count) items…"
        result = await offMain { Remover.remove(items) }
        phase = .done
    }
}

struct JunkView: View {
    @ObservedObject var model: JunkModel
    @State private var confirmPermanent = false

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .junk) { model.scan() }
        case .scanning:
            ScanningScreen(module: .junk, status: model.status, onStop: { model.stop() })
        case .results:
            results
        case .working:
            ScanningScreen(module: .junk, title: "Cleaning…", status: model.status)
        case .done:
            DoneScreen(module: .junk,
                       headline: "\(model.result.freed.bytes) cleaned",
                       detail: model.result.movedToTrash
                           ? "\(model.result.count) items moved to the Trash. Empty the Trash to get the space back."
                           : "\(model.result.count) items removed.",
                       failures: model.result.failures,
                       showEmptyTrash: model.result.movedToTrash) { model.reset() }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: model.total > 0 ? "\(model.total.bytes) of junk found" : "No junk found",
                          subtitle: "Everything selected is safe to remove. Click a category to review its items.") {
                Button("Start Over") { model.reset() }.buttonStyle(PillButtonStyle())
            }
            if model.categories.isEmpty {
                EmptyState(icon: "sparkles", title: "Your Mac is already tidy", detail: "Nothing worth cleaning turned up.")
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(model.categories) { cat in
                                SidebarListRow(icon: cat.icon, title: cat.title, subtitle: "\(cat.items.count) items",
                                               trailing: cat.size.bytes, active: model.focus == cat.id,
                                               check: cat.checkState, onCheck: { model.toggleCategory(cat.id) },
                                               tint: Module.junk.accent)
                                    .onTapGesture { model.focus = cat.id }
                            }
                        }
                    }
                    .frame(width: 310)
                    itemsPane.glass(18)
                }
                .padding(.horizontal, 32)
            }
            ActionFooter(info: "\(model.selectedTotal.bytes) selected",
                         buttonTitle: "Clean",
                         enabled: model.selectedTotal > 0,
                         note: Remover.prefersTrash ? "Moved to the Trash, so you can undo" : "Deleted permanently") {
                if model.needsPermanentConfirm { confirmPermanent = true } else { model.clean() }
            }
        }
        .alert("Delete permanently?", isPresented: $confirmPermanent) {
            Button("Clean", role: .destructive) { model.clean() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items already in the Trash — and everything else when “Move to Trash” is off in Settings — are deleted for good. This can't be undone.")
        }
    }

    @ViewBuilder
    private var itemsPane: some View {
        if let idx = model.categories.firstIndex(where: { $0.id == model.focus }) {
            let cat = model.categories[idx]
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cat.title).font(.system(size: 17, weight: .bold, design: .rounded))
                        Text(cat.subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Text("\(cat.selectedSize.bytes) of \(cat.size.bytes)").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
                .padding(18)
                Divider().overlay(Color.white.opacity(0.1))
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach($model.categories[idx].items) { $item in
                            FileRow(item: $item, datePrefix: nil)
                        }
                    }
                    .padding(8)
                }
            }
        } else {
            EmptyState(icon: "hand.point.left", title: "Pick a category", detail: "Its items show up here.")
        }
    }
}
