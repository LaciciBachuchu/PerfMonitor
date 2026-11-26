import AppKit
import CoreGraphics
import Observation
import SwiftUI

/// A glass instrument on the desktop, below ordinary app windows.
final class DesktopInstrumentController: NSObject, NSWindowDelegate {
    static let shared = DesktopInstrumentController()
    static let defaultsKey = "desktopInstrument"
    private static let frameName = "PerfMonitorDesktopInstrument"

    private let model = DesktopInstrumentState()
    private weak var monitor: Monitor?
    private var panel: DesktopInstrumentPanel?
    private var lastRefresh: TimeInterval?
    private var defaultsObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var overviewTimer: Timer?
    private var overviewCheckInFlight = false
    private var hiddenForOverview = false

    func attach(_ monitor: Monitor) {
        self.monitor = monitor
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.sync()
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            self?.position()
        }
        sync()
    }

    func update(with snapshot: Snapshot) {
        guard let panel, panel.isVisible, panel.occlusionState.contains(.visible) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastRefresh, now - lastRefresh < 10 { return }
        lastRefresh = now
        display(snapshot)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        syncOverviewTimer()
        if #available(macOS 26.0, *), let panel, panel.occlusionState.contains(.visible) {
            (panel.contentView as? DesktopInstrumentGlassView)?.scheduleMaterialUpdate()
        }
        guard let monitor else { return }
        update(with: monitor.snapshot)
    }

    private func sync() {
        let enabled = UserDefaults.standard.bool(forKey: Self.defaultsKey)
        if enabled, panel == nil {
            show()
        } else if !enabled, let panel {
            self.panel = nil
            hiddenForOverview = false
            syncOverviewTimer()
            panel.orderOut(nil)
            model.sample = nil
            lastRefresh = nil
        }
    }

    private func show() {
        guard let monitor else { return }
        let panel = DesktopInstrumentPanel(
            contentRect: NSRect(x: 0, y: 0, width: 344, height: 344),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.title = "桌面仪表盘"
        panel.identifier = NSUserInterfaceItemIdentifier("desktopInstrument")
        // Transient windows also disappear when Show Desktop moves regular windows aside.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isFloatingPanel = false
        panel.isExcludedFromWindowsMenu = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.contentView = makeGlassContent()
        panel.onDragEnd = { [weak self] panel in
            self?.position()
            panel.saveFrame(usingName: Self.frameName)
        }
        panel.delegate = self
        self.panel = panel
        if monitor.snapshot.system.memory.total > 0 {
            display(monitor.snapshot)
            lastRefresh = ProcessInfo.processInfo.systemUptime
        }
        if !panel.setFrameUsingName(Self.frameName),
           let frame = NSScreen.screens.first?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.minX + 16, y: frame.maxY - 16))
        }
        position()
        // Set the level after configuring the panel. Finder's desktop surface would intercept drags below it.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.orderFrontRegardless()
        syncOverviewTimer()
    }

    private func syncOverviewTimer() {
        guard let panel, hiddenForOverview || panel.occlusionState.contains(.visible) else {
            overviewTimer?.invalidate()
            overviewTimer = nil
            return
        }
        guard overviewTimer == nil else { return }
        let timer = Timer(timeInterval: 0.20, repeats: true) { [weak self] _ in
            self?.checkOverview()
        }
        timer.tolerance = 0.04
        overviewTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        checkOverview()
    }

    private func checkOverview() {
        guard let panel, !overviewCheckInFlight else { return }
        overviewCheckInFlight = true
        let displaySizes = NSScreen.screens.map(\.frame.size)
        DispatchQueue.global(qos: .utility).async { [weak self, weak panel] in
            let showing = Self.isMissionControlVisible(displaySizes: displaySizes)
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self else { return }
                self.overviewCheckInFlight = false
                guard let panel, panel === self.panel, self.overviewTimer != nil,
                      showing != self.hiddenForOverview else { return }
                self.hiddenForOverview = showing
                if showing {
                    panel.orderOut(nil)
                } else {
                    panel.orderFrontRegardless()
                }
                self.syncOverviewTimer()
            }
        }
    }

    private static func isMissionControlVisible(displaySizes: [CGSize]) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
                as? [[String: Any]] else { return false }
        var hasShield = false
        var hasSpacesBar = false
        for window in windows {
            let owner = window[kCGWindowOwnerName as String] as? String
            let level = window[kCGWindowLayer as String] as? Int
            if #available(macOS 27.0, *) {
                guard owner == "WindowManager" else { continue }
                // Show Desktop uses a different surface. A stage icon can share layer 19.
                if level == 14 { hasSpacesBar = true }
                if level == 19, let rawBounds = window[kCGWindowBounds as String] as? NSDictionary,
                   let bounds = CGRect(dictionaryRepresentation: rawBounds),
                   displaySizes.contains(where: { bounds.width >= $0.width && bounds.height >= $0.height }) {
                    hasShield = true
                }
            } else if owner == "Dock", level == 18 {
                return true
            }
        }
        return hasShield && hasSpacesBar
    }

    private func position() {
        guard let panel, let screen = panel.screen ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let frame = panel.frame
        let x = min(max(frame.minX, visible.minX), max(visible.minX, visible.maxX - frame.width))
        let y = min(max(frame.minY, visible.minY), max(visible.minY, visible.maxY - frame.height))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func makeGlassContent() -> NSView {
        let host = DesktopInstrumentHostingView(rootView: DesktopInstrumentView(model: model))
        host.sizingOptions = []
        if #available(macOS 26.0, *) {
            return DesktopInstrumentGlassView(content: host)
        }
        let glass = NSVisualEffectView()
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 28
        glass.layer?.masksToBounds = true
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        return glass
    }

    private func display(_ snapshot: Snapshot) {
        let memory = snapshot.system.memory
        guard memory.total > 0 else { return }
        let power = snapshot.power
        let reading = InstrumentReading(
            generatedAt: snapshot.time,
            cpu: .init(usagePct: snapshot.system.cpuTotal * 100),
            gpu: .init(usagePct: snapshot.gpuUtil * 100),
            memory: .init(usedBytes: memory.used, totalBytes: memory.total),
            thermal: .init(socC: snapshot.socTemp),
            power: .init(systemW: snapshot.totalW, portsOutW: 0, portsOut: nil,
                         portsOutTelemetryAvailable: nil)
        )
        let battery = power.hasBattery ? MonitorInstrumentView.Battery(
            charge: power.percent, onAC: power.onAC, charging: power.charging,
            fullyCharged: power.fullyCharged, watts: power.batteryW
        ) : nil
        model.sample = (reading, battery)
    }
}

