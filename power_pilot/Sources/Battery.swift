import Foundation
import IOKit
import IOKit.ps

/// Snapshot of the internal battery, read from the `AppleSmartBattery` IORegistry entry.
struct BatteryInfo {
    var present = false
    var percent = 0                 // 0-100, as shown by macOS
    var isCharging = false
    var pluggedIn = false
    var fullyCharged = false
    var minutesRemaining: Int?      // to empty on battery, to full when charging
    var cycleCount = 0
    var designCapacity = 0          // mAh
    var maxCapacity = 0             // mAh (current full-charge capacity)
    var voltage = 0.0               // V
    var amperage = 0.0              // A, negative when discharging
    var systemLoadWatts: Double?    // what the whole Mac draws right now
    var temperature: Double?        // °C, when the firmware exposes it
    var adapterName: String?
    var adapterWatts: Int?
    var notChargingReason = 0

    /// Health = current full-charge capacity / design capacity.
    var healthPercent: Int? {
        guard designCapacity > 0, maxCapacity > 0 else { return nil }
        return min(100, Int((Double(maxCapacity) / Double(designCapacity) * 100).rounded()))
    }

    /// Power flowing in (+) or out (−) of the battery, in watts.
    var batteryWatts: Double { voltage * amperage }

    var stateLabel: String {
        if !present { return "Aucune batterie" }
        if fullyCharged { return "Chargée" }
        if isCharging { return "En charge" }
        if pluggedIn { return "Branché, charge en pause" }
        return "Sur batterie"
    }

    static func read() -> BatteryInfo {
        var info = BatteryInfo()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return info }
        defer { IOObjectRelease(service) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return info }

        func int(_ key: String, in d: [String: Any] = dict) -> Int? {
            guard let n = d[key] as? NSNumber else { return nil }
            // Some signed values (Amperage) come back as 64-bit unsigned two's complement.
            return Int(Int32(truncatingIfNeeded: n.int64Value))
        }
        func bool(_ key: String) -> Bool { (dict[key] as? Bool) ?? false }

        info.present = bool("BatteryInstalled")
        info.isCharging = bool("IsCharging")
        info.pluggedIn = bool("ExternalConnected")
        info.fullyCharged = bool("FullyCharged")
        info.cycleCount = int("CycleCount") ?? 0
        // Recent Apple silicon firmware only exposes capacities inside "BatteryData".
        let data = dict["BatteryData"] as? [String: Any] ?? [:]
        info.designCapacity = int("DesignCapacity") ?? int("DesignCapacity", in: data) ?? 0
        info.maxCapacity = int("AppleRawMaxCapacity") ?? int("AppleRawMaxCapacity", in: data)
            ?? int("FullChargeCapacity", in: data) ?? int("NominalChargeCapacity") ?? 0
        info.voltage = Double(int("Voltage") ?? 0) / 1000
        info.amperage = Double(int("Amperage") ?? 0) / 1000

        let current = int("CurrentCapacity") ?? 0
        let maxPct = int("MaxCapacity") ?? 100
        info.percent = maxPct > 0 ? min(100, current * 100 / maxPct) : current

        // 65535 means "still estimating".
        let key = info.isCharging ? "AvgTimeToFull" : "AvgTimeToEmpty"
        if let m = int(key) ?? int("TimeRemaining"), m > 0, m < 65535, info.isCharging || !info.pluggedIn {
            info.minutesRemaining = m
        }
        if let t = int("Temperature"), t > 0 { info.temperature = Double(t) / 100 }

        if let telemetry = dict["PowerTelemetryData"] as? [String: Any],
           let load = int("SystemLoad", in: telemetry), load > 0 {
            info.systemLoadWatts = Double(load) / 1000
        } else {
            info.systemLoadWatts = abs(info.batteryWatts) > 0 && !info.pluggedIn ? abs(info.batteryWatts) : nil
        }
        if let adapter = dict["AdapterDetails"] as? [String: Any], info.pluggedIn {
            info.adapterName = adapter["Name"] as? String
            info.adapterWatts = int("Watts", in: adapter)
        }
        if let charger = dict["ChargerData"] as? [String: Any] {
            info.notChargingReason = int("NotChargingReason", in: charger) ?? 0
        }
        return info
    }
}

func formatMinutes(_ m: Int) -> String {
    m >= 60 ? String(format: "%d h %02d", m / 60, m % 60) : "\(m) min"
}
