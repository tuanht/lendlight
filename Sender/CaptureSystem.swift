import AppKit
import CableCore
import IOKit.pwr_mgt

/// The calls to macOS that take this Mac's input away and give it back, so that a test can stand in for them.
struct CaptureSystem {
    struct Held {
        /// By key code, without Caps Lock.
        var keys: Set<UInt16> = []
        var buttons: Set<UInt8> = []
        var isCapsLockOn = false
    }

    /// Whether macOS lets this app catch input. Called on any thread, and never asks the user.
    var isAllowed: () -> Bool
    /// Calls `onEvent` on the present thread with each event of `types`, and lets it through if that returns true. With
    /// `onlyListens`, it goes through in any case.
    var makeTap: (_ types: [CGEventType], _ onlyListens: Bool, _ onEvent: @escaping (CGEvent, CGEventType) -> Bool) -> CaptureTap?
    /// What is down at this moment.
    var held: () -> Held
    /// Freezes and hides the pointer.
    var takePointer: () -> Void
    /// Hides the pointer again if macOS shows it meanwhile, as it does when a full-screen app brings out its menu bar. Call it
    /// again and again between `takePointer` and `givePointerBack`, which is still needed only once.
    var keepPointerHidden: () -> Void
    /// Undoes that, and puts the pointer there first.
    var givePointerBack: (CGPoint?) -> Void
    /// Somebody uses this Mac.
    var declareUse: () -> Void
    /// Nil if it can't be started.
    var makeGuard: () -> HangGuard?
}

/// One event tap, or several that come and go together. While it is there, macOS waits for the answer to each event.
protocol CaptureTap: AnyObject {
    /// Any thread.
    var isEnabled: Bool { get }
    /// Turns it off for good, from any thread. macOS lets everything through from then on.
    func disable()
    /// On the thread that made it, but not from its own callback.
    func remove()
}

extension CaptureSystem {
    static var real: CaptureSystem {
        var use = IOPMAssertionID(0)
        return CaptureSystem(
            isAllowed: AXIsProcessTrusted,
            makeTap: { EventTap($0, onlyListens: $1, onEvent: $2) },
            held: {
                let capsLock = UInt16(57)
                return Held(
                    keys: Set(KeyMap.keyCodes.filter { $0 != capsLock && CGEventSource.keyState(.hidSystemState, key: $0) }),
                    buttons: Set((0 ..< 32).filter {
                        CGMouseButton(rawValue: UInt32($0)).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
                    }),
                    isCapsLockOn: CGEventSource.flagsState(.hidSystemState).contains(.maskAlphaShift))
            },
            takePointer: {
                PointerInBackground.allow()
                CGAssociateMouseAndMouseCursorPosition(0)
                CGDisplayHideCursor(CGMainDisplayID())
            },
            keepPointerHidden: {
                guard PointerInBackground.isVisible else { return }
                // macOS counts how often the pointer was hidden, so the count stays the same.
                CGDisplayShowCursor(CGMainDisplayID())
                CGDisplayHideCursor(CGMainDisplayID())
            },
            givePointerBack: { place in
                if let place {
                    // macOS ignores the trackpad for a quarter of a second after that otherwise.
                    CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
                    CGWarpMouseCursorPosition(place)
                }
                CGAssociateMouseAndMouseCursorPosition(1)
                CGDisplayShowCursor(CGMainDisplayID())
            },
            declareUse: {
                IOPMAssertionDeclareUserActivity("This Mac's keyboard controls the iMac" as CFString, kIOPMUserActiveLocal, &use)
            },
            makeGuard: { HangGuard() })
    }
}

private final class EventTap: CaptureTap {
    private let onEvent: (CGEvent, CGEventType) -> Bool
    private var ports: [CFMachPort] = []
    private var sources: [CFRunLoopSource] = []

    init?(_ types: [CGEventType], onlyListens: Bool, onEvent: @escaping (CGEvent, CGEventType) -> Bool) {
        self.onEvent = onEvent
        let gestures = types.filter(CapturedEvent.gestureTypes.contains)
        // Before every other program that changes keys, such as one for typing Vietnamese.
        guard listen(to: types.filter { !gestures.contains($0) }, at: .cghidEventTap, onlyListens),
              // The Dock takes its swipes after this place, and InstantSpaceSwitcher keeps them from it here.
              gestures.isEmpty || listen(to: gestures, at: .cgSessionEventTap, onlyListens) else {
            remove()
            return nil
        }
    }

    /// The owner keeps `self` until `remove`.
    private func listen(to types: [CGEventType], at place: CGEventTapLocation, _ onlyListens: Bool) -> Bool {
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let port = CGEvent.tapCreate(tap: place, place: .headInsertEventTap, options: onlyListens ? .listenOnly : .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, tap in
            guard let tap else { return Unmanaged.passUnretained(event) }
            let passes = Unmanaged<EventTap>.fromOpaque(tap).takeUnretainedValue().onEvent(event, type)
            return passes ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        ports.append(port)
        if let source = CFMachPortCreateRunLoopSource(nil, port, 0) {
            sources.append(source)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        return true
    }

    /// One that is off lets everything through, and only half would be caught.
    var isEnabled: Bool { ports.allSatisfy(CGEvent.tapIsEnabled) }

    func disable() { ports.forEach { CGEvent.tapEnable(tap: $0, enable: false) } }

    func remove() {
        disable()
        sources.forEach { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), $0, .commonModes) }
        ports.forEach(CFMachPortInvalidate)
    }
}

/// macOS lets only the app in front hide the pointer, except with this private property. Without it, the pointer is seen but
/// still frozen. Whether it is seen has a public call, but the SDK calls it out of date.
private enum PointerInBackground {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
    private typealias IsVisible = @convention(c) () -> UInt32

    static func allow() { _ = isAllowed }

    /// False if macOS doesn't say.
    static var isVisible: Bool { visible.map { $0() != 0 } ?? false }

    private static let visible = find("CGCursorIsVisible", as: IsVisible.self)

    private static let isAllowed: Bool = {
        guard let connection = find("CGSMainConnectionID", as: MainConnection.self)?(),
              let set = find("CGSSetConnectionProperty", as: SetProperty.self) else { return false }
        return set(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
    }()

    private static func find<Function>(_ name: String, as type: Function.Type) -> Function? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
}
