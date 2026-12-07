import SwiftUI
import Charts
import AppKit

struct LensEntry: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let isDir: Bool
    var size: Int64?
}

@MainActor
final class SpaceLensModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var trail: [URL] = []
    @Published var entries: [LensEntry] = []
    @Published var pending = 0
    @Published var hovered: URL?
    @Published var error: String?
    private var cache: [URL: [LensEntry]] = [:]
    private var token: CancelToken?
    private var sortScheduled = false

    var current: URL { trail.last ?? FileScan.home }
    var total: Int64 { entries.reduce(0) { $0 + ($1.size ?? 0) } }

    func start(at url: URL) {
        cache = [:]
        trail = [url]
        phase = .results
        load(url)
    }

    func open(_ entry: LensEntry) {
        guard entry.isDir else { return }
        trail.append(entry.url)
        load(entry.url)
    }

    func jump(to index: Int) {
        guard index < trail.count, index != trail.count - 1 else { return }
        trail = Array(trail.prefix(index + 1))
        load(current)
    }

    func reset() {
        token?.cancel()
        phase = .idle
        entries = []
        trail = []
        cache = [:]
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url { start(at: url) }
    }

    func displayName(_ url: URL) -> String {
        if url.standardizedFileURL == FileScan.home.standardizedFileURL { return "Home" }
        if url.path == "/" { return "Macintosh HD" }
        return url.lastPathComponent
    }

    private func load(_ dir: URL) {
        token?.cancel()
        sortScheduled = false
        hovered = nil
        if let cached = cache[dir] {
            entries = cached
            pending = 0
            return
        }
        let list: [LensEntry] = FileScan.children(of: dir).map { url in
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
            let isDir = v?.isDirectory == true && v?.isPackage != true && v?.isSymbolicLink != true
            return LensEntry(url: url, name: url.lastPathComponent, isDir: isDir, size: nil)
        }
        entries = list
        pending = list.count
        guard !list.isEmpty else { cache[dir] = []; return }
        let t = CancelToken()
        token = t
        DispatchQueue.global(qos: .userInitiated).async {
            DispatchQueue.concurrentPerform(iterations: list.count) { i in
                guard !t.isCancelled else { return }
                let size = FileScan.size(of: list[i].url, token: t)
                let url = list[i].url
                Task { @MainActor [weak self] in self?.apply(dir: dir, url: url, size: size, token: t) }
            }
        }
    }

    private func apply(dir: URL, url: URL, size: Int64, token t: CancelToken) {
        guard !t.isCancelled, current == dir else { return }
        if let i = entries.firstIndex(where: { $0.url == url }) { entries[i].size = size }
        pending -= 1
        if pending == 0 {
            sortScheduled = false
            sortBySize()
            remember(dir, entries)
        } else if !sortScheduled {
            // Re-sort as sizes arrive, at most about three times a second,
            // so one slow folder doesn't leave the whole list unsorted.
            sortScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.sortScheduled, !t.isCancelled, self.current == dir else { return }
                self.sortScheduled = false
                self.sortBySize()
            }
        }
    }

    /// Biggest first; items still being measured go to the bottom.
    private func sortBySize() {
        withAnimation(.spring(response: 0.45)) {
            entries.sort { ($0.size ?? -1) > ($1.size ?? -1) }
        }
    }

    /// Keeps at most 32 measured folders, always including the current trail.
    private func remember(_ dir: URL, _ list: [LensEntry]) {
        if cache.count >= 32 {
            let keep = Set(trail)
            cache = cache.filter { keep.contains($0.key) }
        }
        cache[dir] = list
    }

    func trash(_ entry: LensEntry) {
        Task {
            let item = FileItem(url: entry.url, name: entry.name, size: entry.size ?? 0)
            let r = await offMain { Remover.remove([item]) }
            if r.count > 0 {
                withAnimation { entries.removeAll { $0.url == entry.url } }
                // Parent folders' sizes changed, so drop them. Keep this folder only
                // if it's fully measured; a half-measured list would never finish.
                cache = [:]
                if pending == 0 { cache[current] = entries }
            }
            if let failure = r.failures.first { error = failure }
        }
    }
}

struct SpaceLensView: View {
    @ObservedObject var model: SpaceLensModel
    @State private var pendingTrash: LensEntry?

    private static let palette: [Color] = [
        Color(hex: 0xFF7AC1), Color(hex: 0xB79BFF), Color(hex: 0x6CC1FF), Color(hex: 0x5EF0B4),
        Color(hex: 0xFFD166), Color(hex: 0xFF9F68), Color(hex: 0x7AE7FF), Color(hex: 0xF28DFF),
    ]

