import AppKit
import CableCore
import IOKit.ps

/// Reports when this Mac is locked or used by another user, when its displays sleep, and where its power comes from.
final class PowerState: NSObject {
    /// Called on the main thread. Set it before `start`.
    var onEvent: ((MacScreen.Event) -> Void)?

    private var powerSource: CFRunLoopSource?
    private var power: MacScreen.Event?

    /// Reports the present state first. Call it on the main thread.
    func start() {
        let distributed = DistributedNotificationCenter.default(), workspace = NSWorkspace.shared.notificationCenter
        // Otherwise AppKit holds them back while another app is in front.
        distributed.addObserver(self, selector: #selector(locked), name: Notification.Name("com.apple.screenIsLocked"),
                                object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(unlocked), name: Notification.Name("com.apple.screenIsUnlocked"),
                                object: nil, suspensionBehavior: .deliverImmediately)
        workspace.addObserver(self, selector: #selector(slept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(woke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(switchedAway), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(switchedBack), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<PowerState>.fromOpaque(context).takeUnretainedValue().reportPower()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }

        reportPower()
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { locked() }
        if session?[kCGSessionOnConsoleKey as String] as? Bool == false { switchedAway() }
        if VirtualDisplay.sleepState == .real(areAsleep: true) { slept() }
    }

    /// Call it on the main thread.
    func stop() {
        onEvent = nil
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        powerSource.map(CFRunLoopSourceInvalidate)
        powerSource = nil
    }

    @objc private func locked() { onEvent?(.locked(for: MacScreen.lockedTime(in: .standard))) }
    @objc private func unlocked() { onEvent?(.unlocked) }
    @objc private func slept() { onEvent?(.slept) }
    @objc private func woke() { onEvent?(.woke) }
    @objc private func switchedAway() { onEvent?(.switchedAway) }
    @objc private func switchedBack() { onEvent?(.switchedBack) }

    private func reportPower() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return }
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        let hasBattery = sources.contains {
            let source = IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
            return source?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
        let provider = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        let power = MacScreen.Event.power(hasBattery: hasBattery, isOnCharger: provider == kIOPMACPowerKey)
        // macOS also calls for each percent of the battery.
        guard power != self.power else { return }
        self.power = power
        onEvent?(power)
    }
}
