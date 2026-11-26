import Foundation
import IOKit

/// Charging, adapter and USB-C power-out telemetry from AppleSmartBattery.
final class PowerSampler {
    enum PortLocation: String, Codable {
        case leftRear = "left_rear"
        case leftFront = "left_front"
    }

    struct Port: Codable, Identifiable {
        var index: Int
        var volts: Double
        var amps: Double
        var watts: Double
        var location: PortLocation?
        var averageWattsLastMinute: Double?
        var continuousSeconds: Int?
        var id: Int { index }
        var label: String { PowerSampler.portLabel(index, location: location) }
    }

    private static let modelID = HardwareInfo.sysctlString("hw.model")

    static func portLocation(_ index: Int) -> PortLocation? {
        // On MacBook Neo, HPM port 1 exposes DisplayPort/USB 3 and port 2 exposes USB 2.
        guard modelID == "Mac17,5" else { return nil }
        switch index {
        case 1: return .leftRear
        case 2: return .leftFront
        default: return nil
        }
    }

    static func portLabel(_ index: Int, location: PortLocation?) -> String {
        switch location {
        case .leftRear: return "左后 USB‑C（靠转轴）"
        case .leftFront: return "左前 USB‑C（靠耳机孔）"
        case nil: return "USB‑C 端口 \(index)"
        }
    }

    struct Adapter: Codable {
        var description: String
        var ratedW: Double          // what the Mac negotiated / the adapter reports
        var volts: Double
        var amps: Double
        var maxOfferedW: Double?    // highest PD profile the charger advertises
    }

    struct Result: Codable {
        var hasBattery = false
        var percent: Double = 0
        var charging = false
        var onAC = false
        var fullyCharged = false
        /// + into the battery, − out of it.
        var batteryW: Double = 0
        /// Power entering the Mac from the USB-C input.
        var systemInW: Double?
        /// What the system is drawing in total (from battery and/or adapter).
        var systemLoadW: Double?
        var adapter: Adapter?
        /// Power the Mac is supplying to devices on its own ports.
        var portsOut: [Port] = []
        var portsOutTelemetryAvailable = false
        var health: Double?
        var cycles: Int?
        var designCapacityMAh: Int?
        var minutesToFull: Int?
        var minutesToEmpty: Int?
        var notChargingReason: Int?
        var thermallyLimitedChargeSeconds: Int?

        var portsOutW: Double { portsOut.reduce(0) { $0 + $1.watts } }
    }

    private var service: io_service_t = 0
    private struct PortSample {
        let date: Date
        let watts: [Int: Double]
        let gapLimit: TimeInterval
    }
    private var portSamples: [PortSample] = []
    private var portActiveSince: [Int: Date] = [:]

