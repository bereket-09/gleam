import SwiftUI
import AppKit
import UserNotifications

@MainActor
final class OrganizerModel: ObservableObject {
    @Published var settings: OrganizerSettings {
        didSet {
            Organizer.save(settings)
            watcher?.watch(settings.autoFolders)
            refreshPreview()
        }
    }
    @Published var focus: String = "~/Downloads"
    @Published var preview: [PlannedMove] = []
    @Published var deferred = 0
    /// Files no rule covers, for the AI to look at.
    @Published var unmatched: [URL] = []
    @Published var aiMoves: [PlannedMove] = []
    @Published var aiExcluded: Set<URL> = []
    @Published var aiWorking = false
    @Published var aiError: String?
    @Published var working = false
    /// The last run, kept for Undo.
    @Published var last: OrganizeResult?
    @Published var lastWasAuto = false
    @Published var message: String?
    /// The `organize` LaunchAgent this replaces is still running.
    @Published var oldAgentRunning = false

    private var watcher: FolderWatcher?
    private var changed: Set<String> = []
    private var debounce: DispatchWorkItem?
    private var hourly: Timer?
    private var previewToken = CancelToken()

    static let oldAgentLabel = "com.user.organize"
    private static var oldAgentPlist: URL {
        FileScan.home.appendingPathComponent("Library/LaunchAgents/\(oldAgentLabel).plist")
    }

