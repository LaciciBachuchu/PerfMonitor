import Foundation
import SwiftUI
import WidgetKit

private extension InstrumentReading {
    static let preview = InstrumentReading(
        generatedAt: .now, cpu: Load(usagePct: 42), gpu: Load(usagePct: 27),
        memory: Memory(usedBytes: 5.6, totalBytes: 8), thermal: Thermal(socC: 54),
        power: Power(systemW: 12.4, portsOutW: 5.6,
                     portsOut: [Port(index: 2, watts: 5.6, location: "left_front", averageWattsLastMinute: 5.5)],
                     portsOutTelemetryAvailable: true)
    )
}

private struct MonitorEntry: TimelineEntry {
    let date: Date
    let reading: InstrumentReading?
}

private struct MonitorTimeline: TimelineProvider {
    func placeholder(in context: Context) -> MonitorEntry {
        MonitorEntry(date: .now, reading: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (MonitorEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            Task { completion(await read()) }
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MonitorEntry>) -> Void) {
        Task {
            let entry = await read()
            completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(15 * 60))))
        }
    }

    private func read() async -> MonitorEntry {
        // The app already collects this data. A widget refresh never starts a sampler.
        let endpoint = URL(string: "http://127.0.0.1:47823/v1/status?top=1")!
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let reading: InstrumentReading?
        do {
            let (data, response) = try await session.data(from: endpoint)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return MonitorEntry(date: .now, reading: nil)
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            decoder.dateDecodingStrategy = .iso8601
            let result = try decoder.decode(InstrumentReading.self, from: data)
            reading = Date().timeIntervalSince(result.generatedAt) <= 30 ? result : nil
        } catch {
            reading = nil
        }
        return MonitorEntry(date: .now, reading: reading)
    }
}

private struct MonitorWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: MonitorEntry

    var body: some View {
        MonitorInstrumentView(reading: entry.reading, size: size, preserveRingColors: renderingMode == .accented)
            .widgetURL(URL(string: "perfmonitor://dashboard"))
            .containerBackground(for: .widget) {
                if #available(macOS 26.0, *) {
                    Color.clear
                } else {
                    Color.primary.opacity(0.07)
                }
            }
    }

    private var size: MonitorInstrumentView.Size {
        switch family {
        case .systemLarge: return .large
        case .systemMedium: return .medium
        default: return .small
        }
    }
}

@main
struct PerfMonitorWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PerfMonitor", provider: MonitorTimeline()) { entry in
            MonitorWidgetView(entry: entry)
        }
        .configurationDisplayName("性能监控")
        .description("用彩色圆环查看 CPU、GPU、内存与供电。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .containerBackgroundRemovable()
    }
}