    init() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    }

    deinit { if service != 0 { IOObjectRelease(service) } }

    func sample(at now: Date = .now, portGapLimit: TimeInterval = 10) -> Result {
        var r = Result()
        guard service != 0 else { return r }
        func prop(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

        guard let cur = num(prop("CurrentCapacity")), let maxCap = num(prop("MaxCapacity")), maxCap > 0 else { return r }
        r.hasBattery = true
        r.percent = cur / maxCap
        r.charging = prop("IsCharging") as? Bool ?? false
        r.onAC = prop("ExternalConnected") as? Bool ?? false
        r.fullyCharged = prop("FullyCharged") as? Bool ?? false
        r.cycles = (prop("CycleCount") as? NSNumber)?.intValue

        let volts = (num(prop("Voltage")) ?? 0) / 1000
        let amps = Double(Int16(truncatingIfNeeded: (prop("InstantAmperage") as? NSNumber)?.intValue ?? 0)) / 1000
        r.batteryW = volts * amps

        if let t = prop("PowerTelemetryData") as? [String: Any] {
            r.systemInW = num(t["SystemPowerIn"]).map { $0 / 1000 }
            r.systemLoadW = num(t["SystemLoad"]).map { $0 / 1000 }
        }
        if !r.onAC { r.systemInW = 0 }

        if r.onAC, let a = prop("AdapterDetails") as? [String: Any] {
            let menu = (a["UsbHvcMenu"] as? [[String: Any]]) ?? []
            let offered = menu.compactMap { m -> Double? in
                guard let v = num(m["MaxVoltage"]), let i = num(m["MaxCurrent"]), v < 65535, i < 65535 else { return nil }
                return v * i / 1e6
            }.max()
            r.adapter = Adapter(
                description: a["Description"] as? String ?? "",
                ratedW: num(a["Watts"]) ?? 0,
                volts: (num(a["AdapterVoltage"]) ?? 0) / 1000,
                amps: (num(a["Current"]) ?? 0) / 1000,
                maxOfferedW: offered
            )
        }

        if let outs = prop("PowerOutDetails") as? [[String: Any]] {
            r.portsOutTelemetryAvailable = true
            var active: [Int: Port] = [:]
            for o in outs {
                guard let index = (o["PortIndex"] as? NSNumber)?.intValue, index >= 0,
                      let milliwatts = num(o["Watts"]), milliwatts.isFinite, milliwatts > 50 else { continue }
                active[index] = Port(index: index, volts: (num(o["AdapterVoltage"]) ?? 0) / 1000,
                                     amps: (num(o["Current"]) ?? 0) / 1000, watts: milliwatts / 1000,
                                     location: Self.portLocation(index))
            }
            r.portsOut = updatePorts(active, at: now, gapLimit: portGapLimit)
        } else {
            portSamples.removeAll(keepingCapacity: true)
            portActiveSince.removeAll(keepingCapacity: true)
        }

        // Newer Macs keep capacities inside BatteryData; Nominal/Design matches System Settings.
        let data = prop("BatteryData") as? [String: Any]
        let design = num(prop("DesignCapacity")) ?? num(data?["DesignCapacity"])
        let nominal = num(prop("AppleRawMaxCapacity")) ?? num(data?["NominalChargeCapacity"])
        if let design, let nominal, design > 0 { r.health = min(nominal / design, 1) }
        r.designCapacityMAh = design.map { Int($0) }

        if let m = (prop("AvgTimeToFull") as? NSNumber)?.intValue, m > 0, m < 65535 { r.minutesToFull = m }
        if let m = (prop("AvgTimeToEmpty") as? NSNumber)?.intValue, m > 0, m < 65535 { r.minutesToEmpty = m }
        if let c = prop("ChargerData") as? [String: Any] {
            r.notChargingReason = (c["NotChargingReason"] as? NSNumber)?.intValue
            r.thermallyLimitedChargeSeconds = (c["TimeChargingThermallyLimited"] as? NSNumber)?.intValue
        }
        return r
    }

    private func updatePorts(_ active: [Int: Port], at now: Date, gapLimit: TimeInterval) -> [Port] {
        if let previous = portSamples.last {
            let gap = now.timeIntervalSince(previous.date)
            if gap <= 0 || gap > max(previous.gapLimit, gapLimit) {
                portSamples.removeAll(keepingCapacity: true)
                portActiveSince.removeAll(keepingCapacity: true)
            }
        }
        portActiveSince = portActiveSince.filter { active[$0.key] != nil }
        for index in active.keys where portActiveSince[index] == nil { portActiveSince[index] = now }

        let cutoff = now.addingTimeInterval(-60)
        portSamples.append(PortSample(date: now, watts: active.mapValues(\.watts), gapLimit: gapLimit))
        // Keep one reading at or before the cutoff to measure the overlapping interval.
        if let start = portSamples.lastIndex(where: { $0.date <= cutoff }), start > 0 {
            portSamples.removeFirst(start)
        }
        let elapsed = now.timeIntervalSince(max(cutoff, portSamples[0].date))
        var energy: [Int: Double] = [:]
        for (earlier, later) in zip(portSamples, portSamples.dropFirst()) {
            let seconds = later.date.timeIntervalSince(max(cutoff, earlier.date))
            for (index, watts) in earlier.watts { energy[index, default: 0] += watts * seconds }
        }
        return active.values.sorted { $0.index < $1.index }.map { port in
            var port = port
            port.averageWattsLastMinute = elapsed > 0 ? (energy[port.index] ?? 0) / elapsed : nil
            port.continuousSeconds = portActiveSince[port.index].map { Int(now.timeIntervalSince($0)) }
            return port
        }
    }
}