    init() {
        settings = Organizer.load()
        if let first = folders.first, !folders.contains(focus) { focus = first }
        watcher = FolderWatcher { [weak self] folder in self?.folderChanged(folder) }
        watcher?.watch(settings.autoFolders)
        // Age-based rules ("older than 30 days") need time to pass, not a change.
        hourly = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.autoRun(self?.settings.autoFolders ?? []) }
        }
        if !settings.autoFolders.isEmpty { autoRun(settings.autoFolders) }
    }

    /// Every folder with a rule, in the order the rules list them.
    var folders: [String] {
        var out: [String] = []
        for rule in settings.rules where !out.contains(rule.folder) { out.append(rule.folder) }
        for f in settings.extraFolders where !out.contains(f) { out.append(f) }
        return out
    }

    func rules(in folder: String) -> [OrganizerRule] { settings.rules.filter { $0.folder == folder } }
    func isAuto(_ folder: String) -> Bool { settings.autoFolders.contains(folder) }

    func setAuto(_ folder: String, _ on: Bool) {
        if on {
            settings.autoFolders.insert(folder)
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
            autoRun([folder])
        } else {
            settings.autoFolders.remove(folder)
        }
    }

    // MARK: Editing

    func save(_ rule: OrganizerRule) {
        if let i = settings.rules.firstIndex(where: { $0.id == rule.id }) {
            settings.rules[i] = rule
        } else if let lastInFolder = settings.rules.lastIndex(where: { $0.folder == rule.folder }) {
            settings.rules.insert(rule, at: lastInFolder + 1)
        } else {
            settings.rules.append(rule)
        }
    }

    func delete(_ rule: OrganizerRule) {
        settings.rules.removeAll { $0.id == rule.id }
        if !settings.rules.contains(where: { $0.folder == rule.folder }), !settings.extraFolders.contains(rule.folder) {
            settings.extraFolders.append(rule.folder)
        }
    }

    func toggle(_ rule: OrganizerRule) {
        guard let i = settings.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        settings.rules[i].enabled.toggle()
    }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Add"
        panel.directoryURL = FileScan.home
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.tildePath
        guard Remover.isSafe(url.appendingPathComponent("x")) else {
            message = "Gleam can only organize folders inside your home folder."
            return
        }
        if !folders.contains(path) { settings.extraFolders.append(path) }
        focus = path
    }

    func removeFolder(_ folder: String) {
        settings.rules.removeAll { $0.folder == folder }
        settings.extraFolders.removeAll { $0 == folder }
        settings.autoFolders.remove(folder)
        focus = folders.first ?? "~/Downloads"
    }

    func resetRules() {
        settings = OrganizerSettings(rules: Organizer.defaultRules())
        focus = folders.first ?? "~/Downloads"
    }

    // MARK: Preview and running

    func refreshPreview() {
        let rules = settings.rules
        let folder = focus
        let token = CancelToken()
        previewToken.cancel()
        previewToken = token
        Task {
            let plan = await offMain { Organizer.plan(rules, folders: [folder]) }
            guard !token.isCancelled else { return }
            preview = plan.moves
            deferred = plan.deferred
            unmatched = plan.unmatched
            // Keep AI suggestions only for files that are still there and still uncovered.
            let still = Set(plan.unmatched)
            aiMoves.removeAll { !still.contains($0.source) || $0.source.deletingLastPathComponent().tildePath != folder }
        }
    }

    /// Everything Organize will do: rule moves plus the AI suggestions left ticked.
    var allMoves: [PlannedMove] { preview + aiMoves.filter { !aiExcluded.contains($0.source) } }

    /// Asks the chosen model where the files no rule covers should go. Only the
    /// file names and existing subfolder names are sent.
    func suggestWithAI() {
        let files = unmatched
        let folderURL = URL(fileURLWithPath: (focus as NSString).expandingTildeInPath)
        let config = AIConfig.load()
        guard !files.isEmpty, !aiWorking else { return }
        aiWorking = true
        aiError = nil
        Task {
            defer { aiWorking = false }
            do {
                let existing = await offMain { Organizer.subfolders(of: folderURL) }
                let names = files.map(\.lastPathComponent)
                let answer = try await AIClassifier.suggestFolders(for: names, existing: existing, config: config)
                // Reuse an existing folder whatever case the model used.
                let byLower = Dictionary(existing.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
                aiMoves = files.compactMap { url in
                    guard let raw = answer[url.lastPathComponent], let clean = AIClassifier.cleanFolderName(raw) else { return nil }
                    let folderName = byLower[clean.lowercased()] ?? clean
                    return PlannedMove(source: url, destination: folderURL.appendingPathComponent(folderName).appendingPathComponent(url.lastPathComponent),
                                       rule: "Suggested by \(config.provider.title)", isFolder: false, fromAI: true)
                }
                aiExcluded = []
                if aiMoves.isEmpty { aiError = "The model had no suggestions for these files." }
            } catch {
                aiError = error.localizedDescription
            }
        }
    }

    func toggleAI(_ move: PlannedMove) {
        if aiExcluded.contains(move.source) { aiExcluded.remove(move.source) } else { aiExcluded.insert(move.source) }
    }

    func organize(_ moves: [PlannedMove]) {
        guard !moves.isEmpty else { return }
        working = true
        Task {
            let r = await offMain { Organizer.run(moves) }
            last = r
            lastWasAuto = false
            working = false
            aiMoves = []
            refreshPreview()
        }
    }

    func undoLast() {
        guard let items = last?.moved, !items.isEmpty else { return }
        working = true
        Task {
            let r = await offMain { Organizer.undo(items) }
            working = false
            last = nil
            message = r.failures.isEmpty
                ? "Put back \(r.restored) item\(r.restored == 1 ? "" : "s")."
                : "Put back \(r.restored). \(r.failures.count) couldn't be: \(r.failures.first ?? "")"
            refreshPreview()
        }
    }

    // MARK: Automatic mode

    private func folderChanged(_ folder: String) {
        changed.insert(folder)
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let folders = self.changed
            self.changed = []
            self.autoRun(folders)
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func autoRun(_ folders: Set<String>) {
        let auto = folders.intersection(settings.autoFolders)
        guard !auto.isEmpty, !working else { return }
        let rules = settings.rules
        Task {
            // Wait until a file has been quiet for 10 seconds: it may still be downloading.
            let plan = await offMain { Organizer.plan(rules, folders: auto, settle: 10) }
            if plan.deferred > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.folderChanged(auto.first ?? "") }
            }
            guard !plan.moves.isEmpty else { return }
            let r = await offMain { Organizer.run(plan.moves) }
            last = r
            lastWasAuto = true
            if auto.contains(focus) { refreshPreview() }
            notify(r)
        }
    }

    private func notify(_ r: OrganizeResult) {
        var parts: [String] = []
        if r.movedCount > 0 { parts.append("sorted \(r.movedCount) item\(r.movedCount == 1 ? "" : "s")") }
        if r.trashedCount > 0 { parts.append("moved \(r.trashedCount) old item\(r.trashedCount == 1 ? "" : "s") to the Trash") }
        if !r.failures.isEmpty { parts.append("\(r.failures.count) couldn't be moved") }
        guard !parts.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "Organizer"
        content.body = parts.joined(separator: ", ").prefix(1).uppercased() + parts.joined(separator: ", ").dropFirst()
        content.threadIdentifier = "organizer"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "organizer", content: content, trigger: nil))
    }

    // MARK: The old organize LaunchAgent

    func checkOldAgent() {
        Task {
            oldAgentRunning = await offMain {
                FileScan.exists(Self.oldAgentPlist)
                    && Shell.run("/bin/launchctl print gui/\(getuid())/\(Self.oldAgentLabel) >/dev/null 2>&1").status == 0
            }
        }
    }

    /// Stops and disables the old agent. Its files stay, so it can be turned back on.
    func turnOffOldAgent() {
        Task {
            let r = await offMain {
                Shell.run("/bin/launchctl bootout gui/\(getuid()) \(shellQuote(Self.oldAgentPlist.path)) 2>/dev/null; "
                          + "/bin/launchctl disable \(shellQuote("gui/\(getuid())/\(Self.oldAgentLabel)"))")
            }
            if r.status != 0 { message = "Couldn't turn it off: \(r.output)" }
            checkOldAgent()
        }
    }
}

