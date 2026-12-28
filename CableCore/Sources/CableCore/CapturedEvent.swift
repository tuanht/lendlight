import AppKit

/// Which fields of an event hold a movement in points, after this Mac's own acceleration.
public enum MovementSource: String, Sendable {
    /// The documented delta fields.
    case deltas
    /// The change of the pointer's place. Only as long as the pointer isn't frozen, so only a test uses it.
    case location
    /// The fields 170 and 171. Apple's header calls them the movement without acceleration, so they may not fit.
    case unaccelerated

    public func movement(in event: CGEvent) -> CGVector {
        switch self {
        case .deltas:
            CGVector(dx: event.getDoubleValueField(.mouseEventDeltaX), dy: event.getDoubleValueField(.mouseEventDeltaY))
        case .location:
            .zero
        case .unaccelerated:
            CGVector(dx: Self.value(170, in: event), dy: Self.value(171, in: event))
        }
    }

    /// Older SDKs have no names for them.
    private static func value(_ field: UInt32, in event: CGEvent) -> Double {
        CGEventField(rawValue: field).map(event.getDoubleValueField) ?? 0
    }
}

/// An event of the Mac's keyboard or trackpad, read for `InputControl`.
public enum CapturedEvent: Equatable, Sendable, WithoutContent {
    /// The event is nil when the iMac can't be sent this key.
    case input(InputRouter.Captured, InputEvent?)
    case capsLock(isOn: Bool)
    /// It always belongs to this Mac, such as the brightness keys, which `BrightnessKeys` handles.
    case notShared

    var kind: String {
        switch self {
        case .input: "input"
        case .capsLock: "capsLock"
        case .notShared: "notShared"
        }
    }

    /// The types to watch.
    public static let types: [CGEventType] = movementTypes + [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
        .scrollWheel, .keyDown, .keyUp, .flagsChanged, systemDefined,
    ]
    public static let movementTypes: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    /// Only while gestures are shared. `CGEventType` has no names for them.
    public static let gestureTypes = [GestureFields.gesture, GestureFields.dockSwipe].compactMap(CGEventType.init)
    /// `NX_SYSDEFINED`, for which `CGEventType` has no name.
    static let systemDefined = CGEventType(rawValue: 14)!

    /// Far above any real usage code.
    private static let withoutUsage: UInt32 = 0xFFFF_0000
    /// K.
    public static let shortcutKey: UInt16 = 40

