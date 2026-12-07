import Foundation
import Darwin
import IOKit.ps

/// Live CPU, memory, disk and battery readings for the menu bar and sidebar.
@MainActor
final class SystemMonitor: ObservableObject {
    @Published var cpu: Double = 0
    @Published var memUsed: UInt64 = 0
    let memTotal = ProcessInfo.processInfo.physicalMemory
    @Published var diskFree: Int64 = 0
    @Published var diskTotal: Int64 = 0
    @Published var battery: Int?
    @Published var charging = false
    @Published var trashSize: Int64 = 0

    private var lastTicks: (used: UInt64, total: UInt64)?
    private var timer: Timer?
    private var tick = 0

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var memFraction: Double { memTotal > 0 ? Double(memUsed) / Double(memTotal) : 0 }
    var diskUsedFraction: Double { diskTotal > 0 ? 1 - Double(diskFree) / Double(diskTotal) : 0 }

    func refresh() {
        if let t = Self.cpuTicks() {
            if let l = lastTicks, t.total > l.total, t.used >= l.used {
                cpu = Double(t.used - l.used) / Double(t.total - l.total)
            }
            lastTicks = t
        }
        memUsed = Self.memoryUsed()
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        diskFree = v?.volumeAvailableCapacityForImportantUsage ?? 0
        diskTotal = Int64(v?.volumeTotalCapacity ?? 0)
        (battery, charging) = Self.batteryState()
        if tick % 15 == 0 { refreshTrash() }
        tick += 1
    }

    func refreshTrash() {
        Task {
            let size = await offMain { Remover.trashSize() }
            trashSize = size
        }
    }

    nonisolated static func cpuTicks() -> (used: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + system + nice, user + system + idle + nice)
    }

    /// Matches Activity Monitor's "Memory Used": app memory + wired + compressed.
    nonisolated static func memoryUsed() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let page = UInt64(getpagesize())
        let anonymous = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let app = anonymous > purgeable ? anonymous - purgeable : 0
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    nonisolated static func batteryState() -> (Int?, Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return (nil, false) }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else { continue }
            if let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 {
                return (current * 100 / max, (d[kIOPSIsChargingKey] as? Bool) ?? false)
            }
        }
        return (nil, false)
    }
}
