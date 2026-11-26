import Foundation
import SwiftUI
import WidgetKit

struct InstrumentReading: Decodable {
    struct Load: Decodable { let usagePct: Double }
    struct Thermal: Decodable { let socC: Double? }
    struct Memory: Decodable {
        let usedBytes: Double
        let totalBytes: Double
        var usagePct: Double { totalBytes > 0 ? usedBytes / totalBytes * 100 : 0 }
    }
    struct Port: Decodable, Identifiable {
        let index: Int
        let watts: Double
        let location: String?
        let averageWattsLastMinute: Double?
        var id: Int { index }
        var label: String {
            switch location {
            case "left_rear": return "左后 USB‑C"
            case "left_front": return "左前 USB‑C"
            default: return "USB‑C \(index)"
            }
        }
    }
    struct Power: Decodable {
        let systemW: Double
        let portsOutW: Double
        let portsOut: [Port]?
        let portsOutTelemetryAvailable: Bool?

        var activePorts: [Port] {
            (portsOut ?? []).sorted { $0.watts > $1.watts }
        }
    }
    let generatedAt: Date
    let cpu: Load
    let gpu: Load
    let memory: Memory
    let thermal: Thermal
    let power: Power
}

struct MonitorInstrumentView: View {
    enum Size { case small, medium, large }
    enum Footer { case usb, battery(Battery?) }

    struct Battery {
        let charge: Double
        let onAC: Bool
        let charging: Bool
        let fullyCharged: Bool
        let watts: Double

        var status: String {
            if !onAC || watts < -0.05 { return "电池供电" }
            if charging || watts > 0.05 { return "正在充电" }
            if fullyCharged { return "已充满" }
            return "已接电 · 未充电"
        }
    }

    let reading: InstrumentReading?
    let size: Size
    var preserveRingColors = false
    var opensDashboard = true
    var footer: Footer = .usb

