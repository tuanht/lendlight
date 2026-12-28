/// Turning off "Open at login" on the iMac, which first needs a new copy of the app. That takes a while, and the user can
/// click again meanwhile. The last click wins.
public struct LoginHandOver: Equatable, Sendable {
    private var isRunning = false
    private var isWanted = false

    public init() {}

    /// Show the switch as off then, although macOS doesn't know yet.
    public var isTurningOff: Bool { isRunning && isWanted }

    /// Returns whether to start a new copy. Otherwise one is already on its way.
    public mutating func turnOff() -> Bool {
        defer { isRunning = true }
        isWanted = true
        return !isRunning
    }

    /// Returns whether to turn it on. Otherwise it was never off.
    public mutating func turnOn() -> Bool {
        isWanted = false
        return !isRunning
    }

    /// The new copy is there, or none came. Returns whether to turn it off now and end this copy. If not, this one stays, and
    /// a new one ends by itself.
    public mutating func finish(hasNewCopy: Bool) -> Bool {
        defer { isRunning = false }
        return hasNewCopy && isWanted
    }
}
