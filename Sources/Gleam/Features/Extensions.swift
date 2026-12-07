import SwiftUI
import AppKit

/// One add-on: an app extension (turned on or off with pluginkit) or a
/// plug-in bundle in a Library folder (removed to the Trash).
struct ExtensionItem: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case finder = "Finder Extensions"
        case safari = "Safari Extensions"
        case quickLook = "Quick Look"
        case spotlight = "Spotlight Importers"
        case share = "Share & Action Extensions"
        case prefPane = "Settings Panes"
        case internetPlugin = "Internet Plug-ins"
        case screenSaver = "Screen Savers"
        case inputMethod = "Input Methods"
    }

    var id: String { url.path + (pluginID ?? "") }
    let kind: Kind
    let name: String
    let url: URL
    /// The app the extension ships inside, if any.
    let hostApp: URL?
    /// pluginkit identifier; nil for plug-in bundles.
    let pluginID: String?
    var enabled: Bool
    /// Plug-ins in your own ~/Library can go to the Trash. Extensions go away
    /// with their app; ones in /Library need an administrator.
    var removable: Bool { pluginID == nil && url.path.hasPrefix(FileScan.home.path + "/") }
}

enum ExtensionScanner {
    private static let protocols: [(String, ExtensionItem.Kind)] = [
        ("com.apple.FinderSync", .finder),
        ("com.apple.Safari.web-extension", .safari),
        ("com.apple.Safari.extension", .safari),
        ("com.apple.Safari.content-blocker", .safari),
        ("com.apple.quicklook.preview", .quickLook),
        ("com.apple.quicklook.thumbnail", .quickLook),
        ("com.apple.spotlight.import", .spotlight),
        ("com.apple.share-services", .share),
        ("com.apple.ui-services", .share),
    ]

    private static let folders: [(String, [String], ExtensionItem.Kind)] = [
        ("PreferencePanes", ["prefpane"], .prefPane),
        ("QuickLook", ["qlgenerator"], .quickLook),
        ("Spotlight", ["mdimporter"], .spotlight),
        ("Internet Plug-Ins", ["plugin", "webplugin"], .internetPlugin),
        ("Screen Savers", ["saver", "qtz"], .screenSaver),
        ("Input Methods", ["app", "bundle"], .inputMethod),
    ]