    private struct Slice: Identifiable {
        let id: String
        let size: Int64
        let color: Color
        let url: URL?
    }

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .spaceLens, buttonTitle: "Scan", action: { model.start(at: FileScan.home) }, extra: {
                Button { model.chooseFolder() } label: { Label("Or choose a folder…", systemImage: "folder") }
                    .buttonStyle(PillButtonStyle())
            })
        default:
            browser
        }
    }

    private var slices: [Slice] {
        let sized = model.entries.filter { ($0.size ?? 0) > 0 }.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        var out = sized.prefix(8).enumerated().map { i, e in
            Slice(id: e.url.path, size: e.size ?? 0, color: Self.palette[i % Self.palette.count], url: e.url)
        }
        let rest = sized.dropFirst(8).reduce(0) { $0 + ($1.size ?? 0) }
        if rest > 0 { out.append(Slice(id: "other", size: rest, color: Color.white.opacity(0.3), url: nil)) }
        return out
    }

    private func color(for entry: LensEntry, in slices: [Slice]) -> Color {
        slices.first { $0.url == entry.url }?.color ?? Color.white.opacity(0.35)
    }

    private var browser: some View {
        let slices = self.slices
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.trail.enumerated()), id: \.offset) { i, url in
                            if i > 0 { Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).opacity(0.5) }
                            Button(model.displayName(url)) { model.jump(to: i) }
                                .buttonStyle(PillButtonStyle(prominent: i == model.trail.count - 1, compact: true))
                        }
                    }
                }
                Spacer()
                Button("Choose Folder…") { model.chooseFolder() }.buttonStyle(PillButtonStyle())
                Button("Start Over") { model.reset() }.buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 32)
            .padding(.top, 54)
            .padding(.bottom, 18)

            HStack(spacing: 28) {
                VStack(spacing: 18) {
                    Chart(slices) { s in
                        SectorMark(angle: .value("Size", Double(s.size)), innerRadius: .ratio(0.64), angularInset: 1.4)
                            .cornerRadius(4)
                            .foregroundStyle(s.color)
                            .opacity(model.hovered == nil || model.hovered == s.url ? 1 : 0.3)
                    }
                    .chartLegend(.hidden)
                    .frame(width: 300, height: 300)
                    .overlay {
                        VStack(spacing: 4) {
                            Text(model.total.bytes).font(.system(size: 28, weight: .bold, design: .rounded))
                            Text(model.displayName(model.current)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                            if model.pending > 0 {
                                ProgressView().controlSize(.small).tint(.white).padding(.top, 4)
                            }
                        }
                        .frame(width: 180)
                    }
                    .animation(.easeInOut(duration: 0.4), value: slices.map(\.size))
                    Text(model.pending > 0 ? "Measuring \(model.pending) items…" : "Click a folder to look inside")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
                .frame(width: 340)

                Group {
                    if model.entries.isEmpty {
                        EmptyState(icon: "folder", title: "Empty folder", detail: "Nothing to show here.")
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(model.entries) { entry in
                                    LensRow(entry: entry, total: max(model.total, 1), color: color(for: entry, in: slices),
                                            onOpen: { model.open(entry) }, onTrash: { pendingTrash = entry })
                                        .onHover { inside in
                                            if inside { model.hovered = entry.url } else if model.hovered == entry.url { model.hovered = nil }
                                        }
                                }
                            }
                            .padding(8)
                        }
                    }
                }
                .glass(18)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 30)
        }
        .alert(pendingTrash.map { "Remove “\($0.name)”?" } ?? "",
               isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }),
               presenting: pendingTrash) { entry in
            Button(Remover.prefersTrash ? "Move to Trash" : "Delete", role: .destructive) { model.trash(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("\(entry.size?.bytes ?? "It") will be " + (Remover.prefersTrash ? "moved to the Trash." : "deleted permanently. This can't be undone."))
        }
        .alert("Couldn't remove it", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.error ?? "")
        }
    }
}

private struct LensRow: View {
    let entry: LensEntry
    let total: Int64
    let color: Color
    let onOpen: () -> Void
    let onTrash: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(color).frame(width: 8, height: 8)
            FileIcon(url: entry.url, size: 26)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                GeometryReader { geo in
                    Capsule().fill(Color.white.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule().fill(color.opacity(0.85))
                                .frame(width: max(2, geo.size.width * CGFloat(Double(entry.size ?? 0) / Double(total))))
                        }
                }
                .frame(height: 4)
            }
            if hover {
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) } label: { Image(systemName: "magnifyingglass.circle.fill") }
                    .buttonStyle(.plain).help("Show in Finder")
                Button(action: onTrash) { Image(systemName: "trash.circle.fill") }
                    .buttonStyle(.plain).help("Remove")
            }
            Group {
                if let size = entry.size {
                    Text(size.bytes)
                } else {
                    ProgressView().controlSize(.mini).tint(.white)
                }
            }
            .font(.system(size: 12.5, weight: .medium, design: .rounded))
            .monospacedDigit()
            .frame(width: 76, alignment: .trailing)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).opacity(entry.isDir ? 0.6 : 0)
        }
        .font(.system(size: 16))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: onOpen)
    }
}