    var body: some View {
        Group {
            if let reading {
                switch size {
                case .large: large(reading)
                case .medium: medium(reading)
                case .small: small(reading)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    header
                    Spacer()
                    Text("暂无数据").font(.headline)
                    if opensDashboard {
                        Text("点按打开 PerfMonitor").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        Label("性能监控", systemImage: "bolt.fill")
            .font(.system(size: 12, weight: .semibold))
    }

    private func small(_ reading: InstrumentReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            watts(reading.power.systemW, size: 26)
            Spacer(minLength: 0)
            rings(reading, size: 43, includeMemory: false)
            Spacer(minLength: 0)
            sampledTime(reading).font(.caption2)
        }
    }

    private func medium(_ reading: InstrumentReading) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                header
                Spacer()
                sampledTime(reading).font(.caption2)
            }
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("整机功耗").font(.caption).foregroundStyle(.secondary)
                    watts(reading.power.systemW, size: 29)
                    temperature(reading).font(.caption2)
                }
                .frame(minWidth: 91, alignment: .leading)
                rings(reading, size: 51, includeMemory: true)
            }
            Spacer(minLength: 0)
            if let port = reading.power.activePorts.first {
                Label {
                    Text(verbatim: port.label + " · " + formattedWatts(port.watts))
                } icon: {
                    Image(systemName: "powerplug")
                }
                .font(.caption2.weight(.medium))
                .lineLimit(1)
            }
        }
    }

    private func large(_ reading: InstrumentReading) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                header
                Spacer()
                sampledTime(reading).font(.caption)
            }
            Spacer(minLength: 8)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("整机功耗").font(.caption).foregroundStyle(.secondary)
                    watts(reading.power.systemW, size: 40)
                }
                Spacer()
                temperature(reading).font(.caption.weight(.medium))
            }
            Spacer(minLength: 8)
            rings(reading, size: 77, includeMemory: true)
            Spacer(minLength: 8)
            Divider()
            Group {
                switch footer {
                case .usb: ports(reading.power)
                case .battery(let reading): battery(reading)
                }
            }
            .padding(.top, 8)
        }
    }

    private func battery(_ battery: Battery?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                if let battery {
                    Label("电池 " + battery.charge.formatted(.percent.precision(.fractionLength(0))),
                          systemImage: battery.charging ? "battery.100percent.bolt" : "battery.100percent")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(battery.status).font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("无内置电池", systemImage: "battery.100percent").font(.caption)
                }
            }
            if let battery {
                HStack {
                    Text(verbatim: "放电 " + formattedWatts(battery.watts < -0.05 ? -battery.watts : 0))
                    Spacer()
                    Text(verbatim: "充电 " + formattedWatts(battery.watts > 0.05 ? battery.watts : 0))
                }
                .font(.caption.weight(.medium))
                .monospacedDigit()
            }
        }
    }

    private func ports(_ power: InstrumentReading.Power) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("USB‑C 对外供电", systemImage: "powerplug")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(verbatim: power.portsOutTelemetryAvailable == false ? "—" : formattedWatts(power.portsOutW))
                    .font(.caption.weight(.semibold)).monospacedDigit()
            }
            ForEach(power.activePorts.prefix(2)) { port in
                HStack(spacing: 8) {
                    Text(verbatim: port.label)
                    Spacer(minLength: 0)
                    if let average = port.averageWattsLastMinute {
                        Text(verbatim: "60 秒均值 " + formattedWatts(average))
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: formattedWatts(port.watts))
                }
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
    }

    private func rings(_ reading: InstrumentReading, size: CGFloat, includeMemory: Bool) -> some View {
        HStack(spacing: 9) {
            LoadRing(label: "CPU", percent: reading.cpu.usagePct, color: .cyan, size: size, preserveColor: preserveRingColors)
            LoadRing(label: "GPU", percent: reading.gpu.usagePct,
                     color: Color(red: 0.67, green: 0.49, blue: 1), size: size,
                     preserveColor: preserveRingColors)
            if includeMemory {
                LoadRing(label: "内存", percent: reading.memory.usagePct,
                         color: Color(red: 0.34, green: 0.92, blue: 0.63), size: size,
                         preserveColor: preserveRingColors)
            }
        }
    }

    private func watts(_ value: Double, size: CGFloat) -> some View {
        Text(verbatim: formattedWatts(value))
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .accessibilityLabel("整机功耗")
            .accessibilityValue(Text(verbatim: formattedWatts(value)))
    }

    private func temperature(_ reading: InstrumentReading) -> some View {
        let value = reading.thermal.socC.map { $0.formatted(.number.precision(.fractionLength(0))) + "°C" } ?? "—"
        return Label {
            Text(verbatim: "SoC " + value).monospacedDigit()
        } icon: {
            Image(systemName: "thermometer.medium")
        }
        .foregroundStyle(.secondary)
    }

    private func sampledTime(_ reading: InstrumentReading) -> some View {
        // Preformat the time so WidgetKit archives plain accessibility text.
        Text(verbatim: "采样 " + reading.generatedAt.formatted(date: .omitted, time: .shortened))
            .foregroundStyle(.secondary)
    }

    private func formattedWatts(_ watts: Double) -> String {
        watts.formatted(.number.precision(.fractionLength(1))) + " W"
    }
}

private struct LoadRing: View {
    let label: String
    let percent: Double
    let color: Color
    let size: CGFloat
    let preserveColor: Bool

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                ringArtwork
                    .accessibilityHidden(true)
                Text(verbatim: percent.formatted(.number.precision(.fractionLength(0))) + "%")
                    .font(.system(size: size * 0.27, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, size * 0.15)
            }
            .frame(width: size, height: size)
            Text(verbatim: label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var ringArtwork: some View {
        if #available(macOS 15.0, *), preserveColor, let image = renderedRing {
            // The system supplies the glass. Keep the three data colors in its accented mode.
            Image(decorative: image, scale: 2)
                .widgetAccentedRenderingMode(.fullColor)
        } else {
            ringPaths
        }
    }

    @MainActor private var renderedRing: CGImage? {
        let renderer = ImageRenderer(content: ringPaths)
        renderer.scale = 2
        return renderer.cgImage
    }

    private var ringPaths: some View {
        let width = size * 0.09
        return ZStack {
            Circle().strokeBorder(color.opacity(0.24), lineWidth: width)
            Circle().trim(from: 0, to: min(max(percent / 100, 0), 1))
                .stroke(AngularGradient(colors: [color, color.opacity(0.65), color],
                                        center: .center),
                        style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(width / 2)
        }
        .frame(width: size, height: size)
    }
}
