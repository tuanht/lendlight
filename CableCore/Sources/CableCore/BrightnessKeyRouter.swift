import Foundation

/// Decides who gets a brightness key. The screen under the pointer when a key goes down gets the whole press,
/// so neither side sees half of one.
public struct BrightnessKeyRouter: Sendable {
    public enum Key: Sendable { case up, down }

    public enum Modifiers: Sendable {
        case none, shiftOption
        /// macOS does something else than changing the brightness with these.
        case other
    }

    public enum Decision: Equatable, Sendable {
        /// macOS gets the event.
        case pass
        /// The same, and it changes the MacBook's brightness.
        case passFromMacBook
        /// The iMac gets a step, and macOS nothing.
        case step(count: Int, fine: Bool)
        case swallow
    }

    /// The keys held down whose press belongs to the iMac.
    private var heldForIMac: Set<Key> = []
    /// Nobody gets steps any more since then.
    private var stopTime: TimeInterval?
    /// How long to wait for a held key after that. Its release can be missed.
    public static let patience: TimeInterval = 3

    public init() {}

    public mutating func keyDown(_ key: Key, isRepeat: Bool, modifiers: Modifiers, pointerOnIMac: Bool) -> Decision {
        if !isRepeat {
            if pointerOnIMac, stopTime == nil, modifiers != .other { heldForIMac.insert(key) } else { heldForIMac.remove(key) }
        }
        guard heldForIMac.contains(key) else { return modifiers == .other ? .pass : .passFromMacBook }
        // The modifiers can change during a press.
        guard modifiers != .other, stopTime == nil else { return .swallow }
        return .step(count: key == .up ? 1 : -1, fine: modifiers == .shiftOption)
    }

    public mutating func keyUp(_ key: Key) -> Decision {
        heldForIMac.remove(key) == nil ? .pass : .swallow
    }

    // MARK: The end

    /// The iMac takes no more steps. Go on asking until `isDone`: macOS would take the rest of a press for one of its own, and
    /// dim the MacBook until the key is let go. The time comes from a clock that never goes back.
    public mutating func stop(at time: TimeInterval) {
        stopTime = stopTime ?? time
    }

    /// The iMac takes steps again.
    public mutating func start() {
        stopTime = nil
    }

    public var isStopping: Bool { stopTime != nil }

    public func isDone(at time: TimeInterval) -> Bool {
        stopTime.map { heldForIMac.isEmpty || time >= $0 + Self.patience } ?? false
    }
}