@available(macOS 26.0, *)
private final class DesktopInstrumentGlassView: NSView {
    private let glass = NSGlassEffectView()
    private var updateScheduled = false

    init(content: NSView) {
        super.init(frame: .zero)
        glass.style = .clear
        glass.cornerRadius = 28
        glass.wantsLayer = true
        glass.contentView = content
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleMaterialUpdate()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        scheduleMaterialUpdate()
    }

    override func layout() {
        super.layout()
        scheduleMaterialUpdate()
    }

    func scheduleMaterialUpdate() {
        guard window != nil, !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            guard self.window != nil, let layer = self.glass.layer,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
            let dark = self.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            self.updateMaterial(in: layer, dark: dark)
        }
    }

    private func updateMaterial(in layer: CALayer, dark: Bool) {
        // AppKit's public Clear style doesn't expose blur or refraction controls.
        // Tune only the existing native filter, and keep the system material if its inputs change.
        for case let filter as NSObject in layer.filters ?? [] {
            guard filter.responds(to: NSSelectorFromString("inputKeys")),
                  filter.responds(to: NSSelectorFromString("name")),
                  filter.value(forKey: "name") as? String == "glassBackground",
                  let keys = filter.value(forKey: "inputKeys") as? [String],
                  keys.contains("inputBlurRadius"), keys.contains("inputRefractionOpacity") else { continue }

            let settings: [(String, Double)] = [
                ("inputBlurRadius", 2),
                ("inputFaceColorMatrixBlack", dark ? 0.0 : 0.18),
                ("inputFaceColorMatrixWhite", dark ? 0.35 : 0.84),
                // Keep the inner lens and suppress the outer pass that repeats the straight backdrop.
                ("inputRefractionOpacity", 0),
            ] + keys.filter { $0.hasPrefix("inputBlurOpacity") }.map { ($0, 0.12) }
            for (key, value) in settings where keys.contains(key) {
                guard let current = filter.value(forKey: key) as? NSNumber,
                      current.doubleValue != value else { continue }
                layer.setValue(value, forKeyPath: "filters.glassBackground.\(key)")
            }
        }
        for child in layer.sublayers ?? [] { updateMaterial(in: child, dark: dark) }
    }
}

private final class DesktopInstrumentPanel: NSPanel {
    var onDragEnd: ((DesktopInstrumentPanel) -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            performDrag(with: event)
            onDragEnd?(self)
        } else {
            super.sendEvent(event)
        }
    }
}

private final class DesktopInstrumentHostingView: NSHostingView<DesktopInstrumentView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }
}

@Observable
private final class DesktopInstrumentState {
    var sample: (reading: InstrumentReading, battery: MonitorInstrumentView.Battery?)?
}

private struct DesktopInstrumentView: View {
    let model: DesktopInstrumentState

    var body: some View {
        MonitorInstrumentView(reading: model.sample?.reading, size: .large, opensDashboard: false,
                              footer: .battery(model.sample?.battery))
            .padding(18)
    }
}