// MARK: - Views

struct OrganizerView: View {
    @ObservedObject var model: OrganizerModel
    @State private var editing: OrganizerRule?
    @State private var confirmRemoveFolder = false
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 0) {
            ResultsHeader(title: "Organizer",
                          subtitle: "Sorts the top of a folder into subfolders by kind, and clears out old installers and archives.") {
                HStack(spacing: 8) {
                    Button("Reset Rules") { confirmReset = true }.buttonStyle(PillButtonStyle())
                    Button("Add Folder…") { model.addFolder() }.buttonStyle(PillButtonStyle())
                }
            }
            if model.oldAgentRunning { oldAgentBanner.padding(.horizontal, 32).padding(.bottom, 14) }
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.folders, id: \.self) { folder in
                            let count = model.rules(in: folder).filter(\.enabled).count
                            SidebarListRow(icon: model.isAuto(folder) ? "bolt.fill" : "folder.fill",
                                           title: (folder as NSString).lastPathComponent,
                                           subtitle: "\(count) rule\(count == 1 ? "" : "s") · " + (model.isAuto(folder) ? "Automatic" : "When you click Organize"),
                                           trailing: "", active: model.focus == folder, tint: Module.organizer.accent)
                                .onTapGesture { model.focus = folder; model.aiMoves = []; model.aiError = nil; model.refreshPreview() }
                        }
                    }
                }
                .frame(width: 290)
                folderPane.glass(18)
            }
            .padding(.horizontal, 32)
            let count = model.allMoves.count
            ActionFooter(info: count == 0 ? "Nothing to organize" : "\(count) item\(count == 1 ? "" : "s") ready",
                         buttonTitle: "Organize",
                         enabled: count > 0 && !model.working,
                         note: model.deferred > 0 ? "\(model.deferred) still changing, left for later" : "You can undo it afterwards") {
                model.organize(model.allMoves)
            }
        }
        .onAppear { model.refreshPreview(); model.checkOldAgent() }
        .sheet(item: $editing) { rule in
            RuleEditor(rule: rule, isNew: !model.settings.rules.contains { $0.id == rule.id }) { model.save($0) }
        }
        .alert("Remove this folder?", isPresented: $confirmRemoveFolder) {
            Button("Remove", role: .destructive) { model.removeFolder(model.focus) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its rules are deleted. Files in it are not touched.")
        }
        .alert("Reset all rules?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { model.resetRules() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your rules are replaced by the starting set for Downloads and Desktop, and automatic mode is turned off.")
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private var oldAgentBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Module.organizer.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your organize script is still running").font(.system(size: 13, weight: .semibold))
                Text("“\(OrganizerModel.oldAgentLabel)” moves files in the background too. Turn it off so the two don't both sort the same folders. Its files are kept.")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Turn It Off") { model.turnOffOldAgent() }.buttonStyle(PillButtonStyle(prominent: true))
        }
        .padding(14)
        .glass(14, fill: 0.1)
    }

    private var folderPane: some View {
        let folder = model.focus
        let url = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text((folder as NSString).lastPathComponent).font(.system(size: 17, weight: .bold))
                    Text(folder).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Toggle("Automatic", isOn: Binding(get: { model.isAuto(folder) }, set: { model.setAuto(folder, $0) }))
                    .toggleStyle(.switch).controlSize(.small)
                    .help("Organize this folder by itself whenever something new lands in it, while Gleam is running.")
                Menu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Remove Folder…", role: .destructive) { confirmRemoveFolder = true }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            .padding(18)
            Divider().overlay(Color.white.opacity(0.12))
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    sectionTitle("Rules", detail: "The first rule that fits an item wins.")
                    ForEach(model.rules(in: folder)) { rule in
                        RuleRow(rule: rule, onToggle: { model.toggle(rule) }, onEdit: { editing = rule }, onDelete: { model.delete(rule) })
                    }
                    Button {
                        editing = OrganizerRule(name: "", folder: folder, destination: folder + "/")
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                    }
                    .buttonStyle(PillButtonStyle(compact: true))
                    .padding(.horizontal, 12).padding(.top, 4)

                    if let last = model.last, !last.moved.isEmpty || !last.failures.isEmpty { lastRunBanner(last) }

                    sectionTitle("Ready to organize", detail: model.preview.isEmpty ? "Everything here is already in place." : "Only the top level of the folder is looked at.")
                    ForEach(model.preview) { PlannedRow(move: $0) }
                    if !model.unmatched.isEmpty { aiSection }
                }
                .padding(.vertical, 10)
            }
        }
    }

    @AppStorage(AIConfig.providerKey) private var aiProvider = AIProvider.off.rawValue

    @ViewBuilder
    private var aiSection: some View {
        let provider = AIProvider(rawValue: aiProvider) ?? .off
        HStack(alignment: .bottom) {
            sectionTitle("No rule fits (\(model.unmatched.count))",
                         detail: provider == .off
                            ? "Turn on AI sorting in Settings to have a model suggest folders for these."
                            : "\(provider.title) can suggest folders. Only file names are sent, never contents.")
            Spacer()
            Group {
                if provider == .off {
                    SettingsLink { Text("Set Up AI…") }
                } else {
                    Button {
                        model.suggestWithAI()
                    } label: {
                        HStack(spacing: 6) {
                            if model.aiWorking { ProgressView().controlSize(.mini).tint(.white) } else { Image(systemName: "sparkles") }
                            Text(model.aiMoves.isEmpty ? "Sort with AI" : "Ask Again")
                        }
                    }
                    .disabled(model.aiWorking)
                }
            }
            .buttonStyle(PillButtonStyle(compact: true))
            .padding(.trailing, 18).padding(.bottom, 4)
        }
        if let error = model.aiError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 18).padding(.vertical, 4)
        }
        if model.aiMoves.isEmpty {
            ForEach(model.unmatched.prefix(40), id: \.self) { url in
                HStack(spacing: 12) {
                    FileIcon(url: url, size: 22)
                    Text(url.lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                }
                .padding(.horizontal, 18).padding(.vertical, 3)
            }
        } else {
            ForEach(model.aiMoves) { move in
                PlannedRow(move: move, check: model.aiExcluded.contains(move.source) ? .off : .on) { model.toggleAI(move) }
            }
        }
    }

    private func sectionTitle(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1.1).foregroundStyle(.white.opacity(0.55))
            Text(detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 4)
    }

    private func lastRunBanner(_ r: OrganizeResult) -> some View {
        var parts: [String] = []
        if r.movedCount > 0 { parts.append("Moved \(r.movedCount)") }
        if r.trashedCount > 0 { parts.append("trashed \(r.trashedCount)") }
        if !r.failures.isEmpty { parts.append("\(r.failures.count) failed") }
        return HStack(spacing: 10) {
            Image(systemName: r.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            Text((model.lastWasAuto ? "Automatically: " : "") + parts.joined(separator: ", "))
                .font(.system(size: 12.5, weight: .medium))
                .help(r.failures.joined(separator: "\n"))
            Spacer()
            if !r.moved.isEmpty {
                Button("Undo") { model.undoLast() }.buttonStyle(PillButtonStyle(compact: true)).disabled(model.working)
            }
        }
        .padding(12)
        .glass(12, fill: 0.08)
        .padding(.horizontal, 12).padding(.top, 12)
    }
}

