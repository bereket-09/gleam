import SwiftUI

struct SettingsView: View {
    @AppStorage("moveToTrash") private var moveToTrash = true
    @AppStorage("staleDays") private var staleDays = 30
    @AppStorage(AppTrashWatcher.enabledKey) private var watchTrash = true
    @AppStorage(SystemAlerts.diskKey) private var diskAlerts = true
    @AppStorage(SystemAlerts.memoryKey) private var memoryAlerts = true
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Form {
            Section("Cleaning") {
                Toggle("Move removed items to the Trash", isOn: $moveToTrash)
                Text(moveToTrash
                     ? "You can put things back from the Trash. Space is freed when you empty it."
                     : "Removed items are deleted for good and the space is freed right away.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("Treat project folders as unused after \(staleDays) days", value: $staleDays, in: 7...365, step: 7)
            }
            Section("Watch in the background") {
                Toggle("Offer to remove leftovers of apps I drag to the Trash", isOn: $watchTrash)
                    .onChange(of: watchTrash) { _, on in store.trashWatcher.setEnabled(on) }
                Toggle("Warn me when the disk is almost full", isOn: $diskAlerts)
                Toggle("Warn me when memory runs low, and say which app uses the most", isOn: $memoryAlerts)
                Text("These run while Gleam is open, including from the menu bar. They wake only when something changes or every 30 seconds.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Permissions") {
                HStack {
                    Label(store.hasFullDiskAccess ? "Full Disk Access is on" : "Full Disk Access is off",
                          systemImage: store.hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    Spacer()
                    Button("Open Privacy Settings") { Permissions.openFullDiskAccessSettings() }
                }
                Text("Without it, Gleam can't see Mail, Safari and some app containers, or read the Trash.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            AISettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 700)
        .onAppear { store.refreshPermissions() }
    }
}

/// Which model the Organizer asks about files no rule covers.
struct AISettingsSection: View {
    @State private var config = AIConfig.load()
    @State private var testing = false
    @State private var testResult: String?
    @State private var testFailed = false

    var body: some View {
        Section("AI sorting") {
            Picker("Model provider", selection: $config.provider) {
                ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: config.provider) { _, provider in
                config.model = provider.defaultModel
                config.baseURL = provider.defaultBaseURL
                config.apiKey = Keychain.read(account: provider.rawValue) ?? ""
                testResult = nil
                config.save()
            }
            switch config.provider {
            case .off:
                Text("The Organizer sorts with your rules only. Pick a provider to have a model suggest folders for files no rule covers.")
                    .font(.caption).foregroundStyle(.secondary)
            case .antigravity:
                if let cli = AIClassifier.antigravityCLI() {
                    LabeledContent("Antigravity CLI", value: cli.path.replacingOccurrences(of: FileScan.home.path, with: "~"))
                } else {
                    Text("Antigravity's command-line tool (agy) wasn't found. In Antigravity, install the CLI, then come back.")
                        .font(.caption).foregroundStyle(.orange)
                }
                TextField("Model", text: $config.model, prompt: Text("Antigravity's default"))
                Text("Uses your Antigravity sign-in, so there's no key to enter. It runs read-only in an empty sandbox folder, and counts against your Antigravity quota.")
                    .font(.caption).foregroundStyle(.secondary)
            case .anthropic, .openAI:
                TextField("Model", text: $config.model, prompt: Text(config.provider.defaultModel))
                TextField("Base URL", text: $config.baseURL, prompt: Text(config.provider.defaultBaseURL))
                SecureField("API key", text: $config.apiKey, prompt: Text(config.provider == .openAI ? "Not needed for local servers" : "sk-ant-…"))
                Text(config.provider == .openAI
                     ? "Works with OpenAI, OpenRouter, Gemini's OpenAI-compatible endpoint, LM Studio, or Ollama at http://localhost:11434/v1 (no key, nothing leaves your Mac)."
                     : "Get a key at console.anthropic.com. The key is stored in your Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if config.provider != .off {
                HStack {
                    Button(testing ? "Testing…" : "Save & Test") { test() }.disabled(testing)
                    Spacer()
                }
                if let testResult {
                    Text(testResult).font(.caption.monospaced())
                        .foregroundStyle(testFailed ? Color.orange : Color.secondary)
                        .textSelection(.enabled)
                }
                Text("Only file names and the names of existing subfolders are sent, never file contents. Suggestions are shown for you to check before anything moves.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear { config.save() }
    }

    private func test() {
        config.save()
        testing = true
        testResult = nil
        let snapshot = config
        Task {
            do {
                testResult = try await AIClassifier.test(snapshot)
                testFailed = false
            } catch {
                testResult = error.localizedDescription
                testFailed = true
            }
            testing = false
        }
    }
}
