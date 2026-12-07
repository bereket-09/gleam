import SwiftUI

struct SettingsView: View {
    @AppStorage("moveToTrash") private var moveToTrash = true
    @AppStorage("staleDays") private var staleDays = 30
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Form {
            Section("Cleaning") {
                Toggle("Move removed items to the Trash", isOn: $moveToTrash)
                Text(moveToTrash
                     ? "You can put things back from the Trash. Space is freed when you empty it."
                     : "Removed items are deleted for good and the space is freed right away.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("Treat node_modules as unused after \(staleDays) days", value: $staleDays, in: 7...365, step: 7)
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
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 330)
        .onAppear { store.refreshPermissions() }
    }
}
