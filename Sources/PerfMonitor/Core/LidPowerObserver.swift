import AppKit
import CSensors
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Passive notifications only. In particular, this does not take a sleep assertion.
final class LidPowerObserver {
    private let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    private var port: IONotificationPortRef?
    private var lidNotification: io_object_t = 0
    private var powerNotification: CFRunLoopSource?
    private var wakeNotification: NSObjectProtocol?
    private let onChange: (Bool) -> Void

    init(onChange: @escaping (_ woke: Bool) -> Void) {
        self.onChange = onChange
        guard rootDomain != 0 else { return }

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let port = IONotificationPortCreate(kIOMainPortDefault) {
            self.port = port
            IOServiceAddInterestNotification(port, rootDomain, kIOGeneralInterest, { context, _, message, _ in
                guard message == CSensorsClamshellChangeMessage(), let context else { return }
                Unmanaged<LidPowerObserver>.fromOpaque(context).takeUnretainedValue().onChange(false)
            }, context, &lidNotification)
            IONotificationPortSetDispatchQueue(port, .main)
        }
        powerNotification = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<LidPowerObserver>.fromOpaque(context).takeUnretainedValue().onChange(false)
        }, context)?.takeRetainedValue()
        if let powerNotification {
            CFRunLoopAddSource(CFRunLoopGetMain(), powerNotification, .commonModes)
        }
        wakeNotification = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.onChange(true)
        }
    }

    deinit {
        if let wakeNotification { NSWorkspace.shared.notificationCenter.removeObserver(wakeNotification) }
        if let powerNotification {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerNotification, .commonModes)
        }
        if lidNotification != 0 { IOObjectRelease(lidNotification) }
        if let port { IONotificationPortDestroy(port) }
        if rootDomain != 0 { IOObjectRelease(rootDomain) }
    }

    func isClosedOnBattery(using power: PowerSampler.Result? = nil) -> Bool {
        guard rootDomain != 0,
              let state = IORegistryEntryCreateCFProperty(rootDomain, kAppleClamshellStateKey as CFString,
                                                         kCFAllocatorDefault, 0)?.takeRetainedValue(),
              state as? Bool == true else { return false }
        if let power, power.hasBattery { return !power.onAC }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMBatteryPowerKey
    }
}
