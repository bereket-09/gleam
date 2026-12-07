import SwiftUI
import AppKit

@MainActor
final class JunkModel: ObservableObject {
    /// What the shared junk screen says. Privacy reuses this screen.
    struct Texts {
        var found: (Int64) -> String = { "\($0.bytes) of junk found" }
        var none = "No junk found"
        var subtitle = "Everything selected is safe to remove. Click a category to review its items."
        var emptyTitle = "Your Mac is already tidy"
        var cleaned: (RemovalResult) -> String = { "\($0.freed.bytes) cleaned" }
    }

    let module: Module
    let texts: Texts
    private let scanner: (CancelToken, Reporter) -> [JunkCategory]
    /// Extra files to remove with each selected item (a database's -wal file).
    private let companions: (URL) -> [URL]
    private let afterClean: () -> Void

    init(module: Module = .junk, texts: Texts = Texts(),
         scanner: @escaping (CancelToken, Reporter) -> [JunkCategory] = { JunkScanner.scan(token: $0, report: $1) },
         companions: @escaping (URL) -> [URL] = { _ in [] },
         afterClean: @escaping () -> Void = {}) {
        self.module = module
        self.texts = texts
        self.scanner = scanner
        self.companions = companions
        self.afterClean = afterClean
    }

    @Published var phase: Phase = .idle
    /// Apps that must quit before the selected items can be removed.
    @Published var blockingApps: [NSRunningApplication] = []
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
        let scanner = scanner
        let found = await offMain { scanner(t, reporter) }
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

    /// Starts cleaning, unless an app whose files are selected is still open:
    /// then `blockingApps` is set and the view asks to quit them first.
    func clean() {
        let ids = Set(categories.filter { $0.selectedSize > 0 || $0.items.contains(where: \.selected) }.compactMap(\.appBundleID))
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier.map(ids.contains) ?? false }
        if running.isEmpty { Task { await runClean() } } else { blockingApps = running }
    }

    func quitBlockingAppsAndClean() {
        let apps = blockingApps
        blockingApps = []
        Task {
            phase = .working
            status = "Quitting " + apps.compactMap(\.localizedName).joined(separator: ", ") + "…"
            apps.forEach { $0.terminate() }
            for _ in 0..<40 where apps.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if let stuck = apps.first(where: { !$0.isTerminated }) {
                result = RemovalResult(failures: ["\(stuck.localizedName ?? "An app") didn't quit, so nothing was removed. Quit it and try again."])
                phase = .done
                return
            }
            await runClean()
        }
    }

    func runClean() async {
        var items = categories.flatMap { $0.items.filter(\.selected) }
        for item in items {
            for url in companions(item.url) where FileScan.exists(url) {
                items.append(FileItem(url: url, name: url.lastPathComponent, size: 0, permanent: item.permanent))
            }
        }
        phase = .working
        status = "Removing \(items.count) items…"
        result = await offMain { Remover.remove(items) }
        let after = afterClean
        await offMain { after() }
        phase = .done
    }
}

struct JunkView: View {
    @ObservedObject var model: JunkModel
    @State private var confirmPermanent = false

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: model.module) { model.scan() }
        case .scanning:
            ScanningScreen(module: model.module, status: model.status, onStop: { model.stop() })
        case .results:
            results
        case .working:
            ScanningScreen(module: model.module, title: "Cleaning…", status: model.status)
        case .done:
            DoneScreen(module: model.module,
                       headline: model.texts.cleaned(model.result),
                       detail: model.result.movedToTrash
                           ? "\(model.result.count) items moved to the Trash. Empty the Trash to get the space back."
                           : "\(model.result.count) items removed.",
                       failures: model.result.failures,
                       showEmptyTrash: model.result.movedToTrash) { model.reset() }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: model.total > 0 ? model.texts.found(model.total) : model.texts.none,
                          subtitle: model.texts.subtitle) {
                Button("Start Over") { model.reset() }.buttonStyle(PillButtonStyle())
            }
            if model.categories.isEmpty {
                EmptyState(icon: "sparkles", title: model.texts.emptyTitle, detail: "Nothing worth cleaning turned up.")
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(model.categories) { cat in
                                SidebarListRow(icon: cat.icon, title: cat.title, subtitle: "\(cat.items.count) items",
                                               trailing: cat.size.bytes, active: model.focus == cat.id,
                                               check: cat.checkState, onCheck: { model.toggleCategory(cat.id) },
                                               tint: model.module.accent)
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
        .alert("Quit " + model.blockingApps.compactMap(\.localizedName).joined(separator: " and ") + " first?",
               isPresented: Binding(get: { !model.blockingApps.isEmpty }, set: { if !$0 { model.blockingApps = [] } })) {
            Button("Quit and Clean") { model.quitBlockingAppsAndClean() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their data files can only be removed while they're closed. Open windows and tabs come back when you reopen them, if the app restores them.")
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