private struct RuleRow: View {
    let rule: OrganizerRule
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            CheckCircle(state: rule.enabled ? .on : .off, toggle: onToggle)
            Image(systemName: rule.action == .trash ? "trash" : (rule.target == .folders ? "folder" : "doc"))
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Module.organizer.accent.opacity(0.2)))
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name.isEmpty ? "Untitled rule" : rule.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(summary).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if hover {
                Button(action: onEdit) { Image(systemName: "pencil") }.buttonStyle(.plain).help("Edit")
                Button(action: onDelete) { Image(systemName: "xmark") }.buttonStyle(.plain).help("Delete rule")
            }
        }
        .opacity(rule.enabled ? 1 : 0.55)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2, perform: onEdit)
    }

    private var summary: String {
        var what: [String] = []
        if rule.target == .folders { what.append("Folders") }
        if !rule.namePrefixes.isEmpty { what.append("named " + rule.namePrefixes.map { "“\($0)…”" }.joined(separator: ", ")) }
        if !rule.extensions.isEmpty {
            let shown = rule.extensions.prefix(4).joined(separator: ", ")
            what.append(rule.extensions.count > 4 ? "\(shown) +\(rule.extensions.count - 4)" : shown)
        }
        if what.isEmpty { what.append("Any file") }
        if let days = rule.olderThanDays { what.append("older than \(days) days") }
        if !rule.except.isEmpty { what.append("except " + rule.except.joined(separator: ", ")) }
        let to = rule.action == .trash ? "Trash" : rule.destination
        return what.joined(separator: " · ") + "  →  " + to
    }
}

