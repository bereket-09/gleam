import Foundation
import AppKit
import Darwin

/// Whole-machine memory, split the way Activity Monitor splits it.
struct MemorySummary {
    var total: UInt64 = ProcessInfo.processInfo.physicalMemory
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    /// 1 normal, 2 warning, 4 critical (kern.memorystatus_vm_pressure_level).
    var pressure: Int = 1

    var used: UInt64 { app + wired + compressed }
    var free: UInt64 { total > used + cached ? total - used - cached : 0 }
}

/// Memory charged to one app: its own process plus every helper, renderer and
/// child it is responsible for. This is the number Force Quit shows.
struct AppMemory: Identifiable {
    let id: pid_t
    let name: String
    let bundleURL: URL?
    let app: NSRunningApplication?
    var footprint: UInt64
    var pids: [pid_t]
    var isMine: Bool
    /// Background groups only: each process with its command line, biggest first.
    var processes: [ProcessMemory] = []
}

struct ProcessMemory: Identifiable {
    let id: pid_t
    let footprint: UInt64
    let command: String
}

enum MemoryUsage {
    static func summary() -> MemorySummary {
        var s = MemorySummary()
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let page = UInt64(getpagesize())
            let anonymous = UInt64(stats.internal_page_count), purgeable = UInt64(stats.purgeable_count)
            s.app = (anonymous > purgeable ? anonymous - purgeable : 0) * page
            s.wired = UInt64(stats.wire_count) * page
            s.compressed = UInt64(stats.compressor_page_count) * page
            s.cached = (UInt64(stats.external_page_count) + purgeable) * page
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            s.swapUsed = swap.xsu_used
            s.swapTotal = swap.xsu_total
        }
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 { s.pressure = Int(level) }
        return s
    }

    /// Every visible app with the memory of all the processes it is responsible
    /// for, plus background processes (no app) grouped by name. Biggest first.
    /// Processes of other users (root daemons) can't be read and are left out.
    static func apps(running all: [NSRunningApplication]) -> (apps: [AppMemory], background: [AppMemory]) {
        let me = getuid()
        let running = all.filter { $0.activationPolicy == .regular }
        var byPid: [pid_t: NSRunningApplication] = [:]
        for a in running { byPid[a.processIdentifier] = a }

        let pids = allPids()
        var parent: [pid_t: pid_t] = [:]
        var owner: [pid_t: uid_t] = [:]
        var footprint: [pid_t: UInt64] = [:]
        for pid in pids where pid > 0 {
            var info = proc_bsdinfo()
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 {
                parent[pid] = pid_t(info.pbi_ppid)
                owner[pid] = info.pbi_uid
            }
            if let f = physFootprint(pid) { footprint[pid] = f }
        }

        var appRows: [pid_t: AppMemory] = [:]
        for a in running {
            appRows[a.processIdentifier] = AppMemory(id: a.processIdentifier, name: a.localizedName ?? "App",
                                                     bundleURL: a.bundleURL, app: a, footprint: 0, pids: [],
                                                     isMine: owner[a.processIdentifier] == me)
        }
        var background: [String: AppMemory] = [:]

        for (pid, bytes) in footprint {
            if let appPid = owningApp(pid, byPid: byPid, parent: parent) {
                appRows[appPid]?.footprint += bytes
                appRows[appPid]?.pids.append(pid)
            } else {
                let name = processName(pid)
                var row = background[name] ?? AppMemory(id: pid, name: name, bundleURL: nil, app: nil,
                                                        footprint: 0, pids: [], isMine: true)
                row.footprint += bytes
                row.pids.append(pid)
                row.isMine = row.isMine && owner[pid] == me
                background[name] = row
            }
        }
        // Command lines only for the background groups worth showing, so a
        // refresh stays cheap.
        var groups = background.values.sorted { $0.footprint > $1.footprint }
        for i in groups.indices where groups[i].footprint >= 20 << 20 {
            groups[i].processes = groups[i].pids
                .map { ProcessMemory(id: $0, footprint: footprint[$0] ?? 0, command: commandLine($0) ?? groups[i].name) }
                .filter { $0.footprint >= 1 << 20 }
                .sorted { $0.footprint > $1.footprint }
        }
        return (appRows.values.sorted { $0.footprint > $1.footprint }, groups)
    }

    /// The app a process belongs to: the one macOS holds responsible for it
    /// (this covers XPC services that launchd starts), else the nearest app
    /// among its parents.
    private static func owningApp(_ pid: pid_t, byPid: [pid_t: NSRunningApplication], parent: [pid_t: pid_t]) -> pid_t? {
        if byPid[pid] != nil { return pid }
        if let responsible = responsiblePid(pid), byPid[responsible] != nil { return responsible }
        var p = pid
        for _ in 0..<32 {
            guard let up = parent[p], up > 1, up != p else { return nil }
            if byPid[up] != nil { return up }
            if let responsible = responsiblePid(up), byPid[responsible] != nil { return responsible }
            p = up
        }
        return nil
    }

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    private static func responsiblePid(_ pid: pid_t) -> pid_t? {
        guard let fn = responsibleFn else { return nil }
        let r = fn(pid)
        return r > 0 && r != pid ? r : nil
    }

    private static func allPids() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var buf = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = buf.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return Array(buf.prefix(Int(max(got, 0))))
    }

    /// Physical footprint, the "Memory" column in Activity Monitor: resident
    /// plus compressed, so memory pushed out to compression or swap still counts.
    static func physFootprint(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return r == 0 ? info.ri_phys_footprint : nil
    }

    /// The process's arguments, read with KERN_PROCARGS2 (own processes only).
    static func commandLine(_ pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return nil }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }      // executable path
        while i < size, buf[i] == 0 { i += 1 }      // padding
        var args: [String] = []
        while args.count < argc, i < size {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        guard !args.isEmpty else { return nil }
        args[0] = URL(fileURLWithPath: args[0]).lastPathComponent
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return args.joined(separator: " ").replacingOccurrences(of: home, with: "~")
    }

    private static func processName(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 1024)
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
            return URL(fileURLWithPath: String(cString: buf)).lastPathComponent
        }
        if proc_name(pid, &buf, UInt32(buf.count)) > 0 { return String(cString: buf) }
        return "pid \(pid)"
    }
}

extension UInt64 {
    /// Memory sizes in binary units, as Activity Monitor and Force Quit show them.
    var memory: String { ByteCountFormatter.string(fromByteCount: Int64(clamping: self), countStyle: .memory) }
}
