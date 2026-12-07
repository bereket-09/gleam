import SwiftUI
import AppKit

enum AppSort: String, CaseIterable, Identifiable {
    case size = "Size"
    case name = "Name"
    case lastUsed = "Last Opened"
    var id: String { rawValue }
}

enum AppFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unused = "Unused"
    case large = "Large"
    var id: String { rawValue }
}

@MainActor
final class UninstallerModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var status = ""
    @Published var apps: [InstalledApp] = []
    @Published var selection: URL?
    @Published var leftovers: [FileItem] = []
    @Published var loadingLeftovers = false
    @Published var search = ""
    @Published var sort: AppSort = .size
    @Published var filter: AppFilter = .all
    @Published var result = RemovalResult()
    @Published var headline = ""

    var selectedApp: InstalledApp? { apps.first { $0.url == selection } }
    var unusedApps: [InstalledApp] { apps.filter(\.isUnused) }
    var leftoverSelection: [FileItem] { leftovers.filter(\.selected) }

    var visible: [InstalledApp] {
        var list = apps
        if !search.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(search) } }
        switch filter {
        case .all: break
        case .unused: list = list.filter(\.isUnused)
        case .large: list = list.filter { ($0.size ?? 0) >= 500_000_000 }
        }
        switch sort {
        case .size: list.sort { ($0.size ?? 0) > ($1.size ?? 0) }
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .lastUsed: list.sort { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
        return list
    }

    func scan() { Task { await runScan() } }

    func runScan() async {
        phase = .scanning
        status = "Finding applications…"
        let found = await offMain { AppScanner.installedApps() }
        status = "Measuring \(found.count) apps…"
        apps = await offMain {
            var list = found
            let sizes = FileScan.sizes(of: list.map(\.url))
            for i in list.indices {
                list[i].size = sizes[i]
                list[i].lastUsed = AppScanner.lastUsed(list[i].url)
            }
            return list
        }
        phase = .results
        if selectedApp == nil { select(visible.first { !$0.isProtected }) }
    }

    func select(_ app: InstalledApp?) {
        selection = app?.url
        leftovers = []
        guard let app else { return }
        loadingLeftovers = true
        let others = apps.filter { $0.url != app.url }.map(\.bundleID)
        Task {
            let found = await offMain { AppScanner.leftovers(for: app, otherIDs: others) }
            guard selection == app.url else { return }
            leftovers = found
            loadingLeftovers = false
        }
    }

    /// Uninstall (app + leftovers) or reset (leftovers only).
    func perform(removeApp: Bool) {
        guard let app = selectedApp else { return }
        let files = leftoverSelection
        Task {
            phase = .working
            status = removeApp ? "Uninstalling \(app.name)…" : "Resetting \(app.name)…"
            // Quit the app first and wait for it: removing its data while it
            // runs (or sits on a save dialog) can corrupt it.
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            if !running.isEmpty {
                running.forEach { $0.terminate() }
                for _ in 0..<20 where running.contains(where: { !$0.isTerminated }) {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                if running.contains(where: { !$0.isTerminated }) {
                    result = RemovalResult(failures: ["\(app.name) is still running. Quit it, then try again."])
                    headline = "\(app.name) wasn't changed"
                    phase = .done
                    return
                }
            }
            var r = RemovalResult()
            if removeApp {
                do {
                    // Remove the app first: if that fails (for example the password
                    // prompt is cancelled), its data is left alone too.
                    // Finder's recycle asks for a password when the app belongs to root.
                    _ = try await NSWorkspace.shared.recycle([app.url])
                    r.freed += app.size ?? 0
                    r.count += 1
                    r.movedToTrash = true
                    r.removed.append(app.url)
                } catch {
                    r.failures.append("\(app.name): \(error.localizedDescription)")
                }
            }
            if !removeApp || r.removed.contains(app.url) {
                r.merge(await offMain { Remover.remove(files) })
            }
            result = r
            if r.removed.contains(app.url) {
                apps.removeAll { $0.url == app.url }
                selection = nil
                headline = "\(app.name) uninstalled"
            } else {
                headline = removeApp ? "\(app.name) partly removed" : "\(app.name) reset"
            }
            phase = .done
        }
    }

    func finish() {
        phase = .results
        select(selectedApp ?? visible.first { !$0.isProtected })
    }
}

struct UninstallerView: View {
    @ObservedObject var model: UninstallerModel
    @State private var confirmUninstall = false
    @State private var confirmReset = false

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .uninstaller, buttonTitle: "View Apps") { model.scan() }
        case .scanning:
            ScanningScreen(module: .uninstaller, status: model.status)
        case .results:
            results
        case .working:
            ScanningScreen(module: .uninstaller, title: model.status, status: "")
        case .done:
            DoneScreen(module: .uninstaller,
                       headline: model.headline,
                       detail: "\(model.result.freed.bytes) freed from \(model.result.count) items."
                           + (model.result.movedToTrash ? " They're in the Trash if you change your mind." : ""),
                       failures: model.result.failures,
                       showEmptyTrash: model.result.movedToTrash,
                       buttonTitle: "Back") { model.finish() }
        }
    }

    private var results: some View {
        HStack(spacing: 0) {
            appList.frame(width: 370)
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 38)
    }

    private var appList: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                TextField("Search apps", text: $model.search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glass(10)
            HStack(spacing: 8) {
                Picker("Filter", selection: $model.filter) {
                    ForEach(AppFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Menu {
                    Picker("Sort by", selection: $model.sort) {
                        ForEach(AppSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.visible) { app in
                        AppRow(app: app, selected: model.selection == app.url)
                            .onTapGesture { model.select(app) }
                    }
                }
            }
            Text("\(model.apps.count) apps · \(model.apps.reduce(0) { $0 + ($1.size ?? 0) }.bytes)")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }
        .padding(16)
    }

    @ViewBuilder
    private var detail: some View {
        if let app = model.selectedApp {
            let leftoverSize = model.leftovers.reduce(0) { $0 + $1.size }
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                        .resizable().frame(width: 108, height: 108)
                        .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                    Text(app.name).font(.system(size: 26, weight: .bold, design: .rounded))
                    Text([app.version.isEmpty ? nil : "Version \(app.version)", app.bundleID.isEmpty ? nil : app.bundleID]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    HStack(spacing: 34) {
                        stat("App", app.size?.bytes ?? "—")
                        stat("Support files", model.loadingLeftovers ? "…" : leftoverSize.bytes)
                        stat("Last opened", app.lastUsed?.relative ?? "Unknown")
                    }
                    .padding(.top, 10)
                }
                .padding(.top, 24).padding(.bottom, 18)

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Files that will be removed").font(.system(size: 14, weight: .semibold))
                        Spacer()
                        if model.loadingLeftovers { ProgressView().controlSize(.small).tint(.white) }
                    }
                    .padding(16)
                    Divider().overlay(Color.white.opacity(0.1))
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).opacity(0.5)
                                FileIcon(url: app.url)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(app.name).app").font(.system(size: 13, weight: .medium))
                                    Text(app.url.deletingLastPathComponent().tildePath + " · removed with Uninstall")
                                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                                }
                                Spacer()
                                Text(app.size?.bytes ?? "").font(.system(size: 12.5, weight: .medium, design: .rounded))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            ForEach($model.leftovers) { $item in FileRow(item: $item) }
                        }
                        .padding(8)
                    }
                }
                .glass(18)
                .padding(.horizontal, 28)

                if app.isProtected {
                    Text("This app is part of macOS or is Gleam itself, so it can't be removed.")
                        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).padding(.vertical, 40)
                } else {
                    HStack(spacing: 22) {
                        Button("Reset App") { confirmReset = true }
                            .buttonStyle(PillButtonStyle())
                            .disabled(model.leftoverSelection.isEmpty)
                            .help("Remove only the support files, so the app starts fresh")
                            .frame(width: 140, alignment: .trailing)
                        ScanButton(title: "Uninstall", diameter: 84) { confirmUninstall = true }
                        Color.clear.frame(width: 140, height: 1)
                    }
                    .padding(.vertical, 18)
                }
            }
            .alert("Uninstall \(app.name)?", isPresented: $confirmUninstall) {
                Button("Uninstall", role: .destructive) { model.perform(removeApp: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The app and \(model.leftoverSelection.count) support files (\(((app.size ?? 0) + model.leftoverSelection.reduce(0) { $0 + $1.size }).bytes)) go to the Trash. If it's open, Gleam quits it first.")
            }
            .alert("Reset \(app.name)?", isPresented: $confirmReset) {
                Button("Reset", role: .destructive) { model.perform(removeApp: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its settings, caches and data are removed so it starts like a fresh install. The app itself stays.")
            }
        } else {
            EmptyState(icon: "square.grid.2x2", title: "Pick an app", detail: "Select an app on the left to see everything it installed.")
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 16, weight: .bold, design: .rounded))
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.55))
        }
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let selected: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(app.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if app.isProtected { Image(systemName: "lock.fill").font(.system(size: 9)).opacity(0.6) }
                }
                Text(app.lastUsed.map { "Opened \($0.relative)" } ?? "Never opened from Finder")
                    .font(.system(size: 11)).foregroundStyle(app.isUnused ? Module.uninstaller.accent : .white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let size = app.size {
                Text(size.bytes).font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(selected ? 0.17 : (hover ? 0.07 : 0))))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}
