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
    /// Undoes that, and puts the pointer there first.
    var givePointerBack: (CGPoint?) -> Void
    /// Somebody uses this Mac.
    var declareUse: () -> Void
    /// Nil if it can't be started.
    var makeGuard: () -> HangGuard?
}

/// An event tap. While it is there, macOS waits for the answer to each event.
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
            givePointerBack: { place in
                if let place { CGWarpMouseCursorPosition(place) }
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
    private var port: CFMachPort!
    private var source: CFRunLoopSource?

    init?(_ types: [CGEventType], onlyListens: Bool, onEvent: @escaping (CGEvent, CGEventType) -> Bool) {
        self.onEvent = onEvent
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        // Before every other program that changes keys, such as one for typing Vietnamese. The owner keeps `self` until `remove`.
        port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: onlyListens ? .listenOnly : .defaultTap,
                                 eventsOfInterest: mask, callback: { _, type, event, tap in
            guard let tap else { return Unmanaged.passUnretained(event) }
            let passes = Unmanaged<EventTap>.fromOpaque(tap).takeUnretainedValue().onEvent(event, type)
            return passes ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard port != nil else { return nil }
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    }

    var isEnabled: Bool { CGEvent.tapIsEnabled(tap: port) }

    func disable() { CGEvent.tapEnable(tap: port, enable: false) }

    func remove() {
        disable()
        source.map { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), $0, .commonModes) }
        CFMachPortInvalidate(port)
    }
}

/// macOS lets only the app in front hide the pointer, except with this private property. Without it, the pointer is seen but
/// still frozen.
private enum PointerInBackground {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    static func allow() { _ = isAllowed }

    private static let isAllowed: Bool = {
        guard let connection = find("CGSMainConnectionID", as: MainConnection.self)?(),
              let set = find("CGSSetConnectionProperty", as: SetProperty.self) else { return false }
        return set(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
    }()

    private static func find<Function>(_ name: String, as type: Function.Type) -> Function? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
}