    public init(_ event: CGEvent, _ type: CGEventType, movement source: MovementSource) {
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let movement = source.movement(in: event)
            self = .input(.move, .move(dx: Self.sendable(movement.dx), dy: Self.sendable(movement.dy)))
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            self = Self.button(event, isDown: true)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            self = Self.button(event, isDown: false)
        case .scrollWheel:
            let step = ScrollStep(event)
            self = .input(.scroll(phase: step.phase, momentum: step.momentum), .scroll(step))
        case .keyDown, .keyUp:
            self = Self.key(event, isDown: type == .keyDown)
        case .flagsChanged:
            self = Self.modifier(event)
        case Self.systemDefined:
            self = Self.mediaKey(event)
        default:
            self = .notShared
        }
    }

    private static func button(_ event: CGEvent, isDown: Bool) -> CapturedEvent {
        let number = UInt8(clamping: event.getIntegerValueField(.mouseEventButtonNumber))
        let clickCount = UInt8(clamping: event.getIntegerValueField(.mouseEventClickState))
        return .input(.button(number, isDown: isDown), .button(number: number, isDown: isDown, clickCount: clickCount))
    }

    private static func key(_ event: CGEvent, isDown: Bool) -> CapturedEvent {
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if BrightnessKeyPress(keyCode: Int(code), isDown: isDown, isRepeat: isRepeat) != nil { return .notShared }
        if isDown, !isRepeat, isShortcut(code, event.flags) { return .input(.switchShortcut, nil) }
        guard let usage = KeyMap.usage(forKeyCode: code) else {
            return .input(.key(withoutUsage | UInt32(code), isDown: isDown, isRepeat: isRepeat), nil)
        }
        return key(usage, isDown: isDown, isRepeat: isRepeat)
    }

    private static func key(_ usage: UInt32, isDown: Bool, isRepeat: Bool) -> CapturedEvent {
        .input(.key(usage, isDown: isDown, isRepeat: isRepeat), .key(usage: usage, isDown: isDown, isRepeat: isRepeat))
    }

    /// Control-Option-Command, and not Shift too, because that is another shortcut.
    public static func isShortcut(_ code: UInt16, _ flags: CGEventFlags) -> Bool {
        code == shortcutKey && flags.isSuperset(of: [.maskControl, .maskAlternate, .maskCommand]) && !flags.contains(.maskShift)
    }

    private static func modifier(_ event: CGEvent) -> CapturedEvent {
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        guard let usage = KeyMap.usage(forKeyCode: code), ModifierKeys.contains(usage) else { return .notShared }
        let isDown = ModifierKeys.isDown(usage, in: event.flags.rawValue)
        return usage == ModifierKeys.capsLock ? .capsLock(isOn: isDown) : key(usage, isDown: isDown, isRepeat: false)
    }

    private static func mediaKey(_ event: CGEvent) -> CapturedEvent {
        // Not by way of NSEvent, because AppKit has crashed apps that made one for Caps Lock away from the main thread. The
        // fields have no names: 99 is the subtype, here NX_SUBTYPE_AUX_CONTROL_BUTTONS, and 149 is what NSEvent calls data1.
        guard value(99, in: event) == 8 else { return .notShared }
        let data = value(149, in: event)
        guard let usage = MediaKeys.usage(forCode: BrightnessKeyPress.code(data1: data)) else { return .notShared }
        switch (data >> 8) & 0xFF {
        case 0x0A: return key(usage, isDown: true, isRepeat: data & 1 == 1)
        case 0x0B: return key(usage, isDown: false, isRepeat: false)
        default: return .notShared
        }
    }

    private static func value(_ field: UInt32, in event: CGEvent) -> Int {
        CGEventField(rawValue: field).map { Int(event.getIntegerValueField($0)) } ?? 0
    }

    /// The iMac would close the connection at a value beyond `InputPacket`'s limits.
    fileprivate static func sendable(_ distance: Double) -> Double {
        distance.isFinite ? min(max(distance, -InputPacket.farthest), InputPacket.farthest) : 0
    }
}

extension ScrollStep {
    init(_ event: CGEvent) {
        func distance(_ field: CGEventField) -> Double { CapturedEvent.sendable(event.getDoubleValueField(field)) }
        self.init(lineX: Int32(clamping: event.getIntegerValueField(.scrollWheelEventDeltaAxis2)),
                  lineY: Int32(clamping: event.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                  pointX: distance(.scrollWheelEventPointDeltaAxis2), pointY: distance(.scrollWheelEventPointDeltaAxis1),
                  fixedX: distance(.scrollWheelEventFixedPtDeltaAxis2), fixedY: distance(.scrollWheelEventFixedPtDeltaAxis1),
                  isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                  phase: GesturePhase(scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase)),
                  momentum: GesturePhase(momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase)))
    }

    func write(to event: CGEvent) {
        // The lines first, because macOS works out the others from them.
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(lineX))
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(lineY))
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: pointX)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: pointY)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: fixedX)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: fixedY)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: isContinuous ? 1 : 0)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.scrollPhase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum.momentumPhase)
    }
}

/// `CGScrollPhase` and `CGMomentumScrollPhase`.
extension GesturePhase {
    init(scrollPhase: Int64) {
        self = switch scrollPhase {
        case 1: .began
        case 2: .changed
        case 4: .ended
        case 8: .cancelled
        case 128: .mayBegin
        default: .none
        }
    }

    init(momentumPhase: Int64) {
        self = switch momentumPhase {
        case 1: .began
        case 2: .changed
        case 3: .ended
        default: .none
        }
    }

    fileprivate var scrollPhase: Int64 {
        switch self {
        case .none: 0
        case .began: 1
        case .changed: 2
        case .ended: 4
        case .cancelled: 8
        case .mayBegin: 128
        }
    }

    /// macOS has no momentum that is cancelled.
    fileprivate var momentumPhase: Int64 {
        switch self {
        case .none, .mayBegin: 0
        case .began: 1
        case .changed: 2
        case .ended, .cancelled: 3
        }
    }
}
