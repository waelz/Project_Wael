import Darwin
import Foundation
import IOKit.pwr_mgt

// MARK: - CPU / memory / disk

struct SystemStats {
    var cpuPercent = 0.0
    var memUsed: UInt64 = 0
    var memTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var memPressure = 1             // 1 normal, 2 warning, 4 critical
    var swapUsed: UInt64 = 0
    var diskFree: Int64 = 0
    var diskTotal: Int64 = 0
    var thermal: ProcessInfo.ThermalState = .nominal
    var lowPowerMode = false

    var memPressureLabel: String {
        switch memPressure {
        case 4: return "Critique"
        case 2: return "Élevée"
        default: return "Normale"
        }
    }

    var thermalLabel: String {
        switch thermal {
        case .nominal: return "Normal"
        case .fair: return "Tiède"
        case .serious: return "Chaud (bridé)"
        case .critical: return "Critique"
        @unknown default: return "?"
        }
    }
}

/// Samples CPU ticks between calls, so the first reading after launch is 0.
final class SystemSampler {
    private var lastTicks: (busy: UInt64, total: UInt64)?

    func sample() -> SystemStats {
        var s = SystemStats()
        s.cpuPercent = cpuUsage()
        (s.memUsed, s.swapUsed) = memoryUsage()
        s.memPressure = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            s.diskFree = v.volumeAvailableCapacityForImportantUsage ?? 0
            s.diskTotal = Int64(v.volumeTotalCapacity ?? 0)
        }
        s.thermal = ProcessInfo.processInfo.thermalState
        s.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        return s
    }

    private func cpuUsage() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + sys + nice, total = busy + idle
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total else { return 0 }
        return Double(busy - last.busy) / Double(total - last.total) * 100
    }

    /// "Memory Used" the way Activity Monitor computes it: app + wired + compressed.
    private func memoryUsage() -> (UInt64, UInt64) {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        guard kr == KERN_SUCCESS else { return (0, swap.xsu_used) }
        let page = UInt64(vm_kernel_page_size)
        let app = UInt64(vm.internal_page_count) - UInt64(vm.purgeable_count)
        let used = (app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * page
        return (used, swap.xsu_used)
    }
}

func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
}

func formatBytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .memory)
}

// MARK: - Processes

struct ProcessEntry: Identifiable, Hashable {
    let pid: Int32
    let name: String
    let cpu: Double
    let memBytes: Int64
    let isMine: Bool
    var id: Int32 { pid }
}

enum ProcessList {
    /// Every process with its CPU and resident memory, via `ps` (no entitlements needed).
    static func all() -> [ProcessEntry] {
        let out = run("/bin/ps", ["-Aceo", "pid=,pcpu=,rss=,uid=,comm="])
        let me = getuid(), selfPid = getpid()
        return out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5, let pid = Int32(parts[0]), pid != selfPid, let cpu = Double(parts[1]),
                  let rss = Int64(parts[2]), let uid = UInt32(parts[3]) else { return nil }
            return ProcessEntry(pid: pid, name: String(parts[4]), cpu: cpu,
                                memBytes: rss * 1024, isMine: uid == me)
        }
    }
}

// MARK: - Sleep blockers (what `pmset -g assertions` shows)

struct SleepBlocker: Identifiable, Hashable {
    let pid: Int32
    let process: String
    let reason: String
    let type: String
    let since: Date?
    var id: String { "\(pid)-\(type)-\(reason)" }

    var preventsDisplaySleep: Bool { type.contains("Display") }
}

enum SleepBlockers {
    private static let relevant: Set<String> = [
        "PreventUserIdleDisplaySleep", "PreventUserIdleSystemSleep", "PreventSystemSleep",
        "NoDisplaySleepAssertion", "NoIdleSleepAssertion",
    ]

    static func current() -> [SleepBlocker] {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let byPid = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        var result: [SleepBlocker] = []
        for (pidNum, list) in byPid {
            let pid = pidNum.int32Value
            for a in list {
                guard let type = a["AssertType"] as? String, relevant.contains(type) else { continue }
                let name = a["AssertName"] as? String ?? ""
                // powerd's own "keep awake while the display is on" is normal behaviour.
                if name.hasPrefix("Powerd - Prevent sleep while display is on") { continue }
                result.append(SleepBlocker(pid: pid, process: processName(pid), reason: name,
                                           type: type, since: a["AssertStartWhen"] as? Date))
            }
        }
        return result.sorted { ($0.since ?? .distantFuture) < ($1.since ?? .distantFuture) }
    }

    static func processName(_ pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 1024)
        return proc_name(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : "pid \(pid)"
    }
}

// MARK: - Shell helpers

@discardableResult
func run(_ path: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

/// Runs a shell command as root after the standard macOS admin password prompt.
/// Returns nil on success, or an error message (including "user cancelled").
func runAsAdmin(_ command: String, prompt: String) -> String? {
    let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    let promptEsc = prompt.replacingOccurrences(of: "\"", with: "\\\"")
    let source = "do shell script \"\(escaped)\" with prompt \"\(promptEsc)\" with administrator privileges"
    var error: NSDictionary?
    NSAppleScript(source: source)?.executeAndReturnError(&error)
    guard let error else { return nil }
    return error[NSAppleScript.errorMessage] as? String ?? "Échec"
}