    static func scan() -> [ExtensionItem] {
        var out: [ExtensionItem] = []
        var seen = Set<String>()
        for (proto, kind) in protocols {
            let r = Shell.exec("/usr/bin/pluginkit", ["-mAv", "-p", proto], timeout: 15)
            for line in r.output.split(separator: "\n") {
                guard let item = parse(String(line), kind: kind), seen.insert(item.id).inserted else { continue }
                out.append(item)
            }
        }
        for root in [FileScan.home.appendingPathComponent("Library"), URL(fileURLWithPath: "/Library")] {
            for (folder, exts, kind) in folders {
                for url in FileScan.children(of: root.appendingPathComponent(folder)) where exts.contains(url.pathExtension.lowercased()) {
                    let name = bundleName(url) ?? url.deletingPathExtension().lastPathComponent
                    out.append(ExtensionItem(kind: kind, name: name, url: url, hostApp: nil, pluginID: nil, enabled: true))
                }
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// `+    com.foo.ext(1.2)\tUUID\tdate\t/Applications/Foo.app/Contents/PlugIns/Ext.appex`
    /// The first column is + (turned on), - (turned off) or blank (the default).
    private static func parse(_ line: String, kind: ExtensionItem.Kind) -> ExtensionItem? {
        let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard cols.count >= 4, let flag = cols[0].first else { return nil }
        let head = cols[0].dropFirst().trimmingCharacters(in: .whitespaces)
        let id = head.split(separator: "(").first.map(String.init) ?? head
        let path = cols[3].trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty, !id.hasPrefix("com.apple."), !path.hasPrefix("/System/"), !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        let host = hostApp(of: url)
        // Finder and Safari extensions are off until you turn them on;
        // Quick Look, Spotlight and share extensions are on by default.
        let defaultOn = !(kind == .finder || kind == .safari)
        let enabled = flag == "+" || (flag == " " && defaultOn)
        var name = bundleName(url) ?? url.deletingPathExtension().lastPathComponent
        if let host, !name.localizedCaseInsensitiveContains(host.deletingPathExtension().lastPathComponent) {
            name = host.deletingPathExtension().lastPathComponent + " · " + name
        }
        return ExtensionItem(kind: kind, name: name, url: url, hostApp: host, pluginID: id, enabled: enabled)
    }

    private static func hostApp(of url: URL) -> URL? {
        var u = url.deletingLastPathComponent()
        while u.path != "/" {
            if u.pathExtension == "app" { return u }
            u = u.deletingLastPathComponent()
        }
        return nil
    }

    private static func bundleName(_ url: URL) -> String? {
        let info = Bundle(url: url)?.localizedInfoDictionary ?? Bundle(url: url)?.infoDictionary
        let name = (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String)
        return name?.isEmpty == false ? name : nil
    }

    /// Turns an app extension on or off. Returns an error message on failure.
    static func setEnabled(_ item: ExtensionItem, _ on: Bool) -> String? {
        guard let id = item.pluginID else { return nil }
        let r = Shell.exec("/usr/bin/pluginkit", ["-e", on ? "use" : "ignore", "-i", id], timeout: 15)
        return r.status == 0 ? nil : "macOS didn't change \(item.name): \(r.output)"
    }
}

@MainActor
final class ExtensionsModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var items: [ExtensionItem] = []
    @Published var busy: String?
    @Published var error: String?

    func scan() {
        Task {
            phase = .scanning
            items = await offMain { ExtensionScanner.scan() }
            phase = .results
        }
    }

    func setEnabled(_ item: ExtensionItem, _ on: Bool) {
        Task {
            busy = item.id
            if let failure = await offMain({ ExtensionScanner.setEnabled(item, on) }) { error = failure }
            items = await offMain { ExtensionScanner.scan() }
            busy = nil
        }
    }

    func remove(_ item: ExtensionItem) {
        Task {
            busy = item.id
            let r = await offMain { Remover.remove([FileItem(url: item.url, name: item.name)]) }
            if let failure = r.failures.first { error = failure }
            items = await offMain { ExtensionScanner.scan() }
            busy = nil
        }
    }
}

struct ExtensionsView: View {
    @ObservedObject var model: ExtensionsModel
    @State private var pendingRemoval: ExtensionItem?

    var body: some View {
        switch model.phase {
        case .idle:
            ModuleHero(module: .extensions, buttonTitle: "View") { model.scan() }
        case .scanning, .working:
            ScanningScreen(module: .extensions, status: "Asking macOS for installed extensions…")
        case .results, .done:
            results
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: "\(model.items.count) extensions",
                          subtitle: "Add-ons other apps installed. Turning one off keeps it installed, so you can turn it back on.") {
                Button("Refresh") { model.scan() }.buttonStyle(PillButtonStyle())
            }
            if model.items.isEmpty {
                EmptyState(icon: "puzzlepiece.extension", title: "No extensions", detail: "No app has added Finder, Safari or other extensions.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(ExtensionItem.Kind.allCases, id: \.self) { kind in
                            let list = model.items.filter { $0.kind == kind }
                            if !list.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(kind.rawValue.uppercased() + " · \(list.count)")
                                        .font(.system(size: 10.5, weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.55))
                                        .padding(.leading, 6)
                                    VStack(spacing: 1) {
                                        ForEach(list) { item in
                                            ExtensionRow(item: item, busy: model.busy == item.id,
                                                         onToggle: { model.setEnabled(item, $0) },
                                                         onRemove: { pendingRemoval = item })
                                        }
                                    }
                                    .padding(6)
                                    .glass(16)
                                    if kind == .safari {
                                        Text("Safari decides which of these are on: Safari → Settings → Extensions.")
                                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).padding(.leading, 6)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 18)
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .alert(pendingRemoval.map { "Move \($0.name) to the Trash?" } ?? "",
               isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { item in
            Button("Move to Trash", role: .destructive) { model.remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can put it back from the Trash.")
        }
    }
}

private struct ExtensionRow: View {
    let item: ExtensionItem
    let busy: Bool
    let onToggle: (Bool) -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            FileIcon(url: item.hostApp ?? item.url, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text((item.hostApp ?? item.url).tildePath)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small).tint(.white) }
            Menu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                if item.removable { Button("Move to Trash…", role: .destructive, action: onRemove) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            if item.pluginID != nil && item.kind != .safari {
                Toggle("", isOn: Binding(get: { item.enabled }, set: onToggle))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(busy)
            } else {
                Color.clear.frame(width: 32)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }
}
