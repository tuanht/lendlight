import AppKit

/// One event that the iMac plays for the Mac.
public struct Played: Equatable, Sendable, WithoutContent {
    public enum What: Equatable, Sendable, WithoutContent {
        /// The distance is in whole points, because macOS keeps no others. With a button, it is a drag.
        case move(to: CGPoint, dx: Int, dy: Int, button: UInt8?)
        case button(UInt8, isDown: Bool, clickCount: UInt8, at: CGPoint)
        case scroll(ScrollStep, at: CGPoint)
        /// By macOS's key code.
        case key(UInt16, isDown: Bool, isRepeat: Bool)
        /// By a code of `MediaKeys`.
        case mediaKey(Int, isDown: Bool, isRepeat: Bool)

        var kind: String {
            switch self {
            case .move: "move"
            case .button: "button"
            case .scroll: "scroll"
            case .key: "key"
            case .mediaKey: "mediaKey"
            }
        }
    }

    public let what: What
    /// Of the modifiers that are down, as in `CGEventFlags`.
    public let flags: UInt64

    var kind: String { what.kind }

    public init(_ what: What, flags: UInt64) {
        self.what = what
        self.flags = flags
    }

    /// The event to post. Making it changes nothing.
    public func event(from source: CGEventSource?) -> CGEvent? {
        let event: CGEvent?
        // What belongs to the key itself: apps tell an arrow from a letter by it.
        var ownFlags: CGEventFlags = []
        switch what {
        case .move(let place, let dx, let dy, let button):
            event = CGEvent(mouseEventSource: source, mouseType: Self.moveType(button), mouseCursorPosition: place,
                            mouseButton: Self.button(button ?? 0))
            event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
            event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        case .button(let number, let isDown, let clickCount, let place):
            event = CGEvent(mouseEventSource: source, mouseType: Self.buttonType(number, isDown), mouseCursorPosition: place,
                            mouseButton: Self.button(number))
            event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        case .scroll(let step, let place):
            event = CGEvent(scrollWheelEvent2Source: source, units: step.isContinuous ? .pixel : .line, wheelCount: 2,
                            wheel1: 0, wheel2: 0, wheel3: 0)
            event?.location = place
            event.map(step.write)
        case .key(let code, let isDown, let isRepeat):
            event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
            if KeyMap.usage(forKeyCode: code).map(ModifierKeys.contains) == true {
                event?.type = .flagsChanged
            } else {
                ownFlags = event?.flags.intersection([.maskNumericPad, .maskSecondaryFn]) ?? []
                event?.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
            }
        case .mediaKey(let code, let isDown, let isRepeat):
            let state = isDown ? 0x0A : 0x0B
            event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)),
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, subtype: 8,
                                       data1: code << 16 | state << 8 | (isRepeat ? 1 : 0), data2: -1)?.cgEvent
            ownFlags = CGEventFlags(rawValue: UInt64(state << 8))
        }
        event?.flags = CGEventFlags(rawValue: flags).union(ownFlags)
        return event
    }

    private static func button(_ number: UInt8) -> CGMouseButton { CGMouseButton(rawValue: UInt32(number)) ?? .center }

    private static func moveType(_ button: UInt8?) -> CGEventType {
        switch button {
        case nil: .mouseMoved
        case 0: .leftMouseDragged
        case 1: .rightMouseDragged
        default: .otherMouseDragged
        }
    }

    private static func buttonType(_ number: UInt8, _ isDown: Bool) -> CGEventType {
        switch number {
        case 0: isDown ? .leftMouseDown : .leftMouseUp
        case 1: isDown ? .rightMouseDown : .rightMouseUp
        default: isDown ? .otherMouseDown : .otherMouseUp
        }
    }
}
