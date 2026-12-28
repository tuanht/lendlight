/// The keys and buttons that the other Mac holds down on the iMac, so that none stays pressed when control ends.
public struct HeldInput: Sendable {
    /// Their presses, in order.
    private var presses: [InputEvent] = []

    public init() {}

    /// Usage codes.
    public var keys: Set<UInt32> { Set(presses.compactMap { if case .key(let usage, _, _) = $0 { usage } else { nil } }) }
    /// The first pressed first.
    public var buttons: [UInt8] { presses.compactMap { if case .button(let number, _, _) = $0 { number } else { nil } } }

    /// Call it with each event that is played. Only `releaseAll()` empties the list, whatever the event says.
    public mutating func note(_ event: InputEvent) {
        switch event {
        case .key(let usage, let isDown, _):
            let index = presses.firstIndex { if case .key(usage, _, _) = $0 { true } else { false } }
            note(event, isDown: isDown, at: index)
        case .button(let number, let isDown, _):
            let index = presses.firstIndex { if case .button(number, _, _) = $0 { true } else { false } }
            note(event, isDown: isDown, at: index)
        default:
            break
        }
    }

    /// Gives the releases to play, the last pressed first.
    public mutating func releaseAll() -> [InputEvent] {
        defer { presses = [] }
        return presses.reversed().compactMap {
            switch $0 {
            case .key(let usage, _, _): .key(usage: usage, isDown: false, isRepeat: false)
            case .button(let number, _, let clickCount): .button(number: number, isDown: false, clickCount: clickCount)
            default: nil
            }
        }
    }

    private mutating func note(_ event: InputEvent, isDown: Bool, at index: Int?) {
        if isDown {
            if index == nil { presses.append(event) }
        } else if let index {
            presses.remove(at: index)
        }
    }
}
