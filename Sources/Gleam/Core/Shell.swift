import AppKit

enum Shell {
    @discardableResult
    static func run(_ command: String) -> (status: Int32, output: String) {
        exec("/bin/zsh", ["-c", command])
    }

    /// Runs a command as root. macOS shows its own password dialog.
    static func runAsAdmin(_ command: String) -> (status: Int32, output: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return exec("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"])
    }

    /// Like `run`, but stops the command if it takes longer than `timeout` seconds.
    static func run(_ command: String, timeout: TimeInterval) -> (status: Int32, output: String) {
        exec("/bin/zsh", ["-c", command], timeout: timeout)
    }

    static func exec(_ tool: String, _ args: [String], timeout: TimeInterval? = nil) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak process] in
                if let process, process.isRunning { process.terminate() }
            }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

enum Permissions {
    static var hasFullDiskAccess: Bool {
        let probe = FileScan.home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        if let handle = try? FileHandle(forReadingFrom: probe) {
            try? handle.close()
            return true
        }
        return (try? FileManager.default.contentsOfDirectory(atPath: FileScan.home.appendingPathComponent("Library/Safari").path)) != nil
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
