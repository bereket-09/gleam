import SwiftUI

/// Runs the scans of the other tools together and sums them up.
@MainActor
final class SmartCareModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var steps: [ScanStep] = []
    @Published var result = RemovalResult()

    let junk: JunkModel
    let large: LargeFilesModel
    let apps: UninstallerModel
    let perf: PerformanceModel

    init(junk: JunkModel, large: LargeFilesModel, apps: UninstallerModel, perf: PerformanceModel) {
        self.junk = junk
        self.large = large
        self.apps = apps
        self.perf = perf
    }

    func scan() {
        phase = .scanning
        steps = [
            ScanStep(id: "junk", icon: "trash", title: "Cleanup"),
            ScanStep(id: "speed", icon: "gauge", title: "Speed"),
            ScanStep(id: "apps", icon: "square.grid.2x2", title: "Applications"),
            ScanStep(id: "clutter", icon: "archivebox", title: "Clutter"),
        ]
        Task {
            let a = Task { await junk.runScan(); mark("junk") }
            let b = Task { await perf.runScan(); mark("speed") }
            let c = Task { await apps.runScan(); mark("apps") }
            let d = Task { await large.runScan(); mark("clutter") }
            _ = await (a.value, b.value, c.value, d.value)
            try? await Task.sleep(nanoseconds: 400_000_000)
            phase = .results
        }
    }

    private func mark(_ id: String) {
        if let i = steps.firstIndex(where: { $0.id == id }) { steps[i].done = true }
    }

    func run() {
        Task {
            phase = .working
            await junk.runClean()
            result = junk.result
            _ = await offMain { Shell.run("/usr/bin/qlmanage -r cache >/dev/null 2>&1") }
            phase = .done
        }
    }
}

struct SmartCareView: View {
    @ObservedObject var model: SmartCareModel
    @ObservedObject var junk: JunkModel
    @ObservedObject var large: LargeFilesModel
    @ObservedObject var apps: UninstallerModel
    @ObservedObject var perf: PerformanceModel
    @EnvironmentObject private var store: AppStore
    @State private var confirmPermanent = false

    var body: some View {
        content
            .alert("Delete permanently?", isPresented: $confirmPermanent) {
                Button("Run", role: .destructive) { model.run() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Items already in the Trash — and everything else when “Move to Trash” is off in Settings — are deleted for good. This can't be undone.")
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .smartCare) { model.scan() }
        case .scanning:
            ScanningScreen(module: .smartCare, title: "Running Smart Scan…", status: junk.status, steps: model.steps)
        case .results:
            results
        case .working:
            ScanningScreen(module: .smartCare, title: "Cleaning up…", status: junk.status)
        case .done:
            DoneScreen(module: .smartCare,
                       headline: "Smart Care complete",
                       detail: "\(model.result.freed.bytes) of junk cleaned and Quick Look refreshed."
                           + (model.result.movedToTrash ? " Empty the Trash to get the space back." : ""),
                       failures: model.result.failures,
                       showEmptyTrash: model.result.movedToTrash) {
                junk.reset()
                model.phase = .idle
            }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: "Your Mac checkup is ready",
                          subtitle: "Run removes the junk below. Review the rest in each tool.") {
                Button("Start Over") { model.phase = .idle }.buttonStyle(PillButtonStyle())
            }
            Spacer(minLength: 8)
            Grid(horizontalSpacing: 18, verticalSpacing: 18) {
                GridRow {
                    SmartTile(module: .junk, title: "Cleanup", value: junk.total.bytes,
                              caption: "of junk in \(junk.categories.count) categories") { store.module = .junk }
                    SmartTile(module: .performance, title: "Speed", value: "\(perf.items.count)",
                              caption: "background items · \(perf.tasks.filter(\.selected).count) maintenance tasks ready") { store.module = .performance }
                }
                GridRow {
                    SmartTile(module: .uninstaller, title: "Applications", value: "\(apps.unusedApps.count)",
                              caption: "apps not opened in 3 months · \(apps.unusedApps.reduce(0) { $0 + ($1.size ?? 0) }.bytes)") { store.module = .uninstaller }
                    SmartTile(module: .largeFiles, title: "Clutter", value: large.total.bytes,
                              caption: "in \(large.matching.count) files over \(large.sizeFilter.label)") { store.module = .largeFiles }
                }
            }
            .padding(.horizontal, 40)
            Spacer(minLength: 8)
            ActionFooter(info: "\(junk.selectedTotal.bytes) of junk to remove", buttonTitle: "Run",
                         enabled: junk.selectedTotal > 0,
                         note: !Remover.prefersTrash ? "Deleted permanently"
                             : junk.needsPermanentConfirm ? "Trash Bin is emptied for good" : "Goes to the Trash first") {
                if junk.needsPermanentConfirm { confirmPermanent = true } else { model.run() }
            }
        }
    }
}

struct SmartTile: View {
    let module: Module
    let title: String
    let value: String
    let caption: String
    let review: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [module.accent, module.colors[1]], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 66, height: 66)
                    .shadow(color: module.accent.opacity(0.55), radius: 16)
                Image(systemName: module.icon).font(.system(size: 26, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1.2).foregroundStyle(.white.opacity(0.6))
                Text(value).font(.system(size: 30, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                Text(caption).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Review", action: review).buttonStyle(PillButtonStyle())
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 130)
        .glass(22, fill: hover ? 0.12 : 0.08)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}