private struct PlannedRow: View {
    let move: PlannedMove
    var check: CheckState? = nil
    var onCheck: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            if let check, let onCheck { CheckCircle(state: check, toggle: onCheck) }
            FileIcon(url: move.source, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(move.source.lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(move.rule).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 8)
            if hover {
                Button { NSWorkspace.shared.activateFileViewerSelecting([move.source]) } label: {
                    Image(systemName: "magnifyingglass.circle.fill").font(.system(size: 16))
                }
                .buttonStyle(.plain).help("Show in Finder")
            }
            Label(move.destination.map { $0.deletingLastPathComponent().lastPathComponent } ?? "Trash",
                  systemImage: move.destination == nil ? "trash" : (move.fromAI ? "sparkles" : "arrow.right"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 18).padding(.vertical, 6)
        .background(Color.white.opacity(hover ? 0.06 : 0))
        .onHover { hover = $0 }
    }
}

/// Add or change one rule.
private struct RuleEditor: View {
    @State var rule: OrganizerRule
    let isNew: Bool
    let onSave: (OrganizerRule) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var extensions = ""
    @State private var prefixes = ""
    @State private var except = ""
    @State private var useAge = false
    @State private var days = 30

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $rule.name, prompt: Text("e.g. Images"))
                    LabeledContent("Folder", value: rule.folder)
                }
                Section("Which items") {
                    Picker("Look at", selection: $rule.target) {
                        Text("Files").tag(OrganizerRule.Target.files)
                        Text("Folders").tag(OrganizerRule.Target.folders)
                    }
                    .pickerStyle(.segmented)
                    if rule.target == .files {
                        TextField("File types", text: $extensions, prompt: Text("jpg, png, pdf — empty for any"))
                    }
                    TextField("Name starts with", text: $prefixes, prompt: Text("Screenshot, Invoice — optional"))
                    TextField("Leave alone", text: $except, prompt: Text("names to skip — optional"))
                    Toggle("Only if older than", isOn: $useAge)
                    if useAge { Stepper("\(days) days", value: $days, in: 1...3650) }
                }
                Section("What to do") {
                    Picker("Action", selection: $rule.action) {
                        Text("Move to a folder").tag(OrganizerRule.Action.move)
                        Text("Move to the Trash").tag(OrganizerRule.Action.trash)
                    }
                    .pickerStyle(.segmented)
                    if rule.action == .move {
                        HStack {
                            TextField("Destination", text: $rule.destination, prompt: Text("~/Downloads/Images"))
                            Button("Choose…", action: chooseDestination)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Rule" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(rule.name.trimmingCharacters(in: .whitespaces).isEmpty || (rule.action == .move && destinationIsEmpty))
            }
            .padding(16)
        }
        .frame(width: 520, height: 560)
        .onAppear {
            extensions = rule.extensions.joined(separator: ", ")
            prefixes = rule.namePrefixes.joined(separator: ", ")
            except = rule.except.joined(separator: ", ")
            useAge = rule.olderThanDays != nil
            days = rule.olderThanDays ?? 30
        }
    }

    private var destinationIsEmpty: Bool {
        let d = rule.destination.trimmingCharacters(in: .whitespaces)
        return d.isEmpty || d == rule.folder || d == rule.folder + "/"
    }

    private func list(_ text: String, lower: Bool = false) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { lower ? $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) : $0 }
            .filter { !$0.isEmpty }
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = rule.folderURL
        if panel.runModal() == .OK, let url = panel.url { rule.destination = url.tildePath }
    }

    private func save() {
        rule.name = rule.name.trimmingCharacters(in: .whitespaces)
        rule.extensions = rule.target == .files ? list(extensions, lower: true) : []
        rule.namePrefixes = list(prefixes)
        rule.except = list(except)
        rule.olderThanDays = useAge ? days : nil
        var dest = rule.destination.trimmingCharacters(in: .whitespaces)
        while dest.count > 2, dest.hasSuffix("/") { dest.removeLast() }
        rule.destination = rule.action == .move ? dest : ""
        onSave(rule)
        dismiss()
    }
}
