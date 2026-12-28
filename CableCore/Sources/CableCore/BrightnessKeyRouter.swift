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

    public init() {}

    public mutating func keyDown(_ key: Key, isRepeat: Bool, modifiers: Modifiers, pointerOnIMac: Bool) -> Decision {
        if !isRepeat {
            if pointerOnIMac, modifiers != .other { heldForIMac.insert(key) } else { heldForIMac.remove(key) }
        }
        guard heldForIMac.contains(key) else { return modifiers == .other ? .pass : .passFromMacBook }
        // The modifiers can change during a press.
        guard modifiers != .other else { return .swallow }
        return .step(count: key == .up ? 1 : -1, fine: modifiers == .shiftOption)
    }

    public mutating func keyUp(_ key: Key) -> Decision {
        heldForIMac.remove(key) == nil ? .pass : .swallow
    }
}
