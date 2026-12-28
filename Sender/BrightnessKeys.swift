import AppKit
import CableCore

/// Catches the brightness keys while the pointer is on the iMac. It needs the Accessibility permission, but never asks for it.
@MainActor
final class BrightnessKeys {
    /// Who got a key press. Called after the event was handled.
    var onDecision: ((BrightnessKeyRouter.Decision) -> Void)?
    /// For tests: each event of a brightness key, with its type and code. No other key is ever reported.
    var onPress: ((BrightnessKeyPress, CGEventType, Int) -> Void)?
    /// Whether the keys are being watched now.
    var onWatching: ((Bool) -> Void)?

    /// This Mac controls the iMac, so the keys belong to it wherever the frozen pointer is.
    var controlsIMac = false

    /// `NX_SYSDEFINED`, for which `CGEventType` has no name.
    private static let systemDefined = CGEventType(rawValue: 14)!

    private let iMac: () -> CGDirectDisplayID?
    private let eventTypes: [CGEventType]
    private var router = BrightnessKeyRouter()
    private var trouble = KeyTapTrouble()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    /// Without a window, macOS would slow the timer down, which watches over the permission.
    private var activity: NSObjectProtocol?

    /// `iMac` returns the display that the iMac shows, if there is one. `withOrdinaryKeys` also watches the codes that some
    /// keyboards send as ordinary keys. macOS then passes every typed key through here, so only a test does it.
    init(iMac: @escaping () -> CGDirectDisplayID?, withOrdinaryKeys: Bool = false) {
        self.iMac = iMac
        eventTypes = [Self.systemDefined] + (withOrdinaryKeys ? [.keyDown, .keyUp] : [])
    }

    /// Watches from the moment that the permission is there. It keeps itself alive until `stop`.
    func start() {
        router.start()
        guard timer == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Brightness keys")
        // If the user takes the permission away while the tap is there, macOS can stop all input.
        let timer = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { self.checkPermission() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        checkPermission()
    }

    /// Nobody gets a step after this. The watch itself can go on for up to 3 seconds, until a key that is held for the iMac is
    /// let go.
    func stop() {
        guard timer != nil else { return }
        router.stop(at: Self.now)
        finishIfDone()
        guard timer != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + BrightnessKeyRouter.patience) { self.finishIfDone() }
    }

    private func finishIfDone() {
        // Without a tap, there is no key to wait for.
        guard timer != nil, router.isDone(at: Self.now) || router.isStopping && tap == nil else { return }
        timer?.invalidate()
        timer = nil
        remove()
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func checkPermission() {
        defer { finishIfDone() }
        guard AXIsProcessTrusted() else { return remove() }
        guard let tap else {
            if !router.isStopping, trouble.mayWatch(at: Self.now) { install() }
            return
        }
        // macOS doesn't always say so when it turns it off.
        guard !CGEvent.tapIsEnabled(tap: tap) else { return }
        if trouble.disabled(at: Self.now) {
            // A held key goes on.
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            log("macOS keeps turning off the watch over the brightness keys, so it pauses")
            remove()
        }
    }

    private func install() {
        let mask = eventTypes.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        // The timer keeps `self` alive as long as the tap is there.
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, keys in
            guard let keys else { return Unmanaged.passUnretained(event) }
            // On the main thread, because its run loop has the source.
            let passes = MainActor.assumeIsolated {
                Unmanaged<BrightnessKeys>.fromOpaque(keys).takeUnretainedValue().passes(event, type)
            }
            return passes ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        // Keys that were held before are unknown.
        router = BrightnessKeyRouter()
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        onWatching?(true)
    }

    private func remove() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        source.map { CFRunLoopRemoveSource(CFRunLoopGetMain(), $0, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        onWatching?(false)
    }

    /// Whether macOS gets the event.
    private func passes(_ event: CGEvent, _ type: CGEventType) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Turning it on without the permission can stop all input. Later, because this can also remove the tap that is
            // still calling.
            DispatchQueue.main.async { self.checkPermission() }
            return true
        }
        guard let (press, code) = press(event, type) else { return true }
        let flags = event.flags
        let modifiers = BrightnessKeyRouter.Modifiers(
            shift: flags.contains(.maskShift), option: flags.contains(.maskAlternate),
            controlOrCommand: !flags.isDisjoint(with: [.maskControl, .maskCommand]))
        let decision = press.isDown
            ? router.keyDown(press.key, isRepeat: press.isRepeat, modifiers: modifiers, pointerOnIMac: isPointerOnIMac)
            : router.keyUp(press.key)
        // macOS waits for the answer, so everything else comes later.
        DispatchQueue.main.async {
            self.onPress?(press, type, code)
            self.onDecision?(decision)
            self.finishIfDone()
        }
        switch decision {
        case .pass, .passFromMacBook: return true
        case .step, .swallow: return false
        }
    }

    private func press(_ event: CGEvent, _ type: CGEventType) -> (BrightnessKeyPress, Int)? {
        switch type {
        case Self.systemDefined:
            guard let event = NSEvent(cgEvent: event), event.type == .systemDefined else { return nil }
            return BrightnessKeyPress(subtype: Int(event.subtype.rawValue), data1: event.data1)
                .map { ($0, BrightnessKeyPress.code(data1: event.data1)) }
        case .keyDown, .keyUp:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            return BrightnessKeyPress(keyCode: code, isDown: type == .keyDown,
                                      isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0).map { ($0, code) }
        default:
            return nil
        }
    }

    private var isPointerOnIMac: Bool {
        if controlsIMac { return true }
        guard let iMac = iMac() else { return false }
        let number = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { $0.deviceDescription[number] as? CGDirectDisplayID == iMac }
        return screen.map { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? false
    }
}
